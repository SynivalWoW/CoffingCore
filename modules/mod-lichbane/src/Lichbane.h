/*
 * CoffingQuest — mod-lichbane
 * Lichbane 4th talent tree for Death Knight (AzerothCore WotLK 3.3.5a).
 *
 * Theme: "Warlich Form" — a frost+shadow necromancer caster spec.  The
 * Death Knight assumes the Warlich (Moonkin-template) form (Form 113) and
 * keeps Runic Power.  Talents ADD to the base DK kit; they never replace it.
 *
 * Core identity mechanic — "Rime":
 *   Frost/Shadow casts build Rime stacks (helper aura LB_SPELL_RIME_STACK,
 *   max 5).  At 5 stacks the next active ability is EMPOWERED and consumes
 *   ("shatters") the stacks for a bonus effect.  The core passive
 *   (Rime Conduit, tier 3) is what builds the stacks on spell-damage procs.
 *
 * Shared header: spell-ID enums + LichbaneMgr per-player state singleton.
 *
 * Hidden helper spells (226070-226099) and talent rank spells
 * (226100-226399) require Spell.dbc / Talent.dbc records.  Those are
 * injected by the orchestrator from the structured spec this module emits;
 * see sql/lichbane_spell_scripts.sql for the spell_script_names bindings.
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

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum LichbaneSpells
{
    // --- Core abilities (226001-226009) ---
    LB_SPELL_FORM            = 226001,  // Warlich Form (shapeshift, Form 113)
    LB_SPELL_FROST_LANCE     = 226002,  // active #1 nuke + Rime builder
    LB_SPELL_RIME_CONDUIT    = 226003,  // CORE PASSIVE (tier 3) — builds Rime
    LB_SPELL_RIME_STACK      = 226004,  // helper stacking aura (max 5)
    LB_SPELL_SHADOW_REAPER   = 226005,  // active #2 execute (Shadow)
    LB_SPELL_BONE_ARMOR      = 226006,  // active #3 self-shield (Bone Shield)
    LB_SPELL_HOWLING_BLAST   = 226007,  // active #4 frost AoE + Rime builder
    LB_SPELL_SOUL_REAPER      = 226009, // CAPSTONE (tier 7) — channeled apocalypse

    // --- Hidden helper / triggered spells (226070-226099) ---
    LB_SPELL_FROST_NOVA       = 226070, // Frost Lance empowered AoE shatter burst
    LB_SPELL_BONE_SHIELD_BUFF = 226071, // Bone Armor charge-based absorb buff
    LB_SPELL_PERMAFROST_SLOW  = 226072, // movement-slow debuff (Permafrost proc)
    LB_SPELL_CHILLBLAINS_AOE  = 226073, // AoE slow burst (Chillblains proc)
    LB_SPELL_NECROTIC_SHIELD  = 226074, // absorb shield (Necrotic Aegis proc)
    LB_SPELL_SOUL_HARVEST_HEAL = 226075, // self-heal on kill (Soul Harvest)
    LB_SPELL_DEATHCHILL_CRIT  = 226076, // crit% buff helper (Deathchill window)
    LB_SPELL_GLACIAL_SPIKE_HIT = 226077, // bonus frost damage (Glacial Spike proc)
    LB_SPELL_SOUL_REAPER_TICK = 226078, // capstone per-tick shadow nova
    LB_SPELL_ETERNAL_FROST_HASTE = 226079, // per-stack haste mirror (Eternal Frost)

    // --- Talent final-rank spell IDs (226100-226399) ---
    // (Each multi-rank talent occupies a contiguous block; the constant
    //  names the LAST rank.  Scripts scale from the rank's BasePoints.)
    LB_SPELL_FROSTFEVER_R5    = 226105, // tier1 — +Frost/Shadow dmg %  (226101-226105) 5r
    LB_SPELL_NECROTIC_RES_R3  = 226113, // tier2 — -dmg taken %         (226111-226113) 3r
    LB_SPELL_GLACIAL_SPIKE_R2 = 226122, // tier3 — frost proc           (226121-226122) 2r
    LB_SPELL_PERMAFROST_R3    = 226133, // tier4 — slow-on-hit proc     (226131-226133) 3r
    LB_SPELL_UNHOLY_VIGOR_R5  = 226145, // tier4 — +max hp %            (226141-226145) 5r
    LB_SPELL_SOUL_HARVEST_R3  = 226153, // tier5 — heal-on-kill proc    (226151-226153) 3r
    LB_SPELL_DEATHCHILL_R3    = 226163, // tier5 — crit % in form       (226161-226163) 3r
    LB_SPELL_BONE_MASTERY_R3  = 226173, // tier5 — buffs Bone Armor     (226171-226173) 3r
    LB_SPELL_EMPOWERED_RIME_R3 = 226183, // tier6 — MASTERY             (226181-226183) 3r
    LB_SPELL_CHILLBLAINS_R3   = 226193, // tier6 — AoE slow proc        (226191-226193) 3r
    LB_SPELL_NECROTIC_AEGIS_R3 = 226203, // tier6 — absorb proc         (226201-226203) 3r
    LB_SPELL_ETERNAL_FROST_R5 = 226215, // tier7 — +dmg % + haste       (226211-226215) 5r
};

// First-rank ids for talents whose script probes ranks below the last.
// (47 rankable points across 18 talents — see the structured spec.)
enum LichbaneTalentBases
{
    LB_FROSTFEVER_R1     = 226101,
    LB_NECROTIC_RES_R1   = 226111,
    LB_GLACIAL_SPIKE_R1  = 226121,
    LB_PERMAFROST_R1     = 226131,
    LB_UNHOLY_VIGOR_R1   = 226141,
    LB_SOUL_HARVEST_R1   = 226151,
    LB_DEATHCHILL_R1     = 226161,
    LB_BONE_MASTERY_R1   = 226171,
    LB_EMPOWERED_RIME_R1 = 226181,
    LB_CHILLBLAINS_R1    = 226191,
    LB_NECROTIC_AEGIS_R1 = 226201,
    LB_ETERNAL_FROST_R1  = 226211,
};

// ============================================================
//  Lichbane — form / Rime helper inlines
// ============================================================
namespace Lichbane
{
    // In Warlich Form?  (shapeshift Form 113 — keeps Runic Power)
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_DK_LICH;
    }

    // Current Rime stacks (0 if none).
    inline uint8 RimeStacks(Unit* u)
    {
        if (!u)
            return 0;
        if (Aura* a = u->GetAura(LB_SPELL_RIME_STACK))
            return a->GetStackAmount();
        return 0;
    }

    // If Rime is at full (5) stacks, consume ("shatter") them and return
    // true.  Used by the active abilities to decide on their empowered
    // bonus.  Bone/Empowered-Rime tuning is layered on top by callers.
    inline bool ConsumeMax(Unit* c)
    {
        if (!c)
            return false;
        if (Aura* a = c->GetAura(LB_SPELL_RIME_STACK))
            if (a->GetStackAmount() >= 5)
            {
                c->RemoveAurasDueToSpell(LB_SPELL_RIME_STACK);
                return true;
            }
        return false;
    }

    // Add a single Rime stack (capped at 5) while in form.
    inline void AddStack(Unit* c)
    {
        if (!c || !InForm(c))
            return;
        if (Aura* a = c->GetAura(LB_SPELL_RIME_STACK))
        {
            if (a->GetStackAmount() < 5)
                a->SetStackAmount(a->GetStackAmount() + 1);
            a->RefreshDuration();
        }
        else
        {
            c->CastSpell(c, LB_SPELL_RIME_STACK, true);
        }
    }
}

// ============================================================
//  LichbaneMgr — per-player state singleton
//  (mirrors WindsaberMgr: empower latch, ICDs, capstone target)
// ============================================================
class LichbaneMgr
{
public:
    static LichbaneMgr* instance()
    {
        static LichbaneMgr inst;
        return &inst;
    }

    // -- Necrotic Aegis ICD (10s) --
    bool CanNecroticAegis(ObjectGuid guid, uint32 now)
    {
        auto it = _aegisIcd.find(guid);
        if (it != _aegisIcd.end() && now < it->second)
            return false;
        _aegisIcd[guid] = now + 10000;
        return true;
    }

    // -- Soul Reaper (capstone) snapshot target --
    void SetReaperTarget(ObjectGuid guid, ObjectGuid target)
    {
        if (target)
            _reaperTarget[guid] = target;
        else
            _reaperTarget.erase(guid);
    }
    ObjectGuid GetReaperTarget(ObjectGuid guid) const
    {
        auto it = _reaperTarget.find(guid);
        return it == _reaperTarget.end() ? ObjectGuid::Empty : it->second;
    }

    // -- Soul Reaper "was empowered at cast" latch --
    void SetReaperEmpowered(ObjectGuid guid, bool active)
    {
        if (active)
            _reaperEmpower[guid] = true;
        else
            _reaperEmpower.erase(guid);
    }
    bool IsReaperEmpowered(ObjectGuid guid) const
    {
        auto it = _reaperEmpower.find(guid);
        return it != _reaperEmpower.end() && it->second;
    }

    // -- Full cleanup (logout / death / form drop) --
    void CleanupPlayer(ObjectGuid guid)
    {
        _aegisIcd.erase(guid);
        _reaperTarget.erase(guid);
        _reaperEmpower.erase(guid);
    }

private:
    LichbaneMgr() = default;

    std::unordered_map<ObjectGuid, uint32>     _aegisIcd;
    std::unordered_map<ObjectGuid, ObjectGuid> _reaperTarget;
    std::unordered_map<ObjectGuid, bool>       _reaperEmpower;
};

#define sLichbaneMgr LichbaneMgr::instance()

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_lichbane_core();
void AddSC_lichbane_capstones();
