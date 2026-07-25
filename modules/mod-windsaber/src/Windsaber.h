/*
 * CoffingQuest — mod-windsaber
 * Windsaber 4th talent tree for Druid (AzerothCore WotLK 3.3.5a).
 *
 * Shared header: spell-ID enums, NPC entries, WindsaberMgr singleton.
 *
 * Hidden helper spells (240070-240079) require DBC entries.  See
 * sql/windsaber_helpers.sql for the canonical effect specifications
 * that must be added to Spell.dbc via the user's add_windsaber_dbc.py
 * generator before this module will function correctly.
 */

#pragma once

#include "ObjectAccessor.h"
#include "ObjectGuid.h"
#include "Pet.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "SpellScriptLoader.h"
#include "Timer.h"
#include "Group.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum WindsaberSpells
{
    // --- Core abilities ---
    WS_SPELL_FORM                  = 240001,
    WS_SPELL_WINDSTRIKE            = 240002,
    WS_SPELL_GALE_FORCE            = 240003,  // passive proc
    WS_SPELL_GALE_FORCE_BUFF       = 240004,  // stacking buff
    WS_SPELL_ZEPHYR_RUSH           = 240005,
    WS_SPELL_WINDFURY_CLAWS        = 240006,  // imbue
    WS_SPELL_ELEMENTAL_CONVERGENCE = 240007,
    WS_SPELL_VORTEX                = 240008,
    WS_SPELL_STORM_SURGE           = 240009,  // capstone

    // --- Triggered proc spells ---
    WS_SPELL_WINDFURY_ATTACK       = 240060,

    // --- Final-rank capstone spell IDs (talent passives) ---
    WS_SPELL_RAZOR_WIND_R5         = 240105,
    WS_SPELL_PRIMAL_GUST_R3        = 240113,
    WS_SPELL_FERAL_SWIFT_R2        = 240122,
    WS_SPELL_HOWLING_WINDS_R3      = 240133,
    WS_SPELL_NATURAL_INSTINCT_R3   = 240143,
    WS_SPELL_TEMPEST_FURY_R5       = 240155,
    WS_SPELL_SAVAGE_GUSTS_R2       = 240162,
    WS_SPELL_EYE_OF_STORM_R3       = 240173,
    WS_SPELL_SHREDDING_GALE_R2     = 240182,
    WS_SPELL_TYPHOON_SLASH_R5      = 240195,
    WS_SPELL_PRIMAL_TEMPEST_R2     = 240202,
    WS_SPELL_STORMS_EMBRACE_R3     = 240213,
    WS_SPELL_MAELSTROM_PROWESS_R2  = 240222,
    WS_SPELL_CYCLONE_FURY_R3       = 240233,
    WS_SPELL_GUST_BARRIER_R2       = 240242,
    WS_SPELL_STORMCALLER_R5        = 240255,
    WS_SPELL_WINDS_FAVOR_R2        = 240262,
    WS_SPELL_WINDBORNE_AGI_R3      = 240273,
    WS_SPELL_RELENTLESS_GALE_R3    = 240283,
    WS_SPELL_ETERNAL_TEMPEST_R3    = 240293,
    WS_SPELL_WIND_WALKER_R2        = 240302,
    WS_SPELL_TEMPEST_MASTERY_R3    = 240313,
    WS_SPELL_EYE_HURRICANE_R2      = 240322,
    WS_SPELL_STORM_CHARGED_R3      = 240333,

    // --- Hidden helper spells (require DBC entries) ---
    // 240070: Howling Winds haste buff (5% melee+ranged haste, 8s)
    WS_SPELL_HOWLING_WINDS_BUFF    = 240070,
    // 240071: Shredding Gale armor sunder debuff (4-8% armor, 10s)
    WS_SPELL_SHREDDING_GALE_DEBUFF = 240071,
    // 240072: Typhoon Slash cleave damage (AoE, 5yd)
    WS_SPELL_TYPHOON_CLEAVE        = 240072,
    // 240073: Cyclone Fury crit buff (next 3 melee crits, 10s)
    WS_SPELL_CYCLONE_FURY_BUFF     = 240073,
    // 240074: Gust Barrier absorb shield (8s, 5% AP)
    WS_SPELL_GUST_BARRIER_SHIELD   = 240074,
    // 240075: Eye of the Hurricane damage-reduction aura (during Storm Surge)
    WS_SPELL_EYE_HURRICANE_DR      = 240075,
    // 240076: Eternal Tempest haste-per-stack (mirror of Gale Force buff)
    WS_SPELL_ETERNAL_TEMPEST_HASTE = 240076,
    // 240077: Vortex pull tick (1s amplitude, 4 ticks)
    WS_SPELL_VORTEX_PULL           = 240077,
    // 240078: Reference for Starfall State Visual (Blizzard spell 65630)
    WS_SPELL_STARFALL_VISUAL       = 65630,
    // 240079: Maelstrom Prowess marker (informational; logic lives in C++)
    WS_SPELL_MAELSTROM_MARKER      = 240079,
};

