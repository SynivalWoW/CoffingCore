/*
 * mod-loom — LoomWarboundItems.cpp   (see LoomWarboundItems.h)
 *
 * Warbands Phase 5: Warbound Until Equipped.
 *
 * Catalog: mod_loom_warbound_items (world DB, content-authored, empty by
 * default). An item_entry present here is Warbound-eligible; the flag is
 * derived from the catalog on every check, never stored on the item instance
 * — which is what makes the bank round-trip (withdraw -> re-deposit before
 * equipping) safe by construction (see the file-level exploit-proofing notes
 * below).
 *
 * Storage while unbound and account-wide: account_loom_warband_instanced
 * (characters DB) — a SEPARATE table from Realm Bank, because Realm Bank's
 * VaultItem is entry+count only and would silently strip enchant/gem/
 * random-prop/durability data. This table carries all of it.
 *
 * Wire:
 *   CS 2034 REQUEST_WARBOUND_STATE    ""              -> SS 2041
 *   CS 2035 REQUEST_WARBOUND_DEPOSIT  "item,<entry>"   -> SS 2040 + SS 2041 resync
 *   CS 2036 REQUEST_WARBOUND_WITHDRAW "<slot>"         -> SS 2040 + SS 2041 resync
 *   CS 2037 REQUEST_WARBOUND_CATALOG  ""               -> SS 2042 (also pushed unprompted at login)
 *   SS 2041 SEND_WARBOUND_STATE    "<slot>,<entry>,<enchant>,<gem1>,<gem2>,<gem3>,<randomProp>,<durability>;..."
 *   SS 2042 SEND_WARBOUND_CATALOG  "<entry>;<entry>;..." — every Warbound-eligible entry, for
 *           the client tooltip hook (CoffingQuest_Warbands.lua) to do a pure local lookup.
 *   SS 2040 SEND_WARBAND_RESULT    "1,<msg>" | "0,<msg>"  (shared Warbands toast)
 *
 * VISUAL DISTINCTION (2026-07-03, user decision: "create a new rarity and bind
 * type to match Warbound from retail"): deliberately NOT a new core item-
 * quality/bind-type enum value — those are small fixed values compiled into
 * BOTH the client and server; a genuinely new value needs both recompiled and
 * risks breaking tooltip rendering project-wide (not just for Warbound items)
 * if the stock client's hardcoded quality-color/bind-string tables don't have
 * a slot for it. This codebase already made the identical call for the
 * "forged" loot tiers (mod-loom-loot's mod_loom_loot.cpp) after a fake-DBC-id
 * approach caused phantom stat lines on the client — pure Lua tooltip
 * name-recolor + an added text line, no core touch. Reused verbatim here.
 * EXPLOIT-PROOFING (per COFFINGQUEST_WARBANDS_PLAN.md §3.2.3):
 *
 * 1. Preview-then-cancel-then-trade loophole: N/A on 3.3.5 — there is no live
 *    "dressing room equip" that calls the bind path; OnPlayerEquip firing IS
 *    the bind trigger, so there is no separate soft-equip state to exploit.
 *    Applying a permanent enchant/gem to an unbound Warbound item in BAGS does
 *    not call OnPlayerEquip (that hook only fires on actual equip), so it
 *    correctly does not bind the item early.
 *
 * 2. Cross-character movement path: OnPlayerCanSetTradeItem rejects a Warbound-
 *    flagged, still-unbound item from entering ANY trade window unless the
 *    trade partner is a verified same-account character (session account id
 *    compare). Deposit/withdraw between the instanced store and bags are the
 *    only sanctioned movement paths for the unbound state.
 *
 * 3. Double-store bug: the Warbound flag is looked up from the catalog by
 *    item_entry on every check (IsWarbound()), never cached on the item
 *    instance or the storage row. A withdraw-then-redeposit round trip cannot
 *    lose or forge the flag — it's recomputed from the entry every time.
 */
#include "LoomWarboundItems.h"
#include "LoomComm.h"
#include "Bag.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "DBCStores.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "TradeData.h"
#include "World.h"
#include <cstdlib>
#include <string>
#include <unordered_set>
#include <vector>

namespace
{
    bool g_enabled = true;

    // item_entry -> Warbound-eligible. Loaded from mod_loom_warbound_items at
    // startup; empty by default (seeding the curated set is a content task,
    // separate from this engine — see the plan).
    std::unordered_set<uint32> g_warboundEntries;

