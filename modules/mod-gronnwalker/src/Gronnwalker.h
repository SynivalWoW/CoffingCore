/*
 * CoffingQuest — mod-gronnwalker
 * Gronnwalker 4th talent tree for Warrior (AzerothCore WotLK 3.3.5a).
 *
 * Theme: Gronn Form — the Warrior swells into a towering gronn/ogre brute
 * (shapeshift Form 103, Talent tab 503).  Core mechanic "Mountainous Wrath"
 * builds Wrath stacks from melee swings and hits taken; at 5 stacks the next
 * Gronnwalker ability becomes a guaranteed heavy hit + a seismic Ground Quake.
 *
 * Shared header: spell-ID enums, GronnwalkerMgr singleton, shared helpers.
 *
 * Hidden helper spells (203070-203099) require DBC entries — the orchestrator
 * injects them into Spell.dbc.  Form 103 + Tab 503 + the 18 talents come from
 * the shared DBC generators.
 *
 * NOTE: custom shapeshift Form 103 has no named constant in the fixed
 * ShapeshiftForm enum (which tops out well below 103), so — exactly like
 * mod-windsaber — every "am I in form?" gate is a HasAura(GW_SPELL_FORM)
 * test, never GetShapeshiftForm() == FORM_x.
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
#include "Group.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "UnitDefines.h"

#include <unordered_map>

// ============================================================
//  Spell IDs (203xxx)
//    core abilities      203001-203009
//    hidden helpers      203070-203099
//    talent rank spells  203100-203399
// ============================================================
enum GronnwalkerSpells
{
    // --- Core abilities (203001-203009) ---
    GW_SPELL_FORM                = 203001,  // Gronnwalker Form (shapeshift)
    GW_SPELL_GRONN_CHARGE        = 203002,  // active #1: leap-charge + slow
    GW_SPELL_MOUNTAINOUS_WRATH   = 203003,  // core passive (proc driver)
    GW_SPELL_WRATH_BUFF          = 203004,  // stacking buff (max 5): +3% dmg, +2% DR per stack
    GW_SPELL_SEISMIC_SMASH       = 203005,  // active #3: weapon slam + AoE stun
    GW_SPELL_PRIMAL_ROAR         = 203006,  // active #4: self-heal + party AP buff
    GW_SPELL_BOULDER_TOSS        = 203007,  // active #2: ranged boulder + splash
    GW_SPELL_GRONNS_FURY         = 203009,  // capstone

    // --- Triggered / hidden helper spells (203070-203099) ---
    GW_SPELL_GROUND_QUAKE        = 203070,  // AoE quake (5-stack consume + Gronn's Fury impacts)
    GW_SPELL_COUNTERATTACK       = 203071,  // Gronn's Reflexes counterattack strike
    GW_SPELL_PRIMAL_ROAR_AP      = 203072,  // Primal Roar party +AP buff
    GW_SPELL_CRUSHING_BONUS      = 203073,  // Crushing Blows bonus-damage strike
    GW_SPELL_TITANIC_MOMENTUM    = 203074,  // Titanic Momentum move/atk-speed buff
    GW_SPELL_SANGUINE_HP         = 203075,  // Sanguine Hide +max-HP buff

    // External: Warrior Shockwave (Earthshaker proc target)
    GW_SPELL_SHOCKWAVE_EXTERNAL  = 46968,

    // --- Talent rank spells: first/last rank IDs (ranks are contiguous) ---
    // T1
    GW_SPELL_GRONNHIDE_R1        = 203101,
    GW_SPELL_GRONNHIDE_R5        = 203105,
    GW_SPELL_BRUTAL_STRENGTH_R1  = 203111,
    GW_SPELL_BRUTAL_STRENGTH_R3  = 203113,
    // T2
    GW_SPELL_CRUSHING_BLOWS_R1   = 203131,
    GW_SPELL_CRUSHING_BLOWS_R3   = 203133,
    GW_SPELL_SAVAGE_MIGHT_R1     = 203151,
    GW_SPELL_SAVAGE_MIGHT_R5     = 203155,
    // T3
    GW_SPELL_IRON_GRIP_R1        = 203161,  // (reserved range; not used by final layout)
    // T4
    GW_SPELL_UNBREAKABLE_R1      = 203171,
    GW_SPELL_UNBREAKABLE_R3      = 203173,
    GW_SPELL_GRONNS_REFLEXES_R1  = 203181,
    GW_SPELL_GRONNS_REFLEXES_R2  = 203182,
    // T5
    GW_SPELL_EARTHSHAKER_R1      = 203191,
    GW_SPELL_EARTHSHAKER_R5      = 203195,
    GW_SPELL_TITANIC_MOMENTUM_R1 = 203201,
    GW_SPELL_TITANIC_MOMENTUM_R3 = 203203,
    GW_SPELL_SANGUINE_HIDE_R1    = 203211,
    GW_SPELL_SANGUINE_HIDE_R3    = 203213,
    // T6
    GW_SPELL_COLOSSAL_REACH_R1   = 203221,
    GW_SPELL_COLOSSAL_REACH_R3   = 203223,
    GW_SPELL_CATACLYSM_MASTERY_R1= 203231,
    GW_SPELL_CATACLYSM_MASTERY_R3= 203233,
    GW_SPELL_TOWERING_BUILD_R1   = 203241,
    GW_SPELL_TOWERING_BUILD_R3   = 203243,
};

// ============================================================
//  GronnwalkerMgr — Per-player state singleton
// ============================================================
class GronnwalkerMgr
{
public:
    static GronnwalkerMgr* instance()
    {
        static GronnwalkerMgr inst;
        return &inst;
    }

    // -- Gronn's Reflexes counterattack ICD (6s) --
    bool CanCounter(ObjectGuid guid, uint32 now)
    {
        auto it = _counterIcd.find(guid);
        if (it != _counterIcd.end() && now < it->second)
            return false;
        _counterIcd[guid] = now + 6000;
        return true;
    }

    void CleanupPlayer(ObjectGuid guid)
    {
        _counterIcd.erase(guid);
    }

private:
    GronnwalkerMgr() = default;
    std::unordered_map<ObjectGuid, uint32> _counterIcd;
};

#define sGronnwalkerMgr GronnwalkerMgr::instance()

// ============================================================
//  Shared helpers
// ============================================================
namespace Gronnwalker
{
    // Return the rank (1..maxRank) of the first aura the player holds in the
    // contiguous [firstRankId .. firstRankId+maxRank-1] range, else 0.
    inline uint8 GetRank(Player* p, uint32 firstRankId, uint8 maxRank)
    {
        if (!p)
            return 0;
        for (uint8 r = 0; r < maxRank; ++r)
            if (p->HasAura(firstRankId + r))
                return r + 1;
        return 0;
    }

    // "Am I a Gronn right now?"  Form 103 has no ShapeshiftForm enum slot,
    // so we gate on the form aura exactly like mod-windsaber does.
    inline bool InForm(Unit* u)
    {
        return u && u->HasAura(GW_SPELL_FORM);
    }

    // Consume 5 stacks of Wrath if present; returns true if the caller's
    // ability should be a guaranteed heavy hit + Ground Quake.
    inline bool ConsumeMaxWrath(Unit* caster)
    {
        if (!caster)
            return false;
        Aura* w = caster->GetAura(GW_SPELL_WRATH_BUFF);
        if (w && w->GetStackAmount() >= 5)
        {
            caster->RemoveAurasDueToSpell(GW_SPELL_WRATH_BUFF);
            return true;
        }
        return false;
    }

    // Cataclysm Mastery (capstone Mastery): +20% effect per rank (0/20/40/60).
    // Returns a multiplier (1.0 .. 1.6) applied to capstone-line damage/heals.
    inline float MasteryMul(Player* p)
    {
        uint8 r = GetRank(p, GW_SPELL_CATACLYSM_MASTERY_R1, 3);
        return 1.0f + 0.20f * float(r);
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_gronnwalker_core();
void AddSC_gronnwalker_capstones();
