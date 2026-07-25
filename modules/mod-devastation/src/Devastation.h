/*
 * CoffingQuest — mod-devastation
 * Devastation 4th talent tree for Warrior (AzerothCore WotLK 3.3.5a).
 *
 * Theme: Deathwing Form — molten armor cracks, cataclysmic strikes
 * blending fire and physical damage.  Tank/DPS shapeshift tree.
 *
 * Shared header: spell-ID enums + DevastationMgr per-player singleton.
 *
 * Core mechanic "Molten Fury": melee swings build Molten stacks
 * (DV_SPELL_STACK, max 5).  At 5 stacks the next active ability
 * DETONATES — doubling its hit and triggering an Earthrend AoE
 * (DV_SPELL_EARTHREND) around the target.
 *
 * Form id            = 106 (FORM_DEVASTATION, defined in UnitDefines.h)
 * Talent tab id      = 520
 * Spell IDs (220xxx) come from the shared DBC generators; the
 * spell_script_names bindings live in sql/devastation_spell_scripts.sql.
 *
 * Hidden helper spells (220060, 220070-220099) require Spell.dbc
 * entries — see sql/devastation_helpers.sql for the canonical effect
 * specifications the orchestrator injects before this module functions.
 */

#pragma once

#include "ObjectGuid.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "SpellScriptLoader.h"
#include "Timer.h"
#include "UnitDefines.h"
#include "Group.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum DevastationSpells
{
    // --- Core abilities (220001-220009) ---
    DV_SPELL_FORM             = 220001,  // Devastation Form (shapeshift)
    DV_SPELL_MOLTEN_SLAM      = 220002,  // active 1 — single-target smash
    DV_SPELL_CORE             = 220003,  // Molten Fury (core passive, proc driver)
    DV_SPELL_STACK            = 220004,  // Molten stacks (helper, max 5)
    DV_SPELL_EARTH_RENDER     = 220005,  // active 2 — frontal cleave
    DV_SPELL_MOLTEN_BREATH    = 220006,  // active 3 — fire breath cone
    DV_SPELL_CATACLYSM_LEAP   = 220007,  // active 4 — leap + AoE slam
    DV_SPELL_CAPSTONE         = 220009,  // Deathwing's Fury (capstone)

    // --- Triggered / hidden helper spells (220060, 220070-220099) ---
    DV_SPELL_EARTHREND        = 220060,  // AoE detonation damage (Molten Fury 5-stack)
    DV_SPELL_MOLTEN_ARMOR     = 220070,  // Molten Armor buff (armor + fire shield)
    DV_SPELL_CINDER_DOT       = 220071,  // Cinders fire DoT
    DV_SPELL_MAGMA_SHIELD     = 220072,  // Magma Shield absorb
    DV_SPELL_CRIPPLE_DEBUFF   = 220073,  // Crippling Cinders slow debuff
    DV_SPELL_SUNDER_DEBUFF    = 220074,  // Sundering Crack armor debuff
    DV_SPELL_TECTONIC_HASTE   = 220075,  // Tectonic Surge haste buff
    DV_SPELL_LAVA_POOL_TICK   = 220076,  // Lava Pool ground DoT tick
    DV_SPELL_SEARING_BUFF     = 220077,  // Searing Rage damage-done buff (per-stack)
    DV_SPELL_ELEMENTIUM_DR    = 220078,  // Elementium Hide damage-reduction (capstone)

    // --- Final-rank talent spell IDs (rank N of each multi-rank line).
    //     Scripts read the rank by GetStackAmount()/GetAmount(); a script
    //     bound to "_R5" also covers ranks R1..R4 of that same line. ---
    DV_SPELL_MOLTEN_MIGHT_R5     = 220105,  // T1 col1  Molten Might (5) — passive +dmg%, DBC only
    DV_SPELL_BLAZING_ARMOR_R3    = 220113,  // T1 col2  Blazing Armor (3) — passive +armor%, DBC only
    DV_SPELL_CINDERFLESH_R3      = 220133,  // T2 col2  Cinderflesh (3) — fire-shield reflect
    DV_SPELL_BURNING_RAGE_R3     = 220143,  // T2 col1  Burning Rage (3) — crit -> extra Molten stack
    DV_SPELL_SUNDERING_CRACK_R2  = 220182,  // T3 col0  Sundering Crack (2) — melee proc armor debuff
    DV_SPELL_SEARING_RAGE_R5     = 220175,  // T3 col2  Searing Rage (5) — Molten stacks -> dmg buff
    DV_SPELL_CRIPPLING_R3        = 220193,  // T4 col1  Crippling Cinders (3) — fire dmg -> slow
    DV_SPELL_MAGMA_PLATING_R3    = 220163,  // T4 col2  Magma Plating (3) — -dmg taken in form
    DV_SPELL_INCINERATE_R5       = 220225,  // T5 col0  Incinerating Strikes (5) — +fire dmg%
    DV_SPELL_TECTONIC_R3         = 220213,  // T5 col1  Tectonic Surge (3) — crit -> haste buff
    DV_SPELL_MOLTEN_MASTERY_R3   = 220243,  // T6 col1  Capstone Mastery (3) — -CD/+effect, DBC modifiers
    DV_SPELL_WORLDBREAKER_R3     = 220263,  // T6 col2  Worldbreaker (3) — detonation synergy + Lava Pool empower
};

