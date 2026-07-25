/*
 * mod-loom — LoomResourceBank.cpp   (see LoomResourceBank.h)
 *
 * Account-wide RESOURCE BANK = a broad fungible item VAULT, forked from LoomReagentBank. Where the
 * Reagent Bank stores only the 15 trade-good subclasses (and feeds crafting), the Resource Bank stores
 * ANY stackable, non-bound, non-quest, non-conjured item by entry — a general account material vault
 * (the Synastria "Resource Bank" the client renders RBV-style: flat searchable list + Recently-Looted).
 * Rows live in characters.account_loom_vault keyed by account_id, shared across the account. The client
 * buckets the flat snapshot by ItemClass (carried in the wire body), with a flat "All Items" fallback.
 *
 * It COEXISTS with the Reagent Bank (separate table + opcode band + nav row); the reagent craft/auto-
 * deposit hooks are deliberately NOT carried over (the vault is a manual store). The AH button reuses
 * the SAME invisible neutral auctioneer (600410) the reagent bank registers.
 *
 * Wire (must match the resourceBank client addon):
 *   CS 60 REQUEST_RESOURCE_BANK_STATE    ""                                   -> SS 110
 *   CS 61 REQUEST_RESOURCE_BANK_DEPOSIT  "all" | "class,<itemClass>" | "item,<entry>,<amt>"
 *   CS 62 REQUEST_RESOURCE_BANK_WITHDRAW "item,<entry>,<amt>" | "stack,<entry>" | "all,<entry>"
 *   CS 63 REQUEST_RESOURCE_BANK_OPEN_AH  ""
 *   SS 110 SEND_RESOURCE_BANK_STATE      "<entry>,<class>,<subclass>,<count>;..."  (whole vault)
 *   SS 111 SEND_RESOURCE_BANK_RESULT     "1,<msg>" | "0,<msg>"
 *
 * Persistence is DirectExecute (synchronous): a deposit/withdraw must commit before the SS 110 resync's
 * SELECT, and two characters on one account may touch the same rows concurrently (dupe guard).
 */
#include "LoomResourceBank.h"
#include "LoomComm.h"
#include "Bag.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "TemporarySummon.h"   // TempSummon (complete type for SummonCreature's return)
#include "World.h"
#include "WorldPacket.h"
#include "WorldSession.h"
#include <cstdlib>
#include <map>
#include <string>
#include <unordered_map>
#include <vector>

using namespace Acore::ChatCommands;

namespace
{
    bool g_enabled = true;   // Loom.ResourceBank.Enable

    // who currently has the panel open (guid) — for live resync pushes.
    std::unordered_map<uint32, bool> g_open;

    // shared invisible neutral auctioneer (registered by the reagent bank; re-registered here only if
    // absent so the AH button works even when the reagent bank is disabled). See OnStartup.
    constexpr uint32 LOOM_AUCTIONEER_ENTRY = 600410;

    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    // Any fungible (stackable), non-instance, tradeable item. Excludes soulbound / quest / conjured so
    // the slot-free count model (PRIMARY KEY account_id,item_entry) never collapses instance data. This
    // broad gate is the ONE substantive logic delta vs the reagent bank's IsStorableReagent.
    bool IsStorableVaultItem(ItemTemplate const* p, uint32& entry, uint32& itemClass, uint32& subclass)
    {
        if (!p)
            return false;
        if (p->GetMaxStackSize() <= 1)
            return false;                                          // fungible only
        if (p->Bonding == BIND_WHEN_PICKED_UP || p->Bonding == BIND_QUEST_ITEM)
            return false;                                          // never store soulbound / quest-bound
        if (p->Class == ITEM_CLASS_QUEST)
            return false;
        if (p->Flags & ITEM_FLAG_CONJURED)
            return false;
        entry     = p->ItemId;
        itemClass = p->Class;
        subclass  = p->SubClass;
        return true;
    }

    struct BankItem { uint32 entry; uint32 itemClass; uint32 subclass; uint32 count; };

