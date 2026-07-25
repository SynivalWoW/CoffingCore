/*
 * mod-loom — LoomEmporium.cpp   (see LoomEmporium.h)
 *
 * Ser Coffington's Trader Emporium (R2-16): a cosmetics store paid for with two
 * BAG-ITEM currencies (Ser Coffington's Coins 1297307 + Soul-Shards 1297308)
 * instead of account DP. Catalog + flat per-category pricing come from world
 * `mod_loom_emporium_catalog` / `mod_loom_emporium_price`; bought cosmetics are
 * granted into the SAME account-wide collections the Wardrobe / Illusions panels
 * read, so a purchase shows as "collected" immediately and is applied for free
 * there.
 *
 * Wire (must match CoffingQuest_Emporium.lua exactly):
 *   CS 2700 REQUEST_EMPORIUM_CATALOG   ""           -> push SS 2700
 *   CS 2701 REQUEST_EMPORIUM_PURCHASE  "<entryId>"  -> debit + grant, push SS 2701 + SS 2700
 *   SS 2700 SEND_EMPORIUM_CATALOG
 *       "<coinItem>,<shardItem>,<coins>,<shards>"        -- header: currency ids + balances
 *       "|P<cat>:<coins>:<shards>;..."                   -- flat price per ENABLED category
 *       "|<entry>#<cat>#<cosmeticId>#<owned>---..."      -- catalog rows ('---' delimited)
 *       (owned = 1 if the account already collected this cosmetic, else 0)
 *   SS 2701 SEND_EMPORIUM_PURCHASE_RESULT  "1,<entry>" | "0,<reason>"
 *       reasons: bad (unknown/disabled entry) · coins (not enough Coins) ·
 *                shards (not enough Shards) · owned (already collected) ·
 *                deliver (grant failed)
 *
 * PARSER NOTE: like the DP shop the catalog body is all unsigned ints, '#'-
 * separated fields, '---'-delimited records — no '-' inside a field — so the
 * client's "no '-' in a value" record splitter is satisfied structurally. The
 * '|' separates the three header sections; none of the section bodies contain '|'.
 */
