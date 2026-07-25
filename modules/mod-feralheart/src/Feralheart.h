/*
 * CoffingQuest — mod-feralheart
 * Feralheart 4th talent tree for Druid (AzerothCore WotLK 3.3.5a).
 *
 * Theme: Cat Form — bleeds, pounces, ferocity, combo flow.
 * Shapeshift Form 107 (FORM_DRUID_FERALCLAW), Cat-template (energy).
 * Talent tab 521.
 *
 * Core mechanic "Bloodscent": landing bleeds and melee strikes in
 * Feralheart Form builds Bloodscent stacks (max 5) on a hidden stacking
 * aura (221004).  At 5 stacks the next finisher (Ferocious Bite, or the
 * Apex Predator capstone) is EMPOWERED and consumes all stacks.
 *
 * Shared header: spell-ID enums + FeralheartMgr per-player state singleton.
 *
 * Hidden helper spells (221070-221099) and talent rank spells
 * (221100-221399) require DBC entries.  The orchestrator injects them
 * into Spell.dbc / Talent.dbc from the structured spec; the C++ here only
 * references the IDs.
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
#include "UnitDefines.h"
#include "Group.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"

#include <unordered_map>
#include <algorithm>

// ============================================================
//  Spell IDs
// ============================================================
enum FeralheartSpells
{
    // --- Core abilities (221001-221009) ---
    FH_SPELL_FORM            = 221001,  // Feralheart Form (shapeshift)
    FH_SPELL_RAKE            = 221002,  // Savage Rake     (active #1 — bleed builder)
    FH_SPELL_CORE            = 221003,  // Bloodscent      (core passive, tier 3)
    FH_SPELL_STACK           = 221004,  // Bloodscent stack aura (hidden, max 5)
    FH_SPELL_POUNCE          = 221005,  // Feral Pounce    (active #2 — leap opener)
    FH_SPELL_FEROCIOUS_BITE  = 221006,  // Ferocious Bite  (active #3 — finisher/consumer)
    FH_SPELL_PRIMAL_FURY     = 221007,  // Primal Fury     (active #4 — ferocity CD)
    FH_SPELL_CAPSTONE        = 221009,  // Apex Predator   (capstone, tier 7)

    // --- Hidden helper spells (221070-221099, require DBC entries) ---
    FH_SPELL_RAKE_BLEED      = 221070,  // Savage Rake periodic bleed DoT
    FH_SPELL_RIP_BLEED       = 221071,  // Tear Wounds: Rip-style bleed DoT
    FH_SPELL_POUNCE_STUN     = 221072,  // Feral Pounce opener stun
    FH_SPELL_FURY_BUFF       = 221073,  // Primal Fury haste+crit buff
    FH_SPELL_EMPOWER_MARKER  = 221074,  // Bloodscent "at max" empower visual marker
    FH_SPELL_APEX_STRIKE     = 221075,  // Apex Predator periodic strike (custom dmg)
    FH_SPELL_THRASH_BLEED    = 221076,  // Thrash: AoE bleed DoT
    FH_SPELL_SWIFT_HEAL      = 221077,  // Predatory Swiftness / Apex self-heal helper
    FH_SPELL_REGEN_HEAL      = 221079,  // Frenzied Regeneration tick heal helper
    FH_SPELL_INSTINCT_CRIT   = 221080,  // Primal Instinct: vs-bleeding crit buff

    // --- Talent rank-1 base IDs (ranks are contiguous: R1 .. R1+maxRank-1).
    //     Scripts derive the trained rank via Feralheart::TalentRank() or are
    //     bound to every rank and read aurEff->GetAmount() (the rank's value). ---
    FH_SPELL_SHARP_CLAWS_R1      = 221101,  // T1 (5): +2/4/6/8/10% bleed damage
    FH_SPELL_TEAR_WOUNDS_R1      = 221121,  // T2 (3): Rake also seeds a Rip bleed
    FH_SPELL_BLOODLETTING_R1     = 221141,  // T3 (3): bleed ticks build Bloodscent
    FH_SPELL_THICK_HIDE_R1       = 221151,  // T3 (3): -3/6/9% damage taken in form
    FH_SPELL_RENDING_BITE_R1     = 221161,  // T4 (5): Ferocious Bite bonus per stack
    FH_SPELL_PREDATORY_SWIFT_R1  = 221171,  // T4 (3): bleeds heal you (proc)
    FH_SPELL_THRASH_R1           = 221191,  // T5 (5): melee applies AoE Thrash bleed
    FH_SPELL_BLOODFRENZY_R1      = 221201,  // T5 (3): crits grant energy + Bloodscent
    FH_SPELL_PRIMAL_INSTINCT_R1  = 221211,  // T5 (3): +3/6/9% crit vs bleeding targets
    FH_SPELL_FRENZIED_REGEN_R1   = 221231,  // T6 (3): Primal Fury heals over its duration
    FH_SPELL_APEX_MASTERY_R1     = 221241,  // T6 (3): Capstone Mastery (-CD/+effect)
    FH_SPELL_UNBRIDLED_R1        = 221251,  // T7 (2): +1 Bloodscent cap per rank

    // --- Talent top-rank IDs (named for clarity / DBC injection) ---
    FH_SPELL_SHARP_CLAWS_R5      = 221105,
    FH_SPELL_TEAR_WOUNDS_R3      = 221123,
    FH_SPELL_BLOODLETTING_R3     = 221143,
    FH_SPELL_THICK_HIDE_R3       = 221153,
    FH_SPELL_RENDING_BITE_R5     = 221165,
    FH_SPELL_PREDATORY_SWIFT_R3  = 221173,
    FH_SPELL_THRASH_R5           = 221195,
    FH_SPELL_BLOODFRENZY_R3      = 221203,
    FH_SPELL_PRIMAL_INSTINCT_R3  = 221213,
    FH_SPELL_FRENZIED_REGEN_R3   = 221233,
    FH_SPELL_APEX_MASTERY_R3     = 221243,
    FH_SPELL_UNBRIDLED_R2        = 221252,
};

// Bloodscent base cap; Unbridled Ferocity (T7) raises it.
static constexpr uint8 FH_BLOODSCENT_BASE_CAP = 5;

namespace Feralheart
{
    // In Feralheart cat form?
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_DRUID_FERALCLAW;
    }

    // Highest trained rank of a contiguous talent line (ranks are distinct
    // spell IDs firstRankId .. firstRankId+maxRank-1).  Returns 0 if untrained.
    // Used when one ability needs to read the rank of a passive talent it does
    // not itself host a script on.
    inline uint8 TalentRank(Unit* u, uint32 firstRankId, uint8 maxRank)
    {
        if (!u)
            return 0;
        for (uint8 r = maxRank; r >= 1; --r)
            if (u->HasAura(firstRankId + (r - 1)))
                return r;
        return 0;
    }
}

// ============================================================
//  FeralheartMgr — Per-player state singleton
// ============================================================
class FeralheartMgr
{
public:
    static FeralheartMgr* instance()
    {
        static FeralheartMgr inst;
        return &inst;
    }

    // -- Empower flag: next finisher is empowered (set when Bloodscent hits cap) --
    void SetEmpowered(ObjectGuid guid, bool active)
    {
        if (active) _empower[guid] = true;
        else        _empower.erase(guid);
    }
    bool IsEmpowered(ObjectGuid guid) const
    {
        auto it = _empower.find(guid);
        return it != _empower.end() && it->second;
    }

    // -- Ravage marker: Pounce-from-stealth empowers the next Bite once --
    void SetRavagePrimed(ObjectGuid guid, bool active)
    {
        if (active) _ravage[guid] = true;
        else        _ravage.erase(guid);
    }
    bool IsRavagePrimed(ObjectGuid guid) const
    {
        auto it = _ravage.find(guid);
        return it != _ravage.end() && it->second;
    }

    // -- Apex Predator capstone active flag (for periodic-strike target lock) --
    void SetApexTarget(ObjectGuid guid, ObjectGuid target)
    {
        if (target) _apexTarget[guid] = target;
        else        _apexTarget.erase(guid);
    }
    ObjectGuid GetApexTarget(ObjectGuid guid) const
    {
        auto it = _apexTarget.find(guid);
        return it == _apexTarget.end() ? ObjectGuid::Empty : it->second;
    }

    // -- Bloodletting build ICD (so DoT ticks don't flood Bloodscent) --
    bool CanBleedBuild(ObjectGuid guid, uint32 now)
    {
        auto it = _bleedIcd.find(guid);
        if (it != _bleedIcd.end() && now < it->second)
            return false;
        _bleedIcd[guid] = now + 1000; // at most one bleed-built stack/sec
        return true;
    }

    // -- Full cleanup on logout / form cancel --
    void CleanupPlayer(ObjectGuid guid)
    {
        _empower.erase(guid);
        _ravage.erase(guid);
        _apexTarget.erase(guid);
        _bleedIcd.erase(guid);
    }

private:
    FeralheartMgr() = default;

    std::unordered_map<ObjectGuid, bool>       _empower;
    std::unordered_map<ObjectGuid, bool>       _ravage;
    std::unordered_map<ObjectGuid, ObjectGuid> _apexTarget;
    std::unordered_map<ObjectGuid, uint32>     _bleedIcd;
};

#define sFeralheartMgr FeralheartMgr::instance()

namespace Feralheart
{
    // Bloodscent cap, raised by Unbridled Ferocity (T7): +1 per rank (max +2).
    // Each rank is a distinct talent spell (R1=221251, R2=221252).
    inline uint8 BloodscentCap(Unit* u)
    {
        uint8 cap = FH_BLOODSCENT_BASE_CAP;
        Player* p = u ? u->ToPlayer() : nullptr;
        if (!p)
            return cap;
        if (p->HasAura(FH_SPELL_UNBRIDLED_R2))
            cap += 2;
        else if (p->HasAura(FH_SPELL_UNBRIDLED_R1))
            cap += 1;
        return cap;
    }

    // Add one Bloodscent stack (clamped to cap), arm empower flag at cap.
    inline void AddBloodscent(Unit* c, uint8 amount = 1)
    {
        if (!c || !InForm(c))
            return;
        uint8 cap = BloodscentCap(c);
        Aura* a = c->GetAura(FH_SPELL_STACK);
        if (a)
        {
            uint8 cur = a->GetStackAmount();
            uint8 want = std::min<uint8>(cap, cur + amount);
            a->SetStackAmount(want);
            a->RefreshDuration();
        }
        else
        {
            c->CastSpell(c, FH_SPELL_STACK, true);
            if (Aura* nb = c->GetAura(FH_SPELL_STACK))
            {
                nb->SetStackAmount(std::min<uint8>(cap, amount));
                nb->RefreshDuration();
            }
        }
        if (Aura* now = c->GetAura(FH_SPELL_STACK))
            if (now->GetStackAmount() >= cap)
                sFeralheartMgr->SetEmpowered(c->GetGUID(), true);
    }

    // Read current Bloodscent stacks (0 if none).
    inline uint8 BloodscentStacks(Unit* c)
    {
        if (!c)
            return 0;
        if (Aura* a = c->GetAura(FH_SPELL_STACK))
            return a->GetStackAmount();
        return 0;
    }

    // Consume ALL Bloodscent stacks; returns the count consumed (0 if none).
    inline uint8 ConsumeBloodscent(Unit* c)
    {
        if (!c)
            return 0;
        uint8 n = BloodscentStacks(c);
        if (n)
        {
            c->RemoveAurasDueToSpell(FH_SPELL_STACK);
            sFeralheartMgr->SetEmpowered(c->GetGUID(), false);
        }
        return n;
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_feralheart_core();
void AddSC_feralheart_capstones();
