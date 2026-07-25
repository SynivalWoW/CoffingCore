/*
 * mod-dualclass — DualClassPlayerScript.cpp
 * PlayerScript + WorldScript hooks. Verified against MAIN post-PR #21020
 * (OnPlayer* naming convention).
 */

#include "ScriptMgr.h"
#include "Player.h"
#include "DualClassMgr.h"
#include "DualClassProximity.h"
#include "Chat.h"
#include "Log.h"
#include "Config.h"
#include "Optional.h"

namespace
{
    // A dual-class character's SECONDARY class native resource (WotLK-correct): RAGE for
    // Warrior, ENERGY for Rogue, RUNIC_POWER for Death Knight (+ the rune system, see
    // OnPlayerIsClass), MANA for every caster/hunter. Druid folds to MANA (its caster form).
    Powers DualClass_SecondaryPowerType(uint8 secondaryClass)
    {
        switch (secondaryClass)
        {
            case CLASS_WARRIOR:      return POWER_RAGE;
            case CLASS_ROGUE:        return POWER_ENERGY;
            case CLASS_DEATH_KNIGHT: return POWER_RUNIC_POWER;
            default:                 return POWER_MANA;
        }
    }
    // The player's ENABLED dual-class secondary class id, or 0.
    uint8 DualClass_SecondaryOf(Player const* p)
    {
        if (!p)
            return 0;
        DualClassAssignment const* a = sDualClassMgr->GetAssignment(p->GetGUID().GetCounter());
        return (a && a->enabled) ? a->secondaryClass : 0;
    }
}

class DualClass_PlayerScript : public PlayerScript
{
public:
    DualClass_PlayerScript() : PlayerScript("DualClass_PlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!player)
            return;

        ObjectGuid::LowType guid = player->GetGUID().GetCounter();
        sDualClassMgr->LoadCharacterAssignment(guid);

        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(guid);
        if (!assignment || !assignment->enabled)
            return;

        // DK secondary on a non-DK character: the rune economy is now enabled by our
        // OnPlayerIsClass hook, but Player::_LoadPlayer already ran InitRunes() BEFORE our
        // assignment was loaded (so m_runes stayed null). Allocate it now, exactly once.
        // A native Death Knight already has runes from _LoadPlayer — don't double-init.
        if (assignment->secondaryClass == CLASS_DEATH_KNIGHT && player->getClass() != CLASS_DEATH_KNIGHT)
            player->InitRunes();

        // Re-apply forced title (Tier 1 display layer).
        if (assignment->titleId != 0)
        {
            if (CharTitlesEntry const* titleEntry = sCharTitlesStore.LookupEntry(assignment->titleId))
            {
                player->SetTitle(titleEntry);
                player->SetUInt32Value(PLAYER_CHOSEN_TITLE, titleEntry->bit_index);
            }
            else
            {
                LOG_ERROR("module.dualclass", "[mod-dualclass] Player {} has title_id {} but it does not exist in CharTitles.dbc.",
                    player->GetName(), assignment->titleId);
            }
        }

        // Re-validate / re-grant signature spells up to current level.
        // We re-grant on every login rather than trusting persisted state
        // alone — covers cases where a GM manually removed a spell via
        // .unlearn or a previous server crash skipped the ledger write.
        std::vector<DualClassSpellGrant> unlocked = sDualClassMgr->GetUnlockedGrants(assignment->secondaryClass, player->GetLevel());
        for (auto const& grant : unlocked)
        {
            if (!player->HasSpell(grant.clonedSpellId))
            {
                player->learnSpell(grant.clonedSpellId);
                CharacterDatabase.Execute(
                    "REPLACE INTO dualclass_character_spells (guid, cloned_spell_id, granted_at_level) VALUES ({}, {}, {})",
                    guid, grant.clonedSpellId, player->GetLevel());
            }
        }
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;

        ObjectGuid::LowType guid = player->GetGUID().GetCounter();

        // Strip any proximity buff this player was actively broadcasting
        // and release ownership claims so other in-range sources of the
        // SAME combo can claim affected targets on the next tick.
        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(guid);
        if (assignment && assignment->enabled && assignment->activeBuffSlot != DualClassBuffSlot::NONE)
        {
            if (DualClassComboBuff const* buff = sDualClassMgr->GetBuff(assignment->primaryClass, assignment->secondaryClass, assignment->activeBuffSlot))
                sDualClassProximity->StripSourceBuff(player->GetGUID(), buff->spellId);
        }

        sDualClassMgr->UnloadCharacterAssignment(guid);
    }

