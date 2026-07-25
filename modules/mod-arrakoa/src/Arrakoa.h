/*
 * CoffingQuest — mod-arrakoa
 * Arrakoa 4th talent tree for Priest (High Arrakoa, dual-form, mana).
 *
 * Theme — Aspect / Shade: sun & shadow duality, feathered dive, holy + shadow.
 *   Form 110 Aspect (sun / healer) / Form 111 Shade (shadow caster).
 *
 * Core "Solace & Shadow" (tier 3 core passive): heals dealt while in Aspect and
 * damage dealt while in Shade each build a single shared pool — the Sun/Shadow
 * stack (224004, max 5).  At 5 stacks the pool is consumed to EMPOWER the
 * form-adaptive Spirit Lance (224006) and the Convergence capstone (224009).
 *
 * 4 active abilities  : Sunfeather Dive (224001), Spirit Lance (224006),
 *                       Shadow Nova (224007), and the form swap is two
 *                       shapeshift spells Aspect (224002) / Shade (224005).
 * Core passive (T3)   : Solace & Shadow (224003).
 * Capstone (T7)       : Convergence (224009).
 *
 * Spec-agnostic: every talent ADDS to the base Priest kit, never replaces it.
 *
 * ID blocks (strict):
 *   core abilities  224001-224009
 *   hidden helpers  224070-224099   (+ existing 224060/224061 damage/heal pulses)
 *   talent ranks    224100-224399
 *   Shapeshift Form 110/111 ; Talent tab 524.
 *
 * Hidden helper spells require DBC entries — the orchestrator injects them from
 * the structured spec returned by this module.
 */
#pragma once
#include "ObjectGuid.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "Timer.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "SpellScriptLoader.h"
#include "UnitDefines.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum ArrakoaSpells
{
    // --- Core abilities (224001-224009) ---
    AK_SPELL_DIVE     = 224001,  // Sunfeather Dive — feathered leap-strike (active)
    AK_SPELL_ASPECT   = 224002,  // form 110 (sun / healer) shapeshift
    AK_SPELL_CORE     = 224003,  // Solace & Shadow — core passive (T3)
    AK_SPELL_STACK    = 224004,  // Sun/Shadow shared pool stack (max 5)
    AK_SPELL_SHADE    = 224005,  // form 111 (shadow caster) shapeshift
    AK_SPELL_LANCE    = 224006,  // Spirit Lance — form-adaptive heal/damage launcher
    AK_SPELL_NOVA     = 224007,  // Shadow Nova — form-adaptive AoE burst (active)
    AK_SPELL_CAPSTONE = 224009,  // Convergence — capstone (T7)

    // --- Triggered helper pulses (224060/224061 — pre-existing) ---
    AK_SPELL_DMG      = 224060,  // Shade single-target shadow damage pulse
    AK_SPELL_HEAL     = 224061,  // Aspect single-target holy heal pulse

    // --- Hidden helper spells (224070-224099, require DBC entries) ---
    AK_SPELL_DIVE_DMG       = 224070,  // Sunfeather Dive holy impact damage
    AK_SPELL_NOVA_DMG       = 224071,  // Shadow Nova shadow AoE damage
    AK_SPELL_NOVA_HEAL      = 224072,  // Shadow Nova (Aspect) holy AoE heal
    AK_SPELL_RADIANCE_HEAL  = 224073,  // Radiant Plumage periodic heal pulse
    AK_SPELL_UMBRAL_DOT     = 224074,  // Umbral Talons shadow DoT
    AK_SPELL_DUALITY_ABSORB = 224075,  // Feathered Duality absorb shield
    AK_SPELL_SUNFIRE_DMG    = 224076,  // Sunfire Mantle reflected holy damage
    AK_SPELL_EQUINOX_HASTE  = 224077,  // Equinox Veil haste buff
    AK_SPELL_DAWNFEATHER    = 224078,  // Dawnfeather burst-heal on form swap
    AK_SPELL_DUSKFEATHER    = 224079,  // Duskfeather shadow nuke on form swap
    AK_SPELL_SOLAR_WIND_HEAL = 224080, // Solar Winds capstone splash heal
    AK_SPELL_VOID_WIND_DMG   = 224081, // Void Winds capstone splash damage

    // --- Talent rank spells (224100-224399). Only the spells that scripts
    //     reference directly (by single id or "final rank") are named here;
    //     each multi-rank talent occupies a contiguous block (see talents[]). ---

    // T1 — Feathered Resolve (passive, +mana / +spell power) 224100-224102
    AK_TAL_RESOLVE          = 224100,
    // T1 — Solar Affinity (Aspect heals stronger) 224103-224105
    AK_TAL_SOLAR_AFFINITY   = 224103,
    // T2 — Lunar Affinity (Shade damage stronger) 224106-224108
    AK_TAL_LUNAR_AFFINITY   = 224106,
    // T2 — Radiant Plumage (proc heal pulse) 224109-224111 (final 224111)
    AK_TAL_RADIANT_R3       = 224111,
    // T2 — Umbral Talons (proc shadow DoT) 224112-224114 (final 224114)
    AK_TAL_UMBRAL_R3        = 224114,
    // T3 (besides core passive) — Twin Cresting (Lance crits build extra pool) 224115-224116
    AK_TAL_TWIN_CRESTING_R2 = 224116,
    // T3 — Plumed Swiftness (Dive cooldown / movement) 224117-224118
    AK_TAL_PLUMED_SWIFT_R2  = 224118,
    // T4 — Feathered Duality (form swap grants absorb) 224119-224121
    AK_TAL_DUALITY_R3       = 224121,
    // T4 — Sunfire Mantle (Aspect reflects holy when struck) 224122-224124
    AK_TAL_SUNFIRE_R3       = 224124,
    // T4 — Piercing Gloom (Shade DoTs/Nova ignore some resist) 224125-224126
    AK_TAL_PIERCING_R2      = 224126,
    // T5 — Equinox Veil (5-stack pool grants haste) 224127-224129
    AK_TAL_EQUINOX_R3       = 224129,
    // T5 — Wingbeat Barrier (Dive heals nearby allies / shields) 224130-224131
    AK_TAL_WINGBEAT_R2      = 224131,
    // T5 — Eclipsing Strikes (Nova adds a bonus pool stack) 224132-224134
    AK_TAL_ECLIPSE_R3       = 224134,
    // T6 — Solstice Mastery (CAPSTONE MASTERY: -10% CD / +20% effect per rank) 224135-224137
    AK_TAL_MASTERY_R3       = 224137,
    // T6 — Feathered Convalescence (out-of-pool passive regen / spirit) 224138-224140
    AK_TAL_CONVAL_R3        = 224140,
    // T7 — Aspect of the Sunkeeper (Convergence capstone enabler passive) 224141-224142
    AK_TAL_SUNKEEPER_R2     = 224142,
    // T7 — Shade of the Voidcaller (Convergence capstone enabler passive) 224143-224144
    AK_TAL_VOIDCALLER_R2    = 224144,

    // First-rank bases (for HasAura "rank-1 or better" probing in scripts)
    AK_TAL_RADIANT_BASE     = 224109,
    AK_TAL_UMBRAL_BASE      = 224112,
    AK_TAL_TWIN_CRESTING_B  = 224115,
    AK_TAL_DUALITY_BASE     = 224119,
    AK_TAL_SUNFIRE_BASE     = 224122,
    AK_TAL_PIERCING_BASE    = 224125,
    AK_TAL_EQUINOX_BASE     = 224127,
    AK_TAL_WINGBEAT_BASE    = 224130,
    AK_TAL_ECLIPSE_BASE     = 224132,
    AK_TAL_MASTERY_BASE     = 224135,
    AK_TAL_CONVAL_BASE      = 224138,
    AK_TAL_SUNKEEPER_BASE   = 224141,
    AK_TAL_VOIDCALLER_BASE  = 224143,
};

