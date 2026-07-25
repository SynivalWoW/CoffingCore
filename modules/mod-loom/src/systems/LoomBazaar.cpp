/*
 * mod-loom — LoomBazaar.cpp   (see LoomBazaar.h)
 *
 * The Bazaar: a ROTATING cosmetics store, sibling of LoomEmporium. It mirrors the
 * Emporium's framing exactly (so the client catalog parser is the same shape) but
 * adds three things the Emporium doesn't have:
 *
 *   1) A deterministic WEEKLY stock rotation. The catalog pool (~3930 rows) is far
 *      larger than what's purchasable at once — each period (default 1 week) the
 *      server surfaces only ~100 entries (Loom.Bazaar.Slots.*). The current stock
 *      is a PURE FUNCTION of the wall-clock period index + a per-category salt via
 *      a splitmix64-seeded partial Fisher-Yates over the entry-sorted pool: no
 *      persisted rotation state, every shard/relog agrees, anti-replay enforced on
 *      purchase (an entry not in THIS period's stock is rejected).
 *
 *   2) Three deliver types instead of two cosmetic types:
 *        transmog -> account_loom_appearances (the Wardrobe set; like Emporium)
 *        mount    -> AddItem(itemId,1) + account_loom_bazaar_purchases ledger
 *        bundle   -> account_loom_appearances for every member display_id
 *
 *   3) Per (category,rarity) pricing (rarity 0 = fallback for that category).
 *
 * Wire (must match CoffingQuest_Emporium Bazaar panel exactly):
 *   CS 2710 REQUEST_BAZAAR_CATALOG   ""           -> push SS 2710
 *   CS 2711 REQUEST_BAZAAR_PURCHASE  "<entryId>"  -> debit + grant, push SS 2711 + 2710
 *   SS 2710 SEND_BAZAAR_CATALOG
 *       "<coinItem>,<shardItem>,<coins>,<shards>,<secondsToRotation>" -- header
 *       "|P<cat>:<rarity>:<coins>:<shards>;..."                       -- prices
 *       "|<entry>#<cat>#<deliverType>#<assetId>#<rarity>#<owned>---..." -- CURRENT stock
 *       (deliverType: 0 transmog · 1 mount · 2 bundle; owned 0|1)
 *   SS 2711 SEND_BAZAAR_PURCHASE_RESULT  "1,<entry>" | "0,<reason>"
 *       reasons: bad (unknown entry) · stock (not in this week's rotation) ·
 *                owned (already owned) · coins (not enough Coins) ·
 *                shards (not enough Shards) · full (no bag room for a mount) ·
 *                deliver (grant failed)
 *
 * PARSER NOTE: as with the Emporium the catalog body is '#'-separated fields,
 * '---'-delimited records — deliverType is a single digit, never '-' — so the
 * client's "no '-' in a value" record splitter is satisfied structurally. The
 * '|' separates the three header sections; none of the bodies contain '|'.
 * member_ids (server-side only) is ';'-joined and never reaches the wire.
 */
