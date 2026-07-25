/*
 * mod-loom-loot — Affix Collection (account-wide gold-unlock store)
 *
 *   Implements AFFIX_COLLECTION_DESIGN.md §1/§3/§4/§6 on the SERVER side.
 *
 *   Model: unlocking an affix is a one-time, account-wide GOLD purchase, keyed
 *   by the catalog key affixId = kind*1000 + poolId (prefix 1-30, suffix
 *   1001-1010). Once unlocked, APPLYING that affix to a piece of gear is FREE,
 *   up to the item's TierAffixCount[itemTier] cap, and the player chooses
 *   exactly which owned affix to place (chosen, not random — see
 *   LoomLoot_ApplyChosenAffix in mod_loom_loot.cpp).
 *
 *   This unit owns:
 *     - the account_loom_affixes table (EnsureSchema, idempotent, MySQL 8.4)
 *     - the derived 40-row affix catalog (built from g_LoomAffixPrefixes /
 *       g_LoomAffixSuffixes already loaded at startup — no second source of truth)
 *     - the g_affixesByAccount RAM mirror (loaded on login, erased on logout)
 *     - the four CS handlers (REQUEST 2600-2603) and their SS replies (2600-2603)
 *
 *   Opcodes (clean 2600 band; canonical registry mod-loom/src/LoomComm.h):
 *     CS 2600 REQUEST_AFFIX_COLLECTION        -> SS 2600 SEND_AFFIX_COLLECTION
 *     CS 2601 REQUEST_AFFIX_UNLOCK            -> SS 2601 SEND_AFFIX_UNLOCK_RESULT
 *     CS 2602 REQUEST_AFFIX_COLLECTION_APPLY  -> SS 2602 SEND_AFFIX_COLLECTION_APPLY_RESULT
 *     CS 2603 REQUEST_AFFIX_GRANT_ALL         -> SS 2603 SEND_AFFIX_GRANT_ALL_RESULT
 *
 *   No new world seed: the catalog derives from the existing affix pools. The
 *   account_loom_affixes table is created at runtime by EnsureSchema() (an
 *   idempotent base-SQL mirror also ships for fresh-install clarity).
 */

#include "mod_loom_loot.h"
#include "LoomComm.h"
#include "Config.h"
#include "ScriptMgr.h"
#include "Player.h"
#include "Item.h"
#include "WorldSession.h"
#include "WorldSessionMgr.h"
#include <mutex>
#include <unordered_map>
#include <unordered_set>
#include <string>
#include <sstream>
#include <cmath>

// ============================================================================
// Catalog key helpers — affixId = kind*1000 + poolId.
//   kind 0 (prefix) -> 1..30 stay 1..30
//   kind 1 (suffix) -> 1001..1010
// This single-integer key sidesteps the prefix/suffix poolId overlap (both
// pools start their ids at 1).
// ============================================================================

static constexpr uint32 LOOM_AFFIX_KIND_STRIDE = 1000u;

static inline uint32 LoomAffix_MakeId(uint8 kind, uint32 poolId)
{
    return static_cast<uint32>(kind) * LOOM_AFFIX_KIND_STRIDE + poolId;
}

static inline void LoomAffix_DecodeId(uint32 affixId, uint8& kind, uint32& poolId)
{
    kind   = static_cast<uint8>(affixId / LOOM_AFFIX_KIND_STRIDE);
    poolId = affixId % LOOM_AFFIX_KIND_STRIDE;
}

// 1 gold = 10000 copper.
static constexpr uint32 LOOM_AFFIX_COPPER_PER_GOLD = 10000u;

// Unlock cost in GOLD by the affix's "introduced at" tier (1=Titanforged ..
// 8=Sylestrial). Ascending-prestige unlock curve. Index by LootTier
// (0=Normal is never a catalog entry).
static uint32 LoomAffix_GoldCostForTier(LootTier tier)
{
    switch (tier)
    {
        case LOOM_TIER_TITANFORGED: return 25;    // T1
        case LOOM_TIER_LIGHTFORGED: return 50;    // T2
        case LOOM_TIER_WARFORGED:   return 75;    // T3
        case LOOM_TIER_DOOMFORGED:  return 100;   // T4
        case LOOM_TIER_LOOMFORGED:  return 150;   // T5
        case LOOM_TIER_SYNFORGED:   return 250;   // T6
        case LOOM_TIER_RAMFORGED:   return 400;   // T7
        case LOOM_TIER_SYLESTRIAL:  return 600;   // T8
        default:                    return 0;     // Normal — no catalog entry
    }
}