// ============================================================
//  Form helpers
// ============================================================
namespace Arrakoa
{
    inline bool InAspect(Unit* u) { return u && u->GetShapeshiftForm() == FORM_ARRAKOA_HEALER; }
    inline bool InShade(Unit* u)  { return u && u->GetShapeshiftForm() == FORM_ARRAKOA_SHADOW; }
    inline bool InForm(Unit* u)   { return InAspect(u) || InShade(u); }

    // Consume the 5-stack Sun/Shadow pool if full; returns true when consumed.
    inline bool ConsumeMax(Unit* c)
    {
        if (!c) return false;
        if (Aura* a = c->GetAura(AK_SPELL_STACK))
            if (a->GetStackAmount() >= 5) { c->RemoveAurasDueToSpell(AK_SPELL_STACK); return true; }
        return false;
    }

    // Add N stacks to the shared pool (caps at 5).
    inline void AddPool(Unit* c, uint8 n = 1)
    {
        if (!c || !n) return;
        for (uint8 i = 0; i < n; ++i)
            c->CastSpell(c, AK_SPELL_STACK, true);
    }

    // Return the highest-rank stack amount of a talent occupying [base, base+maxRank).
    inline uint8 TalentRank(Unit* u, uint32 base, uint8 maxRank)
    {
        if (!u) return 0;
        for (uint8 r = maxRank; r >= 1; --r)
            if (u->HasAura(base + (r - 1)))
                return r;
        return 0;
    }
}

// ============================================================
//  ArrakoaMgr — per-player transient state singleton
// ============================================================
class ArrakoaMgr
{
public:
    static ArrakoaMgr* instance()
    {
        static ArrakoaMgr inst;
        return &inst;
    }

    // -- Sunfeather Dive in-flight marker (so the landing impact resolves once) --
    void SetDiveTarget(ObjectGuid guid, ObjectGuid target)
    {
        if (target) _diveTarget[guid] = target;
        else        _diveTarget.erase(guid);
    }
    ObjectGuid GetDiveTarget(ObjectGuid guid) const
    {
        auto it = _diveTarget.find(guid);
        return it == _diveTarget.end() ? ObjectGuid::Empty : it->second;
    }

    // -- Feathered Duality absorb ICD (8s) so rapid form-flipping can't spam shields --
    bool CanDualityShield(ObjectGuid guid, uint32 now)
    {
        auto it = _dualityIcd.find(guid);
        if (it != _dualityIcd.end() && now < it->second)
            return false;
        _dualityIcd[guid] = now + 8000;
        return true;
    }

    // -- Full cleanup on logout / death --
    void CleanupPlayer(ObjectGuid guid)
    {
        _diveTarget.erase(guid);
        _dualityIcd.erase(guid);
    }

private:
    ArrakoaMgr() = default;

    std::unordered_map<ObjectGuid, ObjectGuid> _diveTarget;
    std::unordered_map<ObjectGuid, uint32>     _dualityIcd;
};

#define sArrakoaMgr ArrakoaMgr::instance()

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_arrakoa_core();
void AddSC_arrakoa_capstones();
