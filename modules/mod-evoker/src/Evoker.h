/*
 * CoffingQuest — mod-evoker
 * Evoker 4th talent tree for Mage (AzerothCore WotLK 3.3.5a).
 *
 * Theme: Dragon Form — draconic breath, empowered spells, wing buffets, scales.
 *
 * A single-form shapeshift tree:
 *   Dragon Form (Form 104, Cat-template) — empowered Fire/Frost caster DPS.
 *
 * Core mechanic "Essence": Evoker abilities build Essence (205004, max 5);
 * the empowered nuke (Pyre) and the capstone (Deep Breath) consume all Essence
 * for +12% Fire effect per Essence consumed (raised by Eternal Magic).
 *
 * Hidden helper spells (205070-205099), Form 104, Tab 505, and the
 * 18 talents (205100-205399) all require DBC entries — those are injected by
 * the orchestrator from the structured spec this module returns.  The world DB
 * only needs the spell_script_names + player_shapeshift_model rows in sql/.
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
#include "Random.h"
#include "Timer.h"
#include "UnitDefines.h"
#include "MotionMaster.h"

#include <unordered_map>

// Single Evoker form (already present in UnitDefines.h as FORM_EVOKER_DRAGON = 104).
#ifndef FORM_EVOKER_DRAGON
#define FORM_EVOKER_DRAGON ShapeshiftForm(104)
#endif

// ============================================================
//  Spell IDs
// ============================================================
enum EvokerSpells
{
    // --- Core abilities / form (205001-205009) ---
    EV_SPELL_DRAGON_FORM        = 205001,  // the shapeshift (Form 104)
    EV_SPELL_PYRE               = 205002,  // active: empowered Fire nuke (consumes Essence)
    EV_SPELL_ESSENCE            = 205003,  // CORE PASSIVE (T3): proc driver, builds Essence
    EV_SPELL_ESSENCE_BUFF       = 205004,  // stacking Essence counter (max 5)
    EV_SPELL_WING_BUFFET        = 205005,  // active: frontal cone knockback + Fire
    EV_SPELL_AZURE_STRIKE       = 205006,  // active: 3-target Frost bolt, builds 2 Essence
    EV_SPELL_TAIL_SWIPE         = 205007,  // active: rear AoE Fire sweep
    EV_SPELL_DEEP_BREATH        = 205009,  // CAPSTONE (T7): channeled Fire breath

    // --- Hidden helper spells (205070-205099, require DBC entries) ---
    EV_SPELL_PYRE_IMPACT        = 205070,  // Pyre: single-target Fire damage payload
    EV_SPELL_WING_BUFFET_DMG    = 205071,  // Wing Buffet: cone Fire damage payload
    EV_SPELL_TAIL_SWIPE_DMG     = 205072,  // Tail Swipe: rear AoE Fire damage payload
    EV_SPELL_DEEP_BREATH_TICK   = 205073,  // Deep Breath: per-tick AoE Fire damage payload
    EV_SPELL_MENDING_HEAL       = 205074,  // Mending Flames: heal-on-Fire-damage payload
    EV_SPELL_RENEWING_HOT       = 205075,  // Renewing Scales: HoT granted at 5 Essence
    EV_SPELL_OBSIDIAN_SHIELD    = 205076,  // Obsidian Scales: absorb shield payload
    EV_SPELL_HOVER_BUFF         = 205077,  // Hover: cast-while-moving + speed buff
    EV_SPELL_LIVING_FLAME_DOT   = 205078,  // Living Flame: Fire DoT applied on crit
    EV_SPELL_PERMEATING_CHILL   = 205079,  // Permeating Chill: movement-slow debuff

    // --- Talent rank spells (205100-205399, contiguous per talent) ---
    // Tier 1
    EV_SPELL_DRACONIC_APTITUDE_R1 = 205100,  // 5 ranks: +fire damage %
    EV_SPELL_OBSIDIAN_SCALES_R1   = 205110,  // 3 ranks: absorb-on-damage proc
    // Tier 2
    EV_SPELL_SCINTILLATION_R1     = 205120,  // 1 rank : unlocks/learns Pyre (205002)
    EV_SPELL_SEARING_FOCUS_R1     = 205130,  // 3 ranks: +fire crit %
    EV_SPELL_TEMPERED_SCALES_R1   = 205140,  // 5 ranks: +stamina %
    // Tier 3
    EV_SPELL_ESSENCE_BURST_R1     = 205150,  // 1 rank : CORE PASSIVE, learns Essence (205003)
    EV_SPELL_LIVING_FLAME_R1      = 205160,  // 3 ranks: Fire crits apply a Fire DoT
    // Tier 4
    EV_SPELL_AZURE_LEARN_R1       = 205170,  // 1 rank : learns Azure Strike (205006)
    EV_SPELL_MENDING_FLAMES_R1    = 205180,  // 2 ranks: Fire damage heals an ally
    EV_SPELL_QUICKENING_R1        = 205190,  // 5 ranks: +spell haste %
    // Tier 5
    EV_SPELL_WING_BUFFET_LEARN_R1 = 205200,  // 1 rank : learns Wing Buffet (205005)
    EV_SPELL_ETERNAL_MAGIC_R1     = 205210,  // 5 ranks: +empower per Essence
    EV_SPELL_PERMEATING_CHILL_R1  = 205220,  // 2 ranks: Fire damage slows the target
    // Tier 6
    EV_SPELL_RENEWING_SCALES_R1   = 205230,  // 3 ranks: HoT while at 5 Essence
    EV_SPELL_DRACONIC_MASTERY_R1  = 205240,  // 3 ranks: CAPSTONE MASTERY (-CD / +effect)
    EV_SPELL_HOVER_LEARN_R1       = 205250,  // 2 ranks: Evoker casts grant Hover
    // Tier 7
    EV_SPELL_TAIL_SWIPE_LEARN_R1  = 205260,  // 1 rank : learns Tail Swipe (205007)
    EV_SPELL_DEEP_BREATH_LEARN_R1 = 205270,  // 1 rank : learns Deep Breath capstone (205009)
};

// ============================================================
//  EvokerMgr — Per-player state singleton
// ============================================================
class EvokerMgr
{
public:
    static EvokerMgr* instance()
    {
        static EvokerMgr inst;
        return &inst;
    }

    // Snapshot of Essence consumed by the most recent empowered cast,
    // read by the resulting impact/channel to scale its Fire payload.
    void SetEmpower(ObjectGuid guid, uint8 essence) { _empower[guid] = essence; }
    uint8 GetEmpower(ObjectGuid guid) const
    {
        auto it = _empower.find(guid);
        return it == _empower.end() ? 0 : it->second;
    }

    // Hover internal cooldown (8s) so passive Hover does not refresh every GCD.
    bool CanHover(ObjectGuid guid, uint32 now)
    {
        auto it = _hoverIcd.find(guid);
        if (it != _hoverIcd.end() && now < it->second)
            return false;
        _hoverIcd[guid] = now + 8000;
        return true;
    }

    // Renewing Scales internal cooldown (5s) — avoids re-applying the HoT
    // on every Essence-building proc once already at the cap.
    bool CanRenew(ObjectGuid guid, uint32 now)
    {
        auto it = _renewIcd.find(guid);
        if (it != _renewIcd.end() && now < it->second)
            return false;
        _renewIcd[guid] = now + 5000;
        return true;
    }

    void CleanupPlayer(ObjectGuid guid)
    {
        _empower.erase(guid);
        _hoverIcd.erase(guid);
        _renewIcd.erase(guid);
    }

private:
    EvokerMgr() = default;
    std::unordered_map<ObjectGuid, uint8>  _empower;
    std::unordered_map<ObjectGuid, uint32> _hoverIcd;
    std::unordered_map<ObjectGuid, uint32> _renewIcd;
};

#define sEvokerMgr EvokerMgr::instance()

// ============================================================
//  Shared helpers
// ============================================================
namespace Evoker
{
    inline bool InForm(Unit* u) { return u && u->GetShapeshiftForm() == FORM_EVOKER_DRAGON; }

    // How many ranks of a talent the player owns (rank spells are contiguous).
    inline uint8 GetRank(Player* p, uint32 firstRankId, uint8 maxRank)
    {
        if (!p)
            return 0;
        for (uint8 r = 0; r < maxRank; ++r)
            if (p->HasAura(firstRankId + r))
                return r + 1;
        return 0;
    }

    // Essence cap is a flat 5 (per the locked tree spec).
    static constexpr uint8 ESSENCE_CAP = 5;

    // Consume all Essence; returns the number of stacks removed (0 if none).
    inline uint8 ConsumeEssence(Unit* caster)
    {
        if (!caster)
            return 0;
        Aura* e = caster->GetAura(EV_SPELL_ESSENCE_BUFF);
        if (!e)
            return 0;
        uint8 stacks = e->GetStackAmount();
        caster->RemoveAurasDueToSpell(EV_SPELL_ESSENCE_BUFF);
        return stacks;
    }

    // Build N Essence stacks, clamped to the cap.
    inline void BuildEssence(Unit* caster, uint8 count)
    {
        if (!caster || count == 0)
            return;
        for (uint8 i = 0; i < count; ++i)
        {
            Aura* e = caster->GetAura(EV_SPELL_ESSENCE_BUFF);
            if (e && e->GetStackAmount() >= ESSENCE_CAP)
                break;
            caster->CastSpell(caster, EV_SPELL_ESSENCE_BUFF, true);
        }
    }

    // Per-Essence empower fraction: 0.12 base + Eternal Magic (+2%/rank → up to +10%).
    inline float EmpowerPerEssence(Player* p)
    {
        return 0.12f + 0.02f * GetRank(p, EV_SPELL_ETERNAL_MAGIC_R1, 5);
    }

    // Draconic Mastery (capstone): +20% effect per rank to empowered Fire spells.
    inline float MasteryEffectBonus(Player* p)
    {
        return 0.20f * GetRank(p, EV_SPELL_DRACONIC_MASTERY_R1, 3);
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_evoker_core();
void AddSC_evoker_capstones();
