/*
 * LoomQuestZone.cpp — CoffingQuest `.quest completezone [zoneId]` GM command.
 *
 * Completes AND rewards every quest in a zone, using the EveryQuest addon's curated
 * AreaTable-zone -> quest-id mapping (imported into mod_loom_everyquest_zone_quests by
 * mod_loom_everyquest_zone_quests_world.sql). Merges into the core `.quest` command table
 * alongside `.quest complete` / `.quest reward` (a module CommandScript with the same root
 * merges its subcommands in — this survives upstream core merges, unlike editing cs_quest.cpp).
 *
 * Per quest (add -> fill objectives -> complete -> reward), mirroring cs_quest.cpp's handlers:
 *   - skips quests already turned in (GetQuestRewardStatus)
 *   - only takes quests the player is ELIGIBLE for (CanTakeQuest gates faction/class/race/level/
 *     prerequisite/already-done), so an Alliance GM won't complete Horde quests, etc.
 *   - runs multiple passes so completing a prerequisite unlocks the next quest in a chain
 *   - quests absent from this realm's quest_template are silently skipped (GetQuestTemplate == null)
 */
#include "Chat.h"
#include "CommandScript.h"
#include "ScriptMgr.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "QuestDef.h"
#include "ReputationMgr.h"
#include "DBCStores.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include <cstdlib>
#include <unordered_map>
#include <vector>

using namespace Acore::ChatCommands;

namespace
{
    std::unordered_map<uint32, std::vector<uint32>> g_zoneQuests;   // AreaTable zone id -> quest ids

    void LoadZoneQuests()
    {
        g_zoneQuests.clear();
        QueryResult result = WorldDatabase.Query("SELECT zone_id, quest_id FROM mod_loom_everyquest_zone_quests");
        uint32 n = 0;
        if (result)
        {
            do
            {
                Field* f = result->Fetch();
                g_zoneQuests[f[0].Get<uint32>()].push_back(f[1].Get<uint32>());
                ++n;
            } while (result->NextRow());
        }
        LOG_INFO("server.loading", ">> Loom: loaded {} EveryQuest zone->quest rows across {} zones (.quest completezone)",
                 n, uint32(g_zoneQuests.size()));
    }

    // Satisfy a quest's objectives so CompleteQuest marks it COMPLETE. Mirrors cs_quest.cpp::HandleQuestComplete.
    void FillObjectives(Player* player, Quest const* quest)
    {
        for (uint8 x = 0; x < QUEST_ITEM_OBJECTIVES_COUNT; ++x)
        {
            uint32 id = quest->RequiredItemId[x];
            uint32 count = quest->RequiredItemCount[x];
            if (!id || !count)
                continue;
            uint32 have = player->GetItemCount(id, true);
            if (have >= count)
                continue;
            ItemPosCountVec dest;
            if (player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, id, count - have) == EQUIP_ERR_OK)
            {
                Item* item = player->StoreNewItem(dest, id, true);
                player->SendNewItem(item, count - have, true, false);
            }
        }

        for (uint8 i = 0; i < QUEST_OBJECTIVES_COUNT; ++i)
        {
            int32 creature = quest->RequiredNpcOrGo[i];
            uint32 cnt = quest->RequiredNpcOrGoCount[i];
            if (creature > 0)
            {
                if (CreatureTemplate const* ci = sObjectMgr->GetCreatureTemplate(creature))
                    for (uint16 z = 0; z < cnt; ++z)
                        player->KilledMonster(ci, ObjectGuid::Empty);
            }
            else if (creature < 0)
            {
                for (uint16 z = 0; z < cnt; ++z)
                    player->KillCreditGO(creature);
            }
        }

        if (quest->HasSpecialFlag(QUEST_SPECIAL_FLAGS_PLAYER_KILL))
            if (uint32 reqPlayers = quest->GetPlayersSlain())
                player->KilledPlayerCreditForQuest(reqPlayers, quest);

        if (uint32 repFaction = quest->GetRepObjectiveFaction())
        {
            uint32 repValue = quest->GetRepObjectiveValue();
            if (uint32(player->GetReputationMgr().GetReputation(repFaction)) < repValue)
                if (FactionEntry const* fe = sFactionStore.LookupEntry(repFaction))
                    player->GetReputationMgr().SetReputation(fe, static_cast<float>(repValue));
        }

        int32 reqMoney = quest->GetRewOrReqMoney(player->GetLevel());
        if (reqMoney < 0)
            player->ModifyMoney(-reqMoney);
    }

    bool HandleQuestCompleteZone(ChatHandler* handler, char const* args)
    {
        Player* player = handler->getSelectedPlayerOrSelf();
        if (!player)
        {
            handler->PSendSysMessage("|cffff4444[Quest]|r No target player.");
            return true;
        }

        uint32 zoneId = (args && *args) ? uint32(strtoul(args, nullptr, 10)) : player->GetZoneId();
        auto it = g_zoneQuests.find(zoneId);
        if (it == g_zoneQuests.end() || it->second.empty())
        {
            handler->PSendSysMessage("|cffff4444[Quest]|r No EveryQuest data for zone {}. Usage: .quest completezone [zoneId] (defaults to your current zone).", zoneId);
            return true;
        }

        uint32 done = 0, already = 0, missing = 0;
        // Multiple passes so a completed prerequisite unlocks the next quest in a chain.
        for (int pass = 0; pass < 12; ++pass)
        {
            uint32 passDone = 0;
            for (uint32 qid : it->second)
            {
                Quest const* quest = sObjectMgr->GetQuestTemplate(qid);
                if (!quest)
                {
                    if (pass == 0) ++missing;
                    continue;
                }
                if (player->GetQuestRewardStatus(qid))
                {
                    if (pass == 0) ++already;
                    continue;
                }
                if (player->GetQuestStatus(qid) == QUEST_STATUS_NONE)
                {
                    if (!player->CanTakeQuest(quest, false))   // faction/class/race/level/prereq/already-done gate
                        continue;
                    if (!player->CanAddQuest(quest, false))     // quest-log space
                        continue;
                    player->AddQuestAndCheckCompletion(quest, nullptr);
                }
                FillObjectives(player, quest);
                player->CompleteQuest(qid);
                if (player->GetQuestStatus(qid) == QUEST_STATUS_COMPLETE)
                {
                    player->RewardQuest(quest, 0, player, false);
                    ++passDone;
                }
            }
            done += passDone;
            if (passDone == 0)
                break;
        }

        handler->PSendSysMessage("|cff33ff99[Quest]|r Zone |cffffd700{}|r: completed + rewarded |cffffd700{}|r quests for {} (|cffaaaaaa{} already done, {} not on this realm|r).",
                                 zoneId, done, player->GetName(), already, missing);
        return true;
    }
}

class LoomQuestZoneCommandScript : public CommandScript
{
public:
    LoomQuestZoneCommandScript() : CommandScript("LoomQuestZoneCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable questTable =
        {
            { "completezone", HandleQuestCompleteZone, SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "quest", questTable },
        };
        return commandTable;
    }
};

class LoomQuestZoneWorldScript : public WorldScript
{
public:
    LoomQuestZoneWorldScript() : WorldScript("LoomQuestZoneWorldScript") {}
    void OnStartup() override { LoadZoneQuests(); }
};

void AddSC_loom_questzone()
{
    new LoomQuestZoneCommandScript();
    new LoomQuestZoneWorldScript();
}
