/*
 * CoffingQuest — mod-carnage
 * Carnage 4th talent tree for Druid (AzerothCore WotLK 3.3.5a).
 *
 * Shared header: spell-ID enums, CarnageMgr singleton.
 *
 * Hidden helper spells (241070-241079) require DBC entries.  See
 * sql/carnage_helpers.sql for the canonical effect specifications
 * that must be added to Spell.dbc via the user's add_carnage_talents.py
 * generator before this module will function correctly.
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

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum CarnageSpells
{
    // --- Core abilities ---
    CG_SPELL_FORM                = 241001,
    CG_SPELL_RENDING_CLAWS       = 241002,
    CG_SPELL_BLOODLUST_FRENZY    = 241003,  // passive proc
    CG_SPELL_FRENZY_BUFF         = 241004,  // stacking buff
    CG_SPELL_EVISCERATING_MAUL   = 241005,
    CG_SPELL_BLOOD_FRENZY        = 241006,  // consume → heal
    CG_SPELL_AFTERSHOCK          = 241007,  // passive capstone
    CG_SPELL_BLOODBATH           = 241008,
    CG_SPELL_WARLORDS_COMMAND    = 241009,
    CG_SPELL_PRIMAL_RAMPAGE      = 241010,  // capstone

    // --- Triggered proc / aftershock spells (per design doc) ---
    CG_SPELL_CARNAGE_FURY        = 241060,
    CG_SPELL_SEISMIC_CLEAVE      = 241061,

    // External: Warrior Shockwave (Seismic Impact proc target)
    CG_SPELL_SHOCKWAVE_EXTERNAL  = 46968,

    // --- Final-rank talent passives ---
    CG_SPELL_PREDATORY_R5        = 241105,
    CG_SPELL_THICK_HIDE_R3       = 241113,
    CG_SPELL_SCENT_OF_BLOOD_R2   = 241122,
    CG_SPELL_DEEP_WOUNDS_R3      = 241133,
    CG_SPELL_UNYIELDING_RAGE_R3  = 241143,
    CG_SPELL_BRUTAL_FORCE_R5     = 241155,
    CG_SPELL_TASTE_FOR_BLOOD_R2  = 241162,
    CG_SPELL_INDOMITABLE_R3      = 241173,
    CG_SPELL_BATTLE_INSTINCTS_R2 = 241182,
    CG_SPELL_DOMINANT_PRESENCE_R5= 241195,
    CG_SPELL_MORTAL_WOUNDS_R3    = 241203,
    CG_SPELL_EARTHMOTHER_R5      = 241215,
    CG_SPELL_SEISMIC_IMPACT_R5   = 241225,
    CG_SPELL_RELENTLESS_ASSAULT_R2 = 241232,
    CG_SPELL_SANGUINE_FORTITUDE_R3 = 241243,
    CG_SPELL_CRIMSON_REND_R2     = 241252,
    CG_SPELL_BLOOD_SHIELD_R3     = 241263,
    CG_SPELL_UNENDING_FURY_R3    = 241273,
    CG_SPELL_THICK_BLOOD_R2      = 241282,
    CG_SPELL_IRON_HIDE_R3        = 241293,
    CG_SPELL_UNDYING_RAGE_R3     = 241303,
    CG_SPELL_RAMPAGE_MASTERY_R3  = 241313,
    CG_SPELL_APEX_PREDATOR_R3    = 241323,
    CG_SPELL_BLOOD_GORGE_R2      = 241332,

    // --- Hidden helper spells (require DBC entries) ---
    CG_SPELL_SCENT_HEAL          = 241070, // Scent of Blood self-heal trigger
    CG_SPELL_DEEP_WOUNDS_BLEED   = 241071, // Deep Wounds DoT
    CG_SPELL_BATTLE_COUNTER      = 241072, // Battle Instincts counter-strike
    CG_SPELL_MORTAL_WOUNDS_DEBUFF= 241073, // Mortal Wounds healing-debuff
    CG_SPELL_SANGUINE_HP_BUFF    = 241074, // Sanguine Fortitude +HP at 5 Frenzy
    CG_SPELL_BLOOD_SHIELD_ABSORB = 241075, // Blood Shield absorb
    CG_SPELL_UNENDING_FURY_DR    = 241076, // Unending Fury per-stack DR
    CG_SPELL_BLOOD_GORGE_HP      = 241077, // Blood Gorge +HP buff
    CG_SPELL_RELENTLESS_DMG_BUFF = 241078, // Relentless Assault +dmg
    CG_SPELL_TASTE_FOR_BLOOD_CRIT= 241079, // Taste for Blood crit mod marker
};

// ============================================================
//  Carnage — shared helper inlines
// ============================================================
namespace Carnage
{
    // Script-computed damage routed through the spell-damage pipeline
    // (evade guard, absorb/resist, armor for physical school, combat
    // log, threat/durability) — raw Unit::DealDamage bypasses all of
    // these.  The script-computed base amount is passed through
    // unmodified (no SpellDamageBonusDone), keeping authored numbers.
    inline void DealScriptDamage(Unit* caster, Unit* target, int32 amount,
                                 SpellSchoolMask school,
                                 SpellInfo const* spellInfo)
    {
        if (!caster || !target || !target->IsAlive() || amount <= 0
            || !spellInfo)
            return;
        SpellNonMeleeDamage dmgInfo(caster, target, spellInfo, school);
        caster->CalculateSpellDamageTaken(&dmgInfo, amount, spellInfo);
        Unit::DealDamageMods(target, dmgInfo.damage, &dmgInfo.absorb);
        caster->SendSpellNonMeleeDamageLog(&dmgInfo);
        caster->DealSpellDamage(&dmgInfo, true);
    }
}

// ============================================================
//  CarnageMgr — Per-player state singleton
// ============================================================
class CarnageMgr
{
public:
    static CarnageMgr* instance()
    {
        static CarnageMgr inst;
        return &inst;
    }

    // -- Bloodbath remaining charges (3, decremented per Rending Claws) --
    uint8 GetBloodbathCharges(ObjectGuid guid) const
    {
        auto it = _bloodbath.find(guid);
        return it == _bloodbath.end() ? 0 : it->second;
    }
    void SetBloodbathCharges(ObjectGuid guid, uint8 c)
    {
        if (c == 0) _bloodbath.erase(guid);
        else        _bloodbath[guid] = c;
    }

    // -- Battle Instincts ICD (6s) --
    bool CanBattleCounter(ObjectGuid guid, uint32 now)
    {
        auto it = _battleIcd.find(guid);
        if (it != _battleIcd.end() && now < it->second)
            return false;
        _battleIcd[guid] = now + 6000;
        return true;
    }

    // -- Undying Rage ICD (3 min) --
    bool CanUndyingRage(ObjectGuid guid, uint32 now)
    {
        auto it = _undyingIcd.find(guid);
        if (it != _undyingIcd.end() && now < it->second)
            return false;
        _undyingIcd[guid] = now + 180000;
        return true;
    }

    // -- Aftershock CD-reduction debounce (avoid spamming ReduceSpellCooldowns) --
    bool CanAftershockReduce(ObjectGuid guid, uint32 now)
    {
        auto it = _aftershockIcd.find(guid);
        if (it != _aftershockIcd.end() && now < it->second)
            return false;
        _aftershockIcd[guid] = now + 500; // 0.5s debounce
        return true;
    }

    // -- Bloodbath: running bleed-damage total for current Rending Claws --
    void AddBleedDamage(ObjectGuid guid, ObjectGuid victim, uint32 dmg)
    {
        _bloodbathBleed[{guid, victim}] += dmg;
    }
    uint32 ConsumeBleedDamage(ObjectGuid guid, ObjectGuid victim)
    {
        auto key = std::make_pair(guid, victim);
        auto it = _bloodbathBleed.find(key);
        if (it == _bloodbathBleed.end())
            return 0;
        uint32 v = it->second;
        _bloodbathBleed.erase(it);
        return v;
    }

    // -- Full cleanup on logout --
    void CleanupPlayer(ObjectGuid guid)
    {
        _bloodbath.erase(guid);
        _battleIcd.erase(guid);
        _undyingIcd.erase(guid);
        _aftershockIcd.erase(guid);

        // Wipe any bloodbath bleed entries owned by this player
        for (auto it = _bloodbathBleed.begin(); it != _bloodbathBleed.end(); )
        {
            if (it->first.first == guid)
                it = _bloodbathBleed.erase(it);
            else
                ++it;
        }
    }

private:
    CarnageMgr() = default;

    struct PairHash
    {
        std::size_t operator()(std::pair<ObjectGuid, ObjectGuid> const& p) const
        {
            return std::hash<ObjectGuid>()(p.first)
                 ^ (std::hash<ObjectGuid>()(p.second) << 1);
        }
    };

    std::unordered_map<ObjectGuid, uint8>  _bloodbath;
    std::unordered_map<ObjectGuid, uint32> _battleIcd;
    std::unordered_map<ObjectGuid, uint32> _undyingIcd;
    std::unordered_map<ObjectGuid, uint32> _aftershockIcd;
    std::unordered_map<std::pair<ObjectGuid, ObjectGuid>, uint32, PairHash>
        _bloodbathBleed;
};

#define sCarnageMgr CarnageMgr::instance()

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_carnage_core();
void AddSC_carnage_capstones();