#include "LoomBazaar.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <ctime>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace
{
    bool g_enabled = true;

    // The two bag-item currencies (same fixed ids the Emporium / Manastorm use).
    constexpr uint32 CURRENCY_COIN_ITEM  = 1297307; // Ser Coffington's Coins
    constexpr uint32 CURRENCY_SHARD_ITEM = 1297308; // Soul-Shards

    // Category ids (match gen_bazaar_seed.py / mod_loom_bazaar_world.sql).
    constexpr uint8 CAT_ITEMS   = 1; // transmog appearances
    constexpr uint8 CAT_BUNDLES = 3; // cosmetic sets (multi-displayId)
    constexpr uint8 CAT_MOUNTS  = 4; // learnable mount items

    // Deliver types: stored as a string in the catalog, normalised to this enum on
    // load; emitted to the client as the matching digit so the parser stays uint-only.
    enum DeliverType : uint8 { DELIVER_TRANSMOG = 0, DELIVER_MOUNT = 1, DELIVER_BUNDLE = 2 };

    DeliverType ParseDeliver(std::string const& s)
    {
        if (s == "mount")  return DELIVER_MOUNT;
        if (s == "bundle") return DELIVER_BUNDLE;
        return DELIVER_TRANSMOG; // "transmog" + anything else
    }

    // ── catalog (world.mod_loom_bazaar_*), loaded lazily ──────────────────────
    struct BazEntry
    {
        uint32              entry     = 0;
        uint8               category  = 0;   // 1 items / 3 bundles / 4 mounts
        DeliverType         deliver   = DELIVER_TRANSMOG;
        uint32              assetId   = 0;   // transmog/bundle: displayId · mount: itemId
        uint8               rarity    = 0;   // item Quality (price tier); 0 fallback
        uint32              sortOrder = 0;
        std::vector<uint32> memberIds;       // bundle member displayIds (else empty)
    };

    struct CatPrice
    {
        uint32 coins   = 0;
        uint32 shards  = 0;
        bool   enabled = false;
    };

    std::vector<BazEntry>                                       g_catalog;
    std::unordered_map<uint32, size_t>                          g_index;   // entry -> g_catalog idx
    std::unordered_map<uint8, std::vector<uint32>>              g_pool;    // category -> entries (sorted)
    std::unordered_map<uint32, CatPrice>                        g_prices;  // (cat<<8 | rarity) -> price
    bool                                                        g_loaded = false;

    // Rotation config (loaded in OnBeforeConfigLoad).
    uint32 g_periodSeconds = 604800; // weekly
    uint32 g_epochOffset   = 0;
    std::unordered_map<uint8, uint32> g_slots;   // category -> K stocked per period

    inline uint32 PriceKey(uint8 cat, uint8 rarity) { return (uint32(cat) << 8) | rarity; }

    // splitmix64 — a pure, stateless mixing PRNG. Used to seed the per-category
    // partial Fisher-Yates so the weekly stock is a deterministic function of
    // (periodIndex, categorySalt) alone with no persisted state.
    inline uint64_t SplitMix64(uint64_t& state)
    {
        uint64_t z = (state += 0x9E3779B97F4A7C15ull);
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }

    void EnsureCatalog()
    {
        if (g_loaded)
            return;
        g_loaded = true;   // attempt once; an empty table = empty bazaar grid
        g_catalog.clear();
        g_index.clear();
        g_pool.clear();
        g_prices.clear();

        if (QueryResult r = WorldDatabase.Query(
                "SELECT category, rarity, price_coins, price_shards, enabled "
                "FROM mod_loom_bazaar_price"))
        {
            do
            {
                Field* f = r->Fetch();
                CatPrice p;
                p.coins   = f[2].Get<uint32>();
                p.shards  = f[3].Get<uint32>();
                p.enabled = f[4].Get<uint8>() != 0;
                g_prices[PriceKey(f[0].Get<uint8>(), f[1].Get<uint8>())] = p;
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT entry, category, deliver_type, asset_id, member_ids, rarity, sort_order "
                "FROM mod_loom_bazaar_catalog ORDER BY category, sort_order, entry"))
        {
            do
            {
                Field* f = r->Fetch();
                BazEntry e;
                e.entry     = f[0].Get<uint32>();
                e.category  = f[1].Get<uint8>();
                e.deliver   = ParseDeliver(f[2].Get<std::string>());
                e.assetId   = f[3].Get<uint32>();
                e.rarity    = f[5].Get<uint8>();
                e.sortOrder = f[6].Get<uint32>();
                // member_ids: ';'-joined displayIds (bundles only); skip blanks/zeros.
                std::string mids = f[4].Get<std::string>();
                if (!mids.empty())
                    for (std::string const& tok : Loom::Split(mids, ';'))
                    {
                        uint32 m = uint32(strtoul(tok.c_str(), nullptr, 10));
                        if (m)
                            e.memberIds.push_back(m);
                    }
                if (!e.entry)
                    continue;
                g_index[e.entry] = g_catalog.size();
                g_catalog.push_back(std::move(e));
            } while (r->NextRow());
        }

        // Build the per-category pool of entry ids, each sorted ascending by entry
        // so the deterministic shuffle has a stable, shard-agnostic input order.
        for (BazEntry const& e : g_catalog)
            g_pool[e.category].push_back(e.entry);
        for (auto& kv : g_pool)
            std::sort(kv.second.begin(), kv.second.end());

        LOG_INFO("module", "mod-loom: bazaar catalog loaded ({} entries, {} priced (cat,rarity) pairs, {} categories).",
                 uint32(g_catalog.size()), uint32(g_prices.size()), uint32(g_pool.size()));
    }

    BazEntry const* FindEntry(uint32 entryId)
    {
        auto it = g_index.find(entryId);
        return it == g_index.end() ? nullptr : &g_catalog[it->second];
    }

    // ── deterministic weekly rotation ─────────────────────────────────────────
    // periodIndex = floor((now - epoch) / periodSeconds). Pure; no persisted state.
    uint32 CurrentPeriodIndex()
    {
        int64_t now   = int64_t(time(nullptr));
        int64_t epoch = int64_t(g_epochOffset);
        int64_t span  = now - epoch;
        if (span < 0)
            span = 0;
        uint32 per = g_periodSeconds ? g_periodSeconds : 604800;
        return uint32(uint64_t(span) / per);
    }

    // Seconds until the current period rolls over (for the client countdown).
    uint32 SecondsToRotation()
    {
        uint32 per = g_periodSeconds ? g_periodSeconds : 604800;
        int64_t now   = int64_t(time(nullptr));
        int64_t epoch = int64_t(g_epochOffset);
        int64_t span  = now - epoch;
        if (span < 0)
            span = 0;
        int64_t into = int64_t(uint64_t(span) % per);
        int64_t left = int64_t(per) - into;
        return left > 0 ? uint32(left) : per;
    }

    // The deterministic K-subset of a category's pool for the CURRENT period.
    // Sort the pool by entry (done at load), then run a partial Fisher-Yates over
    // a local copy seeded purely by (periodIndex, categorySalt) splitmix64: pick
    // the first K positions. Returns the chosen entry ids (in pick order). Same K
    // for every shard, deterministic across relogs, no state stored anywhere.
    std::vector<uint32> ComputeStock(uint8 category)
    {
        std::vector<uint32> out;
        auto pit = g_pool.find(category);
        if (pit == g_pool.end() || pit->second.empty())
            return out;

        std::vector<uint32> pool = pit->second;        // entry-sorted copy
        uint32 n = uint32(pool.size());

        auto sit = g_slots.find(category);
        uint32 k = sit != g_slots.end() ? sit->second : n;
        if (k > n)
            k = n;
        if (k == 0)
            return out;

        // Seed: fold periodIndex and a per-category salt into the splitmix64 state.
        // Distinct categories get distinct streams (so item & mount rotations are
        // independent), and the stock advances exactly once per period.
        uint64_t categorySalt = 0xA24BAED4963EE407ull + (uint64_t(category) * 0x100000001B3ull);
        uint64_t state = (uint64_t(CurrentPeriodIndex()) * 0x9E3779B97F4A7C15ull) ^ categorySalt;

        // Partial Fisher-Yates: for the first k positions, swap pool[i] with a
        // uniformly-chosen pool[j], i <= j < n. Modulo bias over a 64-bit draw into
        // a <=few-thousand range is negligible and (crucially) deterministic.
        out.reserve(k);
        for (uint32 i = 0; i < k; ++i)
        {
            uint32 range = n - i;
            uint32 j = i + uint32(SplitMix64(state) % range);
            std::swap(pool[i], pool[j]);
            out.push_back(pool[i]);
        }
        return out;
    }

    // True if `entry` is part of THIS period's stock for its category (anti-replay).
    bool InCurrentStock(BazEntry const& e)
    {
        std::vector<uint32> stock = ComputeStock(e.category);
        for (uint32 id : stock)
            if (id == e.entry)
                return true;
        return false;
    }

    // (category,rarity) price with a rarity-0 fallback for that category.
    bool ResolvePrice(uint8 category, uint8 rarity, CatPrice& out)
    {
        auto it = g_prices.find(PriceKey(category, rarity));
        if (it == g_prices.end())
            it = g_prices.find(PriceKey(category, 0));
        if (it == g_prices.end() || !it->second.enabled)
            return false;
        out = it->second;
        return true;
    }

    // ── schema self-heal ──────────────────────────────────────────────────────
    // The Bazaar grants transmogs into account_loom_appearances (owned by
    // LoomCollections, but we CREATE IF NOT EXISTS here too so a purchase never
    // hits a missing-table error if Collections is disabled), and tracks mount
    // ownership in its OWN ledger account_loom_bazaar_purchases (mounts have no
    // appearance row to mark "owned"). Idempotent, MySQL 8.4-safe.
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
            "CREATE TABLE IF NOT EXISTS `account_loom_bazaar_purchases` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`entry` INT UNSIGNED NOT NULL,"
            "`purchased_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "PRIMARY KEY (`account`, `entry`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    }

    // ── per-account ownership lookups (one query each; Bazaar opened rarely) ────
    std::unordered_set<uint32> LoadOwnedAppearances(uint32 account)
    {
        std::unordered_set<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT display_id FROM account_loom_appearances WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    std::unordered_set<uint32> LoadOwnedBazaarEntries(uint32 account)
    {
        std::unordered_set<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT entry FROM account_loom_bazaar_purchases WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    // owned: transmog -> appearance set has the displayId; mount -> purchase ledger
    // has the entry; bundle -> ALL member displayIds are in the appearance set.
    bool Owns(BazEntry const& e,
              std::unordered_set<uint32> const& apps,
              std::unordered_set<uint32> const& bazEntries)
    {
        switch (e.deliver)
        {
            case DELIVER_TRANSMOG:
                return apps.find(e.assetId) != apps.end();
            case DELIVER_MOUNT:
                return bazEntries.find(e.entry) != bazEntries.end();
            case DELIVER_BUNDLE:
                if (e.memberIds.empty())
                    return false;
                for (uint32 m : e.memberIds)
                    if (apps.find(m) == apps.end())
                        return false;
                return true;
        }
        return false;
    }

    // ── outbound push ─────────────────────────────────────────────────────────
    std::string BuildCatalogBody(Player* player)
    {
        EnsureCatalog();
        uint32 account = player->GetSession()->GetAccountId();
        std::unordered_set<uint32> apps       = LoadOwnedAppearances(account);
        std::unordered_set<uint32> bazEntries = LoadOwnedBazaarEntries(account);

        uint32 coins  = player->GetItemCount(CURRENCY_COIN_ITEM,  false);
        uint32 shards = player->GetItemCount(CURRENCY_SHARD_ITEM, false);

        std::ostringstream ss;
        // 1) header: currency ids + balances + seconds until the next rotation.
        ss << CURRENCY_COIN_ITEM << ',' << CURRENCY_SHARD_ITEM << ','
           << coins << ',' << shards << ',' << SecondsToRotation();

        // 2) prices: "P<cat>:<rarity>:<coins>:<shards>;..." (every enabled tier).
        ss << '|';
        for (auto const& kv : g_prices)
        {
            if (!kv.second.enabled)
                continue;
            uint8 cat    = uint8(kv.first >> 8);
            uint8 rarity = uint8(kv.first & 0xFF);
            ss << 'P' << uint32(cat) << ':' << uint32(rarity) << ':'
               << kv.second.coins << ':' << kv.second.shards << ';';
        }

        // 3) CURRENT period's stock only, per category, '---'-delimited records:
        //    "<entry>#<cat>#<deliverType>#<assetId>#<rarity>#<owned0|1>"
        ss << '|';
        bool first = true;
        for (uint8 cat : { CAT_ITEMS, CAT_BUNDLES, CAT_MOUNTS })
        {
            for (uint32 entryId : ComputeStock(cat))
            {
                BazEntry const* e = FindEntry(entryId);
                if (!e)
                    continue;
                if (!first)
                    ss << "---";
                first = false;
                ss << e->entry << '#' << uint32(e->category) << '#' << uint32(e->deliver)
                   << '#' << e->assetId << '#' << uint32(e->rarity) << '#'
                   << (Owns(*e, apps, bazEntries) ? '1' : '0');
            }
        }
        return ss.str();
    }

    void PushCatalog(Player* player)
    {
        if (player && player->GetSession())
            Loom::Send(player, Loom::SS::SEND_BAZAAR_CATALOG, BuildCatalogBody(player));
    }

    // ── delivery (account-wide grant) ─────────────────────────────────────────
    // transmog -> INSERT IGNORE the displayId into account_loom_appearances.
    // mount    -> bag-room probe, AddItem(itemId,1), INSERT IGNORE the entry into
    //             the Bazaar ledger (the "owned" marker for mounts).
    // bundle   -> INSERT IGNORE every member displayId into account_loom_appearances.
    // Returns false only on a real failure (mount: no bag room). 'failReason' is set
    // on false so the caller can reply with the precise reason.
    bool Deliver(Player* player, uint32 account, BazEntry const& e, char const*& failReason)
    {
        switch (e.deliver)
        {
            case DELIVER_TRANSMOG:
                if (!e.assetId)
                {
                    failReason = "deliver";
                    return false;
                }
                CharacterDatabase.DirectExecute(
                    "INSERT IGNORE INTO account_loom_appearances (account, display_id) VALUES ({}, {})",
                    account, e.assetId);
                return true;

            case DELIVER_MOUNT:
            {
                if (!e.assetId)
                {
                    failReason = "deliver";
                    return false;
                }
                // Bag-room probe before AddItem so we never half-deliver.
                ItemPosCountVec dest;
                if (player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, e.assetId, 1) != EQUIP_ERR_OK)
                {
                    failReason = "full";
                    return false;
                }
                if (!player->AddItem(e.assetId, 1))
                {
                    failReason = "deliver";
                    return false;
                }
                CharacterDatabase.DirectExecute(
                    "INSERT IGNORE INTO account_loom_bazaar_purchases (account, entry) VALUES ({}, {})",
                    account, e.entry);
                return true;
            }

            case DELIVER_BUNDLE:
                if (e.memberIds.empty())
                {
                    failReason = "deliver";
                    return false;
                }
                for (uint32 m : e.memberIds)
                    CharacterDatabase.DirectExecute(
                        "INSERT IGNORE INTO account_loom_appearances (account, display_id) VALUES ({}, {})",
                        account, m);
                return true;
        }
        failReason = "deliver";
        return false;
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
            Loom::Send(player, Loom::SS::SEND_BAZAAR_PURCHASE_RESULT,
                       std::string("0,") + reason);
            PushCatalog(player);   // refresh owned/balance/rotation state
        };

        uint32 entryId = uint32(strtoul(body.c_str(), nullptr, 10));
        BazEntry const* e = FindEntry(entryId);
        if (!e)
        {
            reject("bad");
            return;
        }

        // Anti-replay: the entry must be in the CURRENT period's rotation. A client
        // that cached last week's stock (or forged an entry id) is rejected here.
        if (!InCurrentStock(*e))
        {
            reject("stock");
            return;
        }

        uint32 account = player->GetSession()->GetAccountId();

        // Already owned? Refuse so currency is never spent on a no-op grant.
        std::unordered_set<uint32> apps       = LoadOwnedAppearances(account);
        std::unordered_set<uint32> bazEntries = LoadOwnedBazaarEntries(account);
        if (Owns(*e, apps, bazEntries))
        {
            reject("owned");
            return;
        }

        // Price: (category, rarity) with a rarity-0 category fallback.
        CatPrice price;
        if (!ResolvePrice(e->category, e->rarity, price))
        {
            reject("bad");
            return;
        }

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

        // DELIVER BEFORE DEBIT so a delivery failure never eats the currency.
        char const* failReason = "deliver";
        if (!Deliver(player, account, *e, failReason))
        {
            reject(failReason);
            return;
        }

        // Debit both bag-item currencies. The HasEnough checks above guarantee
        // DestroyItemCount removes the full amount (handlers are serialized on the
        // world thread, so no concurrent debit can race).
        if (price.coins)
            player->DestroyItemCount(CURRENCY_COIN_ITEM,  price.coins,  true);
        if (price.shards)
            player->DestroyItemCount(CURRENCY_SHARD_ITEM, price.shards, true);

        // ALSO decrement the authoritative character_manastorm_currency ledger.
        // Without this, LoomManastorm::ReconcileCurrencyItems would top the items
        // back up on the buyer's next login (ledger > bag items => refund). Clamp
        // at 0 so a stale/under-counted ledger can never go negative.
        //   coins -> Coins (1297307) · bolts -> Soul-Shards (1297308)
        if (price.coins || price.shards)
            CharacterDatabase.Execute(
                "UPDATE character_manastorm_currency "
                "SET coins = GREATEST(0, CAST(coins AS SIGNED) - {}), "
                "    bolts = GREATEST(0, CAST(bolts AS SIGNED) - {}) "
                "WHERE guid = {}",
                price.coins, price.shards, player->GetGUID().GetCounter());

        ch.PSendSysMessage("|cff44ff44[Bazaar]|r Purchased for {} Coins and {} Shards. "
                           "Apply it for free in the Wardrobe / Collections panel.",
                           price.coins, price.shards);

        Loom::Send(player, Loom::SS::SEND_BAZAAR_PURCHASE_RESULT,
                   "1," + std::to_string(entryId));
        PushCatalog(player);   // repaint owned flags + updated balances
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomBazaarWorldScript : public WorldScript
{
public:
    LoomBazaarWorldScript() : WorldScript("LoomBazaarWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Bazaar.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);

        g_periodSeconds = sConfigMgr->GetOption<uint32>("Loom.Bazaar.PeriodSeconds", 604800);
        g_epochOffset   = sConfigMgr->GetOption<uint32>("Loom.Bazaar.EpochOffset", 0);
        g_slots.clear();
        g_slots[CAT_ITEMS]   = sConfigMgr->GetOption<uint32>("Loom.Bazaar.Slots.Items",   70);
        g_slots[CAT_MOUNTS]  = sConfigMgr->GetOption<uint32>("Loom.Bazaar.Slots.Mounts",  15);
        g_slots[CAT_BUNDLES] = sConfigMgr->GetOption<uint32>("Loom.Bazaar.Slots.Bundles", 15);

        LOG_INFO("module", "mod-loom: bazaar {} (period {}s, slots I{}/M{}/B{}).",
                 g_enabled ? "ENABLED" : "DISABLED", g_periodSeconds,
                 g_slots[CAT_ITEMS], g_slots[CAT_MOUNTS], g_slots[CAT_BUNDLES]);
        if (!g_enabled)
            return;

        // ONE handler per opcode (LoomComm is last-wins). Fresh 2710 band.
        Loom::RegisterHandler(Loom::CS::REQUEST_BAZAAR_CATALOG,  OnCatalogReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_BAZAAR_PURCHASE, OnPurchase);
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

void AddSC_loom_bazaar()
{
    new LoomBazaarWorldScript();
}
