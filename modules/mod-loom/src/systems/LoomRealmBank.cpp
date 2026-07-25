/*
 * mod-loom — LoomRealmBank.cpp   (see LoomRealmBank.h)
 *
 * R2-15 account-wide Realm Bank. The account-keyed twin of LoomVoidStorage:
 * identical wire framing and identical retrieve-only semantics, but rows live
 * in characters.account_loom_realm_bank keyed by account_id, so all characters
 * on one account share the same 5 Realm tabs. The same voidStorage client
 * renders it (the client splits its 10 tabs into 5 Personal + 5 Realm and
 * routes Realm tabs onto these CS 53-55 opcodes).
 *
 * Wire formats (must match voidStorage_service.lua / voidStorage.lua exactly):
 *   CS 53  REQUEST_SET_USING_REALM_BANK_TAB   "<tab>"  1-based open tab, "0" = closed.
 *          Session-only flag (keyed by GUID, never persisted); CS 54 resolves
 *          slots against it. The client never requests tab 1 itself, so the
 *          server pushes SS 105 on every open/switch.
 *   CS 54  REQUEST_RETRIEVE_REALM_BANK_ITEM   "<slot>" 0-based LIST POSITION inside
 *          the currently open tab (stable order = ORDER BY slot). On success the
 *          item goes to bags and the row is deleted; SS 105 is re-sent either way
 *          (failure re-send reverts the client's optimistic local removal).
 *   CS 55  REQUEST_RETRIEVE_REALM_BANK_TAB    "<tab>"  1-based content request;
 *          reply is SS 105 for that tab.
 *   SS 105 SEND_CONTENT_REALM_BANK            "<tab>;<entry>;<count>;<entry>;<count>;..."
 *          densely packed in slot order; the tab token must be >= 1. A tab with no
 *          items is sent as just "<tab>" (zero pairs). Same format as SS 100.
 *   SS 106 SEND_REALM_BANK_RETRIEVE_RESULT    "1" | "0,<reason>"  (status toast).
 *   SS 107 SEND_REALM_BANK_DEPOSIT_RESULT     "1,<entry>,<count>,<tab>,<slot>" |
 *          "0,<reason>"  (echoed by `.realmbank add`).
 *
 *   CS 2033 REQUEST_WARBAND_BANK_DEPOSIT (Warbands Phase 1, 2026-07-02)
 *          "item,<entry>,<amt>" — player-facing deposit, added because v1 had
 *          none. Deposits into the currently-open tab (CS 53), pulling the item
 *          from the player's bags. Replies SS 107 (success/failure) + SS 105
 *          (resync), same shape as `.realmbank add`; failures also echo
 *          SS 2040 (SEND_WARBAND_RESULT) so the new Warbands panel's shared
 *          toast handler catches pre-item-lookup failures too.
 *
 * The session open-tab flag is keyed by GUID (session-local, like void storage),
 * but every DB row is resolved by ACCOUNT id — two characters on one account
 * therefore see the same vault yet keep independent open-tab state.
 */
