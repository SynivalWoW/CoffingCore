/*
 * CoffingQuest — mod-ursoc
 * "Ursoc's Fury" 4th talent tree for Druid (AzerothCore WotLK 3.3.5a).
 *
 * Theme: the Claws of Ursoc bear (Shapeshift Form 108) — rage, maul,
 * thick hide and guardian retaliation.  Spec-agnostic: every talent
 * ADDS to the base Druid kit and never replaces it.
 *
 * Core mechanic "Primal Rage" (tier-3 core passive): while in Ursoc
 * Form, hits you DEAL and hits you TAKE build a stacking helper aura
 * (UR_SPELL_STACK, max 5).  At 5 stacks the next of the four active
 * abilities is EMPOWERED and consumes the whole stack.
 *
 * Shared header: spell-ID enums + UrsocMgr per-player state singleton +
 * a few inline helpers used across the core/capstone scripts.
 *
 * Hidden helper spells (222070-222099) and the talent rank spells
 * (222100-222399) require DBC entries.  The orchestrator injects them
 * from the structured spec; sql/ursoc_spell_scripts.sql binds the
 * script names and sql/ursoc_shapeshift_models.sql maps Form 108 to
 * creature display ids.
 */

#pragma once

#include "ObjectGuid.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "SpellScriptLoader.h"
#include "UnitDefines.h"
#include "Unit.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "Random.h"
#include "Timer.h"

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum UrsocSpells
{
    // --- Core abilities (222001-222009) ---
    UR_SPELL_FORM            = 222001,  // Claws of Ursoc (shapeshift, Form 108)
    UR_SPELL_SAVAGE_MAUL     = 222002,  // active 1 — heavy single strike
    UR_SPELL_CORE            = 222003,  // Primal Rage (core passive proc handler)
    UR_SPELL_STACK           = 222004,  // Primal Rage stacking helper aura (max 5)
    UR_SPELL_THUNDERCLAP     = 222005,  // active 2 — frontal AoE + slow
    UR_SPELL_GUARDIANS_WRATH = 222006,  // active 3 — retaliation channel
    UR_SPELL_PULVERIZE       = 222007,  // active 4 — bleed-consuming finisher
    UR_SPELL_RAGE_OF_URSOC   = 222009,  // capstone — periodic retaliation engine

    // --- Hidden helper spells (222070-222099, require DBC) ---
    UR_SPELL_CLEAVE          = 222070,  // Savage Maul empowered cleave (AoE physical)
    UR_SPELL_THRASH_DOT      = 222071,  // Thrash bleed (DoT) spread by empowered Maul
    UR_SPELL_REND_DOT        = 222072,  // Rend bleed applied by empowered Thunderclap
    UR_SPELL_THICK_HIDE_ABS  = 222073,  // Iron Fur absorb shield (8s)
    UR_SPELL_BLOODTHIRST_HEAL= 222074,  // Bloodthirsty self-heal carrier
    UR_SPELL_RETALIATE       = 222075,  // Reactive Strikes / Rage of Ursoc retaliation hit
    UR_SPELL_GORE_BUFF       = 222076,  // Gore — next-Maul empowered-damage marker buff
    UR_SPELL_ENDURANCE_DR    = 222077,  // Ursoc's Endurance damage-taken reduction carrier
    UR_SPELL_RAGE_DR         = 222078,  // Rage of Ursoc damage-taken reduction (while active)
    UR_SPELL_PULVERIZE_BUFF  = 222079,  // Pulverize — crit buff granted by consuming bleeds

    // --- Talent rank spells (222100-222399) ---
    // The 4 ACTIVE abilities, the CORE passive and the CAPSTONE are
    // themselves talents — their single rank spell IS the core id above
    // (UR_SPELL_SAVAGE_MAUL/THUNDERCLAP/GUARDIANS_WRATH/PULVERIZE,
    //  UR_SPELL_CORE, UR_SPELL_RAGE_OF_URSOC).  The ids below are the
    //  multi-rank PASSIVE/PROC talents; the constant names the final rank.
    UR_SPELL_THICK_HIDE_R5   = 222104,   // Thick Hide          222100-222104 (5)
    UR_SPELL_BLOODLETTING_R4 = 222113,   // Bloodletting        222110-222113 (4)
    UR_SPELL_FURIOUS_REGEN_R2= 222151,   // Furious Regeneration 222150-222151 (2)
    UR_SPELL_AGGRAVATE_R3    = 222132,   // Aggravate           222130-222132 (3)
    UR_SPELL_IRON_FUR_R3     = 222142,   // Iron Fur            222140-222142 (3)
    UR_SPELL_REACTIVE_R3     = 222162,   // Reactive Strikes    222160-222162 (3)
    UR_SPELL_REND_TEAR_R3    = 222182,   // Rend and Tear       222180-222182 (3)
    UR_SPELL_VICIOUS_R3      = 222192,   // Vicious Cycle       222190-222192 (3)
    UR_SPELL_GORE_R4         = 222213,   // Gore                222210-222213 (4)
    UR_SPELL_BLOODTHIRSTY_R3 = 222222,   // Bloodthirsty        222220-222222 (3)
    UR_SPELL_ENDURANCE_R5    = 222244,   // Ursoc's Endurance   222240-222244 (5)
    UR_SPELL_MASTERY_R3      = 222252,   // Mastery:PrimalFury  222250-222252 (3)
};