    std::vector<BankItem> LoadBank(uint32 accountId)
    {
        std::vector<BankItem> out;
        if (!accountId)
            return out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT item_entry, item_class, subclass, count FROM account_loom_vault "
                "WHERE account_id = {} AND count > 0 ORDER BY item_class, subclass, item_entry", accountId))
        {
            do
            {
                Field* f = r->Fetch();
                out.push_back({ f[0].Get<uint32>(), f[1].Get<uint32>(), f[2].Get<uint32>(), f[3].Get<uint32>() });
            } while (r->NextRow());
        }
        return out;
    }

    uint32 BankCount(uint32 accountId, uint32 entry)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT count FROM account_loom_vault WHERE account_id = {} AND item_entry = {}",
                accountId, entry))
            return r->Fetch()[0].Get<uint32>();
        return 0;
    }

    void AddToBank(uint32 accountId, uint32 entry, uint32 itemClass, uint32 subclass, uint32 count)
    {
        if (!accountId || !count)
            return;
        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_vault (account_id, item_entry, item_class, subclass, count) "
            "VALUES ({}, {}, {}, {}, {}) ON DUPLICATE KEY UPDATE count = count + {}",
            accountId, entry, itemClass, subclass, count, count);
    }

    // remove up to `amount` of entry from the vault; returns how many were actually removed.
    uint32 RemoveFromBank(uint32 accountId, uint32 entry, uint32 amount)
    {
        if (!accountId || !amount)
            return 0;
        uint32 have = BankCount(accountId, entry);
        uint32 take = std::min(have, amount);
        if (!take)
            return 0;
        if (take >= have)
            CharacterDatabase.DirectExecute(
                "DELETE FROM account_loom_vault WHERE account_id = {} AND item_entry = {}",
                accountId, entry);
        else
            CharacterDatabase.DirectExecute(
                "UPDATE account_loom_vault SET count = count - {} WHERE account_id = {} AND item_entry = {}",
                take, accountId, entry);
        return take;
    }

    void SendState(Player* player)
    {
        if (!player)
            return;
        std::string body;
        for (BankItem const& b : LoadBank(AccountOf(player)))
        {
            if (!body.empty())
                body += ";";
            body += std::to_string(b.entry) + "," + std::to_string(b.itemClass) + ","
                  + std::to_string(b.subclass) + "," + std::to_string(b.count);
        }
        Loom::Send(player, Loom::SS::SEND_RESOURCE_BANK_STATE, body);
    }

    void Result(Player* player, bool ok, std::string const& msg)
    {
        Loom::Send(player, Loom::SS::SEND_RESOURCE_BANK_RESULT, (ok ? "1," : "0,") + msg);
    }

    // gather matching storable vault items currently in the player's bags. onlyClass < 0 = any.
    void CollectInventoryVault(Player* p, int32 onlyClass, std::map<uint32, BankItem>& out)
    {
        auto consider = [&](Item* item)
        {
            if (!item)
                return;
            uint32 entry, cls, sub;
            if (!IsStorableVaultItem(item->GetTemplate(), entry, cls, sub))
                return;
            if (onlyClass >= 0 && cls != uint32(onlyClass))
                return;
            BankItem& bi = out[entry];
            bi.entry = entry;
            bi.itemClass = cls;
            bi.subclass = sub;
            bi.count += item->GetCount();
        };
        for (uint8 i = INVENTORY_SLOT_ITEM_START; i < INVENTORY_SLOT_ITEM_END; ++i)
            consider(p->GetItemByPos(INVENTORY_SLOT_BAG_0, i));
        for (uint8 b = INVENTORY_SLOT_BAG_START; b < INVENTORY_SLOT_BAG_END; ++b)
            if (Bag* bag = p->GetBagByPos(b))
                for (uint32 s = 0; s < bag->GetBagSize(); ++s)
                    consider(bag->GetItemByPos(uint8(s)));
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────

    void OnState(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        g_open[player->GetGUID().GetCounter()] = true;
        SendState(player);
    }

    // CS 61 deposit: "all" | "class,<itemClass>" | "item,<entry>,<amt>"
    void OnDeposit(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        std::map<uint32, BankItem> picked;
        if (body == "all")
        {
            CollectInventoryVault(player, -1, picked);
        }
        else if (body.rfind("class,", 0) == 0)
        {
            int32 cls = atoi(body.c_str() + 6);
            CollectInventoryVault(player, cls, picked);
        }
        else if (body.rfind("item,", 0) == 0)
        {
            char* end = nullptr;
            uint32 entry = uint32(strtoul(body.c_str() + 5, &end, 10));
            uint32 amt   = (end && *end == ',') ? uint32(strtoul(end + 1, nullptr, 10)) : 0;
            ItemTemplate const* proto = sObjectMgr->GetItemTemplate(entry);
            uint32 e, cls, sub;
            if (proto && IsStorableVaultItem(proto, e, cls, sub))
            {
                uint32 have = player->GetItemCount(entry, false);
                uint32 take = amt ? std::min(amt, have) : have;
                if (take)
                    picked[entry] = { entry, cls, sub, take };
            }
        }

        uint32 movedTypes = 0, movedTotal = 0;
        for (auto const& kv : picked)
        {
            BankItem const& b = kv.second;
            if (!b.count)
                continue;
            player->DestroyItemCount(b.entry, b.count, true);
            AddToBank(accountId, b.entry, b.itemClass, b.subclass, b.count);
            ++movedTypes;
            movedTotal += b.count;
        }

        if (movedTypes)
            Result(player, true, "Deposited " + std::to_string(movedTotal) + " item(s).");
        else
            Result(player, false, "No matching items to deposit.");
        SendState(player);
    }

    // CS 62 withdraw: "item,<entry>,<amt>" | "stack,<entry>" | "all,<entry>"  (entry-keyed, unchanged)
    void OnWithdraw(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        uint32 entry = 0, want = 0;
        if (body.rfind("item,", 0) == 0)
        {
            char* end = nullptr;
            entry = uint32(strtoul(body.c_str() + 5, &end, 10));
            want  = (end && *end == ',') ? uint32(strtoul(end + 1, nullptr, 10)) : 0;
        }
        else if (body.rfind("stack,", 0) == 0)
        {
            entry = uint32(strtoul(body.c_str() + 6, nullptr, 10));
            if (ItemTemplate const* p = sObjectMgr->GetItemTemplate(entry))
                want = p->GetMaxStackSize();
        }
        else if (body.rfind("all,", 0) == 0)
        {
            entry = uint32(strtoul(body.c_str() + 4, nullptr, 10));
            want  = 0xFFFFFFFF;   // clamped to vault count below
        }

        ItemTemplate const* proto = entry ? sObjectMgr->GetItemTemplate(entry) : nullptr;
        if (!proto)
        {
            Result(player, false, "Unknown item.");
            return;
        }
        uint32 have = BankCount(accountId, entry);
        if (!have)
        {
            Result(player, false, "None stored.");
            SendState(player);
            return;
        }
        uint32 take = std::min(want, have);

        // only withdraw as much as the bags can actually hold (avoid losing the remainder).
        ItemPosCountVec dest;
        if (player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, entry, take) != EQUIP_ERR_OK)
        {
            uint32 fit = take;
            while (fit > 0 && player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, entry, fit) != EQUIP_ERR_OK)
                fit -= 1;
            if (!fit)
            {
                Result(player, false, "Not enough free bag space.");
                SendState(player);
                return;
            }
            take = fit;
        }

        uint32 removed = RemoveFromBank(accountId, entry, take);
        if (!removed)
        {
            Result(player, false, "None stored.");
            SendState(player);
            return;
        }
        player->AddItem(entry, removed);
        Result(player, true, "Withdrew " + std::to_string(removed) + ".");
        SendState(player);
    }

    // CS 63 open the Auction House (same invisible neutral auctioneer 600410 as the reagent bank).
    void OnOpenAH(Player* player, std::string const& /*body*/)
    {
        if (!player || !player->GetSession())
            return;
        if (player->GetLevel() < sWorld->getIntConfig(CONFIG_AUCTION_LEVEL_REQ))
        {
            Result(player, false, "You are too low level to use the Auction House.");
            return;
        }
        TempSummon* npc = player->SummonCreature(LOOM_AUCTIONEER_ENTRY, player->GetPosition(),
                                                 TEMPSUMMON_TIMED_DESPAWN, 3 * MINUTE * IN_MILLISECONDS);
        if (!npc)
        {
            Result(player, false, "Could not open the Auction House.");
            return;
        }
        player->GetSession()->SendAuctionHello(npc->GetGUID(), npc->ToCreature());
    }

    // Runtime-register the shared invisible neutral auctioneer (600410) only if absent (the reagent
    // bank normally provides it; guarded so this never double-registers or overwrites the DB row).
    void RegisterAuctioneerTemplate()
    {
        CreatureTemplate& t = sObjectMgr->InsertCreatureTemplateRuntime(LOOM_AUCTIONEER_ENTRY);
        t.Name            = "Loom Auctioneer";
        t.SubName         = "Resource Bank";
        t.unit_class      = 1;                 // CLASS_WARRIOR
        t.minlevel        = 80;
        t.maxlevel        = 80;
        t.faction         = 35;                // friendly to all -> neutral AH (house 7)
        t.npcflag         = 2097152;           // UNIT_NPC_FLAG_AUCTIONEER (0x00200000)
        t.unit_flags      = 33554434;          // UNIT_FLAG_NON_ATTACKABLE (0x2) | UNIT_FLAG_NOT_SELECTABLE (0x02000000)
        t.speed_walk      = 1.0f;
        t.speed_run       = 1.14286f;
        t.BaseAttackTime  = 2000;
        t.RangeAttackTime = 2000;
        t.BaseVariance    = 1.0f;
        t.RangeVariance   = 1.0f;
        t.DamageModifier  = 1.0f;
        t.ModHealth       = 1.0f;
        t.ModMana         = 1.0f;
        t.ModArmor        = 1.0f;
        t.ModExperience   = 1.0f;
        t.RegenHealth     = true;
        t.type            = 0;
        t.rank            = 0;
        t.MovementType    = 0;
        t.flags_extra     = 16777216;          // CREATURE_FLAG_EXTRA_MODULE (0x01000000)
        t.Models.clear();
        t.Models.emplace_back(uint32(11686), 1.0f, 1.0f);   // invisible stalker display
        sObjectMgr->CheckCreatureTemplate(&t);
        t.InitializeQueryData();
        LOG_INFO("module", "mod-loom: resource-bank auctioneer {} registered at runtime (absent in DB).", LOOM_AUCTIONEER_ENTRY);
    }

    // ── `.vault add <itemId> <count>` (GM) — testing deposit straight into the vault ──
    bool HandleVaultAdd(ChatHandler* handler, char const* args)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        if (!args || !*args)
        {
            handler->PSendSysMessage("Usage: .vault add <itemId> <count>");
            return true;
        }
        char* end = nullptr;
        uint32 itemId = uint32(strtoul(args, &end, 10));
        uint32 count  = (end && *end) ? uint32(strtoul(end, nullptr, 10)) : 1;
        if (!count) count = 1;
        uint32 e, cls, sub;
        ItemTemplate const* proto = sObjectMgr->GetItemTemplate(itemId);
        if (!proto || !IsStorableVaultItem(proto, e, cls, sub))
        {
            handler->PSendSysMessage("|cffff4444[Resource Bank]|r Item {} is not a storable vault item.", itemId);
            return true;
        }
        AddToBank(AccountOf(p), e, cls, sub, count);
        handler->PSendSysMessage("|cff33ff99[Resource Bank]|r Added {} x{} (class {}).", itemId, count, cls);
        SendState(p);
        return true;
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomResourceBankPlayerScript : public PlayerScript
{
public:
    LoomResourceBankPlayerScript() : PlayerScript("LoomResourceBankPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (player)
            g_open.erase(player->GetGUID().GetCounter());
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            g_open.erase(player->GetGUID().GetCounter());
    }
};

