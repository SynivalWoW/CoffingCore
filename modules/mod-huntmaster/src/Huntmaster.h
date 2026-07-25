/*
 * CoffingQuest — mod-huntmaster
 * Huntmaster 4th talent tree for Hunter (AzerothCore WotLK 3.3.5a)
 *
 * Shared header: spell ID enums, NPC entries, HuntmasterMgr singleton.
 */

#pragma once

#include "ObjectAccessor.h"
#include "ObjectGuid.h"
#include "Pet.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "ScriptedCreature.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "SpellScriptLoader.h"
#include "TemporarySummon.h"

#include <unordered_map>
#include <vector>

// ============================================================
//  Spell IDs
// ============================================================
enum HuntmasterSpells
{
    // --- Core abilities ---
    HM_SPELL_PREDATOR              = 202001,
    HM_SPELL_PACK_LEADER           = 202002,
    HM_SPELL_PREY_DRIVE            = 202003,
    HM_SPELL_PREY_DRIVE_BUFF       = 202004,
    HM_SPELL_KILL_COMMAND          = 202005,
    HM_SPELL_COORDINATED_STRIKE    = 202006,
    HM_SPELL_WILD_FURY             = 202007,
    HM_SPELL_WARDENS_CALL          = 202008,
    HM_SPELL_ALPHA_STRIKE          = 202009,

    // --- Triggered proc spells ---
    HM_SPELL_PRED_MULTISHOT        = 202060,
    HM_SPELL_PRED_EXPLOSIVE        = 202061,
    HM_SPELL_PRED_QUIVER           = 202062,

    // --- Final-rank capstone spell IDs ---
    HM_SPELL_KEEN_SENSES_R5        = 202105,
    HM_SPELL_TRACKER_R3            = 202113,
    HM_SPELL_SURVIVALIST_R2        = 202122,
    HM_SPELL_PACK_TACTICS_R3       = 202133,
    HM_SPELL_HUNTING_PARTY_R3      = 202143,
    HM_SPELL_LETHAL_SHOTS_R5       = 202155,
    HM_SPELL_APEX_PRED_R5          = 202165,
    HM_SPELL_COORD_ASSAULT_R3      = 202173,
    HM_SPELL_BESTIAL_BOND_R2       = 202182,
    HM_SPELL_QUICK_REFLEXES_R3     = 202193,
    HM_SPELL_MARKSMAN_R3           = 202203,
    HM_SPELL_IMP_PACK_LEADER_R3    = 202213,
    HM_SPELL_PRED_INSTINCTS_R5     = 202225,
    HM_SPELL_ALPHA_DOMINANCE_R2    = 202232,
    HM_SPELL_FEROCIOUS_INSP_R2     = 202242,
    HM_SPELL_ENDURANCE_R3          = 202253,
    HM_SPELL_MASTER_TACT_R3        = 202263,
    HM_SPELL_HUNTING_MASTERY_R3    = 202273,
    HM_SPELL_THRILL_R2             = 202282,
    HM_SPELL_RELENTLESS_R3         = 202293,
    HM_SPELL_SPIRIT_BOND_R3        = 202303,
    HM_SPELL_ALPHA_MASTERY_R3      = 202313,
    HM_SPELL_APEX_PREDATOR_R3      = 202323,
    HM_SPELL_SYMBIOTIC_R2          = 202332,

    // --- Hidden helper spells (for Pack Leader stat aura) ---
    HM_SPELL_PACK_LEADER_ALLY_BUFF = 202070,

    // --- Hidden helper spells (for Wild Fury pet haste) ---
    HM_SPELL_WILD_FURY_PET_HASTE   = 202071,

    // --- Hidden helper spell (Lethal Shots bleed) ---
    HM_SPELL_LETHAL_SHOTS_BLEED    = 202072,

    // --- Hidden helper spell (Endurance Training immunity) ---
    HM_SPELL_ENDURANCE_IMMUNITY    = 202073,

    // --- Hidden helper spell (Quick Reflexes speed) ---
    HM_SPELL_QUICK_REFLEX_SPEED    = 202074,

    // --- Hidden helper spell (Master Tactician haste) ---
    HM_SPELL_MASTER_TACT_HASTE     = 202075,

