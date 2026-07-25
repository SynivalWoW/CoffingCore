/*
 * CoffingQuest — mod-voidbrute
 * Void Brute 4th talent tree for Warlock (AzerothCore WotLK 3.3.5a).
 *
 * Theme: Zuraal / Void Form — void smash, shadow corruption, dread, drain.
 * The Warlock assumes the Void Brute Form (shapeshift id 115, Cat-template
 * feral that KEEPS mana).  Talents ADD to the base Warlock kit; nothing is
 * replaced.  Spec-agnostic.
 *
 * Core mechanic "Void Surge" (tier-3 core passive): Shadow casts and melee
 * strikes in Void Form build DREAD stacks (helper aura 228070, max 5).  The
 * four active abilities consume Dread for amplified effects; the capstone
 * (Voidheart Eruption) consumes the full bar for a guaranteed empowered
 * detonation.
 *
 * Hidden helper spells (228070-228099) and every talent rank spell
 * (228100-228399) require DBC entries.  The orchestrator injects them from
 * the structured spec returned by this module; see
 * sql/voidbrute_spell_scripts.sql for the spell_script_names bindings and
 * sql/voidbrute_shapeshift_models.sql for the form display mapping.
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
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum VoidBruteSpells
{
    // --- Core abilities (228001-228009) ---
    VB_SPELL_FORM              = 228001,  // Void Form (shapeshift, keeps mana)
    VB_SPELL_VOID_SMASH        = 228002,  // active: Shadow weapon strike + Dread spender
    VB_SPELL_VOID_SURGE        = 228003,  // core passive (T3): builds Dread on Shadow/melee
    VB_SPELL_VOID_BRAND        = 228004,  // active: applies Void Brand DoT debuff
    VB_SPELL_DREAD_DRAIN       = 228005,  // active: channel, drains life (heals)
    VB_SPELL_CORRUPTING_HOWL   = 228006,  // active: PBAoE Shadow + Dread debuff
    VB_SPELL_VOIDHEART_ERUPTION = 228009, // capstone: periodic void eruption

    // --- Hidden helper spells (228070-228099) ---
    VB_SPELL_DREAD_STACK       = 228070,  // Dread stacking aura (max 5)
    VB_SPELL_ERUPTION_DAMAGE   = 228071,  // Voidheart Eruption / Void Smash AoE shadow burst
    VB_SPELL_VOID_BRAND_DOT    = 228072,  // Void Brand periodic Shadow damage (the debuff)
    VB_SPELL_DREAD_DRAIN_HEAL  = 228073,  // self-heal helper for Dread Drain / Soul Leech
    VB_SPELL_SHADOWFLAME_PROC  = 228074,  // Shadowflame Coating proc Shadow damage
    VB_SPELL_VOID_BARRIER      = 228075,  // Void Barrier absorb shield
    VB_SPELL_ENGULFING_DREAD   = 228076,  // Engulfing Dread damage-taken amp debuff
    VB_SPELL_DREAD_DRAIN_TICK  = 228077,  // Dread Drain channel tick (script applies dmg+heal)

    // --- Talent rank spells (228100-228399) ---
    // T1
    VB_SPELL_VOID_TOUCHED_R5   = 228105,  // 228101-228105: +2/4/6/8/10% Shadow dmg
    VB_SPELL_BRUTISH_VIGOR_R5  = 228115,  // 228111-228115: +2/4/6/8/10% max health
    // T2
    VB_SPELL_SHADOW_WEAVING_R3 = 228123,  // 228121-228123: Void Smash chance to reset Void Brand CD
    VB_SPELL_CREEPING_DREAD_R2 = 228132,  // 228131-228132: Dread also builds from periodic Shadow
    VB_SPELL_UNHOLY_SINEW_R5   = 228145,  // 228141-228145: +3/6/9/12/15% attack power
    // T3 (core passive lives at T3, plus support talents)
    VB_SPELL_MALEVOLENCE_R3    = 228153,  // 228151-228153: Dread stacks add 2/4/6% Shadow dmg each
    VB_SPELL_DREAD_HARVEST_R2  = 228162,  // 228161-228162: Void Smash at 5 Dread heals you
    // T4
    VB_SPELL_SHADOWFLAME_R3    = 228173,  // 228171-228173: melee hits proc Shadow damage
    VB_SPELL_VIRULENT_BRAND_R3 = 228183,  // 228181-228183: Void Brand DoT +10/20/30% & spreads
    VB_SPELL_ENGULFING_DREAD_R2 = 228192, // 228191-228192: Corrupting Howl amps damage taken
    // T5
    VB_SPELL_SOUL_LEECH_R3     = 228203,  // 228201-228203: Shadow dmg heals you
    VB_SPELL_VOID_BARRIER_R2   = 228212,  // 228211-228212: taking dmg in form grants absorb
    VB_SPELL_RELENTLESS_VOID_R3 = 228223, // 228221-228223: Dread Drain chance to refund/extend
    // T6
    VB_SPELL_DARK_PACT_R2      = 228232,  // 228231-228232: -dmg taken while above 3 Dread
    VB_SPELL_VOID_MASTERY_R3   = 228243,  // 228241-228243: CAPSTONE MASTERY (-10%CD/+20% per rank)
    // T7 (capstone talent gate)
    VB_SPELL_VOIDHEART_TALENT_R1 = 228301, // 228301: learns Voidheart Eruption (capstone)
};

// ============================================================
//  Tunables (kept in one place for clarity / balance passes)
// ============================================================
namespace VoidBruteConst
{
    constexpr uint8  DREAD_MAX          = 5;     // Dread bar cap
    constexpr float  ERUPTION_AP        = 0.45f; // capstone tick: AP coefficient
    constexpr float  ERUPTION_RADIUS    = 8.0f;  // eruption / howl PBAoE radius
    constexpr float  DRAIN_TICK_AP      = 0.30f; // Dread Drain tick AP coefficient
    constexpr float  DRAIN_HEAL_PCT     = 50;    // Dread Drain heals 50% of damage dealt
    constexpr float  SMASH_EMPOWER_MUL  = 2.0f;  // Void Smash double-damage on full Dread
}

// ============================================================
//  VoidBrute helpers + per-player Mgr singleton
// ============================================================
namespace VoidBrute
{
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_VOIDBRUTE;
    }

    // Talent ranks are injected as DISTINCT consecutive spell ids, the final
    // rank being 'maxRankId' and lower ranks at maxRankId-1, maxRankId-2, ...
    // Returns the learned rank (1..maxRank) or 0 if the unit has none.
    // Higher ranks are checked first so the strongest learned rank wins.
    inline uint8 RankOf(Unit* u, uint32 maxRankId, uint8 maxRank)
    {
        if (!u)
            return 0;
        for (uint8 r = maxRank; r >= 1; --r)
        {
            uint32 id = maxRankId - (maxRank - r);
            if (u->HasAura(id))
                return r;
        }
        return 0;
    }

    // Add a Dread stack (capped).  Returns the resulting stack count.
    inline uint8 AddDread(Unit* c, uint8 amount = 1)
    {
        if (!c)
            return 0;
        if (Aura* a = c->GetAura(VB_SPELL_DREAD_STACK))
        {
            uint8 cur = a->GetStackAmount();
            uint8 next = std::min<uint8>(VoidBruteConst::DREAD_MAX, cur + amount);
            a->SetStackAmount(next);
            a->RefreshDuration();
            return next;
        }
        c->CastSpell(c, VB_SPELL_DREAD_STACK, true);
        if (Aura* a = c->GetAura(VB_SPELL_DREAD_STACK))
        {
            uint8 next = std::min<uint8>(VoidBruteConst::DREAD_MAX, amount);
            a->SetStackAmount(next);
            a->RefreshDuration();
            return next;
        }
        return 0;
    }

    inline uint8 GetDread(Unit* c)
    {
        if (!c)
            return 0;
        if (Aura* a = c->GetAura(VB_SPELL_DREAD_STACK))
            return a->GetStackAmount();
        return 0;
    }

    // Consume the full bar if it is maxed.  Returns true on consume.
    inline bool ConsumeMax(Unit* c)
    {
        if (!c)
            return false;
        if (Aura* a = c->GetAura(VB_SPELL_DREAD_STACK))
            if (a->GetStackAmount() >= VoidBruteConst::DREAD_MAX)
            {
                c->RemoveAurasDueToSpell(VB_SPELL_DREAD_STACK);
                return true;
            }
        return false;
    }

    // Consume up to 'n' stacks; returns how many were actually consumed.
    inline uint8 ConsumeUpTo(Unit* c, uint8 n)
    {
        if (!c || n == 0)
            return 0;
        Aura* a = c->GetAura(VB_SPELL_DREAD_STACK);
        if (!a)
            return 0;
        uint8 cur = a->GetStackAmount();
        uint8 used = std::min<uint8>(cur, n);
        if (used >= cur)
            c->RemoveAurasDueToSpell(VB_SPELL_DREAD_STACK);
        else
            a->SetStackAmount(cur - used);
        return used;
    }
}

// Per-player transient state (ICDs, channel snapshots) that does not belong
// in a DBC aura.  Mirrors the WindsaberMgr pattern from mod-windsaber.
class VoidBruteMgr
{
public:
    static VoidBruteMgr* instance()
    {
        static VoidBruteMgr inst;
        return &inst;
    }

    // -- Void Barrier internal cooldown (10s) --
    bool CanVoidBarrier(ObjectGuid guid, uint32 now)
    {
        auto it = _barrierIcd.find(guid);
        if (it != _barrierIcd.end() && now < it->second)
            return false;
        _barrierIcd[guid] = now + 10000;
        return true;
    }

    // -- Dread Drain channel: snapshot of how empowered the cast was --
    void SetDrainEmpowered(ObjectGuid guid, bool active)
    {
        if (active) _drainEmpowered[guid] = true;
        else        _drainEmpowered.erase(guid);
    }
    bool IsDrainEmpowered(ObjectGuid guid) const
    {
        auto it = _drainEmpowered.find(guid);
        return it != _drainEmpowered.end() && it->second;
    }

    // -- Voidheart Eruption: snapshot empower (full bar consumed at cast) --
    void SetEruptionEmpowered(ObjectGuid guid, bool active)
    {
        if (active) _eruptionEmpowered[guid] = true;
        else        _eruptionEmpowered.erase(guid);
    }
    bool IsEruptionEmpowered(ObjectGuid guid) const
    {
        auto it = _eruptionEmpowered.find(guid);
        return it != _eruptionEmpowered.end() && it->second;
    }

    // -- Shadowflame Coating proc ICD (1.5s) so it can't chain-proc --
    bool CanShadowflame(ObjectGuid guid, uint32 now)
    {
        auto it = _shadowflameIcd.find(guid);
        if (it != _shadowflameIcd.end() && now < it->second)
            return false;
        _shadowflameIcd[guid] = now + 1500;
        return true;
    }

    void CleanupPlayer(ObjectGuid guid)
    {
        _barrierIcd.erase(guid);
        _drainEmpowered.erase(guid);
        _eruptionEmpowered.erase(guid);
        _shadowflameIcd.erase(guid);
    }

private:
    VoidBruteMgr() = default;

    std::unordered_map<ObjectGuid, uint32> _barrierIcd;
    std::unordered_map<ObjectGuid, bool>   _drainEmpowered;
    std::unordered_map<ObjectGuid, bool>   _eruptionEmpowered;
    std::unordered_map<ObjectGuid, uint32> _shadowflameIcd;
};

#define sVoidBruteMgr VoidBruteMgr::instance()

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_voidbrute_core();
void AddSC_voidbrute_capstones();
