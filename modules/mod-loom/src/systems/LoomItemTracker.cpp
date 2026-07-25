/*
 * mod-loom — LoomItemTracker.cpp   (see LoomItemTracker.h)
 *
 * Item Tracker (the Synastria "Item Tracker", greenfield on CoffingQuest). An account-wide wishlist of
 * item entries the player is hunting; when a tracked item is looted, the player gets a highlighted
 * chat alert + sound. Rendered by the CoffingQuest_ItemTracker LoomPanel addon (add by item id/link,
 * remove per row; the Loot Database can feed entries here later).
 *
 * Wire (LoomComm.h):
 *   CS 67 REQUEST_TRACKER_STATE  ""                        -> SS 115
 *   CS 68 REQUEST_TRACKER_SET    "add,<entry>" | "remove,<entry>" | "clear"
 *   SS 115 SEND_TRACKER_STATE    "<e1>,<e2>,..."           (tracked item entries)
 *
 * Account-wide in characters.account_loom_tracker; the tracked set is cached per account for the
 * fast on-loot lookup. LoomItemTracker_IsTracked() is exported for sibling systems (e.g. the loot
 * filter could choose to never sell/destroy a tracked item — wired separately).
 */
#include "LoomItemTracker.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "WorldSession.h"
#include <string>
#include <unordered_map>
#include <unordered_set>

namespace
{
    bool g_enabled = true;
    std::unordered_map<uint32, std::unordered_set<uint32>> g_tracked;   // accountId -> {entry,...}
    std::unordered_map<uint32, bool> g_loaded;

    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    std::unordered_set<uint32>& Tracked(uint32 accountId)
    {
        auto& set = g_tracked[accountId];
        if (!g_loaded[accountId])
        {
            set.clear();
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT item_entry FROM account_loom_tracker WHERE account_id = {}", accountId))
                do { set.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
            g_loaded[accountId] = true;
        }
        return set;
    }

    void SendState(Player* player)
    {
        if (!player) return;
        std::string body;
        for (uint32 e : Tracked(AccountOf(player)))
        {
            if (!body.empty()) body += ",";
            body += std::to_string(e);
        }
        Loom::Send(player, Loom::SS::SEND_TRACKER_STATE, body);
    }

    void OnState(Player* player, std::string const& /*body*/) { SendState(player); }

    void OnSet(Player* player, std::string const& body)
    {
        if (!player) return;
        uint32 accountId = AccountOf(player);
        if (!accountId) return;
        auto& set = Tracked(accountId);

        if (body == "clear")
        {
            set.clear();
            CharacterDatabase.Execute("DELETE FROM account_loom_tracker WHERE account_id = {}", accountId);
        }
        else if (body.rfind("add,", 0) == 0)
        {
            uint32 entry = uint32(strtoul(body.c_str() + 4, nullptr, 10));
            if (entry && sObjectMgr->GetItemTemplate(entry) && set.size() < 200)
            {
                set.insert(entry);
                CharacterDatabase.Execute(
                    "INSERT IGNORE INTO account_loom_tracker (account_id, item_entry) VALUES ({}, {})",
                    accountId, entry);
            }
        }
        else if (body.rfind("remove,", 0) == 0)
        {
            uint32 entry = uint32(strtoul(body.c_str() + 7, nullptr, 10));
            set.erase(entry);
            CharacterDatabase.Execute(
                "DELETE FROM account_loom_tracker WHERE account_id = {} AND item_entry = {}", accountId, entry);
        }
        SendState(player);
    }
}

// exported: is `entry` on this account's tracker list? (sibling systems may consult this)
bool LoomItemTracker_IsTracked(uint32 accountId, uint32 entry)
{
    if (!g_enabled || !accountId || !entry) return false;
    auto it = g_tracked.find(accountId);
    if (it == g_tracked.end()) return false;   // not loaded for this account -> treat as not tracked
    return it->second.count(entry) != 0;
}

class LoomItemTrackerPlayerScript : public PlayerScript
{
public:
    LoomItemTrackerPlayerScript() : PlayerScript("LoomItemTrackerPlayerScript") {}

    // preload the account's tracked set on login so the on-loot alert fires even if the player
    // never opens the panel this session (the loot path only consults the in-memory cache).
    void OnPlayerLogin(Player* player) override
    {
        if (g_enabled && player) Tracked(AccountOf(player));
    }

    void OnPlayerLootItem(Player* player, Item* item, uint32 count, ObjectGuid /*lootguid*/) override
    {
        if (!g_enabled || !player || !item) return;
        uint32 accountId = AccountOf(player);
        if (!accountId) return;
        // only consult the in-memory set (loaded when the panel is opened) to stay loot-path-cheap
        auto it = g_tracked.find(accountId);
        if (it == g_tracked.end()) return;
        ItemTemplate const* p = item->GetTemplate();
        if (!p || !it->second.count(p->ItemId)) return;
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff33ff99[Tracker]|r tracked item dropped: |cffffd24a%ux %s|r!", count, p->Name1.c_str());
        player->PlayDirectSound(8959 /*RaidWarning*/, player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player) { uint32 a = AccountOf(player); g_tracked.erase(a); g_loaded.erase(a); }
    }
};

class LoomItemTrackerWorldScript : public WorldScript
{
public:
    LoomItemTrackerWorldScript() : WorldScript("LoomItemTrackerWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.ItemTracker.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: item tracker {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled) return;

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_tracker` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`item_entry` INT UNSIGNED NOT NULL,"
            "PRIMARY KEY (`account_id`,`item_entry`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        Loom::RegisterHandler(Loom::CS::REQUEST_TRACKER_STATE, OnState);
        Loom::RegisterHandler(Loom::CS::REQUEST_TRACKER_SET,   OnSet);
    }
};

void AddSC_loom_item_tracker()
{
    new LoomItemTrackerPlayerScript();
    new LoomItemTrackerWorldScript();
}
