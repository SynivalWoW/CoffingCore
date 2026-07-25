/*
 * mod-dualclass — DualClassCommandScript.cpp
 *
 * Uses the modern Acore::ChatCommands::ChatCommandTable format (MAIN,
 * post-PR #21020 command framework — NOT the legacy ChatCommand[] array).
 *
 * Commands:
 *   .dualclass set <player> <secondaryClassId>   (GM, SEC_GAMEMASTER)
 *   .dualclass remove <player>                   (GM, SEC_GAMEMASTER)
 *   .dualclass list <player>                     (GM, SEC_GAMEMASTER)
 *   .dualclass toggle <a|b|off>                  (player, SEC_PLAYER)
 */

#include "ScriptMgr.h"
#include "Chat.h"
#include "ChatCommand.h"
#include "Player.h"
#include "DualClassMgr.h"
#include "DualClassProximity.h"
#include "ObjectMgr.h"

using namespace Acore::ChatCommands;

class DualClass_CommandScript : public CommandScript
{
public:
    DualClass_CommandScript() : CommandScript("DualClass_CommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable dualClassCommandTable =
        {
            { "set",    HandleDualClassSetCommand,    SEC_GAMEMASTER, Console::No },
            { "remove", HandleDualClassRemoveCommand, SEC_GAMEMASTER, Console::No },
            { "list",   HandleDualClassListCommand,   SEC_GAMEMASTER, Console::No },
            { "toggle", HandleDualClassToggleCommand, SEC_PLAYER,     Console::No },
        };

        static ChatCommandTable commandTable =
        {
            { "dualclass", dualClassCommandTable },
        };

        return commandTable;
    }

