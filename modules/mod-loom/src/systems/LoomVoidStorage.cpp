/*
 * mod-loom — LoomVoidStorage.cpp   (see LoomVoidStorage.h)
 *
 * The Ebonhold void-storage backend. Owns the per-character vault rows
 * (characters.loom_void_storage), the per-session open-tab flag, retrieval
 * into bags, and the `.void add` GM deposit command (v1 is retrieve-only —
 * the client has no deposit opcode).
 *
 * Wire formats (must match voidStorage_service.lua / voidStorage.lua exactly):
 *   CS 50  REQUEST_SET_USING_VOID_STORAGE     "<tab>"  1-based open tab, "0" = closed.
 *          Session-only flag; CS 51 resolves slots against it. The client never
 *          requests tab 1 itself, so the server pushes SS 100 on every open/switch.
 *   CS 51  REQUEST_RETRIEVE_VOID_STORAGE_ITEM "<slot>" 0-based LIST POSITION inside
 *          the currently open tab (stable order = ORDER BY slot). On success the
 *          item goes to bags and the row is deleted; SS 100 is re-sent either way
 *          (failure re-send reverts the client's optimistic local removal).
 *   CS 52  REQUEST_RETRIEVE_ITEMS_FROM_TAB    "<tab>"  1-based content request;
 *          reply is SS 100 for that tab (despite the opcode's name).
 *   SS 100 SEND_CONTENT_VOID_STORAGE          "<tab>;<entry>;<count>;<entry>;<count>;..."
 *          densely packed in slot order; the tab token must be >= 1. A tab with no
 *          items is sent as just "<tab>" (zero pairs). Large tabs exceed 240 chars
 *          and ride LoomComm's chunked wire automatically.
 */
#include "LoomVoidStorage.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <cstdlib>
#include <string>
#include <unordered_map>
#include <vector>

using namespace Acore::ChatCommands;

namespace
{
    bool g_enabled = true;

    constexpr uint32 MAX_TABS          = 10;   // VoidStorageFrame.maxTabs (voidStorage.lua:93)
    constexpr uint32 MAX_SLOTS_PER_TAB = 72;   // 9x8 grid (voidStorage.lua:94,179)

    // ── per-session state: guid -> currently open tab (0 = closed) ────────────
    // CS 51 carries no tab index; it is resolved against this flag. Never persisted.
    std::unordered_map<uint32, uint32> g_openTab;

    uint32 CurrentTab(uint32 guid)
    {
        auto it = g_openTab.find(guid);
        return it == g_openTab.end() ? 0 : it->second;
    }

    // ── vault rows ──────────────────────────────────────────────────────────────
    struct VaultItem
    {
        uint32 slot  = 0;
        uint32 entry = 0;
        uint32 count = 1;
    };