// Rank-1 ids for rank probing (each rank is a distinct marker spell)
enum WindsaberRankBases
{
    WS_PRIMAL_TEMPEST_R1    = 240201,
    WS_STORMS_EMBRACE_R1    = 240211,
    WS_MAELSTROM_PROWESS_R1 = 240221,
    WS_CYCLONE_FURY_R1      = 240231,
    WS_STORMCALLER_R1       = 240251,
    WS_RELENTLESS_GALE_R1   = 240281,
    WS_WIND_WALKER_R1       = 240301,
    WS_EYE_HURRICANE_R1     = 240321,
    WS_STORM_CHARGED_R1     = 240331,
};

// ============================================================
//  Windsaber — shared helper inlines
// ============================================================
namespace Windsaber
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

    // Talent rank from its distinct per-rank marker auras (highest rank
    // first); 0 if untalented.  The markers never stack, so stack
    // amount cannot encode the rank — the spell-id offset does.
    inline uint32 TalentRank(Unit* u, uint32 rank1Id, uint32 topRankId)
    {
        if (u)
            for (uint32 id = topRankId; id >= rank1Id; --id)
                if (u->HasAura(id))
                    return id - rank1Id + 1;
        return 0;
    }
}

// ============================================================
//  WindsaberMgr — Per-player state singleton
// ============================================================
class WindsaberMgr
{
public:
    static WindsaberMgr* instance()
    {
        static WindsaberMgr inst;
        return &inst;
    }

    // -- Gale Force empower: next Nature ability is instant/free/+20% --
    void SetGaleEmpower(ObjectGuid guid, bool active)
    {
        if (active) _galeEmpower[guid] = true;
        else        _galeEmpower.erase(guid);
    }
    bool HasGaleEmpower(ObjectGuid guid) const
    {
        auto it = _galeEmpower.find(guid);
        return it != _galeEmpower.end() && it->second;
    }

    // -- Savage Gusts R2 chain depth (so chains terminate) --
    uint8 GetChainDepth(ObjectGuid guid) const
    {
        auto it = _chainDepth.find(guid);
        return it == _chainDepth.end() ? 0 : it->second;
    }
    void SetChainDepth(ObjectGuid guid, uint8 d)
    {
        if (d == 0) _chainDepth.erase(guid);
        else        _chainDepth[guid] = d;
    }

    // -- Cyclone Fury: remaining buffed melee attacks (max 3) --
    uint8 GetCycloneCharges(ObjectGuid guid) const
    {
        auto it = _cycloneCharges.find(guid);
        return it == _cycloneCharges.end() ? 0 : it->second;
    }
    void SetCycloneCharges(ObjectGuid guid, uint8 c)
    {
        if (c == 0) _cycloneCharges.erase(guid);
        else        _cycloneCharges[guid] = c;
    }

    // -- Gust Barrier ICD (10s) --
    bool CanGustBarrier(ObjectGuid guid, uint32 now)
    {
        auto it = _gustIcd.find(guid);
        if (it != _gustIcd.end() && now < it->second)
            return false;
        _gustIcd[guid] = now + 10000;
        return true;
    }

    // -- Storm Surge active flag (for Eye of the Hurricane DR) --
    void SetStormSurgeActive(ObjectGuid guid, bool active)
    {
        if (active) _stormSurge[guid] = true;
        else        _stormSurge.erase(guid);
    }
    bool IsStormSurgeActive(ObjectGuid guid) const
    {
        auto it = _stormSurge.find(guid);
        return it != _stormSurge.end() && it->second;
    }

    // -- Full cleanup on logout --
    void CleanupPlayer(ObjectGuid guid)
    {
        _galeEmpower.erase(guid);
        _chainDepth.erase(guid);
        _cycloneCharges.erase(guid);
        _gustIcd.erase(guid);
        _stormSurge.erase(guid);
    }

private:
    WindsaberMgr() = default;

    std::unordered_map<ObjectGuid, bool>   _galeEmpower;
    std::unordered_map<ObjectGuid, uint8>  _chainDepth;
    std::unordered_map<ObjectGuid, uint8>  _cycloneCharges;
    std::unordered_map<ObjectGuid, uint32> _gustIcd;
    std::unordered_map<ObjectGuid, bool>   _stormSurge;
};

#define sWindsaberMgr WindsaberMgr::instance()

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_windsaber_core();
void AddSC_windsaber_capstones();