    constexpr uint32 MAX_STORED = 200;   // generous flat cap; not a UI grid, just a sanity bound

    bool IsWarbound(uint32 entry)
    {
        return g_warboundEntries.find(entry) != g_warboundEntries.end();
    }

    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    // Warbands achievements (2026-07-03) — see LoomWarbands.cpp's GrantAchievement
    // for the full rationale (direct-grant, AC's own HasAchieved() dedupes).
    void GrantAchievement(Player* player, uint32 achievementId)
    {
        if (!player)
            return;
        if (AchievementEntry const* ach = sAchievementStore.LookupEntry(achievementId))
            player->CompletedAchievement(ach);
    }

    void Result(Player* player, bool ok, std::string const& msg)
    {
        Loom::Send(player, Loom::SS::SEND_WARBAND_RESULT, (ok ? "1," : "0,") + msg);
    }

    struct StoredItem
    {
        uint32 slot = 0;
        uint32 entry = 0;
        uint32 enchant = 0;
        uint32 gem1 = 0, gem2 = 0, gem3 = 0;
        int32  randomProp = 0;
        uint32 durability = 0;
    };

    std::vector<StoredItem> LoadStored(uint32 accountId)
    {
        std::vector<StoredItem> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT slot, item_entry, enchant_id, gem1, gem2, gem3, random_prop, durability "
                "FROM account_loom_warband_instanced WHERE account_id = {} ORDER BY slot", accountId))
        {
            do
            {
                Field* f = r->Fetch();
                StoredItem s;
                s.slot       = f[0].Get<uint32>();
                s.entry      = f[1].Get<uint32>();
                s.enchant    = f[2].Get<uint32>();
                s.gem1       = f[3].Get<uint32>();
                s.gem2       = f[4].Get<uint32>();
                s.gem3       = f[5].Get<uint32>();
                s.randomProp = f[6].Get<int32>();
                s.durability = f[7].Get<uint32>();
                out.push_back(s);
            } while (r->NextRow());
        }
        return out;
    }

    void SendState(Player* player)
    {
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        std::string body;
        for (StoredItem const& s : LoadStored(accountId))
        {
            if (!body.empty())
                body += ";";
            body += std::to_string(s.slot) + "," + std::to_string(s.entry) + "," +
                    std::to_string(s.enchant) + "," + std::to_string(s.gem1) + "," +
                    std::to_string(s.gem2) + "," + std::to_string(s.gem3) + "," +
                    std::to_string(s.randomProp) + "," + std::to_string(s.durability);
        }
        Loom::Send(player, Loom::SS::SEND_WARBOUND_STATE, body);
    }

    // Find the first bag/backpack item matching `entry`. Returns nullptr if none.
    // Deliberately position-addressed (not DestroyItemCount(entry,...)) so the
    // exact instance we read enchant/gem/durability data from is the exact
    // instance destroyed — matters if a player somehow holds two of the entry
    // (unsupported/rare, but this keeps deposit correct even then).
    Item* FindInBags(Player* p, uint32 entry)
    {
        for (uint8 i = INVENTORY_SLOT_ITEM_START; i < INVENTORY_SLOT_ITEM_END; ++i)
            if (Item* it = p->GetItemByPos(INVENTORY_SLOT_BAG_0, i))
                if (it->GetEntry() == entry)
                    return it;
        for (uint8 b = INVENTORY_SLOT_BAG_START; b < INVENTORY_SLOT_BAG_END; ++b)
            if (Bag* bag = p->GetBagByPos(b))
                for (uint32 s = 0; s < bag->GetBagSize(); ++s)
                    if (Item* it = bag->GetItemByPos(uint8(s)))
                        if (it->GetEntry() == entry)
                            return it;
        return nullptr;
    }

    // Full catalog push (2026-07-03) — every Warbound-eligible entry, so the
    // client tooltip hook can do a pure local lookup (no per-tooltip round
    // trip). Pushed once at login; CS 2037 lets the client re-sync on demand.
    void SendCatalog(Player* player)
    {
        if (!player)
            return;
        std::string body;
        for (uint32 entry : g_warboundEntries)
        {
            if (!body.empty())
                body += ";";
            body += std::to_string(entry);
        }
        Loom::Send(player, Loom::SS::SEND_WARBOUND_CATALOG, body);
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────

    void OnState(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendState(player);
    }

    void OnCatalogRequest(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendCatalog(player);
    }

    // CS 2035 "item,<entry>" — deposit an unbound Warbound item from bags into
    // the account-wide instanced store.
    void OnDeposit(Player* player, std::string const& body)
    {
        if (!player)
            return;
        if (body.rfind("item,", 0) != 0)
            return;
        uint32 entry = uint32(strtoul(body.c_str() + 5, nullptr, 10));
        if (!entry || !IsWarbound(entry))
        {
            Result(player, false, "That item isn't Warbound.");
            return;
        }

        Item* item = FindInBags(player, entry);
        if (!item)
        {
            Result(player, false, "You don't have that item.");
            return;
        }
        // Already bound (equipped once, or otherwise locked to this character)
        // -> no longer eligible for the account-wide pool. This is the item's
        // OWN bind state, not the catalog flag — an already-soulbound Warbound
        // item is now just a normal personal item.
        if (item->IsSoulBound())
        {
            Result(player, false, "That item is already bound to this character.");
            return;
        }

        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        uint32 count = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COUNT(*) FROM account_loom_warband_instanced WHERE account_id = {}", accountId))
            count = r->Fetch()[0].Get<uint32>();
        if (count >= MAX_STORED)
        {
            Result(player, false, "Warbound storage is full.");
            return;
        }

        uint32 enchant    = item->GetEnchantmentId(PERM_ENCHANTMENT_SLOT);
        uint32 gem1       = item->GetEnchantmentId(SOCK_ENCHANTMENT_SLOT);
        uint32 gem2       = item->GetEnchantmentId(SOCK_ENCHANTMENT_SLOT_2);
        uint32 gem3       = item->GetEnchantmentId(SOCK_ENCHANTMENT_SLOT_3);
        int32  randomProp = item->GetItemRandomPropertyId();
        uint32 durability = item->GetUInt32Value(ITEM_FIELD_DURABILITY);
        uint8  bag = item->GetBagSlot(), slot = item->GetSlot();

        // Destroy from bags FIRST — if the DirectExecute below somehow fails,
        // the failure mode is "item vanished, recoverable via GM restore" (same
        // class of tradeoff as the gold-withdraw ordering in LoomWarbands.cpp),
        // not a duplicate.
        player->DestroyItem(bag, slot, true);

        uint32 freeSlot = 0;
        {
            std::vector<bool> used;
            for (StoredItem const& s : LoadStored(accountId))
            {
                if (s.slot >= used.size())
                    used.resize(s.slot + 1, false);
                used[s.slot] = true;
            }
            while (freeSlot < used.size() && used[freeSlot])
                ++freeSlot;
        }

        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_warband_instanced "
            "(account_id, slot, item_entry, enchant_id, gem1, gem2, gem3, random_prop, durability) "
            "VALUES ({}, {}, {}, {}, {}, {}, {}, {}, {})",
            accountId, freeSlot, entry, enchant, gem1, gem2, gem3, randomProp, durability);

        Result(player, true, "Deposited to Warbound storage.");
        SendState(player);
        GrantAchievement(player, 10003);   // "Shared Armory"
    }

    // CS 2036 "<slot>" — withdraw a stored Warbound item back into bags,
    // restoring enchant/gem/random-prop/durability exactly.
    void OnWithdraw(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        uint32 slot = uint32(strtoul(body.c_str(), nullptr, 10));
        StoredItem found;
        bool foundAny = false;
        for (StoredItem const& s : LoadStored(accountId))
            if (s.slot == slot) { found = s; foundAny = true; break; }
        if (!foundAny)
        {
            Result(player, false, "That Warbound slot is empty.");
            return;
        }

        ItemTemplate const* proto = sObjectMgr->GetItemTemplate(found.entry);
        if (!proto)
        {
            // Orphaned row (item removed from the server) — drop it and resync.
            CharacterDatabase.DirectExecute(
                "DELETE FROM account_loom_warband_instanced WHERE account_id = {} AND slot = {}",
                accountId, slot);
            Result(player, false, "That item no longer exists.");
            SendState(player);
            return;
        }

        ItemPosCountVec dest;
        if (player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, found.entry, 1) != EQUIP_ERR_OK)
        {
            Result(player, false, "Not enough free bag space.");
            return;
        }

        Item* item = Item::CreateItem(found.entry, 1, player, false, found.randomProp);
        if (!item)
        {
            Result(player, false, "Could not create item.");
            return;
        }
        if (found.enchant)
            item->SetEnchantment(PERM_ENCHANTMENT_SLOT, found.enchant, 0, 0);
        if (found.gem1)
            item->SetEnchantment(SOCK_ENCHANTMENT_SLOT, found.gem1, 0, 0);
        if (found.gem2)
            item->SetEnchantment(SOCK_ENCHANTMENT_SLOT_2, found.gem2, 0, 0);
        if (found.gem3)
            item->SetEnchantment(SOCK_ENCHANTMENT_SLOT_3, found.gem3, 0, 0);
        if (found.durability)
            item->SetUInt32Value(ITEM_FIELD_DURABILITY, found.durability);

        player->StoreItem(dest, item, true);

        CharacterDatabase.DirectExecute(
            "DELETE FROM account_loom_warband_instanced WHERE account_id = {} AND slot = {}",
            accountId, slot);

        Result(player, true, "Withdrawn from Warbound storage.");
        SendState(player);
        GrantAchievement(player, 10004);   // "Field Requisition"
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomWarboundItemsPlayerScript : public PlayerScript
{
public:
    LoomWarboundItemsPlayerScript() : PlayerScript("LoomWarboundItemsPlayerScript") {}

    // Push the full catalog once at login so the client tooltip hook has it
    // ready before the player opens a single bag (2026-07-03).
    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        SendCatalog(player);
    }

    // Lock-on-equip: stock BoE-on-equip triggered for an extra item population
    // (Warbound-catalog entries), not a new core mechanic. Mirrors
    // Player::EquipItem's own BIND_WHEN_EQUIPPED check (PlayerStorage.cpp) —
    // Warbound items ship with a NON-binding template Bonding value, so this
    // hook is what actually locks them on first equip.
    void OnPlayerEquip(Player* player, Item* it, uint8 /*bag*/, uint8 /*slot*/, bool /*update*/) override
    {
        if (!g_enabled || !player || !it)
            return;
        if (it->IsSoulBound())
            return;
        if (IsWarbound(it->GetEntry()))
        {
            it->SetBinding(true);
            GrantAchievement(player, 10005);   // "Bound for Glory"
        }
    }

    // Cross-account trade gate (exploit-proofing #2). Rejects placing a
    // still-unbound Warbound item into a trade window unless the trade partner
    // is a verified same-account character.
    [[nodiscard]] bool OnPlayerCanSetTradeItem(Player* player, Item* tradedItem, uint8 /*tradeSlot*/) override
    {
        if (!g_enabled || !player || !tradedItem)
            return true;
        if (tradedItem->IsSoulBound() || !IsWarbound(tradedItem->GetEntry()))
            return true;   // not an unbound Warbound item — nothing to gate

        TradeData* trade = player->GetTradeData();
        Player* partner = trade ? trade->GetTrader() : nullptr;
        if (!partner || !partner->GetSession() || !player->GetSession())
            return false;   // can't verify -> fail closed
        if (partner->GetSession()->GetAccountId() != player->GetSession()->GetAccountId())
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Warbands]|r That item is Warbound and can only move between "
                "characters on your own account.");
            return false;
        }
        return true;
    }
};