// ============================================================================
// Catalog row (derived from the loaded pools).
//   affixId = catalog key; kind/poolId decode it; tier = first nonzero-weight
//   tier (the "introduced at" tier, which sets the unlock price + browse group);
//   goldCost = LoomAffix_GoldCostForTier(tier); statType + display name copied
//   from the pool entry.
// ============================================================================

struct LoomAffixCatalogEntry
{
    uint32   affixId  = 0;
    uint8    kind     = LOOM_AFFIX_PREFIX;
    uint32   poolId   = 0;
    LootTier tier     = LOOM_TIER_TITANFORGED;
    uint32   goldCost = 0;     // GOLD (not copper)
    uint8    statType = 0;
    std::string name;          // browse label
};

// Built once at startup (and on .reload config) after the pools are loaded.
static std::vector<LoomAffixCatalogEntry> g_affixCatalog;

// Serialized catalog string (right side of the SEND_AFFIX_COLLECTION body):
//   "<affixId>,<tier>,<gold>,<stat>,<name>;..."
// Tier is sent 1-indexed (1=Titanforged .. 8=Sylestrial). Rebuilt whenever
// g_affixCatalog is rebuilt.
static std::string g_affixCatalogStr;

// Tier-meta header — makes the client panel DATA-DRIVEN for N forged tiers.
//   "<count>;<idx>,<label>,<hex>;<idx>,<label>,<hex>;..."
//   count = number of forged tiers (LOOM_TIER_MAX-1); idx = 1-indexed tier;
//   label = LOOM_TIER_NAMES[idx]; hex = LOOM_TIER_COLORS[idx] minus the "|cff"
//   prefix. The client builds its TIER_LABEL/TIER_HEX/group loops from this so
//   future flag-set changes are server-only. Built once with the catalog.
static std::string g_tierMetaStr;

// Strip a leading "|cff" (or "|c" + 2 alpha hex) from a Loom colour token,
// leaving the 6-hex RRGGBB the client expects. Defensive: returns "ffffff" if
// the token is malformed.
static std::string LoomAffix_HexFromColor(char const* color)
{
    std::string s = color ? color : "";
    // Tokens are of the form "|cffRRGGBB" (10 chars). Take the trailing 6.
    if (s.size() >= 6)
        return s.substr(s.size() - 6);
    return "ffffff";
}

// Effective attunement DIVIDEND percent per forged tier (Titanforged..Sylestrial). MIRRORS the
// per-tier ladder in mod-loom LoomAttunement.cpp (base 5% + additional {2,4,6,8,10,15,17.5,20}).
// Display-only here — the panel shows "+N% attunement" per tier group. Kept as a literal table
// because mod-loom-loot does not link mod-loom; if the LoomAttunement ladder changes, update both.
// Index by LootTier (0..8); tier 0 (untiered) = the base 5% floor.
static const double k_tierDividendPct[LOOM_TIER_MAX] =
{
    5.0,    // Normal / untiered (base floor)
    7.0,    // Titanforged
    9.0,    // Lightforged
    11.0,   // Warforged
    13.0,   // Doomforged
    15.0,   // Loomforged
    20.0,   // Synforged
    22.5,   // Ramforged
    25.0,   // Sylestrial
};

static void LoomAffix_BuildTierMeta()
{
    std::ostringstream ss;
    uint32 count = LOOM_TIER_MAX - 1;   // forged tiers only (exclude Normal=0)
    ss << count;
    // Extended record (2026-06-24): "<idx>,<label>,<hex>,<gradStart>,<gradEnd>,<dividendPct>".
    // The trailing fields let the client render the 2-stop tier gradient + show the attunement
    // stat bonus per tier. Older clients that parse only the first 3 fields ignore the rest.
    for (uint8 t = LOOM_TIER_TITANFORGED; t < LOOM_TIER_MAX; ++t)
    {
        // dividend percent printed without a trailing ".0" for whole numbers (7 not 7.0), but .5 kept.
        double dp = k_tierDividendPct[t];
        std::ostringstream dps;
        if (dp == std::floor(dp)) dps << uint32(dp);
        else                      dps << dp;
        ss << ';' << uint32(t) << ','
           << LOOM_TIER_NAMES[t] << ','
           << LoomAffix_HexFromColor(LOOM_TIER_COLORS[t]) << ','
           << LOOM_TIER_GRADIENT[t][0] << ','
           << LOOM_TIER_GRADIENT[t][1] << ','
           << dps.str();
    }
    g_tierMetaStr = ss.str();
}