#include "LoomRealmBank.h"
#include "LoomWarbands.h"   // LoomWarbands_TabsUnlocked() — Warbands Phase 1 tab-purchase gate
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
    bool   g_enabled      = true;
    uint32 g_slotsPerTab  = 72;          // Loom.RealmBank.SlotsPerTab

    constexpr uint32 MAX_TABS          = 5;    // 5 Realm tabs (the client's other 5 are Personal)
    constexpr uint32 HARD_SLOT_CAP     = 72;   // 9x8 grid — the client never renders more

    uint32 SlotsPerTab()
    {
        return (g_slotsPerTab > 0 && g_slotsPerTab <= HARD_SLOT_CAP) ? g_slotsPerTab : HARD_SLOT_CAP;
    }

    // ── per-session state: guid -> currently open Realm tab (0 = closed) ──────────
    // CS 54 carries no tab index; it is resolved against this flag. Keyed by GUID
    // (session-local) so two characters on one account keep independent open tabs
    // even though they share the underlying account-keyed rows. Never persisted.
    std::unordered_map<uint32, uint32> g_realmBankOpenTab;

    uint32 CurrentTab(uint32 guid)
    {
        auto it = g_realmBankOpenTab.find(guid);
        return it == g_realmBankOpenTab.end() ? 0 : it->second;
    }

    // Resolve the owning account for a player (the vault key). 0 if unavailable.
    uint32 AccountOf(Player* player)
    {
        return (player && player->GetSession()) ? player->GetSession()->GetAccountId() : 0;
    }

    // ── vault rows ──────────────────────────────────────────────────────────────
    struct VaultItem
    {
        uint32 slot  = 0;
        uint32 entry = 0;
        uint32 count = 1;
    };

    // Stable order is load-bearing: SS 105 addresses items purely by list
    // position, and CS 54 retrieves by that same position.
    std::vector<VaultItem> LoadTab(uint32 accountId, uint32 tab)
    {
        std::vector<VaultItem> items;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT slot, item_entry, count FROM account_loom_realm_bank "
                "WHERE account_id = {} AND tab = {} ORDER BY slot", accountId, tab))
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

    // ── outbound push: full-tab snapshot (the primary realm-bank reply) ─────────
    void SendTab(Player* player, uint32 tab)
    {
        if (!player || tab < 1 || tab > MAX_TABS)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        std::string body = std::to_string(tab);
        for (VaultItem const& v : LoadTab(accountId, tab))
            body += ";" + std::to_string(v.entry) + ";" + std::to_string(v.count);
        Loom::Send(player, Loom::SS::SEND_CONTENT_REALM_BANK, body);
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────

    // CS 53 "<tab>" — set the session open-tab flag (keyed by guid). Sent on every
    // tab switch (before any CS 55) and with "0" on frame hide/ESC. The client
    // never asks for tab 1 itself, so we proactively push the opened tab's
    // contents on every open/switch.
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
            g_realmBankOpenTab.erase(guid);
            return;
        }
        // Warbands Phase 1 gate: reject opening a tab beyond what's purchased.
        // OnRetrieveItem resolves purely off the session's open-tab flag, so
        // blocking it from ever being SET to a locked tab is sufficient to gate
        // retrieval too — no separate check needed there.
        if (tab > LoomWarbands_TabsUnlocked(AccountOf(player)))
        {
            Loom::Send(player, Loom::SS::SEND_WARBAND_RESULT, "0,That Realm Bank tab hasn't been unlocked yet.");
            return;
        }
        g_realmBankOpenTab[guid] = tab;
        SendTab(player, tab);
    }

    // CS 54 "<slot>" — retrieve by 0-based list position within the open tab.
    // The client optimistically nils the slot locally, so the server re-sends
    // SS 105 after EVERY outcome: success re-packs indices, failure reverts. An
    // SS 106 status line accompanies each failure so the player sees why.
    void OnRetrieveItem(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 tab  = CurrentTab(guid);
        if (!tab)
            return;   // no open tab this session — CS 54 is meaningless

        uint32 index = uint32(strtoul(body.c_str(), nullptr, 10));
        std::vector<VaultItem> items = LoadTab(accountId, tab);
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
                "DELETE FROM account_loom_realm_bank WHERE account_id = {} AND tab = {} AND slot = {}",
                accountId, tab, v.slot);
            Loom::Send(player, Loom::SS::SEND_REALM_BANK_RETRIEVE_RESULT, "0,Item no longer exists");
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
            Loom::Send(player, Loom::SS::SEND_REALM_BANK_RETRIEVE_RESULT, "0,Not enough free bag space");
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Realm Bank]|r Not enough free bag space to retrieve that item.");
            SendTab(player, tab);   // revert the client's optimistic removal
            return;
        }

        if (!player->AddItem(v.entry, count))
        {
            Loom::Send(player, Loom::SS::SEND_REALM_BANK_RETRIEVE_RESULT, "0,Could not add item to bags");
            SendTab(player, tab);
            return;
        }

        // DirectExecute (not async Execute): the delete must commit before
        // SendTab's synchronous SELECT, and before the next CS 54 can run — an
        // async delete leaves a window where the row is still visible and the
        // same index can be retrieved twice (item dupe). This matters even more
        // here than for void storage: a second character on the SAME account
        // could be browsing the same tab concurrently.
        CharacterDatabase.DirectExecute(
            "DELETE FROM account_loom_realm_bank WHERE account_id = {} AND tab = {} AND slot = {}",
            accountId, tab, v.slot);
        Loom::Send(player, Loom::SS::SEND_REALM_BANK_RETRIEVE_RESULT, "1");
        SendTab(player, tab);
    }

    // CS 55 "<tab>" — content request ("send me the contents of Realm tab N",
    // 1-based); the reply is SS 105 for that tab.
    void OnRetrieveTab(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 tab = uint32(strtoul(body.c_str(), nullptr, 10));
        if (tab < 1 || tab > MAX_TABS)
            return;
        if (tab > LoomWarbands_TabsUnlocked(AccountOf(player)))
            return;   // silently ignore — CS 55 has no dedicated failure reply
        SendTab(player, tab);
    }

    // CS 2033 (Warbands Phase 1) "item,<entry>,<amt>" — player-facing deposit,
    // added for the Warband Bank UI. v1 had no deposit path at all (see the file
    // header); this reuses the exact same free-slot logic as `.realmbank add`
    // below, but pulls the item out of the player's own bags instead of
    // conjuring it. Deposits into whichever tab the player currently has open
    // (CS 53); if none is open, defaults to tab 1 — same fallback as the GM
    // command.
    void OnDeposit(Player* player, std::string const& body)
    {
        if (!player)
            return;
        if (body.rfind("item,", 0) != 0)
            return;

        char* end = nullptr;
        uint32 entry = uint32(strtoul(body.c_str() + 5, &end, 10));
        uint32 amt   = (end && *end == ',') ? uint32(strtoul(end + 1, nullptr, 10)) : 0;

        ItemTemplate const* proto = entry ? sObjectMgr->GetItemTemplate(entry) : nullptr;
        if (!proto)
        {
            Loom::Send(player, Loom::SS::SEND_WARBAND_RESULT, "0,Unknown item.");
            return;
        }

        uint32 have = player->GetItemCount(entry, false);
        uint32 take = amt ? std::min(amt, have) : have;
        if (!take)
        {
            Loom::Send(player, Loom::SS::SEND_WARBAND_RESULT, "0,You don't have that item.");
            return;
        }

        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 tab  = CurrentTab(guid);
        if (tab < 1 || tab > MAX_TABS)
            tab = 1;
        if (tab > LoomWarbands_TabsUnlocked(accountId))
        {
            Loom::Send(player, Loom::SS::SEND_WARBAND_RESULT, "0,That Realm Bank tab hasn't been unlocked yet.");
            return;
        }

        uint32 const slots = SlotsPerTab();
        std::vector<bool> used(slots, false);
        for (VaultItem const& v : LoadTab(accountId, tab))
            if (v.slot < slots)
                used[v.slot] = true;
        int32 freeSlot = -1;
        for (uint32 s = 0; s < slots; ++s)
            if (!used[s])
            {
                freeSlot = int32(s);
                break;
            }
        if (freeSlot < 0)
        {
            Loom::Send(player, Loom::SS::SEND_WARBAND_RESULT, "0,Realm Bank tab is full.");
            return;
        }

        // Destroy from bags first — if this fails partway the deposit simply
        // doesn't happen (DestroyItemCount is all-or-nothing for a valid count).
        player->DestroyItemCount(entry, take, true);

        // DirectExecute so the row is committed before SendTab's synchronous SELECT.
        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_realm_bank (account_id, tab, slot, item_entry, count) "
            "VALUES ({}, {}, {}, {}, {})",
            accountId, tab, uint32(freeSlot), entry, take);

        Loom::Send(player, Loom::SS::SEND_REALM_BANK_DEPOSIT_RESULT,
                   "1," + std::to_string(entry) + "," + std::to_string(take) + "," +
                   std::to_string(tab) + "," + std::to_string(uint32(freeSlot)));
        SendTab(player, tab);
    }

    // ── `.realmbank add <itemId> <count>` (SEC_GAMEMASTER) — testing deposit ────
    // v1 has no player deposit path at all (no client opcode exists); this is the
    // only way items enter the bank. Targets the GM's open Realm tab, else tab 1.
    bool HandleRealmBankAdd(ChatHandler* handler, char const* args)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        if (!g_enabled)
        {
            handler->PSendSysMessage("|cffff4444[Realm Bank]|r Realm bank is disabled on this realm.");
            return true;
        }
        if (!args || !*args)
        {
            handler->PSendSysMessage("Usage: .realmbank add <itemId> <count>");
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
            handler->PSendSysMessage("|cffff4444[Realm Bank]|r Unknown item id {}.", itemId);
            return true;
        }

        uint32 accountId = AccountOf(p);
        if (!accountId)
            return false;
        uint32 guid = p->GetGUID().GetCounter();
        uint32 tab  = CurrentTab(guid);
        if (tab < 1 || tab > MAX_TABS)
            tab = 1;

        // First free slot 0..(slots-1) in the target tab.
        uint32 const slots = SlotsPerTab();
        std::vector<bool> used(slots, false);
        for (VaultItem const& v : LoadTab(accountId, tab))
            if (v.slot < slots)
                used[v.slot] = true;
        int32 freeSlot = -1;
        for (uint32 s = 0; s < slots; ++s)
            if (!used[s])
            {
                freeSlot = int32(s);
                break;
            }
        if (freeSlot < 0)
        {
            Loom::Send(p, Loom::SS::SEND_REALM_BANK_DEPOSIT_RESULT, "0,Tab is full");
            handler->PSendSysMessage("|cffff4444[Realm Bank]|r Tab {} is full ({} slots).", tab, slots);
            return true;
        }

        // DirectExecute so the row is committed before SendTab's synchronous SELECT.
        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_realm_bank (account_id, tab, slot, item_entry, count) "
            "VALUES ({}, {}, {}, {}, {})",
            accountId, tab, uint32(freeSlot), itemId, count);

        Loom::Send(p, Loom::SS::SEND_REALM_BANK_DEPOSIT_RESULT,
                   "1," + std::to_string(itemId) + "," + std::to_string(count) + "," +
                   std::to_string(tab) + "," + std::to_string(uint32(freeSlot)));
        handler->PSendSysMessage("|cff33ff99[Realm Bank]|r Added item {} x{} to Realm tab {} slot {}.",
                                 itemId, count, tab, uint32(freeSlot));
        SendTab(p, tab);   // live refresh if the frame is open
        return true;
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomRealmBankPlayerScript : public PlayerScript
{
public:
    LoomRealmBankPlayerScript() : PlayerScript("LoomRealmBankPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!player)
            return;
        g_realmBankOpenTab.erase(player->GetGUID().GetCounter());   // session flag starts closed
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        g_realmBankOpenTab.erase(player->GetGUID().GetCounter());
    }
};