// ============================================================
//  DevastationMgr — Per-player state singleton
// ============================================================
class DevastationMgr
{
public:
    static DevastationMgr* instance()
    {
        static DevastationMgr inst;
        return &inst;
    }

    // -- Sundering Crack ICD (8s) so the armor debuff doesn't spam --
    bool CanSunder(ObjectGuid guid, uint32 now)
    {
        auto it = _sunderIcd.find(guid);
        if (it != _sunderIcd.end() && now < it->second)
            return false;
        _sunderIcd[guid] = now + 8000;
        return true;
    }

    // -- Magma Shield ICD (10s) --
    bool CanMagmaShield(ObjectGuid guid, uint32 now)
    {
        auto it = _shieldIcd.find(guid);
        if (it != _shieldIcd.end() && now < it->second)
            return false;
        _shieldIcd[guid] = now + 10000;
        return true;
    }

    // -- Lava Pool ICD (6s) so leaps/slams don't carpet the floor --
    bool CanLavaPool(ObjectGuid guid, uint32 now)
    {
        auto it = _lavaIcd.find(guid);
        if (it != _lavaIcd.end() && now < it->second)
            return false;
        _lavaIcd[guid] = now + 6000;
        return true;
    }

    // -- Deathwing's Fury active flag (for Elementium Hide DR) --
    void SetFuryActive(ObjectGuid guid, bool active)
    {
        if (active) _furyActive[guid] = true;
        else        _furyActive.erase(guid);
    }
    bool IsFuryActive(ObjectGuid guid) const
    {
        auto it = _furyActive.find(guid);
        return it != _furyActive.end() && it->second;
    }

    // -- Full cleanup on logout / death / form cancel --
    void CleanupPlayer(ObjectGuid guid)
    {
        _sunderIcd.erase(guid);
        _shieldIcd.erase(guid);
        _lavaIcd.erase(guid);
        _furyActive.erase(guid);
    }

private:
    DevastationMgr() = default;

    std::unordered_map<ObjectGuid, uint32> _sunderIcd;
    std::unordered_map<ObjectGuid, uint32> _shieldIcd;
    std::unordered_map<ObjectGuid, uint32> _lavaIcd;
    std::unordered_map<ObjectGuid, bool>   _furyActive;
};

#define sDevastationMgr DevastationMgr::instance()

// ============================================================
//  Shared helpers
// ============================================================
namespace Devastation
{
    // True while the player is wearing Devastation Form.
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_DEVASTATION;
    }

    // Consume 5 Molten stacks if present; returns true on detonation.
    inline bool ConsumeMax(Unit* c)
    {
        if (!c)
            return false;
        if (Aura* a = c->GetAura(DV_SPELL_STACK))
            if (a->GetStackAmount() >= 5)
            {
                c->RemoveAurasDueToSpell(DV_SPELL_STACK);
                return true;
            }
        return false;
    }

    // Add one Molten stack (only while in form).  Searing Rage / Burning
    // Rage may grant extra stacks; callers add those on top.
    inline void AddStack(Unit* c, uint8 count = 1)
    {
        if (!c || !InForm(c))
            return;
        for (uint8 i = 0; i < count; ++i)
            c->CastSpell(c, DV_SPELL_STACK, true);
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_devastation_core();
void AddSC_devastation_capstones();