// Lowest nonzero-weight tier of a weight array == the affix's "introduced at"
// tier. Returns LOOM_TIER_MAX if the affix is unavailable on every tier.
template <typename TAffix>
static LootTier LoomAffix_IntroducedTier(TAffix const& a)
{
    for (uint8 t = LOOM_TIER_TITANFORGED; t < LOOM_TIER_MAX; ++t)
        if (a.tierWeights[t] > 0)
            return static_cast<LootTier>(t);
    return LOOM_TIER_MAX;
}

// Rebuild g_affixCatalog + g_affixCatalogStr from the in-memory pools. Called
// from OnAfterConfigLoad AFTER LoomLoot_LoadAffixDefinitions() has run.
static void LoomAffix_BuildCatalog()
{
    g_affixCatalog.clear();

    auto addEntry = [](uint8 kind, uint32 poolId, LootTier tier,
                       uint8 statType, std::string const& name)
    {
        LoomAffixCatalogEntry e;
        e.affixId  = LoomAffix_MakeId(kind, poolId);
        e.kind     = kind;
        e.poolId   = poolId;
        e.tier     = tier;
        e.goldCost = LoomAffix_GoldCostForTier(tier);
        e.statType = statType;
        e.name     = name;
        g_affixCatalog.push_back(std::move(e));
    };

    for (auto const& p : g_LoomAffixPrefixes)
    {
        LootTier tier = LoomAffix_IntroducedTier(p);
        if (tier >= LOOM_TIER_MAX) continue;            // never offered — skip
        addEntry(LOOM_AFFIX_PREFIX, p.id, tier, p.statType, p.name);
    }
    for (auto const& s : g_LoomAffixSuffixes)
    {
        LootTier tier = LoomAffix_IntroducedTier(s);
        if (tier >= LOOM_TIER_MAX) continue;
        addEntry(LOOM_AFFIX_SUFFIX, s.id, tier, s.statType, s.namePattern);
    }

    // Serialize once: "<affixId>,<tier1idx>,<gold>,<stat>,<name>;..."
    std::ostringstream ss;
    for (size_t i = 0; i < g_affixCatalog.size(); ++i)
    {
        LoomAffixCatalogEntry const& e = g_affixCatalog[i];
        if (i) ss << ';';
        // tier sent 1-indexed (Titanforged=1 .. Sylestrial=8) for the client
        // browse groups; the client builds its groups data-driven from the
        // tier-meta header (see LoomAffix_BuildTierMeta / PushCollection).
        ss << e.affixId << ','
           << uint32(e.tier) << ','
           << e.goldCost     << ','
           << uint32(e.statType) << ','
           << e.name;
    }
    g_affixCatalogStr = ss.str();

    LoomAffix_BuildTierMeta();

    LOG_INFO("module", "[mod-loom-loot] Affix catalog built: {} entries, {} forged tiers.",
             g_affixCatalog.size(), uint32(LOOM_TIER_MAX - 1));
}

// O(1)-ish catalog lookup by affixId. Linear over <=40 entries — negligible.
static LoomAffixCatalogEntry const* LoomAffix_FindCatalogEntry(uint32 affixId)
{
    for (auto const& e : g_affixCatalog)
        if (e.affixId == affixId)
            return &e;
    return nullptr;
}

// ============================================================================
// RAM mirror of the account collection.
//   g_affixesByAccount : account -> set of owned affixIds.
//   Loaded once per login (SELECT affixId ... WHERE account = {}), erased on
//   logout. Every ownership test is RAM-only. Mirrors LoomCollections'
//   GetOrLoadIllusions pattern.
// ============================================================================

static std::unordered_map<uint32, std::unordered_set<uint32>> g_affixesByAccount;

// Synchronous per-login load (matches LoomCollections::GetOrLoadIllusions; the
// login push that follows needs the populated set in hand). Re-entrant-safe:
// re-loading an account overwrites its set with the authoritative DB state.
static std::unordered_set<uint32>& LoomAffix_GetOrLoadAccount(uint32 account)
{
    auto it = g_affixesByAccount.find(account);
    if (it != g_affixesByAccount.end())
        return it->second;

    std::unordered_set<uint32>& owned = g_affixesByAccount[account];
    if (QueryResult qr = CharacterDatabase.Query(
            "SELECT affixId FROM account_loom_affixes WHERE account = {}", account))
    {
        do { owned.insert(qr->Fetch()[0].Get<uint32>()); }
        while (qr->NextRow());
    }
    return owned;
}