// First-rank ids for the multi-rank talents (so scripts can probe
// "any rank" as GetAura(FIRST_RANK) when only presence matters and the
// representative rank id is not the one applied).
enum UrsocTalentBases
{
    UR_THICK_HIDE_BASE     = 222100,
    UR_BLOODLETTING_BASE   = 222110,
    UR_FURIOUS_REGEN_BASE  = 222150,
    UR_AGGRAVATE_BASE      = 222130,
    UR_IRON_FUR_BASE       = 222140,
    UR_REACTIVE_BASE       = 222160,
    UR_REND_TEAR_BASE      = 222180,
    UR_VICIOUS_BASE        = 222190,
    UR_GORE_BASE           = 222210,
    UR_BLOODTHIRSTY_BASE   = 222220,
    UR_ENDURANCE_BASE      = 222240,
    UR_MASTERY_BASE        = 222250,
};

// ============================================================
//  UrsocMgr — Per-player state singleton
// ============================================================
class UrsocMgr
{
public:
    static UrsocMgr* instance()
    {
        static UrsocMgr inst;
        return &inst;
    }

    // -- Reactive Strikes / Iron Fur retaliation ICD (1.5s) so a burst
    //    of incoming swings cannot machine-gun free retaliation hits. --
    bool CanRetaliate(ObjectGuid guid, uint32 now)
    {
        auto it = _retaliateIcd.find(guid);
        if (it != _retaliateIcd.end() && now < it->second)
            return false;
        _retaliateIcd[guid] = now + 1500;
        return true;
    }

    // -- Iron Fur absorb ICD (8s) — matches the shield duration. --
    bool CanIronFur(ObjectGuid guid, uint32 now)
    {
        auto it = _ironFurIcd.find(guid);
        if (it != _ironFurIcd.end() && now < it->second)
            return false;
        _ironFurIcd[guid] = now + 8000;
        return true;
    }

    // -- Rage of Ursoc capstone "empowered" snapshot (was it cast at 5
    //    Primal Rage stacks?).  Read by the periodic retaliation tick. --
    void SetRageEmpowered(ObjectGuid guid, bool active)
    {
        if (active) _rageEmpowered[guid] = true;
        else        _rageEmpowered.erase(guid);
    }
    bool IsRageEmpowered(ObjectGuid guid) const
    {
        auto it = _rageEmpowered.find(guid);
        return it != _rageEmpowered.end() && it->second;
    }

    // -- Full cleanup on logout / death / form cancel. --
    void CleanupPlayer(ObjectGuid guid)
    {
        _retaliateIcd.erase(guid);
        _ironFurIcd.erase(guid);
        _rageEmpowered.erase(guid);
    }

private:
    UrsocMgr() = default;

    std::unordered_map<ObjectGuid, uint32> _retaliateIcd;
    std::unordered_map<ObjectGuid, uint32> _ironFurIcd;
    std::unordered_map<ObjectGuid, bool>   _rageEmpowered;
};

#define sUrsocMgr UrsocMgr::instance()

// ============================================================
//  Inline helpers (shared by core + capstone scripts)
// ============================================================
namespace Ursoc
{
    // In the Claws of Ursoc bear form?
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_DRUID_URSOC;
    }

    // Add one Primal Rage stack (capped at 5 by the DBC StackAmount).
    inline void AddRage(Unit* u)
    {
        if (u && InForm(u))
            u->CastSpell(u, UR_SPELL_STACK, true);
    }

    // If at max (5) Primal Rage stacks, consume them all and return true.
    inline bool ConsumeMax(Unit* c)
    {
        if (!c)
            return false;
        if (Aura* a = c->GetAura(UR_SPELL_STACK))
            if (a->GetStackAmount() >= 5)
            {
                c->RemoveAurasDueToSpell(UR_SPELL_STACK);
                return true;
            }
        return false;
    }

    // Average main-hand weapon swing (used to scale ability damage).
    inline float WeaponAvg(Unit* u)
    {
        if (!u)
            return 0.0f;
        return (u->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
                u->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
    }

    // Highest rank actually known of a contiguous rank block, returned as
    // the matching Aura* (or nullptr).  baseId..baseId+maxRank-1.
    inline Aura* GetRankedAura(Unit* u, uint32 baseId, uint8 maxRank)
    {
        if (!u)
            return nullptr;
        for (uint8 r = maxRank; r >= 1; --r)
            if (Aura* a = u->GetAura(baseId + r - 1))
                return a;
        return nullptr;
    }

    // Rank (1..maxRank) of the highest known rank in a block, or 0.
    inline uint8 GetRank(Unit* u, uint32 baseId, uint8 maxRank)
    {
        if (!u)
            return 0;
        for (uint8 r = maxRank; r >= 1; --r)
            if (u->HasAura(baseId + r - 1))
                return r;
        return 0;
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_ursoc_core();
void AddSC_ursoc_capstones();