class LoomResourceBankCommandScript : public CommandScript
{
public:
    LoomResourceBankCommandScript() : CommandScript("LoomResourceBankCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable vaultTable =
        {
            { "add", HandleVaultAdd, SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "vault", vaultTable },
        };
        return commandTable;
    }
};

class LoomResourceBankWorldScript : public WorldScript
{
public:
    LoomResourceBankWorldScript() : WorldScript("LoomResourceBankWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.ResourceBank.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: resource bank (account vault) {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        // Self-heal the table so the engine never errors before the world SQL is imported.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_vault` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`item_entry` INT UNSIGNED NOT NULL,"
            "`item_class` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`subclass` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`count` INT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`account_id`,`item_entry`),"
            "KEY `idx_acct_class` (`account_id`,`item_class`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        Loom::RegisterHandler(Loom::CS::REQUEST_RESOURCE_BANK_STATE,    OnState);
        Loom::RegisterHandler(Loom::CS::REQUEST_RESOURCE_BANK_DEPOSIT,  OnDeposit);
        Loom::RegisterHandler(Loom::CS::REQUEST_RESOURCE_BANK_WITHDRAW, OnWithdraw);
        Loom::RegisterHandler(Loom::CS::REQUEST_RESOURCE_BANK_OPEN_AH,  OnOpenAH);
    }

    void OnStartup() override
    {
        if (!g_enabled)
            return;
        if (!sObjectMgr->GetCreatureTemplate(LOOM_AUCTIONEER_ENTRY))
            RegisterAuctioneerTemplate();
    }
};

void AddSC_loom_resource_bank()
{
    new LoomResourceBankPlayerScript();
    new LoomResourceBankCommandScript();
    new LoomResourceBankWorldScript();
}