    // Stable order is load-bearing: SS 100 addresses items purely by list
    // position, and CS 51 retrieves by that same position.
    std::vector<VaultItem> LoadTab(uint32 guid, uint32 tab)
    {
        std::vector<VaultItem> items;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT slot, item_entry, count FROM loom_void_storage "
                "WHERE guid = {} AND tab = {} ORDER BY slot", guid, tab))
        {
            do
            {
                Field* f = r->Fetch();
                VaultItem v;
                v.slot  = f[0].Get<uint16>();
                v.entry = f[1].Get<uint32>();
                v.count = f[2].Get<uint32>();
                items.push_back(v);
            } while (r->NextRow());
        }
        return items;
    }

    // ── outbound push: full-tab snapshot (the only void-storage reply) ──────────
    void SendTab(Player* player, uint32 tab)
    {
        if (!player || tab < 1 || tab > MAX_TABS)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        std::string body = std::to_string(tab);
        for (VaultItem const& v : LoadTab(guid, tab))
            body += ";" + std::to_string(v.entry) + ";" + std::to_string(v.count);
        Loom::Send(player, Loom::SS::SEND_CONTENT_VOID_STORAGE, body);
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────

    // CS 50 "<tab>" — set the session open-tab flag. Sent on every tab switch
    // (before any CS 52) and with "0" on frame hide/ESC. The client never asks
    // for tab 1 itself (the initial request lives in commented-out code), so we
    // proactively push the freshly opened tab's contents on every open/switch.
    void OnSetUsing(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 tab = uint32(strtoul(body.c_str(), nullptr, 10));
        if (tab > MAX_TABS)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        if (tab == 0)
        {
            g_openTab.erase(guid);
            return;
        }
        g_openTab[guid] = tab;
        SendTab(player, tab);
    }

    // CS 51 "<slot>" — retrieve by 0-based list position within the open tab.
    // The client optimistically nils the slot locally, so the server re-sends
    // SS 100 after EVERY outcome: success re-packs indices, failure reverts.
    void OnRetrieveItem(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 tab  = CurrentTab(guid);
        if (!tab)
            return;   // no open tab this session — CS 51 is meaningless

        uint32 index = uint32(strtoul(body.c_str(), nullptr, 10));
        std::vector<VaultItem> items = LoadTab(guid, tab);
        if (index >= items.size())
        {
            SendTab(player, tab);   // stale index — resync the client
            return;
        }

        VaultItem const& v = items[index];
        if (!sObjectMgr->GetItemTemplate(v.entry))
        {
            // Orphaned row (item removed from the realm) — drop it and resync.
            // DirectExecute: the delete must commit before SendTab's synchronous SELECT.
            CharacterDatabase.DirectExecute(
                "DELETE FROM loom_void_storage WHERE guid = {} AND tab = {} AND slot = {}",
                guid, tab, v.slot);
            SendTab(player, tab);
            return;
        }

        uint32 count = v.count ? v.count : 1;

        // Require room for the FULL count up front — Player::AddItem stores a
        // partial stack and still returns true, which would lose the remainder
        // when we delete the row. The client's own bag-space pre-check is racy.
        ItemPosCountVec dest;
        if (player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, v.entry, count) != EQUIP_ERR_OK)
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Void Storage]|r Not enough free bag space to retrieve that item.");
            SendTab(player, tab);   // revert the client's optimistic removal
            return;
        }

        if (!player->AddItem(v.entry, count))
        {
            SendTab(player, tab);
            return;
        }

        // DirectExecute (not async Execute): the delete must commit before
        // SendTab's synchronous SELECT, and before the next CS 51 can run —
        // an async delete leaves a window where the row is still visible and
        // the same index can be retrieved twice (item dupe).
        CharacterDatabase.DirectExecute(
            "DELETE FROM loom_void_storage WHERE guid = {} AND tab = {} AND slot = {}",
            guid, tab, v.slot);
        SendTab(player, tab);
    }

    // CS 52 "<tab>" — despite the name this is a CONTENT REQUEST ("send me the
    // contents of tab N", 1-based); the reply is SS 100 for that tab.
    void OnRetrieveTab(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 tab = uint32(strtoul(body.c_str(), nullptr, 10));
        if (tab < 1 || tab > MAX_TABS)
            return;
        SendTab(player, tab);
    }

    // ── `.void add <itemId> <count>` (SEC_GAMEMASTER) — testing deposit ────────
    // v1 has no player deposit path at all (no client opcode exists); this is the
    // only way items enter the vault. Targets the GM's open tab, else tab 1.
    bool HandleVoidAdd(ChatHandler* handler, char const* args)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        if (!g_enabled)
        {
            handler->PSendSysMessage("|cffff4444[Void Storage]|r Void storage is disabled on this realm.");
            return true;
        }
        if (!args || !*args)
        {
            handler->PSendSysMessage("Usage: .void add <itemId> <count>");
            return true;
        }

        char* end = nullptr;
        uint32 itemId = uint32(strtoul(args, &end, 10));
        uint32 count  = (end && *end) ? uint32(strtoul(end, nullptr, 10)) : 1;
        if (!count)
            count = 1;
        if (count > 1000000)
            count = 1000000;

        if (!itemId || !sObjectMgr->GetItemTemplate(itemId))
        {
            handler->PSendSysMessage("|cffff4444[Void Storage]|r Unknown item id {}.", itemId);
            return true;
        }

        uint32 guid = p->GetGUID().GetCounter();
        uint32 tab  = CurrentTab(guid);
        if (tab < 1 || tab > MAX_TABS)
            tab = 1;

        // First free slot 0..71 in the target tab.
        bool used[MAX_SLOTS_PER_TAB] = {};
        for (VaultItem const& v : LoadTab(guid, tab))
            if (v.slot < MAX_SLOTS_PER_TAB)
                used[v.slot] = true;
        int32 freeSlot = -1;
        for (uint32 s = 0; s < MAX_SLOTS_PER_TAB; ++s)
            if (!used[s])
            {
                freeSlot = int32(s);
                break;
            }
        if (freeSlot < 0)
        {
            handler->PSendSysMessage("|cffff4444[Void Storage]|r Tab {} is full ({} slots).",
                                     tab, MAX_SLOTS_PER_TAB);
            return true;
        }

        // DirectExecute so the row is committed before SendTab's synchronous SELECT.
        CharacterDatabase.DirectExecute(
            "INSERT INTO loom_void_storage (guid, tab, slot, item_entry, count) VALUES ({}, {}, {}, {}, {})",
            guid, tab, uint32(freeSlot), itemId, count);

        handler->PSendSysMessage("|cff33ff99[Void Storage]|r Added item {} x{} to tab {} slot {}.",
                                 itemId, count, tab, uint32(freeSlot));
        SendTab(p, tab);   // live refresh if the frame is open
        return true;
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomVoidStoragePlayerScript : public PlayerScript
{
public:
    LoomVoidStoragePlayerScript() : PlayerScript("LoomVoidStoragePlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!player)
            return;
        g_openTab.erase(player->GetGUID().GetCounter());   // defensive: session flag starts closed
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        g_openTab.erase(player->GetGUID().GetCounter());
    }
};

class LoomVoidStorageCommandScript : public CommandScript
{
public:
    LoomVoidStorageCommandScript() : CommandScript("LoomVoidStorageCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable voidTable =
        {
            { "add", HandleVoidAdd, SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "void", voidTable },
        };
        return commandTable;
    }
};

class LoomVoidStorageWorldScript : public WorldScript
{
public:
    LoomVoidStorageWorldScript() : WorldScript("LoomVoidStorageWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.VoidStorage.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: void storage {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_SET_USING_VOID_STORAGE,     OnSetUsing);
        Loom::RegisterHandler(Loom::CS::REQUEST_RETRIEVE_VOID_STORAGE_ITEM, OnRetrieveItem);
        Loom::RegisterHandler(Loom::CS::REQUEST_RETRIEVE_ITEMS_FROM_TAB,    OnRetrieveTab);
    }
};

void AddSC_loom_voidstorage()
{
    new LoomVoidStoragePlayerScript();
    new LoomVoidStorageCommandScript();
    new LoomVoidStorageWorldScript();
}