class LoomWarboundItemsWorldScript : public WorldScript
{
public:
    LoomWarboundItemsWorldScript() : WorldScript("LoomWarboundItemsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.WarboundItems.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: warbound items {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_warbound_items` ("
            "`item_entry` INT UNSIGNED NOT NULL,"
            "PRIMARY KEY (`item_entry`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_warband_instanced` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`slot` SMALLINT UNSIGNED NOT NULL,"
            "`item_entry` INT UNSIGNED NOT NULL,"
            "`enchant_id` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`gem1` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`gem2` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`gem3` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`random_prop` INT NOT NULL DEFAULT 0,"
            "`durability` INT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`account_id`,`slot`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        g_warboundEntries.clear();
        if (QueryResult r = WorldDatabase.Query("SELECT item_entry FROM mod_loom_warbound_items"))
            do { g_warboundEntries.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        LOG_INFO("module", "mod-loom: warbound catalog loaded ({} entries).", uint32(g_warboundEntries.size()));

        Loom::RegisterHandler(Loom::CS::REQUEST_WARBOUND_STATE,    OnState);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBOUND_DEPOSIT,  OnDeposit);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBOUND_WITHDRAW, OnWithdraw);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBOUND_CATALOG,  OnCatalogRequest);
    }
};

void AddSC_loom_warbound_items()
{
    new LoomWarboundItemsPlayerScript();
    new LoomWarboundItemsWorldScript();
}