    void OnPlayerLevelChanged(Player* player, uint8 oldLevel) override
    {
        if (!player)
            return;

        ObjectGuid::LowType guid = player->GetGUID().GetCounter();
        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(guid);
        if (!assignment || !assignment->enabled)
            return;

        uint8 newLevel = player->GetLevel();
        std::vector<DualClassSpellGrant> unlocked = sDualClassMgr->GetUnlockedGrants(assignment->secondaryClass, newLevel);
        for (auto const& grant : unlocked)
        {
            if (!player->HasSpell(grant.clonedSpellId))
            {
                player->learnSpell(grant.clonedSpellId);
                CharacterDatabase.Execute(
                    "REPLACE INTO dualclass_character_spells (guid, cloned_spell_id, granted_at_level) VALUES ({}, {}, {})",
                    guid, grant.clonedSpellId, newLevel);

                ChatHandler(player->GetSession()).PSendSysMessage(
                    "|cff00ff00[Dual-Class]|r You have learned a new signature ability: |cffffd700{}|r.",
                    grant.sourceSpellName);   // fmt {} (PSendSysMessage is fmt-based, not printf %s)
            }
        }
    }

    // ── Dual-resource support (2026-07-18) ────────────────────────────────────────────
    // Give the character its SECONDARY class's native resource pool so off-class abilities
    // spend/generate the right resource. The base HasActivePowerType handles the PRIMARY;
    // this returns true ONLY for the secondary power (tightly scoped — a stray true would
    // silently switch on e.g. rage-from-melee for the wrong pairing).
    bool OnPlayerHasActivePowerType(Player const* player, Powers power) override
    {
        uint8 sec = DualClass_SecondaryOf(player);
        return sec != 0 && power == DualClass_SecondaryPowerType(sec);
    }

    // DK secondary: flip the ENTIRE rune economy on. All 12 core rune gates use
    // (CLASS_DEATH_KNIGHT, CLASS_CONTEXT_ABILITY) exclusively, so this scopes to runes only
    // and touches none of the DK start-zone/coinage/teleport contexts.
    Optional<bool> OnPlayerIsClass(Player const* player, Classes playerClass, ClassContext context) override
    {
        if (playerClass == CLASS_DEATH_KNIGHT && context == CLASS_CONTEXT_ABILITY
            && DualClass_SecondaryOf(player) == CLASS_DEATH_KNIGHT)
            return true;
        return std::nullopt;
    }

    // A mana SECONDARY on a non-mana PRIMARY (warrior/rogue/DK) has ~0 native max mana, which
    // would clamp the loaded pool to nothing. Give it a usable off-class mana pool. (Runic
    // Power is already 1000 for everyone, so only mana needs this rewrite.)
    void OnPlayerAfterUpdateMaxPower(Player* player, Powers& power, float& value) override
    {
        if (power != POWER_MANA || value >= 1.0f)
            return;
        uint8 sec = DualClass_SecondaryOf(player);
        if (sec != 0 && DualClass_SecondaryPowerType(sec) == POWER_MANA)
            value = float(player->GetLevel()) * 150.0f;   // off-class caster mana pool (tunable)
    }
};

class DualClass_WorldScript : public WorldScript
{
public:
    DualClass_WorldScript() : WorldScript("DualClass_WorldScript") {}

    // Module config (mod-dualclass.conf) is auto-loaded by ConfigMgr::LoadModulesConfigs;
    // no manual OnBeforeConfigLoad needed on this core.

    void OnStartup() override
    {
        if (!sConfigMgr->GetOption<bool>("DualClass.Enable", true))
        {
            LOG_INFO("module.dualclass", "[mod-dualclass] Module disabled via DualClass.Enable = 0. Skipping reference data load.");
            return;
        }

        LOG_INFO("module.dualclass", "[mod-dualclass] Loading reference data...");
        sDualClassMgr->LoadComboNames();
        sDualClassMgr->LoadSpellGrants();
        sDualClassMgr->LoadComboBuffs();
        LOG_INFO("module.dualclass", "[mod-dualclass] Reference data loaded.");
    }

    void OnUpdate(uint32 diff) override
    {
        if (!sConfigMgr->GetOption<bool>("DualClass.Enable", true))
            return;

        sDualClassProximity->OnWorldUpdate(diff);
    }
};

void AddDualClassPlayerScripts()
{
    new DualClass_PlayerScript();
    new DualClass_WorldScript();
}