#include "LoomEmporium.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <cstdlib>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace
{
    bool g_enabled = true;

    // The two bag-item currencies (fixed ids; see mod_loom_items_world.sql).
    constexpr uint32 CURRENCY_COIN_ITEM  = 1297307; // Ser Coffington's Coins
    constexpr uint32 CURRENCY_SHARD_ITEM = 1297308; // Soul-Shards

    // ── catalog (world.mod_loom_emporium_*), loaded lazily ────────────────────
    // COSMETIC_COMPANION / COSMETIC_TOY are the R2-16 vanity expansion: the
    // cosmetic_id is the *item entry* (not a displayID/enchant), delivered into
    // the player's bags via AddItem (the player right-clicks to learn/use it —
    // same UX as the Bazaar mount path) and tracked in a NEW per-account ledger
    // (account_loom_companions / account_loom_toys). We deliberately do NOT
    // learnSpell(spellid_1): on this box 165/183 companions share the generic
    // "Learn Companion" wrapper 55884, so that would teach the wrong/no pet.
    enum CosmeticType : uint8 { COSMETIC_TRANSMOG = 0, COSMETIC_ILLUSION = 1,
                                COSMETIC_COMPANION = 3, COSMETIC_TOY = 4,
                                COSMETIC_OTHER = 2 };

    struct EmpEntry
    {
        uint32 entry      = 0;
        uint8  category   = 0;   // 1 Armor / 2 Weapons / 3 Illusions / 4 Incarnations / 6 Toys / 7 Companions
        uint8  type       = COSMETIC_OTHER;
        uint32 cosmeticId = 0;   // displayID (transmog) · enchant id (illusion) · item entry (companion/toy)
        uint32 sortOrder  = 0;
    };

    struct CatPrice
    {
        uint32 coins   = 0;
        uint32 shards  = 0;
        bool   enabled = false;
    };

    std::vector<EmpEntry>               g_catalog;
    std::unordered_map<uint8, CatPrice> g_prices;   // category -> flat price
    bool                                g_loaded = false;

    CosmeticType ParseType(std::string const& s)
    {
        if (s == "transmog")  return COSMETIC_TRANSMOG;
        if (s == "illusion")  return COSMETIC_ILLUSION;
        if (s == "companion") return COSMETIC_COMPANION;
        if (s == "toy")       return COSMETIC_TOY;
        return COSMETIC_OTHER;
    }

    void EnsureCatalog()
    {
        if (g_loaded)
            return;
        g_loaded = true;   // attempt once; an empty table = empty emporium grid
        g_catalog.clear();
        g_prices.clear();

        if (QueryResult r = WorldDatabase.Query(
                "SELECT category, price_coins, price_shards, enabled "
                "FROM mod_loom_emporium_price"))
        {
            do
            {
                Field* f = r->Fetch();
                CatPrice p;
                p.coins   = f[1].Get<uint32>();
                p.shards  = f[2].Get<uint32>();
                p.enabled = f[3].Get<uint8>() != 0;
                g_prices[f[0].Get<uint8>()] = p;
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT entry, category, cosmetic_type, cosmetic_id, sort_order "
                "FROM mod_loom_emporium_catalog ORDER BY category, sort_order, entry"))
        {
            do
            {
                Field* f = r->Fetch();
                EmpEntry e;
                e.entry      = f[0].Get<uint32>();
                e.category   = f[1].Get<uint8>();
                e.type       = ParseType(f[2].Get<std::string>());
                e.cosmeticId = f[3].Get<uint32>();
                e.sortOrder  = f[4].Get<uint32>();
                if (e.entry)
                    g_catalog.push_back(e);
            } while (r->NextRow());
        }

        LOG_INFO("module", "mod-loom: emporium catalog loaded ({} entries, {} categories priced).",
                 uint32(g_catalog.size()), uint32(g_prices.size()));
    }

    EmpEntry const* FindEntry(uint32 entryId)
    {
        for (EmpEntry const& e : g_catalog)
            if (e.entry == entryId)
                return &e;
        return nullptr;
    }

    // Self-heal the two account-wide collection tables the Emporium grants into.
    // LoomCollections::EnsureSchema() owns them, but it only runs when Collections
    // is enabled; the Emporium creates them too (idempotent CREATE IF NOT EXISTS)
    // so a purchase never hits a "table doesn't exist" error if the operator runs
    // the Emporium with Collections disabled. Identical column shapes to
    // LoomCollections so the two are interchangeable.
    void EnsureSchema()
    {
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_appearances` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`display_id` INT UNSIGNED NOT NULL,"
            "`collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "PRIMARY KEY (`account`, `display_id`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_illusions` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`enchant_id` INT UNSIGNED NOT NULL,"
            "`collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "PRIMARY KEY (`account`, `enchant_id`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // R2-16 vanity expansion: per-account ownership ledgers for Companions /
        // Toys. Unlike transmogs/illusions these have no Wardrobe/Illusions
        // collection row to flag "owned", so the Emporium owns these tables (same
        // shape as account_loom_bazaar_purchases). Idempotent, MySQL-8.4-safe.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_companions` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`item_entry` INT UNSIGNED NOT NULL,"
            "`collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "PRIMARY KEY (`account`, `item_entry`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_toys` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`item_entry` INT UNSIGNED NOT NULL,"
            "`collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "PRIMARY KEY (`account`, `item_entry`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    }

    // A category is purchasable iff it has a price row AND that row is enabled.
    // (Category 4 Incarnations ships enabled = 0 — DEFERRED.)
    bool CategoryEnabled(uint8 category)
    {
        auto it = g_prices.find(category);
        return it != g_prices.end() && it->second.enabled;
    }

    // ── per-account ownership lookups (RAM-cheap one-query each) ───────────────
    // We do NOT cache these in RAM (no login hook): the Emporium is opened rarely
    // and a panel open / purchase is a low-frequency event, so a single SELECT per
    // catalog push is fine and avoids a parallel cache to keep coherent with the
    // Wardrobe / Illusions caches (which live in LoomCollections).
    std::unordered_set<uint32> LoadOwnedAppearances(uint32 account)
    {
        std::unordered_set<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT display_id FROM account_loom_appearances WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    std::unordered_set<uint32> LoadOwnedIllusions(uint32 account)
    {
        std::unordered_set<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT enchant_id FROM account_loom_illusions WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    std::unordered_set<uint32> LoadOwnedCompanions(uint32 account)
    {
        std::unordered_set<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT item_entry FROM account_loom_companions WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    std::unordered_set<uint32> LoadOwnedToys(uint32 account)
    {
        std::unordered_set<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT item_entry FROM account_loom_toys WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    // Bundle of every owned-collection set we need to evaluate Owns() in one pass.
    struct OwnedSets
    {
        std::unordered_set<uint32> apps;        // account_loom_appearances (transmog)
        std::unordered_set<uint32> illus;       // account_loom_illusions
        std::unordered_set<uint32> companions;  // account_loom_companions (item entry)
        std::unordered_set<uint32> toys;        // account_loom_toys       (item entry)
    };

    OwnedSets LoadOwned(uint32 account)
    {
        OwnedSets o;
        o.apps       = LoadOwnedAppearances(account);
        o.illus      = LoadOwnedIllusions(account);
        o.companions = LoadOwnedCompanions(account);
        o.toys       = LoadOwnedToys(account);
        return o;
    }

    bool Owns(EmpEntry const& e, OwnedSets const& o)
    {
        switch (e.type)
        {
            case COSMETIC_TRANSMOG:  return o.apps.find(e.cosmeticId)       != o.apps.end();
            case COSMETIC_ILLUSION:  return o.illus.find(e.cosmeticId)      != o.illus.end();
            case COSMETIC_COMPANION: return o.companions.find(e.cosmeticId) != o.companions.end();
            case COSMETIC_TOY:       return o.toys.find(e.cosmeticId)       != o.toys.end();
            default:                 return false;
        }
    }

    // ── outbound push ─────────────────────────────────────────────────────────
    std::string BuildCatalogBody(Player* player)
    {
        EnsureCatalog();
        uint32 account = player->GetSession()->GetAccountId();
        OwnedSets owned = LoadOwned(account);

        uint32 coins  = player->GetItemCount(CURRENCY_COIN_ITEM,  false);
        uint32 shards = player->GetItemCount(CURRENCY_SHARD_ITEM, false);

        std::ostringstream ss;
        // 1) header: currency ids + current balances
        ss << CURRENCY_COIN_ITEM << ',' << CURRENCY_SHARD_ITEM << ','
           << coins << ',' << shards;

        // 2) flat price per ENABLED category: "P<cat>:<coins>:<shards>;..."
        ss << '|';
        for (auto const& kv : g_prices)
            if (kv.second.enabled)
                ss << 'P' << uint32(kv.first) << ':' << kv.second.coins << ':'
                   << kv.second.shards << ';';

        // 3) catalog rows for ENABLED categories only: '---'-delimited records
        //    "<entry>#<cat>#<cosmeticId>#<owned0|1>"
        ss << '|';
        bool first = true;
        for (EmpEntry const& e : g_catalog)
        {
            if (!CategoryEnabled(e.category))
                continue;
            if (!first)
                ss << "---";
            first = false;
            ss << e.entry << '#' << uint32(e.category) << '#' << e.cosmeticId << '#'
               << (Owns(e, owned) ? '1' : '0');
        }
        return ss.str();
    }

    void PushCatalog(Player* player)
    {
        if (player && player->GetSession())
            Loom::Send(player, Loom::SS::SEND_EMPORIUM_CATALOG, BuildCatalogBody(player));
    }

    // ── cosmetic delivery (per-type grant) ────────────────────────────────────
    // transmog  -> INSERT IGNORE the displayID into account_loom_appearances
    //              (the Wardrobe set; applied for free there).
    // illusion  -> INSERT IGNORE the enchant id into account_loom_illusions.
    // companion -> bag-room probe, AddItem(itemEntry,1), INSERT IGNORE the entry
    //              into account_loom_companions. The buyer right-clicks the item
    //              in bags to learn the pet — we do NOT learnSpell(spellid_1)
    //              because 165/183 companions share the generic wrapper 55884
    //              (teaching it would grant the wrong/no pet). Same path the
    //              Bazaar uses for mounts.
    // toy       -> bag-room probe, AddItem(itemEntry,1), INSERT IGNORE into
    //              account_loom_toys. The toy stays a real usable bag item
    //              (3.3.5 has no toy-box to learn into).
    // We do NOT touch the LoomCollections RAM caches: those are loaded per login
    // and a freshly bought transmog/illusion is read from the DB on the next panel
    // open / relog; the Emporium never needs the buyer to apply it in the same
    // instant. Returns false (with failReason set) only on a real failure
    // (companion/toy: no bag room / AddItem fail; unknown type).
    bool DeliverCosmetic(Player* player, uint32 account, EmpEntry const& e, char const*& failReason)
    {
        switch (e.type)
        {
            case COSMETIC_TRANSMOG:
                CharacterDatabase.DirectExecute(
                    "INSERT IGNORE INTO account_loom_appearances (account, display_id) VALUES ({}, {})",
                    account, e.cosmeticId);
                return true;

            case COSMETIC_ILLUSION:
                CharacterDatabase.DirectExecute(
                    "INSERT IGNORE INTO account_loom_illusions (account, enchant_id) VALUES ({}, {})",
                    account, e.cosmeticId);
                return true;

            case COSMETIC_COMPANION:
            case COSMETIC_TOY:
            {
                if (!e.cosmeticId)
                {
                    failReason = "deliver";
                    return false;
                }
                // Bag-room probe before AddItem so we never half-deliver.
                ItemPosCountVec dest;
                if (player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, e.cosmeticId, 1) != EQUIP_ERR_OK)
                {
                    failReason = "full";
                    return false;
                }
                if (!player->AddItem(e.cosmeticId, 1))
                {
                    failReason = "deliver";
                    return false;
                }
                char const* table = (e.type == COSMETIC_COMPANION)
                    ? "account_loom_companions" : "account_loom_toys";
                CharacterDatabase.DirectExecute(
                    "INSERT IGNORE INTO {} (account, item_entry) VALUES ({}, {})",
                    table, account, e.cosmeticId);
                return true;
            }

            default:
                failReason = "deliver";   // incarnations / unknown — no delivery path on this box
                return false;
        }
    }

    // ── opcode handlers ───────────────────────────────────────────────────────
    void OnCatalogReq(Player* player, std::string const&)
    {
        if (player)
            PushCatalog(player);
    }

    void OnPurchase(Player* player, std::string const& body)
    {
        if (!player || !player->GetSession())
            return;
        EnsureCatalog();
        ChatHandler ch(player->GetSession());

        auto reject = [&](char const* reason)
        {
            Loom::Send(player, Loom::SS::SEND_EMPORIUM_PURCHASE_RESULT,
                       std::string("0,") + reason);
            PushCatalog(player);   // refresh the client's owned/balance state
        };

        uint32 entryId = uint32(strtoul(body.c_str(), nullptr, 10));
        EmpEntry const* e = FindEntry(entryId);
        if (!e || !CategoryEnabled(e->category))
        {
            reject("bad");
            return;
        }

        uint32 account = player->GetSession()->GetAccountId();

        // Already collected? Refuse so currency is never spent on a no-op grant.
        OwnedSets owned = LoadOwned(account);
        if (Owns(*e, owned))
        {
            reject("owned");
            return;
        }

        CatPrice const& price = g_prices[e->category];
        uint32 haveCoins  = player->GetItemCount(CURRENCY_COIN_ITEM,  false);
        uint32 haveShards = player->GetItemCount(CURRENCY_SHARD_ITEM, false);
        if (haveCoins < price.coins)
        {
            reject("coins");
            return;
        }
        if (haveShards < price.shards)
        {
            reject("shards");
            return;
        }

        // Deliver BEFORE debiting so a delivery failure never eats the currency.
        // transmog/illusion can't really fail (INSERT IGNORE); companion/toy can
        // (no bag room => "full", AddItem fail => "deliver"). failReason carries
        // the precise reason so the client toast matches.
        char const* failReason = "deliver";
        if (!DeliverCosmetic(player, account, *e, failReason))
        {
            reject(failReason);
            return;
        }

        // Debit both currencies. DestroyItemCount spans every bag slot; the
        // HasEnough checks above guarantee it removes the full amount. (Handlers
        // are serialized on the world thread, so no concurrent debit can race.)
        if (price.coins)
            player->DestroyItemCount(CURRENCY_COIN_ITEM,  price.coins,  true);
        if (price.shards)
            player->DestroyItemCount(CURRENCY_SHARD_ITEM, price.shards, true);

        // ALSO decrement the authoritative character_manastorm_currency ledger.
        // The currency ITEMS above are just a bag-side mirror; LoomManastorm's
        // login ReconcileCurrencyItems tops the items back up to match the ledger
        // (ledger > items => refund). Without this decrement, every Emporium spend
        // is silently refunded on the buyer's next login. Clamp at 0 so a stale /
        // under-counted ledger can never go negative.
        //   coins -> Coins (1297307) · bolts -> Soul-Shards (1297308)
        if (price.coins || price.shards)
            CharacterDatabase.Execute(
                "UPDATE character_manastorm_currency "
                "SET coins = GREATEST(0, CAST(coins AS SIGNED) - {}), "
                "    bolts = GREATEST(0, CAST(bolts AS SIGNED) - {}) "
                "WHERE guid = {}",
                price.coins, price.shards, player->GetGUID().GetCounter());

        if (e->type == COSMETIC_COMPANION || e->type == COSMETIC_TOY)
            ch.PSendSysMessage("|cff44ff44[Emporium]|r Purchased for {} Coins and {} Shards. "
                               "It was added to your bags \xE2\x80\x94 right-click to {} it.",
                               price.coins, price.shards,
                               e->type == COSMETIC_COMPANION ? "learn the companion" : "use it");
        else
            ch.PSendSysMessage("|cff44ff44[Emporium]|r Unlocked a new cosmetic for {} Coins and {} Shards. "
                               "Apply it for free in the Wardrobe / Illusions panel.",
                               price.coins, price.shards);

        Loom::Send(player, Loom::SS::SEND_EMPORIUM_PURCHASE_RESULT,
                   "1," + std::to_string(entryId));
        PushCatalog(player);   // repaint owned flags + updated balances
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomEmporiumWorldScript : public WorldScript
{
public:
    LoomEmporiumWorldScript() : WorldScript("LoomEmporiumWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Emporium.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: emporium {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        // ONE handler per opcode (LoomNet/LoomComm is last-wins). Fresh 2700 band.
        Loom::RegisterHandler(Loom::CS::REQUEST_EMPORIUM_CATALOG,  OnCatalogReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_EMPORIUM_PURCHASE, OnPurchase);
    }

    void OnStartup() override
    {
        if (g_enabled)
        {
            EnsureSchema();   // OnStartup runs after DBs connect (OnBeforeConfigLoad is too early)
            EnsureCatalog();
        }
    }
};

void AddSC_loom_emporium()
{
    new LoomEmporiumWorldScript();
}