    static bool HandleDualClassSetCommand(ChatHandler* handler, Optional<PlayerIdentifier> targetArg, uint8 secondaryClass)
    {
        if (!targetArg)
            targetArg = PlayerIdentifier::FromTargetOrSelf(handler);
        Player* target = (targetArg && targetArg->IsConnected()) ? targetArg->GetConnectedPlayer() : nullptr;
        if (!target)
        {
            handler->PSendSysMessage("Target player not found or not online.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        if (secondaryClass < 1 || secondaryClass > 11 || secondaryClass == 10)
        {
            handler->PSendSysMessage("Invalid class ID. Valid: 1-9, 11 (10 does not exist in WotLK).");
            handler->SetSentErrorMessage(true);
            return false;
        }

        uint8 primaryClass = target->getClass();
        if (primaryClass == secondaryClass)
        {
            handler->PSendSysMessage("Target's primary class matches the requested secondary class.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        std::string gmName = handler->GetSession() ? handler->GetSession()->GetPlayerName() : "CONSOLE";

        if (!sDualClassMgr->AssignDualClass(target->GetGUID().GetCounter(), primaryClass, secondaryClass, gmName))
        {
            handler->PSendSysMessage("Failed to assign dual class.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        uint8 a = primaryClass, b = secondaryClass;
        DualClassMgr::NormalizePair(a, b);
        std::string comboName = sDualClassMgr->GetComboName(a, b);

        handler->PSendSysMessage("Dual class assigned: %s is now a |cffffd700%s|r.", target->GetName().c_str(), comboName.c_str());

        // Force an immediate re-login-equivalent refresh: apply title now,
        // grant currently-unlocked spells now, rather than waiting for the
        // player's next login.
        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(target->GetGUID().GetCounter());
        if (assignment && assignment->titleId != 0)
        {
            if (CharTitlesEntry const* titleEntry = sCharTitlesStore.LookupEntry(assignment->titleId))
            {
                target->SetTitle(titleEntry);
                target->SetUInt32Value(PLAYER_CHOSEN_TITLE, titleEntry->bit_index);
            }
        }

        std::vector<DualClassSpellGrant> unlocked = sDualClassMgr->GetUnlockedGrants(secondaryClass, target->GetLevel());
        for (auto const& grant : unlocked)
        {
            if (!target->HasSpell(grant.clonedSpellId))
            {
                target->learnSpell(grant.clonedSpellId);
                CharacterDatabase.Execute(
                    "REPLACE INTO dualclass_character_spells (guid, cloned_spell_id, granted_at_level) VALUES ({}, {}, {})",
                    target->GetGUID().GetCounter(), grant.clonedSpellId, target->GetLevel());
            }
        }

        ChatHandler(target->GetSession()).PSendSysMessage(
            "|cff00ff00[Dual-Class]|r You have been bound to a second class. You are now known as a |cffffd700%s|r.",
            comboName.c_str());

        return true;
    }

    static bool HandleDualClassRemoveCommand(ChatHandler* handler, Optional<PlayerIdentifier> targetArg)
    {
        if (!targetArg)
            targetArg = PlayerIdentifier::FromTargetOrSelf(handler);
        Player* target = (targetArg && targetArg->IsConnected()) ? targetArg->GetConnectedPlayer() : nullptr;
        if (!target)
        {
            handler->PSendSysMessage("Target player not found or not online.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        ObjectGuid::LowType guid = target->GetGUID().GetCounter();
        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(guid);
        if (!assignment || !assignment->enabled)
        {
            handler->PSendSysMessage("Target does not have an active dual class.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        // Strip granted spells from the live player object before clearing
        // the ledger, using the ledger as the authority (not the current
        // grant table — covers grants that changed since assignment).
        QueryResult result = CharacterDatabase.Query("SELECT cloned_spell_id FROM dualclass_character_spells WHERE guid = {}", guid);
        if (result)
        {
            do
            {
                uint32 spellId = result->Fetch()[0].Get<uint32>();
                if (target->HasSpell(spellId))
                    target->removeSpell(spellId, SPEC_MASK_ALL, false);
            } while (result->NextRow());
        }

        // Strip forced title.
        if (assignment->titleId != 0)
        {
            if (CharTitlesEntry const* titleEntry = sCharTitlesStore.LookupEntry(assignment->titleId))
            {
                target->SetTitle(titleEntry, true); // lost = true, removes it
                target->SetUInt32Value(PLAYER_CHOSEN_TITLE, 0);
            }
        }

        sDualClassMgr->RemoveDualClass(guid);

        handler->PSendSysMessage("Dual class removed from %s.", target->GetName().c_str());
        ChatHandler(target->GetSession()).PSendSysMessage("|cffff0000[Dual-Class]|r Your dual class binding has been removed.");

        return true;
    }

    static bool HandleDualClassListCommand(ChatHandler* handler, Optional<PlayerIdentifier> targetArg)
    {
        if (!targetArg)
            targetArg = PlayerIdentifier::FromTargetOrSelf(handler);
        Player* target = (targetArg && targetArg->IsConnected()) ? targetArg->GetConnectedPlayer() : nullptr;
        if (!target)
        {
            handler->PSendSysMessage("Target player not found or not online.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(target->GetGUID().GetCounter());
        if (!assignment || !assignment->enabled)
        {
            handler->PSendSysMessage("%s has no active dual class.", target->GetName().c_str());
            return true;
        }

        uint8 a = assignment->primaryClass, b = assignment->secondaryClass;
        DualClassMgr::NormalizePair(a, b);
        std::string comboName = sDualClassMgr->GetComboName(a, b);

        handler->PSendSysMessage("%s: %s (primary class %u, secondary class %u, title_id %u)",
            target->GetName().c_str(), comboName.c_str(), assignment->primaryClass, assignment->secondaryClass, assignment->titleId);

        std::vector<DualClassSpellGrant> unlocked = sDualClassMgr->GetUnlockedGrants(assignment->secondaryClass, target->GetLevel());
        handler->PSendSysMessage("Unlocked signature abilities (%zu):", unlocked.size());
        for (auto const& grant : unlocked)
            handler->PSendSysMessage("  - %s (lvl %u)", grant.sourceSpellName.c_str(), grant.minLevel);

        return true;
    }

    static bool HandleDualClassToggleCommand(ChatHandler* handler, std::string slotArg)
    {
        Player* player = handler->GetSession()->GetPlayer();
        if (!player)
            return false;

        ObjectGuid::LowType guid = player->GetGUID().GetCounter();
        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(guid);
        if (!assignment || !assignment->enabled)
        {
            handler->PSendSysMessage("You do not have an active dual class.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        // Strip whatever was previously active first (own-source release).
        if (assignment->activeBuffSlot != DualClassBuffSlot::NONE)
        {
            if (DualClassComboBuff const* prevBuff = sDualClassMgr->GetBuff(assignment->primaryClass, assignment->secondaryClass, assignment->activeBuffSlot))
                sDualClassProximity->StripSourceBuff(player->GetGUID(), prevBuff->spellId);
        }

        DualClassBuffSlot newSlot;
        if (slotArg == "a" || slotArg == "A")
            newSlot = DualClassBuffSlot::SLOT_A;
        else if (slotArg == "b" || slotArg == "B")
            newSlot = DualClassBuffSlot::SLOT_B;
        else if (slotArg == "off")
            newSlot = DualClassBuffSlot::NONE;
        else
        {
            handler->PSendSysMessage("Usage: .dualclass toggle <a|b|off>");
            handler->SetSentErrorMessage(true);
            return false;
        }

        sDualClassMgr->SetActiveBuffSlot(guid, newSlot);

        if (newSlot == DualClassBuffSlot::NONE)
        {
            handler->PSendSysMessage("|cffff0000[Dual-Class]|r Proximity buff deactivated.");
        }
        else
        {
            DualClassComboBuff const* buff = sDualClassMgr->GetBuff(assignment->primaryClass, assignment->secondaryClass, newSlot);
            if (buff)
                handler->PSendSysMessage("|cff00ff00[Dual-Class]|r Proximity buff active: |cffffd700%s|r (will apply to allies within 500yd).", buff->buffName.c_str());
        }

        return true;
    }
};

void AddDualClassCommandScripts()
{
    new DualClass_CommandScript();
}
