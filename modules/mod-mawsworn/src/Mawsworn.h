/*
 * CoffingQuest — mod-mawsworn
 * Mawsworn 4th talent tree for Death Knight (AzerothCore WotLK 3.3.5a).
 * Theme: the Jailer — chains, domination, shadow shackles, runic siphon.
 *
 * Shapeshift Form 112 (FORM_DK_JAILER) — DK melee form that KEEPS runic power.
 * Talent tab 525.
 *
 * Core mechanic "Dominion": melee hits and rune-power spends while in the
 * Jailer form build Dominion stacks (helper aura 225070, max 5).  At 5 stacks
 * the next active ability is EMPOWERED and consumes all stacks.
 *
 * Shared header: spell-ID enums + MawswornMgr per-player state singleton.
 *
 * Hidden helper spells (225060, 225070-225099) require DBC entries.  See
 * sql/mawsworn_helpers.sql for the canonical effect specifications that the
 * orchestrator injects into Spell.dbc before this module functions correctly.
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
#include "Group.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "Timer.h"

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum MawswornSpells
{
    // --- Core abilities (225001-225009) ---
    MW_SPELL_FORM              = 225001,  // Jailer Form (shapeshift 112)
    MW_SPELL_SOULREND         = 225002,  // active: weapon strike + siphon
    MW_SPELL_DOMINION          = 225003,  // core passive (stack builder)
    MW_SPELL_DOMINATION_CHAINS = 225005,  // active: chain-pull + chain damage
    MW_SPELL_SHADOW_SHACKLES   = 225006,  // active: root + shadow burst
    MW_SPELL_MAW_OF_DAMNATION  = 225009,  // capstone active (channel)

    // --- Triggered / helper spells (225060, 225070-225099) ---
    MW_SPELL_SHADOW_NOVA       = 225060,  // AoE shadow burst (Shadow Shackles, capstone)
    MW_SPELL_DOMINION_STACK    = 225070,  // the real stacking Dominion aura (max 5)
    MW_SPELL_SHACKLE_ROOT      = 225071,  // root component of Shadow Shackles
    MW_SPELL_RUNIC_SIPHON_DOT  = 225072,  // shadow DoT that returns runic power
    MW_SPELL_CHAIN_DAMAGE      = 225073,  // per-link shadow damage of Domination Chains
    MW_SPELL_SOUL_FRAGMENT     = 225074,  // self-heal helper (Soul Leech / Grave Strength)
    MW_SPELL_PLAGUE_CHAINS_DOT = 225075,  // disease applied by Plagued Chains
    MW_SPELL_TORMENTOR_BUFF    = 225076,  // crit buff window (Tormentor)
    MW_SPELL_MAWFORGED_SHIELD  = 225077,  // absorb shield (Maw-Forged Plate)
    MW_SPELL_ETERNAL_TORMENT   = 225078,  // strength buff per Dominion stack (Eternal Torment)
    MW_SPELL_SOUL_REAPER_NUKE  = 225079,  // execute shadow nuke (Soul Reaper)
    MW_SPELL_DREADLORD_BUFF    = 225080,  // self damage% buff (Dreadlord's Might)

    // --- Talent rank spell IDs (225100-225399) ---
    //     One contiguous range per talent; the final-rank constant
    //     is what the scripts query (rank N == const, rank 1 == const-(N-1)).

    // Tier 1
    MW_SPELL_CRUEL_BINDINGS_R3  = 225103,  // 225101-225103 (3 ranks)
    MW_SPELL_GRAVE_STRENGTH_R3  = 225113,  // 225111-225113 (3 ranks)
    MW_SPELL_PLAGUED_CHAINS_R2  = 225122,  // 225121-225122 (2 ranks)

    // Tier 2
    MW_SPELL_SHADOWED_RESOLVE_R3 = 225133, // 225131-225133 (3 ranks)
    MW_SPELL_RUNIC_SIPHON_R3     = 225143, // 225141-225143 (3 ranks)
    MW_SPELL_TORMENTOR_R2        = 225152, // 225151-225152 (2 ranks)
    MW_SPELL_ANGUISH_R3          = 225163, // 225161-225163 (3 ranks)

    // Tier 3
    MW_SPELL_UNYIELDING_GRASP_R3 = 225173, // 225171-225173 (3 ranks)
    // (Dominion core passive uses MW_SPELL_DOMINION = 225003 as its single rank)

    // Tier 4
    MW_SPELL_DOMINATING_WILL_R3  = 225183, // 225181-225183 (3 ranks)
    MW_SPELL_CHAINS_SERVITUDE_R2 = 225192, // 225191-225192 (2 ranks)
    MW_SPELL_MAWFORGED_PLATE_R3  = 225203, // 225201-225203 (3 ranks)

    // Tier 5
    MW_SPELL_DREADLORD_MIGHT_R3  = 225213, // 225211-225213 (3 ranks)
    MW_SPELL_SHADOW_GLUT_R3      = 225223, // 225221-225223 (3 ranks)
    MW_SPELL_SOUL_REAPER_R3      = 225233, // 225231-225233 (3 ranks)

    // Tier 6
    MW_SPELL_DOMINATORS_MASTERY_R3 = 225243, // 225241-225243 (3 ranks) — Capstone Mastery
    MW_SPELL_ETERNAL_TORMENT_R3    = 225253, // 225251-225253 (3 ranks)

    // Tier 7
    // (Maw of Damnation capstone uses MW_SPELL_MAW_OF_DAMNATION = 225009)
};

// ============================================================
//  MawswornMgr — Per-player runtime state singleton
//
//  Holds transient flags the DBC cannot express: the "empower"
//  latch set when Dominion reaches 5 stacks, Domination Chains
//  link tracking, and ICDs.  Cleared on logout / form-cancel.
// ============================================================
class MawswornMgr
{
public:
    static MawswornMgr* instance()
    {
        static MawswornMgr inst;
        return &inst;
    }

    // -- Dominion empower latch: next active is empowered (+stacks consumed) --
    void SetEmpower(ObjectGuid guid, bool active)
    {
        if (active) _empower[guid] = true;
        else        _empower.erase(guid);
    }
    bool HasEmpower(ObjectGuid guid) const
    {
        auto it = _empower.find(guid);
        return it != _empower.end() && it->second;
    }

    // -- Maw-Forged Plate absorb ICD (15s) --
    bool CanMawForged(ObjectGuid guid, uint32 now)
    {
        auto it = _mawForgedIcd.find(guid);
        if (it != _mawForgedIcd.end() && now < it->second)
            return false;
        _mawForgedIcd[guid] = now + 15000;
        return true;
    }

    // -- Maw of Damnation channel active flag (for Eternal Torment sync) --
    void SetMawActive(ObjectGuid guid, bool active)
    {
        if (active) _mawActive[guid] = true;
        else        _mawActive.erase(guid);
    }
    bool IsMawActive(ObjectGuid guid) const
    {
        auto it = _mawActive.find(guid);
        return it != _mawActive.end() && it->second;
    }

    // -- Full cleanup on logout / death / form-cancel --
    void CleanupPlayer(ObjectGuid guid)
    {
        _empower.erase(guid);
        _mawForgedIcd.erase(guid);
        _mawActive.erase(guid);
    }

private:
    MawswornMgr() = default;

    std::unordered_map<ObjectGuid, bool>   _empower;
    std::unordered_map<ObjectGuid, uint32> _mawForgedIcd;
    std::unordered_map<ObjectGuid, bool>   _mawActive;
};

#define sMawswornMgr MawswornMgr::instance()

// ============================================================
//  Shared helpers
// ============================================================
namespace Mawsworn
{
    // True while the player is in the Jailer (Mawsworn) form.
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_DK_JAILER;
    }

    // Build a Dominion stack (cap 5) on the caster while in form.
    inline void BuildStack(Unit* c)
    {
        if (!Mawsworn::InForm(c))
            return;
        if (Aura* a = c->GetAura(MW_SPELL_DOMINION_STACK))
        {
            uint8 s = a->GetStackAmount();
            if (s < 5)
                a->SetStackAmount(s + 1);
            a->RefreshDuration();
            if (a->GetStackAmount() >= 5)
                sMawswornMgr->SetEmpower(c->GetGUID(), true);
        }
        else
        {
            c->CastSpell(c, MW_SPELL_DOMINION_STACK, true);
        }
    }

    // If at 5 Dominion stacks, consume them and return true (empowered).
    inline bool ConsumeEmpower(Unit* c)
    {
        if (!c)
            return false;
        bool latched = sMawswornMgr->HasEmpower(c->GetGUID());
        if (Aura* a = c->GetAura(MW_SPELL_DOMINION_STACK))
        {
            if (a->GetStackAmount() >= 5 || latched)
            {
                c->RemoveAurasDueToSpell(MW_SPELL_DOMINION_STACK);
                sMawswornMgr->SetEmpower(c->GetGUID(), false);
                return true;
            }
        }
        sMawswornMgr->SetEmpower(c->GetGUID(), false);
        return false;
    }

    // Average main-hand weapon damage for ability scaling.
    inline float WeaponAvg(Unit* c)
    {
        return (c->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
                c->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_mawsworn_core();
void AddSC_mawsworn_capstones();