// ============================================================================
// Schema — account_loom_affixes (idempotent, MySQL 8.4, no USE).
//   CREATE TABLE IF NOT EXISTS runs unconditionally. The self-healing additive
//   ALTER probes INFORMATION_SCHEMA before ADD COLUMN so a re-run never errors
//   on an already-present column. Called from OnStartup (DB connected).
// ============================================================================

static void LoomAffix_EnsureSchema()
{
    CharacterDatabase.DirectExecute(
        "CREATE TABLE IF NOT EXISTS `account_loom_affixes` ("
        "`account`      INT UNSIGNED NOT NULL,"
        "`affixId`      INT UNSIGNED NOT NULL,"
        "`collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
        "PRIMARY KEY (`account`,`affixId`),"
        "KEY `idx_account` (`account`)"
        ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

    // Self-healing additive ALTER: probe before ADD COLUMN so older realms whose
    // table predates collected_at get it without erroring on re-run.
    if (QueryResult qr = CharacterDatabase.Query(
            "SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS "
            "WHERE TABLE_SCHEMA = DATABASE() "
            "AND TABLE_NAME = 'account_loom_affixes' "
            "AND COLUMN_NAME = 'collected_at'"))
    {
        if (qr->Fetch()[0].Get<uint64>() == 0)
            CharacterDatabase.DirectExecute(
                "ALTER TABLE account_loom_affixes "
                "ADD COLUMN collected_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP");
    }
}

// ============================================================================
// Collection push — SS 2600 SEND_AFFIX_COLLECTION.
//   Body: "<tierMeta>~<ownedCsv>|<catalogStr>"
//     <tierMeta>    = "<count>;<idx>,<label>,<hex>;..." (g_tierMetaStr) — the
//                     client builds its tier groups/labels/colours from this.
//     <ownedCsv>    = comma list of owned affixIds for this account
//     <catalogStr>  = the full catalog (g_affixCatalogStr)
//   The '~' separates the tier-meta header from the legacy "<owned>|<catalog>"
//   body, so an older client that splits on the FIRST '~' (or ignores it) still
//   functions; the new client reads the meta then the legacy body.
//   One push answers REQUEST 2600 and login. LoomNet auto-chunks/reassembles.
// ============================================================================

static void LoomAffix_PushCollection(Player* player)
{
    if (!player || !player->GetSession())
        return;

    uint32 account = player->GetSession()->GetAccountId();
    std::unordered_set<uint32> const& owned = LoomAffix_GetOrLoadAccount(account);

    std::ostringstream ss;
    ss << g_tierMetaStr << '~';
    bool first = true;
    for (uint32 id : owned)
    {
        if (!first) ss << ',';
        ss << id;
        first = false;
    }
    ss << '|' << g_affixCatalogStr;

    Loom::Send(player, Loom::SS::SEND_AFFIX_COLLECTION, ss.str());
}

// ============================================================================
// CS 2600 REQUEST_AFFIX_COLLECTION — client asks for catalog + collection.
// ============================================================================
static void OnRequestAffixCollection(Player* player, std::string const& /*body*/)
{
    if (!player || !g_LoomConfig.Enable)
        return;
    LoomAffix_PushCollection(player);
}

// ============================================================================
// CS 2601 REQUEST_AFFIX_UNLOCK — body "<affixId>". Account-wide gold purchase.
//   1. Reject a forged / non-catalog affixId (defence-in-depth).
//   2. Already owned -> "0,owned" (no charge).
//   3. cost = goldCost * 10000 copper; !HasEnoughMoney -> "0,gold".
//   4. ModifyMoney(-int32 cost); INSERT IGNORE; insert into RAM set.
//   5. Push fresh SEND_AFFIX_COLLECTION + "1,<affixId>".
// ============================================================================
static void OnRequestAffixUnlock(Player* player, std::string const& body)
{
    if (!player || !player->GetSession() || !g_LoomConfig.Enable)
        return;

    auto reply = [&](std::string const& msg)
    { Loom::Send(player, Loom::SS::SEND_AFFIX_UNLOCK_RESULT, msg); };

    uint32 affixId = 0;
    try { affixId = static_cast<uint32>(std::stoul(body)); }
    catch (...) { reply("0,bad"); return; }

    LoomAffixCatalogEntry const* e = LoomAffix_FindCatalogEntry(affixId);
    if (!e)
    {
        reply("0,bad");          // not a real catalog key — forged id
        return;
    }

    uint32 account = player->GetSession()->GetAccountId();
    std::unordered_set<uint32>& owned = LoomAffix_GetOrLoadAccount(account);
    if (owned.find(affixId) != owned.end())
    {
        reply("0,owned");        // already unlocked — no charge
        return;
    }

    uint32 costCopper = e->goldCost * LOOM_AFFIX_COPPER_PER_GOLD;
    if (!player->HasEnoughMoney(static_cast<int32>(costCopper)))
    {
        reply("0,gold");
        return;
    }

    // Charge gold (negative int32 == spend), then persist + update RAM.
    player->ModifyMoney(-static_cast<int32>(costCopper));
    CharacterDatabase.Execute(
        "INSERT IGNORE INTO account_loom_affixes (account, affixId) VALUES ({}, {})",
        account, affixId);
    owned.insert(affixId);

    // Repaint the panel (owned list grew) + signal the specific unlock.
    LoomAffix_PushCollection(player);
    reply("1," + std::to_string(affixId));
}

// ============================================================================
// CS 2602 REQUEST_AFFIX_COLLECTION_APPLY — body "<affixId>,<bag>,<slot>".
//   Apply a CHOSEN, owned affix to gear, FREE, up to the item's tier cap.
//   bag/slot are SERVER coords (the client already converted — design §6).
//   1. Parse; resolve Item* via GetItemByPos(bag, slot). Null -> "0,item".
//   2. Ownership: affixId in g_affixesByAccount[account]? else "0,locked".
//   3. LoomLoot_ApplyChosenAffix does the cap + stat-dedupe + persist + live
//      apply of the chosen affix; returns a reason on failure.
//   4. Success -> "1,<affixName>"; failure -> "0,<reason>". No gold charged.
// ============================================================================
static void OnRequestAffixCollectionApply(Player* player, std::string const& body)
{
    if (!player || !player->GetSession() || !g_LoomConfig.Enable)
        return;

    auto reply = [&](std::string const& msg)
    { Loom::Send(player, Loom::SS::SEND_AFFIX_COLLECTION_APPLY_RESULT, msg); };

    std::vector<std::string> parts = Loom::Split(body, ',');
    if (parts.size() < 3)
    {
        reply("0,bad");
        return;
    }

    uint32 affixId = 0;
    int    bag = -1, slot = -1;
    try
    {
        affixId = static_cast<uint32>(std::stoul(parts[0]));
        bag     = std::stoi(parts[1]);
        slot    = std::stoi(parts[2]);
    }
    catch (...) { reply("0,bad"); return; }

    LoomAffixCatalogEntry const* e = LoomAffix_FindCatalogEntry(affixId);
    if (!e)
    {
        reply("0,bad");
        return;
    }

    // Ownership (RAM-only).
    uint32 account = player->GetSession()->GetAccountId();
    std::unordered_set<uint32> const& owned = LoomAffix_GetOrLoadAccount(account);
    if (owned.find(affixId) == owned.end())
    {
        reply("0,locked");
        return;
    }

    // Resolve the target item from server bag/slot coords.
    Item* item = player->GetItemByPos(static_cast<uint8>(bag), static_cast<uint8>(slot));
    if (!item)
    {
        reply("0,item");
        return;
    }

    // Decode (kind, poolId) and hand off to the chosen-affix applier. It enforces
    // Uncommon+, the item-tier cap, stat-dedupe, and affix validity, persisting +
    // applying live on success. Free of charge — applying an owned affix is free.
    uint8  kind   = LOOM_AFFIX_PREFIX;
    uint32 poolId = 0;
    LoomAffix_DecodeId(affixId, kind, poolId);

    std::string affixName, reason;
    if (LoomLoot_ApplyChosenAffix(player, item, kind, poolId, affixName, reason))
        reply("1," + affixName);
    else
        reply("0," + (reason.empty() ? std::string("bad") : reason));
}

// ============================================================================
// CS 2603 REQUEST_AFFIX_GRANT_ALL — GM only. Unlock every catalog affix.
//   1. GM gate: GetSecurity() >= SEC_GAMEMASTER, else "0,perm".
//   2. One transaction, lock-step with RAM: INSERT IGNORE every catalog row +
//      insert into the RAM set. Commit.
//   3. Push SEND_AFFIX_COLLECTION + "1,<count>".
// ============================================================================
static void OnRequestAffixGrantAll(Player* player, std::string const& /*body*/)
{
    if (!player || !player->GetSession() || !g_LoomConfig.Enable)
        return;

    auto reply = [&](std::string const& msg)
    { Loom::Send(player, Loom::SS::SEND_AFFIX_GRANT_ALL_RESULT, msg); };

    if (player->GetSession()->GetSecurity() < SEC_GAMEMASTER)
    {
        reply("0,perm");
        return;
    }

    uint32 account = player->GetSession()->GetAccountId();
    std::unordered_set<uint32>& owned = LoomAffix_GetOrLoadAccount(account);

    CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
    for (auto const& e : g_affixCatalog)
    {
        trans->Append(
            "INSERT IGNORE INTO account_loom_affixes (account, affixId) VALUES ({}, {})",
            account, e.affixId);
        owned.insert(e.affixId);
    }
    CharacterDatabase.CommitTransaction(trans);

    LoomAffix_PushCollection(player);
    reply("1," + std::to_string(g_affixCatalog.size()));
}

// ============================================================================
// B2 — per-item affix rank upgrade (gold + Emblem of Frost).
//   Effect affixes (Double Shot / Spell Effectiveness) carry a per-instance rank
//   1..8; strength = max_pct/8 * rank. A player pays GOLD + Emblems of Frost to
//   raise one affix's rank on one item. Cost is indexed by the TARGET rank.
// ============================================================================

// Cost to go rank (r-1) -> r, indexed by target rank. [0]/[1] unused (rank 1 is
// the free starting rank). TUNABLE via config multipliers below.
static const uint32 k_upgradeGold[9] = { 0, 0,   50, 100, 200, 350, 600, 1000, 1750 };
static const uint32 k_upgradeEmb [9] = { 0, 0,    1,   2,   3,   5,   8,   12,   18 };

// Config (set in OnAfterConfigLoad). Emblem of Frost = item 49426.
static bool   g_affixUpgradeEnable  = true;
static uint32 g_affixEmblemItemId   = 49426;
static float  g_affixUpgradeGoldMul = 1.0f;   // scales the gold curve only
static float  g_affixUpgradeEmbMul  = 1.0f;   // scales the emblem curve only

static inline uint32 LoomAffix_UpgradeGold(uint8 targetRank)
{
    if (targetRank < 2 || targetRank > 8) return 0;
    return uint32(float(k_upgradeGold[targetRank]) * g_affixUpgradeGoldMul + 0.5f);
}
static inline uint32 LoomAffix_UpgradeEmb(uint8 targetRank)
{
    if (targetRank < 2 || targetRank > 8) return 0;
    return uint32(float(k_upgradeEmb[targetRank]) * g_affixUpgradeEmbMul + 0.5f);
}

// Look up an affix instance's effect kind + display name from the loaded pools.
// Returns effectKind (0 = naming-only) and fills outName.
static uint8 LoomAffix_InstanceEffect(uint8 kind, uint32 affixId, std::string& outName)
{
    if (kind == LOOM_AFFIX_PREFIX)
    {
        if (LoomAffixPrefix const* p = LoomLoot_FindPrefix(affixId)) { outName = p->name; return p->effectKind; }
    }
    else if (kind == LOOM_AFFIX_SUFFIX)
    {
        if (LoomAffixSuffix const* s = LoomLoot_FindSuffix(affixId)) { outName = s->namePattern; return s->effectKind; }
    }
    return 0;
}

// CS 2606 REQUEST_AFFIX_ITEM_STATE — "<bag>,<slot>" -> one row per EFFECT affix on
// the item: "<slotIdx>,<kind>,<affixId>,<rank>,<goldNext>,<embNext>,<name>;..."
static void OnRequestAffixItemState(Player* player, std::string const& body)
{
    if (!player || !player->GetSession() || !g_LoomConfig.Enable)
        return;

    auto reply = [&](std::string const& msg)
    { Loom::Send(player, Loom::SS::SEND_AFFIX_ITEM_STATE, msg); };

    std::vector<std::string> parts = Loom::Split(body, ',');
    if (parts.size() < 2) { reply(""); return; }

    int bag = -1, slot = -1;
    try { bag = std::stoi(parts[0]); slot = std::stoi(parts[1]); }
    catch (...) { reply(""); return; }

    Item* item = player->GetItemByPos(static_cast<uint8>(bag), static_cast<uint8>(slot));
    if (!item) { reply(""); return; }

    // Snapshot the affix instances under the cache lock, then build the payload
    // outside the lock (Loom::Send is heavy; never hold g_LoomMutex across it).
    struct Row { uint8 slotIdx; uint8 kind; uint32 affixId; uint8 rank; };
    std::vector<Row> rows;
    {
        std::lock_guard<std::mutex> lk(g_LoomMutex);
        auto it = g_LoomAffixCache.find(item->GetGUID().GetCounter());
        if (it != g_LoomAffixCache.end())
            for (size_t i = 0; i < it->second.affixes.size(); ++i)
            {
                LoomAffixInstance const& a = it->second.affixes[i];
                if (!LoomLoot_IsAbsorbedAffix(a))
                    rows.push_back({ uint8(i), a.kind, a.affixId, a.rank });
            }
    }

    std::string out;
    for (Row const& r : rows)
    {
        std::string name;
        uint8 const effKind = LoomAffix_InstanceEffect(r.kind, r.affixId, name);
        if (!effKind)                          // only EFFECT affixes are upgradeable
            continue;
        uint8 const next = r.rank >= 8 ? 0 : uint8(r.rank + 1);
        out += std::to_string(r.slotIdx) + "," + std::to_string(r.kind) + "," +
               std::to_string(r.affixId) + "," + std::to_string(r.rank) + "," +
               std::to_string(next ? LoomAffix_UpgradeGold(next) : 0u) + "," +
               std::to_string(next ? LoomAffix_UpgradeEmb(next)  : 0u) + "," +
               name + ";";
    }
    reply(out);
}

// CS 2605 REQUEST_AFFIX_UPGRADE — "<bag>,<slot>,<slotIdx>". Charges gold + emblems,
// bumps the affix instance rank by 1, persists, and re-applies the live effect.
static void OnRequestAffixUpgrade(Player* player, std::string const& body)
{
    if (!player || !player->GetSession() || !g_LoomConfig.Enable)
        return;

    auto reply = [&](std::string const& msg)
    { Loom::Send(player, Loom::SS::SEND_AFFIX_UPGRADE_RESULT, msg); };

    if (!g_affixUpgradeEnable) { reply("0,disabled"); return; }

    std::vector<std::string> parts = Loom::Split(body, ',');
    if (parts.size() < 3) { reply("0,bad"); return; }

    int bag = -1, slot = -1, slotIdx = -1;
    try { bag = std::stoi(parts[0]); slot = std::stoi(parts[1]); slotIdx = std::stoi(parts[2]); }
    catch (...) { reply("0,bad"); return; }
    if (slotIdx < 0) { reply("0,bad"); return; }

    Item* item = player->GetItemByPos(static_cast<uint8>(bag), static_cast<uint8>(slot));
    if (!item) { reply("0,item"); return; }
    uint64 const guid = item->GetGUID().GetCounter();

    // Read the target instance under the cache lock.
    uint8 curRank = 0, kind = 0; uint32 affixId = 0; bool found = false;
    {
        std::lock_guard<std::mutex> lk(g_LoomMutex);
        auto it = g_LoomAffixCache.find(guid);
        if (it != g_LoomAffixCache.end() && size_t(slotIdx) < it->second.affixes.size())
        {
            LoomAffixInstance const& a = it->second.affixes[slotIdx];
            curRank = a.rank; kind = a.kind; affixId = a.affixId; found = true;
        }
    }
    if (!found) { reply("0,noaffix"); return; }

    // Only EFFECT affixes have a meaningful rank.
    std::string name;
    if (!LoomAffix_InstanceEffect(kind, affixId, name)) { reply("0,noeffect"); return; }

    if (curRank >= 8) { reply("0,max"); return; }
    uint8 const targetRank = uint8(curRank + 1);

    uint32 const goldCost = LoomAffix_UpgradeGold(targetRank);
    uint32 const embCost  = LoomAffix_UpgradeEmb(targetRank);
    uint32 const copper   = goldCost * LOOM_AFFIX_COPPER_PER_GOLD;

    // Check BOTH currencies before deducting EITHER.
    if (!player->HasEnoughMoney(static_cast<int32>(copper)))            { reply("0,gold");    return; }
    if (embCost && !player->HasItemCount(g_affixEmblemItemId, embCost)) { reply("0,emblems"); return; }

    if (copper)  player->ModifyMoney(-static_cast<int32>(copper));
    if (embCost) player->DestroyItemCount(g_affixEmblemItemId, embCost, true);

    // Persist + update the RAM cache.
    CharacterDatabase.Execute(
        "UPDATE loom_loot_item_affix_slots SET `rank` = {} WHERE item_guid = {} AND slot_idx = {}",
        uint32(targetRank), guid, uint32(slotIdx));
    {
        std::lock_guard<std::mutex> lk(g_LoomMutex);
        auto it = g_LoomAffixCache.find(guid);
        if (it != g_LoomAffixCache.end() && size_t(slotIdx) < it->second.affixes.size())
            it->second.affixes[slotIdx].rank = targetRank;
    }

    // Re-project stats + re-grant the (now stronger) effect auras if equipped.
    LoomLoot_RebuildItemStatEnchants(item, player);
    LoomAffixEffects_Recompute(player);

    uint8 const nextR = targetRank >= 8 ? 0 : uint8(targetRank + 1);
    reply("1," + std::to_string(targetRank) + "," +
          std::to_string(nextR ? LoomAffix_UpgradeGold(nextR) : 0u) + "," +
          std::to_string(nextR ? LoomAffix_UpgradeEmb(nextR)  : 0u));
}

// ============================================================================
// WorldScript — schema (OnStartup), catalog build + handler registration
// (OnAfterConfigLoad).
// ============================================================================
class LoomLootAffixCollectionWorldScript : public WorldScript
{
public:
    LoomLootAffixCollectionWorldScript()
        : WorldScript("LoomLootAffixCollectionWorldScript") {}

    // DB is connected here (NOT in OnBeforeConfigLoad) — create the table.
    void OnStartup() override
    {
        if (!g_LoomConfig.Enable)
            return;
        LoomAffix_EnsureSchema();
    }

    // Pools are loaded by the main module's OnAfterConfigLoad
    // (LoomLoot_LoadAffixDefinitions). This runs after it (registration order),
    // so the catalog reflects the freshly-loaded pools. Single handler owner.
    void OnAfterConfigLoad(bool /*reload*/) override
    {
        if (!g_LoomConfig.Enable)
            return;

        LoomAffix_BuildCatalog();

        // B2 affix-upgrade tunables (data-tunable, no recompile).
        g_affixUpgradeEnable  = sConfigMgr->GetOption<bool>  ("LoomLoot.Affix.Upgrade.Enable", true);
        g_affixEmblemItemId   = sConfigMgr->GetOption<uint32>("LoomLoot.Affix.Upgrade.EmblemItemId", 49426);
        g_affixUpgradeGoldMul = sConfigMgr->GetOption<float> ("LoomLoot.Affix.Upgrade.GoldMultiplier", 1.0f);
        g_affixUpgradeEmbMul  = sConfigMgr->GetOption<float> ("LoomLoot.Affix.Upgrade.EmblemMultiplier", 1.0f);

        Loom::RegisterHandler(Loom::CS::REQUEST_AFFIX_COLLECTION,       OnRequestAffixCollection);
        Loom::RegisterHandler(Loom::CS::REQUEST_AFFIX_UNLOCK,          OnRequestAffixUnlock);
        Loom::RegisterHandler(Loom::CS::REQUEST_AFFIX_COLLECTION_APPLY, OnRequestAffixCollectionApply);
        Loom::RegisterHandler(Loom::CS::REQUEST_AFFIX_GRANT_ALL,        OnRequestAffixGrantAll);
        Loom::RegisterHandler(Loom::CS::REQUEST_AFFIX_UPGRADE,          OnRequestAffixUpgrade);
        Loom::RegisterHandler(Loom::CS::REQUEST_AFFIX_ITEM_STATE,       OnRequestAffixItemState);
    }
};

// ============================================================================
// PlayerScript — login push + logout RAM erase.
//   Login: load the account's set + push SEND_AFFIX_COLLECTION.
//   Logout: erase the RAM set IFF no other character on the account is still
//   online (the set is account-wide, not character-wide).
// ============================================================================
class LoomLootAffixCollectionPlayerScript : public PlayerScript
{
public:
    LoomLootAffixCollectionPlayerScript()
        : PlayerScript("LoomLootAffixCollectionPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_LoomConfig.Enable || !player || !player->GetSession())
            return;
        // Loads g_affixesByAccount[account] (sync) then pushes the catalog +
        // owned list to the client so the panel renders immediately.
        LoomAffix_PushCollection(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player || !player->GetSession())
            return;

        uint32 account = player->GetSession()->GetAccountId();

        // The RAM set is account-wide: only drop it once the LAST character on
        // the account logs out, so a second online character keeps using it.
        WorldSession* mySession = player->GetSession();
        bool stillOnline = false;
        WorldSessionMgr::SessionMap const& sessions = sWorldSessionMgr->GetAllSessions();
        for (auto const& [id, ws] : sessions)
        {
            if (!ws || ws == mySession)
                continue;
            if (ws->GetAccountId() != account)
                continue;
            Player* p = ws->GetPlayer();
            if (p && p->IsInWorld())
            {
                stillOnline = true;
                break;
            }
        }

        if (!stillOnline)
            g_affixesByAccount.erase(account);
    }
};

void AddSC_loom_loot_affixcollection()
{
    new LoomLootAffixCollectionWorldScript();
    new LoomLootAffixCollectionPlayerScript();
}
