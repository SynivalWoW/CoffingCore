/*
 * CoffingQuest — mod-elune
 * "Elune's Wrath" 4th talent tree for Druid (AzerothCore WotLK 3.3.5a).
 * Theme: Moonkin Form — arcane + nature, Starfire/Wrath, Lunar/Solar
 * Eclipse, Starfall.  Shapeshift Form id = 109 (FORM_DRUID_ELUNE).
 *
 * Shared header: spell-ID enums + EluneMgr per-player state singleton.
 *
 * Core mechanic "Eclipse Tide": offensive casts build a stacking Eclipse
 * aura (EL_SPELL_ECLIPSE, max 5).  At 5 stacks the next nuke is empowered
 * (consumes the stacks, +50% damage, free splash).  Arcane nukes lean
 * Lunar; Nature nukes lean Solar — both feed the same Eclipse meter so the
 * tree is spec-agnostic and simply ADDS to the base Druid kit.
 *
 * Hidden helper spells (223070-223099) and talent rank spells
 * (223100-223399) require Spell.dbc + Talent.dbc entries that are injected
 * by the orchestrator from the structured spec this module returns.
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
enum EluneSpells
{
    // --- Core abilities (223001-223009) ---
    EL_SPELL_FORM                  = 223001,  // Moonkin (Elune) Form
    EL_SPELL_STARSURGE             = 223002,  // active nuke — builds/consumes Eclipse
    EL_SPELL_ECLIPSE_TIDE          = 223003,  // CORE PASSIVE (Eclipse Tide)
    EL_SPELL_ECLIPSE               = 223004,  // stacking Eclipse meter aura (helper, max 5)
    EL_SPELL_WRATH_OF_ELUNE        = 223005,  // active channel — lunar beam
    EL_SPELL_STARFALL              = 223006,  // active — periodic AoE star rain
    EL_SPELL_MOONFIRE              = 223007,  // active — arcane bolt + DoT
    EL_SPELL_CELESTIAL_ALIGNMENT   = 223009,  // CAPSTONE (Celestial Alignment)

    // --- Hidden helper spells (223070-223099, need DBC) ---
    EL_SPELL_STARFALL_STAR         = 223070,  // Starfall single-star arcane hit
    EL_SPELL_MOONFIRE_DOT          = 223071,  // Moonfire periodic arcane DoT
    EL_SPELL_SUNFIRE_DOT           = 223072,  // Sunfire periodic nature DoT (Sunfire talent)
    EL_SPELL_ECLIPSE_SPLASH        = 223073,  // empowered-nuke nature/arcane splash
    EL_SPELL_OWLKIN_FRENZY_BUFF    = 223074,  // Owlkin Frenzy haste/SP buff
    EL_SPELL_NATURES_GRACE_BUFF    = 223075,  // Nature's Grace cast-haste buff
    EL_SPELL_LUNAR_SHIELD          = 223076,  // Celestial Alignment absorb shield
    EL_SPELL_MOONKIN_RESTORE       = 223077,  // Moonkin Aura mana restore on crit
    EL_SPELL_GENERIC_HEAL          = 223078,  // generic self-heal carrier (Genesis etc.)
    EL_SPELL_WRATH_BEAM_TICK       = 223079,  // Wrath of Elune channel tick damage

    // --- Talent rank spells (223100-223399) ---
    // T1
    EL_SPELL_LUNAR_GUIDANCE_R5     = 223105,  // +SP from Intellect (1..5)
    EL_SPELL_IMPROVED_MOONFIRE_R3  = 223113,  // +Moonfire dmg & crit (1..3)
    EL_SPELL_ASTRAL_FOCUS_R5       = 223125,  // -pushback / +mana regen (1..5)
    // T2
    EL_SPELL_STARSURGE_R1          = 223131,  // Starsurge active (single rank)
    EL_SPELL_GENESIS_R3            = 223143,  // +periodic dmg & self-heal (1..3)
    EL_SPELL_NATURES_GRACE_R3      = 223153,  // crit → cast haste proc (1..3)
    // T3
    EL_SPELL_ECLIPSE_TIDE_R1       = 223161,  // Eclipse Tide core passive (single rank)
    EL_SPELL_MOONKIN_AURA_R3       = 223173,  // crit → party mana proc (1..3)
    EL_SPELL_OWLKIN_FRENZY_R3      = 223183,  // dmg taken → frenzy proc (1..3)
    // T4
    EL_SPELL_WRATH_OF_ELUNE_R1     = 223191,  // Wrath of Elune active (single rank)
    EL_SPELL_GALE_WINDS_R3         = 223203,  // +Starfall radius & star count (1..3)
    EL_SPELL_SUNFIRE_R2            = 223212,  // Moonfire crit applies Sunfire DoT (1..2)
    // T5
    EL_SPELL_STARFALL_R1           = 223221,  // Starfall active (single rank)
    EL_SPELL_MOONFIRE_R1           = 223231,  // Moonfire active (single rank)
    EL_SPELL_CELESTIAL_FOCUS_R3    = 223243,  // crit chance + stun proc (1..3)
    // T6
    EL_SPELL_MOONFURY_R5           = 223255,  // +arcane/nature spell damage (1..5)
    EL_SPELL_LUNAR_MASTERY_R3      = 223263,  // CAPSTONE MASTERY (1..3)
    // T7
    EL_SPELL_CELESTIAL_ALIGN_R1    = 223271,  // Celestial Alignment capstone (single rank)
};

// ============================================================
//  EluneMgr — Per-player state singleton
// ============================================================
class EluneMgr
{
public:
    static EluneMgr* instance()
    {
        static EluneMgr inst;
        return &inst;
    }

    // -- Eclipse empower: next nuke is empowered (set when meter hits cap) --
    void SetEmpowered(ObjectGuid guid, bool active)
    {
        if (active) _empowered[guid] = true;
        else        _empowered.erase(guid);
    }
    bool IsEmpowered(ObjectGuid guid) const
    {
        auto it = _empowered.find(guid);
        return it != _empowered.end() && it->second;
    }

    // -- Celestial Alignment active flag (drives Eclipse "always empowered") --
    void SetAlignment(ObjectGuid guid, bool active)
    {
        if (active) _alignment[guid] = true;
        else        _alignment.erase(guid);
    }
    bool IsAlignmentActive(ObjectGuid guid) const
    {
        auto it = _alignment.find(guid);
        return it != _alignment.end() && it->second;
    }

    // -- Nature's Grace ICD (3s) so the cast-haste proc can't chain-stack --
    bool CanNaturesGrace(ObjectGuid guid, uint32 now)
    {
        auto it = _ngIcd.find(guid);
        if (it != _ngIcd.end() && now < it->second)
            return false;
        _ngIcd[guid] = now + 3000;
        return true;
    }

    // -- Full cleanup on logout / death / form cancel --
    void CleanupPlayer(ObjectGuid guid)
    {
        _empowered.erase(guid);
        _alignment.erase(guid);
        _ngIcd.erase(guid);
    }

private:
    EluneMgr() = default;

    std::unordered_map<ObjectGuid, bool>   _empowered;
    std::unordered_map<ObjectGuid, bool>   _alignment;
    std::unordered_map<ObjectGuid, uint32> _ngIcd;
};

#define sEluneMgr EluneMgr::instance()

// ============================================================
//  Shared helpers
// ============================================================
namespace Elune
{
    // True while the player is in Elune's Wrath (Moonkin) Form.
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_DRUID_ELUNE;
    }

    // Spell-power-scaled magic bonus used to size script damage so abilities
    // scale with gear exactly like the base Druid nukes do.
    inline int32 SpellBonus(Unit* c, float coeff)
    {
        if (!c)
            return 0;
        return int32(c->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_ARCANE) * coeff);
    }

    // Add one Eclipse stack (capped at 5).  Sets the empower flag on cap.
    inline void AddEclipse(Unit* c, uint8 amount = 1)
    {
        if (!c || !InForm(c))
            return;
        Player* p = c->ToPlayer();
        if (Aura* a = c->GetAura(EL_SPELL_ECLIPSE))
        {
            uint8 cur = a->GetStackAmount();
            uint8 next = std::min<uint8>(5, cur + amount);
            a->SetStackAmount(next);
            a->RefreshDuration();
            if (next >= 5 && p)
                sEluneMgr->SetEmpowered(p->GetGUID(), true);
        }
        else
        {
            c->CastSpell(c, EL_SPELL_ECLIPSE, true);
            if (Aura* na = c->GetAura(EL_SPELL_ECLIPSE))
            {
                na->SetStackAmount(std::min<uint8>(5, amount));
                na->RefreshDuration();
                if (na->GetStackAmount() >= 5 && p)
                    sEluneMgr->SetEmpowered(p->GetGUID(), true);
            }
        }
    }

    // Returns true (and consumes) when this cast should be empowered:
    // either Eclipse is at full stacks, or Celestial Alignment is active
    // (every nuke empowered for the duration).  Clears stacks/flag.
    inline bool ConsumeEmpower(Unit* c)
    {
        if (!c)
            return false;
        Player* p = c->ToPlayer();
        ObjectGuid guid = p ? p->GetGUID() : ObjectGuid::Empty;

        // Celestial Alignment: always empowered, never consumes the meter.
        if (p && sEluneMgr->IsAlignmentActive(guid))
            return true;

        if (p && sEluneMgr->IsEmpowered(guid))
        {
            c->RemoveAurasDueToSpell(EL_SPELL_ECLIPSE);
            sEluneMgr->SetEmpowered(guid, false);
            return true;
        }

        // Fallback: trust the live stack count even if the flag was lost.
        if (Aura* a = c->GetAura(EL_SPELL_ECLIPSE))
        {
            if (a->GetStackAmount() >= 5)
            {
                c->RemoveAurasDueToSpell(EL_SPELL_ECLIPSE);
                if (p)
                    sEluneMgr->SetEmpowered(guid, false);
                return true;
            }
        }
        return false;
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_elune_core();
void AddSC_elune_capstones();