class LoomRealmBankCommandScript : public CommandScript
{
public:
    LoomRealmBankCommandScript() : CommandScript("LoomRealmBankCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable realmBankTable =
        {
            { "add", HandleRealmBankAdd, SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "realmbank", realmBankTable },
        };
        return commandTable;
    }
};

class LoomRealmBankWorldScript : public WorldScript
{
public:
    LoomRealmBankWorldScript() : WorldScript("LoomRealmBankWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.RealmBank.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_slotsPerTab = sConfigMgr->GetOption<uint32>("Loom.RealmBank.SlotsPerTab", 72);
        LOG_INFO("module", "mod-loom: realm bank {} ({} tabs).",
                 g_enabled ? "ENABLED" : "DISABLED", MAX_TABS);
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_SET_USING_REALM_BANK_TAB, OnSetUsing);
        Loom::RegisterHandler(Loom::CS::REQUEST_RETRIEVE_REALM_BANK_ITEM, OnRetrieveItem);
        Loom::RegisterHandler(Loom::CS::REQUEST_RETRIEVE_REALM_BANK_TAB,  OnRetrieveTab);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_BANK_DEPOSIT,     OnDeposit);
    }
};

void AddSC_loom_realm_bank()
{
    new LoomRealmBankPlayerScript();
    new LoomRealmBankCommandScript();
    new LoomRealmBankWorldScript();
}