    // --- Hidden helper spell (Alpha Mastery immunity) ---
    HM_SPELL_ALPHA_MASTERY_IMMUNE  = 202076,

    // --- Hidden helper spell (Apex buff marker) ---
    HM_SPELL_APEX_BUFF             = 202077,

    // --- Hidden helper spell (Symbiotic Bond ICD) ---
    HM_SPELL_SYMBIOTIC_ICD         = 202078,

    // --- Hidden helper (Tracker's Instinct R3 pet hit) ---
    HM_SPELL_TRACKER_PET_HIT       = 202079,

    // --- Hidden helper (Survivalist's Edge R2 crit) ---
    HM_SPELL_SURVIVALIST_CRIT      = 202080,

    // --- Hidden helper (Keen Senses R5 armor penetration) ---
    HM_SPELL_KEEN_SENSES_ARP       = 202081,

    // --- Hidden helper (Bestial Bond R2 pet armor mirror) ---
    HM_SPELL_BESTIAL_BOND_ARMOR    = 202082,
};

// ============================================================
//  NPC Entries
// ============================================================
enum HuntmasterNpcs
{
    NPC_HM_EXTRA_PET               = 800100,
};

// ============================================================
//  HuntmasterMgr — Per-player state singleton
// ============================================================
class HuntmasterMgr
{
public:
    static HuntmasterMgr* instance()
    {
        static HuntmasterMgr inst;
        return &inst;
    }

    // -- Predator rotation (0=Multi, 1=Explosive, 2=Quiver) --
    uint8 GetRotation(ObjectGuid guid)
    {
        auto it = _rotationState.find(guid);
        if (it == _rotationState.end())
            return 0;
        return it->second;
    }

    void AdvanceRotation(ObjectGuid guid)
    {
        _rotationState[guid] =
            (_rotationState[guid] + 1) % 3;
    }

    void ResetRotation(ObjectGuid guid)
    {
        _rotationState.erase(guid);
    }

    // -- Extra pet tracking for Triple Pet --
    void AddExtraPet(ObjectGuid playerGuid,
                     ObjectGuid petGuid)
    {
        _extraPets[playerGuid].push_back(petGuid);
    }

    void RemoveExtraPets(ObjectGuid playerGuid)
    {
        _extraPets.erase(playerGuid);
    }

    std::vector<ObjectGuid> GetExtraPets(
        ObjectGuid playerGuid) const
    {
        auto it = _extraPets.find(playerGuid);
        if (it == _extraPets.end())
            return {};
        return it->second;
    }

    // -- Apex Predator buff (next KC +50%) --
    void SetApexBuff(ObjectGuid guid, bool active)
    {
        if (active)
            _apexBuff[guid] = true;
        else
            _apexBuff.erase(guid);
    }

    bool HasApexBuff(ObjectGuid guid) const
    {
        auto it = _apexBuff.find(guid);
        return it != _apexBuff.end() && it->second;
    }

    // -- Wild Fury guaranteed-proc flag --
    void SetWildFuryActive(ObjectGuid guid, bool active)
    {
        if (active)
            _wildFuryActive[guid] = true;
        else
            _wildFuryActive.erase(guid);
    }

    bool IsWildFuryActive(ObjectGuid guid) const
    {
        auto it = _wildFuryActive.find(guid);
        return it != _wildFuryActive.end()
               && it->second;
    }

    // -- Full cleanup on logout --
    void CleanupPlayer(ObjectGuid guid)
    {
        _rotationState.erase(guid);
        _extraPets.erase(guid);
        _apexBuff.erase(guid);
        _wildFuryActive.erase(guid);
    }

private:
    HuntmasterMgr() = default;

    std::unordered_map<ObjectGuid, uint8>
        _rotationState;
    std::unordered_map<ObjectGuid,
        std::vector<ObjectGuid>> _extraPets;
    std::unordered_map<ObjectGuid, bool> _apexBuff;
    std::unordered_map<ObjectGuid, bool>
        _wildFuryActive;
};

#define sHuntmasterMgr HuntmasterMgr::instance()

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_huntmaster_core();
void AddSC_huntmaster_capstones();
void AddSC_huntmaster_triple_pet();
