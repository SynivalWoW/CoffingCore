/*
 * mod-loom-loot
 *   See mod_loom_loot.h for architecture notes.
 *
 *   Standalone AzerothCore module. No dependencies on any other module.
 *   Coexists with external affix systems via the AffixesEnable config flag.
 */

#include "mod_loom_loot.h"
#include "ig3_enchant_catalog.h"   // IG-3 (statType,magnitude) -> enchId resolver (generated)
#include "loom_tier_suffix_catalog.h"   // native tier -> ItemRandomSuffix resolver (generated)
#include "LoomComm.h"
#include "LoomLootRules.h"      // per-character loot-filter RULE ENGINE — gates the auto-loot path only
#include "LoomCraft.h"
#include "JoAT.h"               // Jack of All Trades — rank lookups for the bonus-affix hook
#include "ScriptMgr.h"
#include "Config.h"
#include "Chat.h"
#include "ObjectMgr.h"
#include "World.h"
#include "WorldSessionMgr.h"
#include "WorldSession.h"
#include "Map.h"
#include "GameObject.h"
#include "Bag.h"
#include "DBCStores.h"
#include "Random.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "CellImpl.h"
#include <fmt/format.h>
#include <sstream>
#include <algorithm>
#include <list>

// ============================================================================
// Tier display tables
// ============================================================================

// 8 'forged' tiers in ascending prestige. Each tier is a TWO-COLOUR GRADIENT (endpoints A->B, see
// LOOM_TIER_GRADIENT below); chat / item-name / tooltip contexts can't render a gradient, so they use
// the single REPRESENTATIVE colour (LOOM_TIER_COLORS) that best evokes the gradient (user spec
// 2026-06-24). The client Affixes panel renders the true 2-stop gradient from LOOM_TIER_GRADIENT.
//   1 Titanforged White->Purple | 2 Lightforged White->Gold | 3 Warforged Bronze | 4 Doomforged
//   Black->Purple | 5 Loomforged Black->Gold | 6 Synforged Black->Red | 7 Ramforged Purple->Gold |
//   8 Sylestrial Red->Gold.
const char* LOOM_TIER_LABELS[LOOM_TIER_MAX] =
{
    "|cffFFFFFF[Normal]|r",
    "|cffA335EE[Titanforged]|r",   // White/Purple -> purple rep
    "|cffFFD700[Lightforged]|r",   // White/Gold   -> gold rep
    "|cffCD7F32[Warforged]|r",     // Bronze
    "|cff8B2FD6[Doomforged]|r",    // Black/Purple -> deep purple rep
    "|cffD4AF37[Loomforged]|r",    // Black/Gold   -> antique gold rep
    "|cffFF2D2D[Synforged]|r",     // Black/Red    -> red rep
    "|cffC77DD6[Ramforged]|r",     // Purple/Gold  -> purple-gold blend rep
    "|cffFF8C1A[Sylestrial]|r",    // Red/Gold     -> red-gold blend rep
};

const char* LOOM_TIER_NAMES[LOOM_TIER_MAX] =
{
    "Normal", "Titanforged", "Lightforged", "Warforged", "Doomforged",
    "Loomforged", "Synforged", "Ramforged", "Sylestrial"
};

// REPRESENTATIVE single colour per tier (chat / tooltip / item-name — no gradient possible).
const char* LOOM_TIER_COLORS[LOOM_TIER_MAX] =
{
    "|cffFFFFFF",   // Normal      — white
    "|cffA335EE",   // Titanforged — White/Purple gradient -> purple
    "|cffFFD700",   // Lightforged — White/Gold gradient   -> gold
    "|cffCD7F32",   // Warforged   — Bronze
    "|cff8B2FD6",   // Doomforged  — Black/Purple gradient  -> deep purple
    "|cffD4AF37",   // Loomforged  — Black/Gold gradient    -> antique gold
    "|cffFF2D2D",   // Synforged   — Black/Red gradient     -> red
    "|cffC77DD6",   // Ramforged   — Purple/Gold gradient   -> purple-gold blend
    "|cffFF8C1A",   // Sylestrial  — Red/Gold gradient      -> red-gold blend
};

// TWO-STOP GRADIENT endpoints per tier: { startHex, endHex } (RRGGBB, no "|cff"). The client renders
// these as a left->right gradient on the tier group header; single-colour contexts use the
// representative LOOM_TIER_COLORS above. Index by LootTier (Normal..Sylestrial).
const char* LOOM_TIER_GRADIENT[LOOM_TIER_MAX][2] =
{
    { "FFFFFF", "FFFFFF" },   // Normal       — white..white
    { "FFFFFF", "A335EE" },   // Titanforged  — White -> Purple
    { "FFFFFF", "FFD700" },   // Lightforged  — White -> Gold
    { "8C5A2B", "E6A85C" },   // Warforged    — Bronze (dark bronze -> light bronze)
    { "151515", "A335EE" },   // Doomforged   — Black -> Purple
    { "151515", "FFD700" },   // Loomforged   — Black -> Gold
    { "151515", "FF2D2D" },   // Synforged    — Black -> Red
    { "A335EE", "FFD700" },   // Ramforged    — Purple -> Gold
    { "FF2D2D", "FFD700" },   // Sylestrial   — Red -> Gold
};

// DEPRECATED / UNUSED — see header. Retained for header-API symmetry only.
const int32 LOOM_TIER_SUFFIX_DBC_ID[LOOM_TIER_MAX] =
{
    0,        // Normal — no flag
    -9901,    // Titanforged
    -9902,    // Lightforged
    -9903,    // Warforged
    -9904,    // Doomforged
    -9905,    // Loomforged
    -9906,    // Synforged
    -9907,    // Ramforged
    -9908,    // Sylestrial
};

// ============================================================================
// Globals
// ============================================================================

LoomLootConfig                                                g_LoomConfig;
std::mutex                                                    g_LoomMutex;
std::vector<LoomAffixPrefix>                                  g_LoomAffixPrefixes;
std::vector<LoomAffixSuffix>                                  g_LoomAffixSuffixes;
std::unordered_map<uint64, LoomItemAffixRoll>                 g_LoomAffixCache;
std::unordered_map<ObjectGuid, std::vector<LoomAutoSellEntry>> g_LoomPendingSells;
std::vector<LoomAutoLootPending>                              g_LoomAutoLootQueue;
std::vector<LoomAutoSkinPending>                              g_LoomAutoSkinQueue;
std::unordered_map<ObjectGuid, uint32>                        g_LoomGatherTimers;
// IG-3: g_LoomAppliedTierSlot (the IG-1 player-aura idempotency ledger) is gone —
// stats live on the item now; the engine owns apply/remove on equip/unequip.

// ============================================================================
// Configuration loading
// ============================================================================

void LoomLootConfig::Load()
{
    Enable             = sConfigMgr->GetOption<bool> ("LoomLoot.Enable",            true);

    AutoLootOnKill     = sConfigMgr->GetOption<bool> ("LoomLoot.AutoLootOnKill",    true);
    AutoLootShareGold  = sConfigMgr->GetOption<bool> ("LoomLoot.AutoLootShareGold", true);
    AutoLootShareRange = sConfigMgr->GetOption<float>("LoomLoot.AutoLootShareRange", 60.0f);

    AutoSkin           = sConfigMgr->GetOption<bool> ("LoomLoot.AutoSkin",          true);
    AutoGatherHerb     = sConfigMgr->GetOption<bool> ("LoomLoot.AutoGatherHerb",    true);
    AutoGatherMine     = sConfigMgr->GetOption<bool> ("LoomLoot.AutoGatherMine",    true);
    AutoChest          = sConfigMgr->GetOption<bool> ("LoomLoot.AutoChest",         true);
    AutoGatherRange    = sConfigMgr->GetOption<float>("LoomLoot.AutoGatherRange",   30.0f);
    AutoGatherTickMs   = sConfigMgr->GetOption<uint32>("LoomLoot.AutoGatherTickMs", 1000);

    AutoSellEnable     = sConfigMgr->GetOption<bool> ("LoomLoot.AutoSellEnable",    true);
    AutoSellGrayItems  = sConfigMgr->GetOption<bool> ("LoomLoot.AutoSellGrayItems", true);
    AutoSellWhiteItems = sConfigMgr->GetOption<bool> ("LoomLoot.AutoSellWhiteItems",true);

    TiersEnable        = sConfigMgr->GetOption<bool> ("LoomLoot.TiersEnable",       true);
    ScalingEnable      = sConfigMgr->GetOption<bool> ("LoomLoot.ScalingEnable",     true);

    TierMultiplier[LOOM_TIER_NORMAL]      = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Normal",      1.00f);
    TierMultiplier[LOOM_TIER_TITANFORGED] = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Titanforged", 1.10f);
    TierMultiplier[LOOM_TIER_LIGHTFORGED] = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Lightforged", 1.20f);
    TierMultiplier[LOOM_TIER_WARFORGED]   = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Warforged",   1.32f);
    TierMultiplier[LOOM_TIER_DOOMFORGED]  = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Doomforged",  1.45f);
    TierMultiplier[LOOM_TIER_LOOMFORGED]  = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Loomforged",  1.60f);
    TierMultiplier[LOOM_TIER_SYNFORGED]   = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Synforged",   1.78f);
    TierMultiplier[LOOM_TIER_RAMFORGED]   = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Ramforged",   2.00f);
    TierMultiplier[LOOM_TIER_SYLESTRIAL]  = sConfigMgr->GetOption<float>("LoomLoot.TierMult.Sylestrial",  2.30f);

    TierChance[LOOM_TIER_NORMAL]      = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Normal",      50);
    TierChance[LOOM_TIER_TITANFORGED] = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Titanforged", 22);
    TierChance[LOOM_TIER_LIGHTFORGED] = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Lightforged", 14);
    TierChance[LOOM_TIER_WARFORGED]   = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Warforged",    8);
    TierChance[LOOM_TIER_DOOMFORGED]  = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Doomforged",   4);
    TierChance[LOOM_TIER_LOOMFORGED]  = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Loomforged",   2);
    TierChance[LOOM_TIER_SYNFORGED]   = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Synforged",    1);
    TierChance[LOOM_TIER_RAMFORGED]   = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Ramforged",    1);
    TierChance[LOOM_TIER_SYLESTRIAL]  = sConfigMgr->GetOption<uint32>("LoomLoot.TierChance.Sylestrial",   1);

    AffixesEnable      = sConfigMgr->GetOption<bool>  ("LoomLoot.AffixesEnable",     true);
    AffixPrefixChance  = sConfigMgr->GetOption<uint32>("LoomLoot.AffixPrefixChance", 100);
    AffixSuffixChance  = sConfigMgr->GetOption<uint32>("LoomLoot.AffixSuffixChance", 100);
    CraftAutoApply     = sConfigMgr->GetOption<bool>  ("LoomLoot.Affixes.CraftAutoApply", true);

    // Rarity -> number of simultaneous affixes (highest tier = 5). Tunable.
    TierAffixCount[LOOM_TIER_NORMAL]      = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Normal",      0);
    TierAffixCount[LOOM_TIER_TITANFORGED] = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Titanforged", 1);
    TierAffixCount[LOOM_TIER_LIGHTFORGED] = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Lightforged", 1);
    TierAffixCount[LOOM_TIER_WARFORGED]   = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Warforged",   2);
    TierAffixCount[LOOM_TIER_DOOMFORGED]  = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Doomforged",  2);
    TierAffixCount[LOOM_TIER_LOOMFORGED]  = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Loomforged",  3);
    TierAffixCount[LOOM_TIER_SYNFORGED]   = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Synforged",   4);
    TierAffixCount[LOOM_TIER_RAMFORGED]   = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Ramforged",   4);
    TierAffixCount[LOOM_TIER_SYLESTRIAL]  = sConfigMgr->GetOption<uint32>("LoomLoot.AffixCount.Sylestrial",  5);

    LoomPassivesEnable = sConfigMgr->GetOption<bool>("LoomLoot.LoomPassivesEnable", true);

    AnnounceRamforged  = sConfigMgr->GetOption<bool>("LoomLoot.AnnounceRamforged",  true);
    AnnounceSylestrial = sConfigMgr->GetOption<bool>("LoomLoot.AnnounceSylestrial", true);

    HerbBypassSpellId  = sConfigMgr->GetOption<uint32>("LoomLoot.HerbBypassSpellId", LOOM_BYPASS_HERBALISM);
    SkinBypassSpellId  = sConfigMgr->GetOption<uint32>("LoomLoot.SkinBypassSpellId", LOOM_BYPASS_SKINNING);
}

void LoomLoot_LoadConfig()
{
    g_LoomConfig.Load();
    LOG_INFO("module", "[mod-loom-loot] Config loaded; module {}.",
             g_LoomConfig.Enable ? "ENABLED" : "DISABLED");
}

// ============================================================================
// Affix definitions loader (world DB)
// ============================================================================

void LoomLoot_LoadAffixDefinitions()
{
    g_LoomAffixPrefixes.clear();
    g_LoomAffixSuffixes.clear();

    if (!g_LoomConfig.AffixesEnable)
    {
        LOG_INFO("module", "[mod-loom-loot] Affix system disabled by config; skipping load.");
        return;
    }

    // B2: grant_spell_id/effect_kind/max_pct land AFTER the 9 tier-weight columns so
    // the f[5+t] weight loop is undisturbed (they occupy f[14],f[15],f[16]). Guarded by
    // COALESCE against 0 so a pre-B2 pool table (columns absent) still loads cleanly is
    // not possible in SQL — instead the columns are added by the pool SQL's DROP+CREATE.
    QueryResult qrP = WorldDatabase.Query(
        "SELECT id, name, statType, magMin, magMax, "
        "w_normal, w_titanforged, w_lightforged, w_warforged, w_doomforged, "
        "w_loomforged, w_synforged, w_ramforged, w_sylestrial, "
        "grant_spell_id, effect_kind, max_pct "
        "FROM loom_loot_affix_prefix");
    if (qrP)
    {
        do
        {
            Field* f = qrP->Fetch();
            LoomAffixPrefix p;
            p.id       = f[0].Get<uint32>();
            p.name     = f[1].Get<std::string>();
            p.statType = f[2].Get<uint8>();
            p.magMin   = f[3].Get<int32>();
            p.magMax   = f[4].Get<int32>();
            for (uint8 t = 0; t < LOOM_TIER_MAX; ++t)
                p.tierWeights[t] = f[5 + t].Get<uint16>();
            p.grantSpellId = f[14].Get<uint32>();
            p.effectKind   = f[15].Get<uint8>();
            p.maxPct       = f[16].Get<uint16>();
            g_LoomAffixPrefixes.push_back(std::move(p));
        }
        while (qrP->NextRow());
    }

    QueryResult qrS = WorldDatabase.Query(
        "SELECT id, namePattern, statType, magMin, magMax, "
        "w_normal, w_titanforged, w_lightforged, w_warforged, w_doomforged, "
        "w_loomforged, w_synforged, w_ramforged, w_sylestrial, "
        "grant_spell_id, effect_kind, max_pct "
        "FROM loom_loot_affix_suffix");
    if (qrS)
    {
        do
        {
            Field* f = qrS->Fetch();
            LoomAffixSuffix s;
            s.id          = f[0].Get<uint32>();
            s.namePattern = f[1].Get<std::string>();
            s.statType    = f[2].Get<uint8>();
            s.magMin      = f[3].Get<int32>();
            s.magMax      = f[4].Get<int32>();
            for (uint8 t = 0; t < LOOM_TIER_MAX; ++t)
                s.tierWeights[t] = f[5 + t].Get<uint16>();
            s.grantSpellId = f[14].Get<uint32>();
            s.effectKind   = f[15].Get<uint8>();
            s.maxPct       = f[16].Get<uint16>();
            g_LoomAffixSuffixes.push_back(std::move(s));
        }
        while (qrS->NextRow());
    }

    LOG_INFO("module", "[mod-loom-loot] Loaded {} prefix affixes, {} suffix affixes.",
             g_LoomAffixPrefixes.size(), g_LoomAffixSuffixes.size());
}

// ============================================================================
// Tier roll & stamp
// ============================================================================

LootTier LoomLoot_RollTier()
{
    if (!g_LoomConfig.TiersEnable)
        return LOOM_TIER_NORMAL;

    uint32 totalWeight = 0;
    for (uint8 i = 0; i < LOOM_TIER_MAX; ++i)
        totalWeight += g_LoomConfig.TierChance[i];
    if (totalWeight == 0) return LOOM_TIER_NORMAL;

    uint32 roll = urand(0, totalWeight - 1);
    uint32 cumulative = 0;
    for (uint8 i = 0; i < LOOM_TIER_MAX; ++i)
    {
        cumulative += g_LoomConfig.TierChance[i];
        if (roll < cumulative)
            return static_cast<LootTier>(i);
    }
    return LOOM_TIER_NORMAL;
}

void LoomLoot_StampTier(Item* item, Player* player, LootTier tier)
{
    if (!item || !player) return;

    // Persist tier in PERM_ENCHANTMENT_SLOT as (tier + 100) so item_instance.enchantments
    // carries it across save/load. Reading sentinel 100..(100+TIER_MAX) recovers the tier.
    //
    // NOTE: We deliberately do NOT write ITEM_FIELD_RANDOM_PROPERTIES_ID. That field
    // is for legitimate ItemRandomSuffix.dbc lookups; pointing it at fake DBC IDs
    // (9901-9905) caused the client to render phantom "+0 Stamina / +0 Intellect /
    // +0 Spirit" lines on equipped items. Tier color ribbon would require real
    // client-side DBC entries; not worth the phantom-stat side effects.
    item->SetEnchantment(PERM_ENCHANTMENT_SLOT, static_cast<uint32>(tier) + 100u, 0, 0);
    item->SetState(ITEM_CHANGED, player);
}

LootTier LoomLoot_GetItemTier(Item const* item)
{
    if (!item) return LOOM_TIER_NORMAL;
    uint32 v = item->GetEnchantmentId(PERM_ENCHANTMENT_SLOT);
    if (v < 100 || v >= 100 + LOOM_TIER_MAX) return LOOM_TIER_NORMAL;
    return static_cast<LootTier>(v - 100);
}

// ============================================================================
// Affix rolling
// ============================================================================

template <typename TAffix>
static const TAffix* PickAffixWeighted(std::vector<TAffix> const& pool, LootTier tier)
{
    if (pool.empty()) return nullptr;
    uint32 totalW = 0;
    for (auto const& a : pool) totalW += a.tierWeights[tier];
    if (totalW == 0) return nullptr;

    uint32 roll = urand(0, totalW - 1);
    uint32 cum = 0;
    for (auto const& a : pool)
    {
        cum += a.tierWeights[tier];
        if (roll < cum) return &a;
    }
    return &pool.back();
}

static int32 RollMagnitude(int32 minVal, int32 maxVal, float tierMult)
{
    if (maxVal < minVal) std::swap(minVal, maxVal);
    // Compute the range in signed space: (maxVal - minVal) is non-negative after
    // the swap, so the cast to uint32 is safe even when minVal is negative (a
    // future penalty affix) — urand never sees a wrapped huge value.
    int32 base = (minVal == maxVal)
                    ? minVal
                    : minVal + static_cast<int32>(urand(0u, static_cast<uint32>(maxVal - minVal)));
    float scaled = static_cast<float>(base) * tierMult;
    return static_cast<int32>(scaled + (scaled >= 0 ? 0.5f : -0.5f));
}

// Roll N affixes for an item, where N is governed by its rarity tier
// (g_LoomConfig.TierAffixCount[tier]). Affixes are drawn from the merged
// prefix+suffix pool, weighted by per-tier availability, WITHOUT replacement,
// deduping stat type so a 3-affix item never stacks the same stat twice.
// Persists one row per affix in loom_loot_item_affix_slots. On an empty roll
// (N==0, e.g. Normal) it CLEARS any prior affixes for this item (DB + cache)
// so forcing a high item back down to Normal leaves no stale bonuses applied.
void LoomLoot_RollAndPersistAffixes(Player* player, Item* item, LootTier tier)
{
    if (!player || !item) return;
    if (!g_LoomConfig.AffixesEnable) return;
    ItemTemplate const* proto = item->GetTemplate();
    if (!LoomLoot_ItemCanCarryAffixes(proto)) return;   // Uncommon+ OR shirt

    float tierMult = g_LoomConfig.TierMultiplier[tier];

    LoomItemAffixRoll roll;
    roll.itemGuid = item->GetGUID().GetCounter();
    roll.tier     = static_cast<uint8>(tier);

    uint32 want = (tier < LOOM_TIER_MAX) ? g_LoomConfig.TierAffixCount[tier] : 0;

    // Jack of All Trades: a rank-scaled chance for ONE bonus affix beyond the
    // tier's normal count (rank 9 => 50% chance of +1). Only fires for items that
    // already qualify for affixes (gated above), so it never creates affixes on
    // gear that shouldn't carry them.
    float jab = JoAT::AffixBonusChance(player);
    if (jab > 0.0f && frand(0.0f, 1.0f) < jab)
        ++want;

    // Build the merged candidate pool (only affixes available at this tier).
    struct Cand { uint8 kind; uint32 id; uint8 statType; int32 magMin; int32 magMax; uint32 weight; };
    std::vector<Cand> cands;
    cands.reserve(g_LoomAffixPrefixes.size() + g_LoomAffixSuffixes.size());
    for (auto const& p : g_LoomAffixPrefixes)
        if (p.tierWeights[tier] > 0)
            cands.push_back({ LOOM_AFFIX_PREFIX, p.id, p.statType, p.magMin, p.magMax, p.tierWeights[tier] });
    for (auto const& s : g_LoomAffixSuffixes)
        if (s.tierWeights[tier] > 0)
            cands.push_back({ LOOM_AFFIX_SUFFIX, s.id, s.statType, s.magMin, s.magMax, s.tierWeights[tier] });

    for (uint32 n = 0; n < want && !cands.empty(); ++n)
    {
        uint32 totalW = 0;
        for (auto const& c : cands) totalW += c.weight;
        if (totalW == 0) break;

        uint32 r = urand(0, totalW - 1), cum = 0;
        size_t pick = 0;
        for (size_t i = 0; i < cands.size(); ++i)
        {
            cum += cands[i].weight;
            if (r < cum) { pick = i; break; }
        }

        Cand const chosen = cands[pick];
        LoomAffixInstance inst;
        inst.kind      = chosen.kind;
        inst.affixId   = chosen.id;
        inst.statType  = chosen.statType;
        inst.magnitude = RollMagnitude(chosen.magMin, chosen.magMax, tierMult);
        // B2: effect affixes start at a rank equal to the item's forged tier
        // (Normal->1). Naming-only affixes carry rank harmlessly.
        inst.rank      = std::max<uint8>(1, uint8(tier));
        roll.affixes.push_back(inst);

        // Remove the chosen affix and every other candidate sharing its stat
        // type, so the next draw yields a distinct stat.
        uint8 usedStat = chosen.statType;
        cands.erase(std::remove_if(cands.begin(), cands.end(),
            [usedStat](Cand const& c) { return c.statType == usedStat; }), cands.end());
    }

    // Persist atomically: one transaction clears the prior rows (the new slots
    // table AND the legacy single-pair table, so a migrated affix can never be
    // resurrected by the boot migration after a reroll) and writes the fresh
    // set. An empty roll just clears + erases the cache.
    CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
    trans->Append("DELETE FROM loom_loot_item_affix_slots WHERE item_guid = {}", roll.itemGuid);
    trans->Append("DELETE FROM loom_loot_item_affixes WHERE item_guid = {}", roll.itemGuid);

    if (roll.affixes.empty())
    {
        CharacterDatabase.CommitTransaction(trans);
        {
            std::lock_guard<std::mutex> lock(g_LoomMutex);
            g_LoomAffixCache.erase(roll.itemGuid);
        }
        // Affix data is now empty; rebuild the item enchant so any stale affix
        // stats are cleared (the tier-bonus flat, if any, still re-stamps).
        LoomLoot_RebuildItemStatEnchants(item, player);
        return;
    }

    for (size_t i = 0; i < roll.affixes.size(); ++i)
    {
        LoomAffixInstance const& a = roll.affixes[i];
        trans->Append(
            "INSERT INTO loom_loot_item_affix_slots "
            "(item_guid, slot_idx, kind, affix_id, stat_type, magnitude, tier, `rank`) "
            "VALUES ({}, {}, {}, {}, {}, {}, {}, {})",
            roll.itemGuid, uint32(i), uint32(a.kind), a.affixId,
            uint32(a.statType), a.magnitude, uint32(roll.tier), uint32(a.rank));
    }
    CharacterDatabase.CommitTransaction(trans);

    {
        uint64 guid = roll.itemGuid;
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        g_LoomAffixCache[guid] = std::move(roll);
    }

    // DATA written -> rebuild the item enchant projection from it (tier + affixes).
    LoomLoot_RebuildItemStatEnchants(item, player);
}

LoomItemAffixRoll const* LoomLoot_GetItemAffixes(uint64 itemGuidLow)
{
    std::lock_guard<std::mutex> lock(g_LoomMutex);
    auto it = g_LoomAffixCache.find(itemGuidLow);
    return (it != g_LoomAffixCache.end()) ? &it->second : nullptr;
}

// Forward declarations — pool lookups (defined below) used here to recover the
// stat type of legacy/migrated affix rows that were stored with stat_type = 0.
static const LoomAffixPrefix* FindPrefix(uint32 id);
static const LoomAffixSuffix* FindSuffix(uint32 id);

// ============================================================================
// AD-23 — affix-purchase castable spell support
//
// The affix-purchase spell ADDS one affix up to the item's tier affix cap,
// charging gold by tier. These helpers expose the count/cap and an append-one
// operation that — unlike LoomLoot_RollAndPersistAffixes, which REPLACES the
// whole affix set — leaves existing affixes intact and adds exactly one more.
// ============================================================================

uint32 LoomLoot_GetTierAffixCap(LootTier tier)
{
    if (tier >= LOOM_TIER_MAX) return 0;
    return g_LoomConfig.TierAffixCount[tier];
}

// Count only CHOSEN affixes (prefix/suffix) toward the cap — synthetic 'absorbed'
// rows (LOOM_AFFIX_KIND_ABSORBED) persist a random property's stats but must never
// consume a buyable affix slot, so they are excluded here and in every cap check.
static uint32 LoomLoot_CountCappedAffixes(LoomItemAffixRoll const& roll)
{
    uint32 n = 0;
    for (LoomAffixInstance const& a : roll.affixes)
        if (!LoomLoot_IsAbsorbedAffix(a))
            ++n;
    return n;
}

uint32 LoomLoot_GetItemAffixCount(Item const* item)
{
    if (!item) return 0;
    LoomItemAffixRoll const* roll = LoomLoot_GetItemAffixes(item->GetGUID().GetCounter());
    return roll ? LoomLoot_CountCappedAffixes(*roll) : 0;
}

// Append ONE affix of `affixTier` to `item`, capped at the item's own rarity-tier
// affix cap (g_LoomConfig.TierAffixCount[itemTier]). Existing affixes are kept;
// the new affix dedupes its stat type against them so the same stat is never
// stacked twice. Persists the new affix row, updates the cache, and re-applies
// the slot bonus live if the item is equipped. Returns false (no change) when
// the affix system is off, the item is below Uncommon, the item is at/over its
// cap, or no distinct-stat candidate is available at the requested tier.
bool LoomLoot_AddOneAffix(Player* player, Item* item, LootTier affixTier, std::string& outAffixName)
{
    outAffixName.clear();
    if (!player || !item) return false;
    if (!g_LoomConfig.AffixesEnable) return false;
    if (affixTier >= LOOM_TIER_MAX) return false;

    ItemTemplate const* proto = item->GetTemplate();
    if (!LoomLoot_ItemCanCarryAffixes(proto)) return false;   // Uncommon+ OR shirt

    // The cap is governed by the ITEM's rarity tier, not the affix tier being
    // purchased: a Heroic item caps at TierAffixCount[Heroic] affixes no matter
    // which tier of affix the player buys.
    LootTier itemTier = LoomLoot_GetItemTier(item);
    uint32 cap = LoomLoot_GetTierAffixCap(itemTier);

    // Snapshot the item's current affixes (under the cache lock) so we can
    // append to them and dedupe stat types. Copy out, mutate, write back.
    uint64 guid = item->GetGUID().GetCounter();
    LoomItemAffixRoll roll;
    roll.itemGuid = guid;
    roll.tier     = static_cast<uint8>(itemTier);
    {
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        auto it = g_LoomAffixCache.find(guid);
        if (it != g_LoomAffixCache.end())
            roll = it->second;            // existing affixes + tier
    }

    if (LoomLoot_CountCappedAffixes(roll) >= cap)
        return false;                     // already at cap — caller messages

    // Build the candidate pool for the requested affix tier, EXCLUDING any stat
    // types already present on the item (no double-stacking a single stat).
    struct Cand { uint8 kind; uint32 id; uint8 statType; int32 magMin; int32 magMax; uint32 weight; };
    std::vector<Cand> cands;
    cands.reserve(g_LoomAffixPrefixes.size() + g_LoomAffixSuffixes.size());

    // Dedupe is against CHOSEN affixes only — absorbed (synthetic) rows are exempt
    // so a folded random-property stat never blocks an affix sharing that stat.
    auto statAlreadyUsed = [&roll](uint8 st) -> bool
    {
        for (LoomAffixInstance const& a : roll.affixes)
            if (!LoomLoot_IsAbsorbedAffix(a) && a.statType == st) return true;
        return false;
    };

    for (auto const& p : g_LoomAffixPrefixes)
        if (p.tierWeights[affixTier] > 0 && !statAlreadyUsed(p.statType))
            cands.push_back({ LOOM_AFFIX_PREFIX, p.id, p.statType, p.magMin, p.magMax, p.tierWeights[affixTier] });
    for (auto const& s : g_LoomAffixSuffixes)
        if (s.tierWeights[affixTier] > 0 && !statAlreadyUsed(s.statType))
            cands.push_back({ LOOM_AFFIX_SUFFIX, s.id, s.statType, s.magMin, s.magMax, s.tierWeights[affixTier] });

    if (cands.empty())
        return false;                     // nothing distinct to add at this tier

    uint32 totalW = 0;
    for (auto const& c : cands) totalW += c.weight;
    if (totalW == 0) return false;

    uint32 r = urand(0, totalW - 1), cum = 0;
    size_t pick = 0;
    for (size_t i = 0; i < cands.size(); ++i)
    {
        cum += cands[i].weight;
        if (r < cum) { pick = i; break; }
    }

    Cand const chosen = cands[pick];
    LoomAffixInstance inst;
    inst.kind      = chosen.kind;
    inst.affixId   = chosen.id;
    inst.statType  = chosen.statType;
    inst.magnitude = RollMagnitude(chosen.magMin, chosen.magMax,
                                   g_LoomConfig.TierMultiplier[affixTier]);
    inst.rank      = std::max<uint8>(1, uint8(affixTier));   // B2: effect start rank = affix tier

    uint32 newSlotIdx = static_cast<uint32>(roll.affixes.size());
    roll.affixes.push_back(inst);

    // Compose a readable name for the chat confirmation ("Vigorous" / "of Power V").
    if (inst.kind == LOOM_AFFIX_PREFIX)
    {
        if (LoomAffixPrefix const* p = FindPrefix(inst.affixId)) outAffixName = p->name;
    }
    else if (LoomAffixSuffix const* s = FindSuffix(inst.affixId))
    {
        outAffixName = s->namePattern;
        outAffixName += " ";
        outAffixName += LoomLoot_GetTierGrade(affixTier);
    }

    // Persist just the one new affix row (existing rows are untouched) and refresh
    // the cache with the full appended set.
    CharacterDatabase.Execute(
        "INSERT INTO loom_loot_item_affix_slots "
        "(item_guid, slot_idx, kind, affix_id, stat_type, magnitude, tier, `rank`) "
        "VALUES ({}, {}, {}, {}, {}, {}, {}, {})",
        guid, newSlotIdx, uint32(inst.kind), inst.affixId,
        uint32(inst.statType), inst.magnitude, uint32(roll.tier), uint32(inst.rank));

    {
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        g_LoomAffixCache[guid] = roll;
    }

    // DATA updated -> rebuild the item enchant projection. If the item is
    // equipped the rebuild reverses the old PROP enchants and re-applies the new
    // set live, so the added stat goes live immediately (and never double-stacks).
    LoomLoot_RebuildItemStatEnchants(item, player);

    return true;
}

// ============================================================================
// Affix Collection — apply a CHOSEN (not random) affix, free of charge.
//
// A deterministic fork of LoomLoot_AddOneAffix above: it keeps the identical
// front (Uncommon+ check, item-tier cap snapshot under g_LoomMutex, size()>=cap
// reject, stat-dedupe) and the identical tail (RemoveTierBonusForSlot if
// equipped -> INSERT loom_loot_item_affix_slots -> cache write-back ->
// ApplyTierBonusForSlot). Only the middle changes: instead of building a
// weighted candidate pool and urand-picking, it looks up the one requested
// (kind, poolId), validates the affix is real, that it is offered at *some*
// tier (its catalog tier), and that its stat is not already used on the item.
//
// The magnitude is rolled with the affix's OWN catalog tier multiplier (the
// tier at which that affix first appears, i.e. its lowest nonzero-weight tier)
// so a chosen Heroic affix slotted into a Ramza item still rolls at Heroic
// magnitude — pricing and power follow the affix, the cap follows the item.
// ============================================================================
bool LoomLoot_ApplyChosenAffix(Player* player, Item* item, uint8 kind,
                               uint32 poolId, std::string& outAffixName,
                               std::string& outReason)
{
    outAffixName.clear();
    outReason.clear();

    if (!player || !item)                { outReason = "item"; return false; }
    if (!g_LoomConfig.AffixesEnable)     { outReason = "bad";  return false; }

    ItemTemplate const* proto = item->GetTemplate();
    if (!LoomLoot_ItemCanCarryAffixes(proto))   // Uncommon+ OR shirt
    {
        outReason = "item";
        return false;
    }

    // Resolve the requested affix from the loaded pools. statType / mag range /
    // first-nonzero-weight tier all come from the pool entry — single source of
    // truth, mirrors the catalog the client was shown.
    uint8  statType   = 0;
    int32  magMin     = 0;
    int32  magMax     = 0;
    LootTier affixTier = LOOM_TIER_MAX;   // "introduced at" tier (lowest nonzero weight)
    std::string affixName;

    if (kind == LOOM_AFFIX_PREFIX)
    {
        LoomAffixPrefix const* p = FindPrefix(poolId);
        if (!p) { outReason = "bad"; return false; }
        statType  = p->statType;
        magMin    = p->magMin;
        magMax    = p->magMax;
        affixName = p->name;
        for (uint8 t = LOOM_TIER_TITANFORGED; t < LOOM_TIER_MAX; ++t)
            if (p->tierWeights[t] > 0) { affixTier = static_cast<LootTier>(t); break; }
    }
    else
    {
        LoomAffixSuffix const* s = FindSuffix(poolId);
        if (!s) { outReason = "bad"; return false; }
        statType  = s->statType;
        magMin    = s->magMin;
        magMax    = s->magMax;
        affixName = s->namePattern;
        for (uint8 t = LOOM_TIER_TITANFORGED; t < LOOM_TIER_MAX; ++t)
            if (s->tierWeights[t] > 0) { affixTier = static_cast<LootTier>(t); break; }
    }

    // An affix with no nonzero weight on any tier is not a legal collection entry.
    if (affixTier >= LOOM_TIER_MAX) { outReason = "bad"; return false; }

    // The cap is the ITEM's rarity-tier cap (TierAffixCount[itemTier]) — same as
    // AddOneAffix: which affix you place is your choice, how many fit is the item.
    LootTier itemTier = LoomLoot_GetItemTier(item);
    uint32   cap      = LoomLoot_GetTierAffixCap(itemTier);

    // Snapshot the item's current affixes (under the cache lock) so we can append
    // and dedupe stat types. Copy out, mutate, write back.
    uint64 guid = item->GetGUID().GetCounter();
    LoomItemAffixRoll roll;
    roll.itemGuid = guid;
    roll.tier     = static_cast<uint8>(itemTier);
    {
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        auto it = g_LoomAffixCache.find(guid);
        if (it != g_LoomAffixCache.end())
            roll = it->second;            // existing affixes + tier
    }

    if (LoomLoot_CountCappedAffixes(roll) >= cap)
    {
        outReason = "full";
        return false;
    }

    // Stat-dedupe: inherited from AddOneAffix. A piece may not carry two affixes
    // of the same stat (so e.g. Mighty(Str) and "of Power"(Str) are mutually
    // exclusive on one item). This is the intended cap behaviour for the chosen
    // path per the design's open-question resolution. Absorbed (synthetic) rows
    // are NOT chosen affixes, so they are exempt — a folded random-property stat
    // must not block a chosen affix sharing that stat (they just sum in `pairs`).
    for (LoomAffixInstance const& a : roll.affixes)
        if (!LoomLoot_IsAbsorbedAffix(a) && a.statType == statType)
        {
            outReason = "dupe";
            return false;
        }

    // Build + place the CHOSEN affix (no roll).
    LoomAffixInstance inst;
    inst.kind      = kind;
    inst.affixId   = poolId;
    inst.statType  = statType;
    inst.magnitude = RollMagnitude(magMin, magMax, g_LoomConfig.TierMultiplier[affixTier]);
    inst.rank      = std::max<uint8>(1, uint8(affixTier));   // B2: effect start rank = affix tier

    uint32 newSlotIdx = static_cast<uint32>(roll.affixes.size());
    roll.affixes.push_back(inst);

    // Compose a readable name for the confirmation ("Mighty" / "of Power III").
    if (kind == LOOM_AFFIX_PREFIX)
        outAffixName = affixName;
    else
    {
        outAffixName  = affixName;
        outAffixName += " ";
        outAffixName += LoomLoot_GetTierGrade(affixTier);
    }

    // Persist just the one new affix row (existing rows untouched); refresh cache.
    CharacterDatabase.Execute(
        "INSERT INTO loom_loot_item_affix_slots "
        "(item_guid, slot_idx, kind, affix_id, stat_type, magnitude, tier, `rank`) "
        "VALUES ({}, {}, {}, {}, {}, {}, {}, {})",
        guid, newSlotIdx, uint32(inst.kind), inst.affixId,
        uint32(inst.statType), inst.magnitude, uint32(roll.tier), uint32(inst.rank));

    {
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        g_LoomAffixCache[guid] = roll;
    }

    // DATA updated -> rebuild the item enchant projection (CS 2602 / Affix
    // Collection path). If equipped, the rebuild applies the chosen affix live.
    LoomLoot_RebuildItemStatEnchants(item, player);

    return true;
}

void LoomLoot_LoadAffixCacheForPlayer(Player* player)
{
    if (!player || !g_LoomConfig.AffixesEnable) return;

    // One row per affix; group by item_guid (ordered) into per-item vectors.
    QueryResult qr = CharacterDatabase.Query(
        "SELECT a.item_guid, a.tier, a.slot_idx, a.kind, a.affix_id, a.stat_type, a.magnitude, a.`rank` "
        "FROM loom_loot_item_affix_slots a "
        "INNER JOIN character_inventory ci ON ci.item = a.item_guid "
        "WHERE ci.guid = {} ORDER BY a.item_guid, a.slot_idx",
        player->GetGUID().GetCounter());

    if (!qr) return;

    std::lock_guard<std::mutex> lock(g_LoomMutex);
    do
    {
        Field* f = qr->Fetch();
        uint64 guid = f[0].Get<uint64>();
        LoomItemAffixRoll& roll = g_LoomAffixCache[guid];
        roll.itemGuid = guid;
        roll.tier     = f[1].Get<uint8>();

        LoomAffixInstance a;
        a.kind      = f[3].Get<uint8>();
        a.affixId   = f[4].Get<uint32>();
        a.statType  = f[5].Get<uint8>();
        a.magnitude = f[6].Get<int32>();
        a.rank      = std::max<uint8>(1, f[7].Get<uint8>());   // B2 per-instance effect rank
        if (a.statType == 0)  // legacy/migrated row — recover stat type from pool
        {
            if (a.kind == LOOM_AFFIX_PREFIX)
            {
                if (LoomAffixPrefix const* p = FindPrefix(a.affixId)) a.statType = p->statType;
            }
            else if (LoomAffixSuffix const* s = FindSuffix(a.affixId)) a.statType = s->statType;
        }
        roll.affixes.push_back(a);
    }
    while (qr->NextRow());
}

void LoomLoot_PurgeAffixCacheForPlayer(Player* player)
{
    if (!player) return;

    QueryResult qr = CharacterDatabase.Query(
        "SELECT DISTINCT a.item_guid FROM loom_loot_item_affix_slots a "
        "INNER JOIN character_inventory ci ON ci.item = a.item_guid "
        "WHERE ci.guid = {}",
        player->GetGUID().GetCounter());
    if (!qr) return;

    std::lock_guard<std::mutex> lock(g_LoomMutex);
    do
    {
        Field* f = qr->Fetch();
        g_LoomAffixCache.erase(f[0].Get<uint64>());
    }
    while (qr->NextRow());
}

// ============================================================================
// Affix label composition
// ============================================================================

static const LoomAffixPrefix* FindPrefix(uint32 id)
{
    for (auto const& p : g_LoomAffixPrefixes)
        if (p.id == id) return &p;
    return nullptr;
}

static const LoomAffixSuffix* FindSuffix(uint32 id)
{
    for (auto const& s : g_LoomAffixSuffixes)
        if (s.id == id) return &s;
    return nullptr;
}

// B2 — public pool lookups for LoomAffixEffects.cpp (the above are file-local statics).
LoomAffixPrefix const* LoomLoot_FindPrefix(uint32 id) { return FindPrefix(id); }
LoomAffixSuffix const* LoomLoot_FindSuffix(uint32 id) { return FindSuffix(id); }

std::string LoomLoot_ComposeAffixedItemLabel(ItemTemplate const* proto, LoomItemAffixRoll const* roll)
{
    if (!proto) return "";
    std::ostringstream ss;

    LootTier tier = roll ? static_cast<LootTier>(roll->tier) : LOOM_TIER_NORMAL;
    if (tier >= LOOM_TIER_MAX) tier = LOOM_TIER_NORMAL;   // guard against stale data

    ss << LOOM_TIER_COLORS[tier];

    // First prefix-kind affix supplies the leading word.
    if (roll)
        for (LoomAffixInstance const& a : roll->affixes)
            if (a.kind == LOOM_AFFIX_PREFIX)
            {
                if (LoomAffixPrefix const* p = FindPrefix(a.affixId)) { ss << p->name << " "; }
                break;
            }

    ss << proto->Name1;

    // First suffix-kind affix supplies the trailing "of X <grade>" phrase.
    if (roll)
        for (LoomAffixInstance const& a : roll->affixes)
            if (a.kind == LOOM_AFFIX_SUFFIX)
            {
                if (LoomAffixSuffix const* s = FindSuffix(a.affixId))
                    ss << " " << s->namePattern << " " << LoomLoot_GetTierGrade(tier);
                break;
            }

    ss << "|r";
    return ss.str();
}

// ============================================================================
// IG-3 — item-resident tier + affix stats (supersedes the IG-1 player-aura path)
//
// Stats are delivered ON THE ITEM as custom SpellItemEnchantment STAT rows
// (type=5, non-zero amount) placed into the PROP enchant slots (7-11) via
// Item::SetEnchantment. The engine's Player::ApplyEnchantment STAT branch then
// applies/removes them on equip/unequip (it loops all 12 slots and ignores the
// enchant's own slot field, so a STAT enchant sitting in a PROP slot takes
// effect). Because the stats are item-resident, there is NO player aura to
// stack — the whole IG-1 idempotency ledger is gone.
//
// Two contributions are encoded as (statType, magnitude) pairs:
//   * AFFIXES — already flat in loom_loot_item_affix_slots; port 1:1.
//   * TIER BONUS — REDEFINED %->flat (IG-3): a snapshot of the item's OWN base
//     stats, round(itemBaseStat * (TierMult-1)) per core stat, NOT a percent of
//     the wearer's pool. This is the only honest way to put an exact number on
//     the gear.
// Pairs are summed per statType (tier flat + affix flat on the same stat fold
// into one), resolved to the IG-3 catalog enchant id, and written one id per
// PROP slot. The rebuild is idempotent: PROP 7-11 are CLEARED first, so
// repeated rebuilds converge and never double-apply or leave stale enchants.
// ============================================================================

// The PROP slots IG-3 owns. Slots 0-6 (perm/temp/sockets/bonus/prismatic) are
// untouched by us, so real enchants and gems never collide with tier/affix
// stats. There are 5 PROP slots — far more than (1 tier-group + 3 affixes)
// distinct single-stat enchants ever need.
static const EnchantmentSlot LOOM_PROP_SLOTS[] = {
    PROP_ENCHANTMENT_SLOT_0, PROP_ENCHANTMENT_SLOT_1, PROP_ENCHANTMENT_SLOT_2,
    PROP_ENCHANTMENT_SLOT_3, PROP_ENCHANTMENT_SLOT_4
};
static constexpr uint8 LOOM_PROP_SLOT_COUNT =
    static_cast<uint8>(sizeof(LOOM_PROP_SLOTS) / sizeof(LOOM_PROP_SLOTS[0]));

// Recover an affix instance's ITEM_MOD_* stat type, healing legacy/migrated
// rows that stored stat_type = 0 by looking it up in the affix pool.
static uint8 LoomLoot_ResolveAffixStat(LoomAffixInstance const& a)
{
    if (a.statType != 0)
        return a.statType;
    if (a.kind == LOOM_AFFIX_PREFIX)
    {
        if (LoomAffixPrefix const* p = FindPrefix(a.affixId)) return p->statType;
    }
    else if (LoomAffixSuffix const* s = FindSuffix(a.affixId))
        return s->statType;
    return 0;
}

// ----------------------------------------------------------------------------
// IG-3 random-property ABSORB
//
// A green/blue that drops with an "of the X" random SUFFIX (RandomPropertyId<0)
// or a fixed random PROPERTY (RandomPropertyId>0) carries its stats as a set of
// SpellItemEnchantment rows pinned into the SAME PROP slots (7-11) IG-3 wants to
// own. To avoid a clash AND lose nothing, we resolve those stats into per-stat
// amounts here, fold them into the IG-3 totals, then clear the random property.
//
// Resolution mirrors the engine (PlayerStorage.cpp ApplyEnchantment):
//   * SUFFIX (id<0): amount = enchant.amount[e] if non-zero, else
//                    AllocationPct[k] * SuffixFactor / 10000   (the quantized roll).
//   * PROPERTY (id>0): fixed enchants, amount = enchant.amount[e] (no suffix factor).
// Each contributing enchant effect is mapped to an IG-3 stat key:
//   * type == ITEM_ENCHANTMENT_TYPE_STAT(5)        -> key = effectArg (ITEM_MOD_*)
//   * type == ITEM_ENCHANTMENT_TYPE_RESISTANCE(4)  -> armor only (effectArg==0);
//        UNIT_MOD_RESISTANCE_START==UNIT_MOD_ARMOR, so arg 0 is armor -> LOOM_IG3_STAT_ARMOR.
// Non-stat effects (spells, damage, sockets, school resistances arg!=0) and stat
// keys the catalog doesn't cover are skipped (they can't be re-expressed as an
// IG-3 catalog enchant). The amounts are ADDED into `pairs` so they merge with
// the tier+affix totals on the same statType.
// ----------------------------------------------------------------------------
static void LoomLoot_AbsorbOneEnchant(uint32 enchId, uint32 allocPct,
                                      uint32 suffixFactor, bool isSuffix,
                                      std::unordered_map<uint8, int32>& pairs)
{
    SpellItemEnchantmentEntry const* ench = sSpellItemEnchantmentStore.LookupEntry(enchId);
    if (!ench)
        return;

    for (uint8 e = 0; e < MAX_SPELL_ITEM_ENCHANTMENT_EFFECTS; ++e)
    {
        uint32 type = ench->type[e];
        uint32 arg  = ench->spellid[e];        // effectArg (ITEM_MOD_* for STAT)

        // Map the effect to an IG-3 catalog stat key (or skip it).
        uint8 statKey;
        if (type == ITEM_ENCHANTMENT_TYPE_STAT)
        {
            statKey = static_cast<uint8>(arg);
        }
        else if (type == ITEM_ENCHANTMENT_TYPE_RESISTANCE && arg == 0)
        {
            statKey = static_cast<uint8>(LOOM_IG3_STAT_ARMOR);
        }
        else
        {
            continue;                          // not a catalogued stat effect
        }

        if (LoomIG3_StatIndex(statKey) < 0)
            continue;                          // catalog has no block for this stat

        // Engine amount rule: literal amount wins; for a suffix with amount==0 the
        // value is the quantized AllocationPct * SuffixFactor / 10000 roll.
        // Deviation from the engine: +5000 rounds half-up (engine truncates) so
        // the absorbed amount matches tooltip expectations (e.g. 17.5 -> 18).
        int32 amount = static_cast<int32>(ench->amount[e]);
        if (amount == 0 && isSuffix)
            amount = static_cast<int32>((allocPct * suffixFactor + 5000) / 10000);

        if (amount > 0)
            pairs[statKey] += amount;
    }
}

// Resolve the item's whole random property/suffix into per-stat amounts, written
// into `absorbed` (a DEDICATED map, NOT the tier+affix `pairs` map, so the caller
// can PERSIST exactly the random-property contribution as synthetic affix rows).
// Returns true if the item HAD a random property to absorb.
static bool LoomLoot_AbsorbRandomProperty(Item* item,
                                          std::unordered_map<uint8, int32>& absorbed)
{
    int32 randomPropId = item->GetItemRandomPropertyId();
    if (randomPropId == 0)
        return false;

    if (randomPropId < 0)
    {
        // Random SUFFIX: enchant id + AllocationPct per slot; amounts scale by
        // the item's stored SuffixFactor (the quantized roll).
        ItemRandomSuffixEntry const* suffix =
            sItemRandomSuffixStore.LookupEntry(static_cast<uint32>(-randomPropId));
        if (suffix)
        {
            uint32 suffixFactor = item->GetItemSuffixFactor();
            for (uint8 k = 0; k < MAX_ITEM_ENCHANTMENT_EFFECTS; ++k)
                LoomLoot_AbsorbOneEnchant(suffix->Enchantment[k], suffix->AllocationPct[k],
                                          suffixFactor, /*isSuffix=*/true, absorbed);
        }
    }
    else
    {
        // Random PROPERTY: fixed enchants, no AllocationPct / SuffixFactor.
        ItemRandomPropertiesEntry const* prop =
            sItemRandomPropertiesStore.LookupEntry(static_cast<uint32>(randomPropId));
        if (prop)
        {
            for (uint8 k = 0; k < MAX_ITEM_ENCHANTMENT_EFFECTS; ++k)
                LoomLoot_AbsorbOneEnchant(prop->Enchantment[k], 0, 0,
                                          /*isSuffix=*/false, absorbed);
        }
    }
    return true;
}

// PERSIST a successful absorb: write each resolved (statType, magnitude) as a
// synthetic LOOM_AFFIX_KIND_ABSORBED row into loom_loot_item_affix_slots AND into
// g_LoomAffixCache, so the existing affix-rebuild path (step 2b) re-derives the
// absorbed stats on EVERY future rebuild (equip/relog) after the random property
// itself is cleared. Without this the folded stats live only in the transient
// `pairs` of the current rebuild and are LOST on the next rebuild (the IG-3 bug).
//
// slot_idx is appended after the item's existing rows (chosen affixes use 0..N-1).
// Absorbed rows carry affixId == 0; they are exempt from the cap and from dedupe.
static void LoomLoot_PersistAbsorbedAffixes(
    Item* item, LootTier tier, std::unordered_map<uint8, int32> const& absorbed)
{
    if (absorbed.empty())
        return;

    uint64 guid = item->GetGUID().GetCounter();

    // Snapshot the current roll under the cache lock, append the synthetic rows,
    // and write back. Build the matching DB inserts from the same instances.
    std::vector<LoomAffixInstance> newRows;
    newRows.reserve(absorbed.size());

    CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();

    {
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        LoomItemAffixRoll& roll = g_LoomAffixCache[guid];
        roll.itemGuid = guid;
        if (roll.affixes.empty())
            roll.tier = static_cast<uint8>(tier);   // first row defines the tier

        uint32 slotIdx = static_cast<uint32>(roll.affixes.size());
        for (auto const& kv : absorbed)
        {
            if (kv.second <= 0)
                continue;

            LoomAffixInstance inst;
            inst.kind      = LOOM_AFFIX_KIND_ABSORBED;
            inst.affixId   = 0;
            inst.statType  = kv.first;
            inst.magnitude = kv.second;
            roll.affixes.push_back(inst);
            newRows.push_back(inst);

            trans->Append(
                "INSERT INTO loom_loot_item_affix_slots "
                "(item_guid, slot_idx, kind, affix_id, stat_type, magnitude, tier) "
                "VALUES ({}, {}, {}, {}, {}, {}, {})",
                guid, slotIdx, uint32(LOOM_AFFIX_KIND_ABSORBED), uint32(0),
                uint32(kv.first), kv.second, uint32(tier));
            ++slotIdx;
        }
    }

    if (!newRows.empty())
        CharacterDatabase.CommitTransaction(trans);
}

// Pick a stat archetype (index into the generated tier-suffix catalog) from the
// item's own base stats. Order MUST match ARCH_ORDER in
// gen_loom_tier_native_suffix.py:  0 STR  1 AGI  2 INT  3 SPI  4 TANK  5 HYB.
//
// SCALING-STAT AWARE (fix 2026-06-24): a heirloom / scaling item (e.g. the 9100x
// Dreadmist rings) carries NO static ItemStat[] entries — its real stats live in
// the ScalingStatDistribution DBC (proto->ScalingStatDistribution), and the engine
// derives them at equip via _ApplyItemBonuses (statType = ssd->StatMod[i],
// magnitude = ssv * ssd->Modifier[i] / 10000). Reading only proto->ItemStat[] for
// such an item saw ALL ZEROS, so PickArchetype fell through to HYB (Stamina/
// Strength) regardless of the item's true stats — a caster ring with Int/Spi/Sta
// was stamped a STR/STA tier suffix, producing the broken "+7 Stamina / +0 Stamina
// / +0 Strength" dividend block. We now read the SSD StatMod/Modifier weights when
// the proto is a scaling item (the relative Modifier weights are all we need to
// pick the dominant-stat archetype — no SSV/level lookup required here), and fall
// back to the static ItemStat[] block for ordinary fixed-stat gear.
static int LoomLoot_PickArchetype(ItemTemplate const* proto)
{
    int str = 0, agi = 0, intel = 0, spi = 0, sta = 0, def = 0;

    ScalingStatDistributionEntry const* ssd =
        proto->ScalingStatDistribution
            ? sScalingStatDistributionStore.LookupEntry(proto->ScalingStatDistribution)
            : nullptr;

    auto tally = [&](uint32 statType, int32 v)
    {
        if (v <= 0) return;
        switch (statType)
        {
            case ITEM_MOD_STRENGTH:              str   += v; break;
            case ITEM_MOD_AGILITY:               agi   += v; break;
            case ITEM_MOD_INTELLECT:             intel += v; break;
            case ITEM_MOD_SPIRIT:                spi   += v; break;
            case ITEM_MOD_STAMINA:               sta   += v; break;
            case ITEM_MOD_DEFENSE_SKILL_RATING:
            case ITEM_MOD_DODGE_RATING:
            case ITEM_MOD_PARRY_RATING:
            case ITEM_MOD_BLOCK_RATING:          def   += v; break;
            default: break;
        }
    };

    if (ssd)
    {
        // Scaling item: weights come from the SSD distribution. StatMod[i] < 0 = unused;
        // Modifier[i] is the relative weight (proportional to the eventual scaled value),
        // which is exactly what the dominant-stat selection below needs.
        for (uint8 i = 0; i < MAX_ITEM_PROTO_STATS; ++i)
        {
            if (ssd->StatMod[i] < 0) continue;
            tally(uint32(ssd->StatMod[i]), int32(ssd->Modifier[i]));
        }
    }
    else
    {
        // Fixed-stat gear: read the static ItemStat[] block as before.
        for (uint32 i = 0; i < proto->StatsCount && i < MAX_ITEM_PROTO_STATS; ++i)
            tally(proto->ItemStat[i].ItemStatType, proto->ItemStat[i].ItemStatValue);
    }

    int prim = std::max(std::max(str, agi), std::max(intel, spi));
    if (prim <= 0)            return 5;                            // HYB: no primary
    if (intel == prim)        return (spi * 2 >= intel) ? 3 : 2;   // SPI if spirit-heavy else INT
    if (str == prim)          return (def > 0 && sta >= str) ? 4 : 0;  // TANK if defensive else STR
    if (agi == prim)          return 1;                           // AGI
    if (spi == prim)          return 3;                           // SPI
    return 5;                                                     // HYB fallback
}

// Deliver an item's tier stats via a NATIVE ItemRandomSuffix (client-scaled),
// replacing the legacy IG-3 custom-enchant-in-PROP-slots mechanism. Tier (the
// PERM-slot sentinel from LoomLoot_StampTier) + the item's archetype select one
// generated tier suffix (loom_tier_suffix_catalog.h); the engine populates the
// PROP slots, sets the suffix factor, applies the scaled stats, and renders them
// as native white "+N <Stat>" lines (GetItemStats sees them too). A non-tiered
// item keeps its OWN original suffix/property untouched.
// The suffix factor for our tier ItemRandomSuffix. SetItemRandomProperties -> UpdateItemSuffixFactor ->
// GenerateEnchSuffixFactor returns 0 for OUR items (they carry no item_template.RandomSuffix) AND for
// common/poor quality (no points column), so the client rendered every tier stat as "+0". We compute the
// factor ourselves from the stock RandPropPoints ilvl curve at the item's inventory-type coefficient,
// using the item's own quality column when uncommon+, else the EPIC column (a forged tier scales at the
// top rate regardless of the base item's quality). Mirrors Item::GenerateEnchSuffixFactor minus the two
// guards. (2026-07-17 fix for the +0 tier stats.)
// ilvlOverride (default 0) sizes the random-property points budget to a TARGET item
// level instead of the item's own — used by the Torment open-world drop upscaler so a
// low-ilvl drop's forged-tier stat package is sized to the player's average ilvl.
static uint32 LoomLoot_ComputeSuffixFactor(ItemTemplate const* proto, uint32 ilvlOverride = 0)
{
    if (!proto)
        return 0;
    uint32 const ilvl = ilvlOverride ? ilvlOverride : proto->ItemLevel;
    RandomPropertiesPointsEntry const* rpp = sRandomPropertiesPointsStore.LookupEntry(ilvl);
    if (!rpp)
        return 0;
    uint32 coeff;
    switch (proto->InventoryType)
    {
        case INVTYPE_NON_EQUIP: case INVTYPE_BAG:    case INVTYPE_TABARD:
        case INVTYPE_AMMO:      case INVTYPE_QUIVER: case INVTYPE_RELIC:
            return 0;
        case INVTYPE_HEAD: case INVTYPE_BODY:     case INVTYPE_CHEST:
        case INVTYPE_LEGS: case INVTYPE_2HWEAPON: case INVTYPE_ROBE:
            coeff = 0; break;
        case INVTYPE_SHOULDERS: case INVTYPE_WAIST: case INVTYPE_FEET:
        case INVTYPE_HANDS:     case INVTYPE_TRINKET:
            coeff = 1; break;
        case INVTYPE_NECK:   case INVTYPE_WRISTS: case INVTYPE_FINGER:
        case INVTYPE_SHIELD: case INVTYPE_CLOAK:  case INVTYPE_HOLDABLE:
            coeff = 2; break;
        case INVTYPE_WEAPON: case INVTYPE_WEAPONMAINHAND: case INVTYPE_WEAPONOFFHAND:
            coeff = 3; break;
        case INVTYPE_RANGED: case INVTYPE_THROWN: case INVTYPE_RANGEDRIGHT:
            coeff = 4; break;
        default:
            return 0;
    }
    switch (proto->Quality)
    {
        case ITEM_QUALITY_UNCOMMON: return rpp->UncommonPropertiesPoints[coeff];
        case ITEM_QUALITY_RARE:     return rpp->RarePropertiesPoints[coeff];
        default:                    return rpp->EpicPropertiesPoints[coeff];   // epic + common/poor -> epic rate
    }
}

void LoomLoot_RebuildItemStatEnchants(Item* item, Player* owner, uint32 targetItemLevel)
{
    if (!item) return;
    ItemTemplate const* proto = item->GetTemplate();
    if (!proto) return;

    bool equipped = owner && item->IsEquipped()
                    && item->GetOwnerGUID() == owner->GetGUID();

    // Desired tier suffix (negative randomPropertyId), or 0 for none.
    int32 wantRP = 0;
    if (g_LoomConfig.ScalingEnable && LoomLoot_ItemCanCarryAffixes(proto))
    {
        LootTier tier = LoomLoot_GetItemTier(item);
        if (tier > LOOM_TIER_NORMAL && tier < LOOM_TIER_MAX)
            wantRP = LoomTier_SuffixId(static_cast<uint32>(tier),
                                       LoomLoot_PickArchetype(proto));
    }

    int32 curRP = item->GetItemRandomPropertyId();      // signed: <0 suffix, >0 property
    bool slotsPopulated = false;
    for (uint8 i = 0; i < LOOM_PROP_SLOT_COUNT; ++i)
        if (item->GetEnchantmentId(LOOM_PROP_SLOTS[i]) != 0) { slotsPopulated = true; break; }

    bool curMine     = LoomTier_IsOurSuffix(curRP);
    bool curStaleIg3 = (curRP == 0 && slotsPopulated);  // IG-3 enchants with no property id

    // Already correct: our/no suffix matches AND no stale IG-3 enchants to clear.
    if (wantRP == curRP && !curStaleIg3)
        return;

    // Remove the CURRENT PROP-slot stats from a live (equipped) item before we
    // change the property (uses the item's current suffix factor -- correct).
    if (equipped && slotsPopulated)
        for (uint8 i = 0; i < LOOM_PROP_SLOT_COUNT; ++i)
            if (item->GetEnchantmentId(LOOM_PROP_SLOTS[i]) != 0)
                owner->ApplyEnchantment(item, LOOM_PROP_SLOTS[i], false);

    if (wantRP != 0)
    {
        // Native suffix: engine sets ITEM_FIELD_RANDOM_PROPERTIES_ID + suffix
        // factor (UpdateItemSuffixFactor) + the PROP enchant slots from the DBC.
        // Supersedes any prior random property (a tiered item's own original
        // suffix is replaced by its tier package -- accepted in the rebuild).
        item->SetItemRandomProperties(wantRP);
        // The engine's UpdateItemSuffixFactor set the factor to 0 (our items have no template
        // RandomSuffix; common/poor quality also yields 0), so the client would render every tier
        // stat as +0. Set the ilvl-scaled factor explicitly BEFORE the equipped re-apply below.
        uint32 const sf = LoomLoot_ComputeSuffixFactor(proto, targetItemLevel);
        if (sf && item->GetItemSuffixFactor() != sf)
            item->SetUInt32Value(ITEM_FIELD_PROPERTY_SEED, sf);
    }
    else if (curMine || curStaleIg3)
    {
        // No tier suffix wanted, and the current state is OURS (a tier suffix we
        // set, or legacy IG-3 enchants we stamped) -> clear it. An item's OWN
        // original suffix/property (curRP < 0 not ours, or curRP > 0) is left
        // intact so non-tiered native items keep rendering correctly.
        item->SetUInt32Value(ITEM_FIELD_RANDOM_PROPERTIES_ID, 0);
        item->SetUInt32Value(ITEM_FIELD_PROPERTY_SEED, 0);   // suffix factor
        for (uint8 i = 0; i < LOOM_PROP_SLOT_COUNT; ++i)
            if (item->GetEnchantmentId(LOOM_PROP_SLOTS[i]) != 0)
                item->SetEnchantment(LOOM_PROP_SLOTS[i], 0, 0, 0);
    }

    // Apply the NEW PROP-slot stats on a live item (new suffix factor in effect).
    if (equipped && wantRP != 0)
        for (uint8 i = 0; i < LOOM_PROP_SLOT_COUNT; ++i)
            if (item->GetEnchantmentId(LOOM_PROP_SLOTS[i]) != 0)
                owner->ApplyEnchantment(item, LOOM_PROP_SLOTS[i], true);

    if (owner)
        item->SetState(ITEM_CHANGED, owner);
}

// Public helper for the Torment open-world drop upscaler: stamp a forged tier onto
// an item and rebuild its tier stat package sized to `targetItemLevel` (0 = the item's
// own ilvl). Lets a low-ilvl dungeon/raid/vendor drop carry a stat package scaled to
// the player's current gear. tier is a forged tier 1..8 (LootTier value).
void LoomLoot_ApplyForgedTierScaled(Player* owner, Item* item, uint32 tier, uint32 targetItemLevel)
{
    if (!item || !owner) return;
    if (tier < 1 || tier >= LOOM_TIER_MAX) return;   // forged tiers 1..8 only
    LoomLoot_StampTier(item, owner, static_cast<LootTier>(tier));
    LoomLoot_RebuildItemStatEnchants(item, owner, targetItemLevel);
}

// ============================================================================
// Equip announcement
//
// Emits a chat message on equip listing this item's tier label and any rolled
// affix stat bonuses. Replaces the failed client-side ribbon mechanism — the
// player gets confirmation in chat that their item carries hidden bonuses.
//
// Format example:
//   |cffFF4500[Mythic]|r Devoted Vigorous Belt of Insight II
//     +12 Spirit  +8 Intellect
//
// Silent for items that have no tier and no affixes (avoids chat spam on
// every white-quality equip).
// ============================================================================

static const char* StatTypeName(uint8 statType)
{
    switch (statType)
    {
        case ITEM_MOD_AGILITY:             return "Agility";
        case ITEM_MOD_STRENGTH:            return "Strength";
        case ITEM_MOD_INTELLECT:           return "Intellect";
        case ITEM_MOD_SPIRIT:              return "Spirit";
        case ITEM_MOD_STAMINA:             return "Stamina";
        case ITEM_MOD_ATTACK_POWER:        return "Attack Power";
        case ITEM_MOD_RANGED_ATTACK_POWER: return "Ranged Attack Power";
        default:                           return nullptr;
    }
}

void LoomLoot_AnnounceEquipBonuses(Player* player, Item* item)
{
    if (!player || !item) return;
    ItemTemplate const* proto = item->GetTemplate();
    if (!proto) return;

    LootTier tier = LoomLoot_GetItemTier(item);
    LoomItemAffixRoll const* roll = LoomLoot_GetItemAffixes(item->GetGUID().GetCounter());

    // Skip if nothing to announce (no tier above Normal AND no affixes)
    bool hasTierFlag = (tier > LOOM_TIER_NORMAL);
    bool hasAffixes  = (roll && !roll->affixes.empty());
    if (!hasTierFlag && !hasAffixes) return;

    ChatHandler ch(player->GetSession());

    // Header line: tier label + composed item label
    std::string label = LoomLoot_ComposeAffixedItemLabel(proto, roll);
    ch.PSendSysMessage("|cffFFD700Equipped:|r {} {}",
        hasTierFlag ? LOOM_TIER_LABELS[tier] : "", label);

    // NOTE (native re-architecture): tier stats are now delivered by the item's
    // native tier ItemRandomSuffix and render on the tooltip as white "+N <Stat>"
    // lines (GetItemStats-readable). We no longer announce per-stat bonuses here —
    // the old "+X% All Stats" + per-affix magnitude lines reflected the retired
    // IG-3 stat path, and affixes are NAMING-only now (their magnitudes no longer
    // apply), so listing them would overstate the item's real bonuses. The header
    // above is the equip confirmation; the tooltip shows the actual stats.
}

// ============================================================================
// Loom cosmetic passives
// ============================================================================

void LoomLoot_UpdateLoomPassives(Player* player)
{
    if (!player || !g_LoomConfig.LoomPassivesEnable) return;

    bool hasTier[LOOM_TIER_MAX] = {};   // value-init: all false, count-safe

    for (uint8 slot = EQUIPMENT_SLOT_START; slot < EQUIPMENT_SLOT_END; ++slot)
    {
        Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (!item) continue;
        LootTier t = LoomLoot_GetItemTier(item);
        hasTier[t] = true;
    }

    for (uint8 t = LOOM_TIER_TITANFORGED; t < LOOM_TIER_MAX; ++t)
    {
        uint32 spellId = GetLoomPassiveForTier(static_cast<LootTier>(t));
        if (!spellId) continue;
        bool has = player->HasSpell(spellId);
        if (hasTier[t] && !has)
            player->learnSpell(spellId);
        else if (!hasTier[t] && has)
            player->removeSpell(spellId, SPEC_MASK_ALL, false);
    }
}

// ============================================================================
// Auto-sell
// ============================================================================

bool LoomLoot_IsItemProtectedFromSell(ItemTemplate const* proto)
{
    if (!proto) return true;
    if (proto->Class == ITEM_CLASS_CONSUMABLE)  return true;
    if (proto->Class == ITEM_CLASS_TRADE_GOODS) return true;
    if (proto->Class == ITEM_CLASS_PROJECTILE)  return true;
    if (proto->Class == ITEM_CLASS_QUEST)       return true;
    if (proto->StartQuest > 0)                  return true;
    return false;
}

void LoomLoot_HandleAutoSellItem(Player* player, Item* item, ItemTemplate const* proto)
{
    if (!g_LoomConfig.AutoSellEnable || !item || !proto || !player) return;

    bool shouldSell = false;
    if (proto->Quality == ITEM_QUALITY_POOR && g_LoomConfig.AutoSellGrayItems)
        shouldSell = true;
    else if (proto->Quality == ITEM_QUALITY_NORMAL
             && g_LoomConfig.AutoSellWhiteItems
             && !LoomLoot_IsItemProtectedFromSell(proto))
        shouldSell = true;

    if (!shouldSell) return;

    uint32 count     = item->GetCount();
    uint32 sellPrice = proto->SellPrice * count;
    if (sellPrice == 0) return;

    // Record only — the actual ModifyMoney + destroy is DEFERRED to the per-tick flush
    // (LoomLoot_FlushAutoSellSummary, run from OnUpdate / OnPlayerLeaveCombat). Destroying the Item*
    // HERE, synchronously inside the OnPlayerLootItem dispatch, frees a pointer that later loot hooks
    // (JoAT, ...) still read on the SAME item -> use-after-free crash. We destroy by entry afterward.
    LoomAutoSellEntry entry;
    entry.name      = proto->Name1;
    entry.sellPrice = sellPrice;
    entry.count     = count;
    entry.entry     = item->GetEntry();

    {
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        g_LoomPendingSells[player->GetGUID()].push_back(std::move(entry));
    }

    // Do NOT flush here per-item (that produced one message per item). The
    // accumulated sells are flushed ONCE per world tick in
    // LoomLootWorldScript::OnUpdate, consolidating every item sold in the same
    // tick into a single "[Auto-Sell] Sold N items" message, delivered
    // immediately (no leave-combat / 3s delay).
}

// Scan every bag slot and auto-sell anything the autosell predicate accepts.
// Used for loot that lands in bags WITHOUT passing through OnPlayerLootItem —
// e.g. mod-torment's per-tier bonus loot, which uses Player::AutoStoreLoot.
// Honours the same config toggles and protections as window-looted autosell.
void LoomLoot_AutoSellBags(Player* player)
{
    if (!g_LoomConfig.AutoSellEnable || !player) return;

    // Backpack (main 16 slots).
    for (uint8 slot = INVENTORY_SLOT_ITEM_START; slot < INVENTORY_SLOT_ITEM_END; ++slot)
        if (Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot))
            LoomLoot_HandleAutoSellItem(player, item, item->GetTemplate());

    // Equipped bags.
    for (uint8 bag = INVENTORY_SLOT_BAG_START; bag < INVENTORY_SLOT_BAG_END; ++bag)
        if (Bag* pBag = player->GetBagByPos(bag))
            for (uint32 i = 0; i < pBag->GetBagSize(); ++i)
                if (Item* item = player->GetItemByPos(bag, i))
                    LoomLoot_HandleAutoSellItem(player, item, item->GetTemplate());

    // Do NOT flush here. The swept items are now sitting in g_LoomPendingSells
    // alongside anything sold this tick by the normal loot-window path. The
    // single per-tick flush in LoomLootWorldScript::OnUpdate consolidates them
    // all into ONE "[Auto-Sell] Auto-sold N items" line, so the mod-torment
    // bonus-loot path never emits its own separate summary (IG-5).
}

void LoomLoot_FlushAutoSellSummary(Player* player)
{
    if (!player) return;
    std::vector<LoomAutoSellEntry> sells;
    {
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        auto it = g_LoomPendingSells.find(player->GetGUID());
        if (it == g_LoomPendingSells.end() || it->second.empty()) return;
        sells = std::move(it->second);
        it->second.clear();
    }

    // Accumulate item COUNT (stacks counted as their quantity) and total value
    // across every item this autosell pass swept up — whether it came from the
    // loot window (OnPlayerLootItem) or a bag scan (LoomLoot_AutoSellBags, used
    // by mod-torment's bonus loot). Emit exactly ONE summary line (IG-5).
    // Realise the sell HERE (deferred from HandleAutoSellItem so the destroy never frees an Item*
    // mid-loot-dispatch): pay + destroy BY ENTRY, clamped to what the player still holds this tick.
    uint32 totalItems  = 0;
    uint32 totalCopper = 0;
    for (auto const& e : sells)
    {
        uint32 have = e.entry ? player->GetItemCount(e.entry, false) : 0;
        uint32 n    = std::min<uint32>(e.count, have);
        if (!n) continue;
        uint32 unit  = e.count ? e.sellPrice / e.count : 0;
        uint32 money = unit * n;
        player->ModifyMoney(static_cast<int32>(money));
        player->DestroyItemCount(e.entry, n, true);
        totalItems  += n;
        totalCopper += money;
    }
    if (totalCopper == 0) return;

    ChatHandler ch(player->GetSession());
    ch.PSendSysMessage("|cffFFD700[Auto-Sell]|r Auto-sold {} item{} for |cffffd700{}|r.",
        totalItems, totalItems == 1 ? "" : "s", LoomLoot_FormatGold(totalCopper));
}

// ============================================================================
// Gold formatter
// ============================================================================

std::string LoomLoot_FormatGold(uint32 copper)
{
    uint32 g = copper / 10000;
    uint32 s = (copper % 10000) / 100;
    uint32 c = copper % 100;
    std::ostringstream ss;
    if (g) ss << g << "g ";
    if (s) ss << s << "s ";
    if (c || (!g && !s)) ss << c << "c";
    std::string result = ss.str();
    while (!result.empty() && result.back() == ' ')
        result.pop_back();
    return result;
}

// ============================================================================
// Auto-loot core
// ============================================================================

bool LoomLoot_IsValidAutoLootTarget(Player* player, Creature* creature)
{
    if (!creature || !player)                                return false;
    if (creature->IsAlive())                                 return false;
    if (!creature->HasDynamicFlag(UNIT_DYNFLAG_LOOTABLE))    return false;
    if (creature->loot.empty() || creature->loot.isLooted()) return false;
    if (!creature->isTappedBy(player))                       return false;
    return true;
}

void LoomLoot_ProcessCreatureLoot(Player* player, Creature* creature)
{
    if (!creature || !player) return;

    ObjectGuid lguid = creature->GetGUID();
    Loot*      loot  = &creature->loot;
    Group*     group = player->GetGroup();

    ObjectGuid originalLootGuid = player->GetLootGUID();
    player->SetLootGUID(lguid);

    QuestItemMap const& questItems = loot->GetPlayerQuestItems();
    auto qit = questItems.find(player->GetGUID());
    if (qit != questItems.end())
    {
        for (uint8 i = 0; i < qit->second->size(); ++i)
        {
            // Loot-filter RULE gate (per item, auto-loot only). A skipped quest item
            // stays on the corpse and remains manually lootable — the slot index is
            // derived from i, so skipping never shifts the others' slots.
            QuestItem const& qi = (*qit->second)[i];
            if (qi.index < loot->quest_items.size()
                && !LoomLootRules_ShouldAutoLoot(player, loot->quest_items[qi.index].itemid))
                continue;
            uint8 slot = static_cast<uint8>(loot->items.size() + i);
            InventoryResult msg = EQUIP_ERR_OK;
            player->StoreLootItem(slot, loot, msg);
        }
    }

    LootMethod lootMethod   = group ? group->GetLootMethod() : FREE_FOR_ALL;
    bool       isGroupLoot  = (lootMethod == GROUP_LOOT || lootMethod == NEED_BEFORE_GREED);
    bool       isRoundRobin = (lootMethod == ROUND_ROBIN);

    for (uint8 slot = 0; slot < static_cast<uint8>(loot->items.size()); ++slot)
    {
        LootItem& lootItem = loot->items[slot];
        if (lootItem.is_looted || lootItem.is_blocked) continue;

        if (group && !lootItem.is_underthreshold && isGroupLoot
            && lootMethod != FREE_FOR_ALL && lootMethod != MASTER_LOOT)
        {
            group->NeedBeforeGreed(loot, creature);
            continue;
        }
        if (isRoundRobin && loot->roundRobinPlayer
            && loot->roundRobinPlayer != player->GetGUID()) continue;
        if (group && lootMethod == MASTER_LOOT
            && group->GetMasterLooterGuid() != player->GetGUID()) continue;
        if (!lootItem.AllowedForPlayer(player, lguid)) continue;
        // Loot-filter RULE gate (per item, auto-loot only): a "Don't loot" match
        // leaves the item on the corpse — loot->isLooted() then stays false, so the
        // corpse keeps its loot flag and the player can still loot it MANUALLY.
        if (!LoomLootRules_ShouldAutoLoot(player, lootItem.itemid)) continue;

        player->SetLootGUID(lguid);
        InventoryResult msg = EQUIP_ERR_OK;
        player->StoreLootItem(slot, loot, msg);
    }

    if (loot->gold > 0)
    {
        uint32 gold = loot->gold;
        loot->gold  = 0;

        if (group && g_LoomConfig.AutoLootShareGold)
        {
            std::vector<Player*> eligible;
            for (GroupReference* itr = group->GetFirstMember(); itr != nullptr; itr = itr->next())
            {
                Player* member = itr->GetSource();
                if (member && member->IsInWorld() && !member->isDead()
                    && member->IsWithinDistInMap(player, g_LoomConfig.AutoLootShareRange))
                    eligible.push_back(member);
            }
            if (!eligible.empty())
            {
                uint32 share = gold / static_cast<uint32>(eligible.size());
                for (Player* m : eligible)
                {
                    m->ModifyMoney(static_cast<int32>(share));
                    m->UpdateAchievementCriteria(ACHIEVEMENT_CRITERIA_TYPE_LOOT_MONEY, share);
                }
            }
            else
            {
                player->ModifyMoney(static_cast<int32>(gold));
                player->UpdateAchievementCriteria(ACHIEVEMENT_CRITERIA_TYPE_LOOT_MONEY, gold);
            }
        }
        else
        {
            player->ModifyMoney(static_cast<int32>(gold));
            player->UpdateAchievementCriteria(ACHIEVEMENT_CRITERIA_TYPE_LOOT_MONEY, gold);
        }
    }

    if (loot->isLooted())
    {
        player->SendLootRelease(lguid);
        creature->RemoveDynamicFlag(UNIT_DYNFLAG_LOOTABLE);
        creature->AllLootRemovedFromCorpse();
    }

    player->SetLootGUID(originalLootGuid);
}

// ============================================================================
// Auto-skin
// ============================================================================

static void ProcessAutoSkin(Player* player, Creature* creature)
{
    if (!player || !creature) return;
    if (creature->IsAlive())  return;

    CreatureTemplate const* cinfo = creature->GetCreatureTemplate();
    if (!cinfo || cinfo->SkinLootId == 0) return;

    uint32 reqSkill  = std::max<uint32>(1, creature->GetLevel() * 5);
    bool   hasBypass = player->HasSpell(g_LoomConfig.SkinBypassSpellId);
    if (!hasBypass && player->GetSkillValue(SKILL_SKINNING) < reqSkill) return;

    if (hasBypass && player->GetSkillValue(SKILL_SKINNING) == 0)
        player->SetSkill(SKILL_SKINNING, 1, 1, 75);

    creature->loot.clear();
    creature->loot.FillLoot(cinfo->SkinLootId, LootTemplates_Skinning, player, true);

    if (creature->loot.empty()) return;

    creature->SetDynamicFlag(UNIT_DYNFLAG_LOOTABLE);

    ObjectGuid lguid = creature->GetGUID();
    ObjectGuid originalLootGuid = player->GetLootGUID();
    player->SetLootGUID(lguid);

    bool anySkinned = false;
    for (uint8 slot = 0; slot < static_cast<uint8>(creature->loot.items.size()); ++slot)
    {
        LootItem& li = creature->loot.items[slot];
        if (li.is_looted || !li.AllowedForPlayer(player, lguid)) continue;
        // Loot-filter RULE gate — auto-skin is an auto-loot path too. NOTE: unlike
        // the corpse-loot path there is no manual fallback (the skin loot is cleared
        // below either way); a "Don't loot" match here means the skin is forfeited,
        // which is exactly what the rule asked for.
        if (!LoomLootRules_ShouldAutoLoot(player, li.itemid)) continue;
        InventoryResult msg = EQUIP_ERR_OK;
        player->StoreLootItem(slot, &creature->loot, msg);
        if (msg == EQUIP_ERR_OK) anySkinned = true;
    }

    player->SetLootGUID(originalLootGuid);
    creature->RemoveDynamicFlag(UNIT_DYNFLAG_LOOTABLE);
    creature->AllLootRemovedFromCorpse();

    if (anySkinned)
        player->UpdateGatherSkill(SKILL_SKINNING, player->GetSkillValue(SKILL_SKINNING),
                                  reqSkill, 1);
}

// ============================================================================
// Auto-gather
//
// Detection: uses the AzerothCore-standard pattern
//   Acore::GameObjectListSearcher<CHECK_TYPE>  + Cell::VisitObjects
// rather than Map::GetGameObjectBySpawnIdStore(). The spawn-id store doesn't
// reliably contain pool-spawned herb/ore nodes; grid iteration via
// Cell::VisitObjects sees every GO actually present in the world.
//
// We define a custom range-checker LoomGatherableCheck that accepts any
// chest-type GO in READY state within the configured range. Acore's
// GameObjectListSearcher fills a std::list with every GO that passes the check.
//
// Lock detection: GetGOInfo()->GetLockId() is the type-agnostic accessor.
// Reading chest.lockId directly works only for chest-type GOs and silently
// fails for other types.
//
// Loot dispatch:
//   - Plain chests (no skill required): GameObject::Use(Player*) is the
//     correct entry point.
//   - Skill-locked nodes (herbs, ore): Use() runs the lockpick path which
//     casts the gathering spell client-side. From an automated context with
//     no client cast in progress, this fails silently. The correct
//     programmatic path is to validate the skill ourselves, mark the node
//     GO_ACTIVATED, then call Player::SendLoot() with LOOT_SKINNING.
// ============================================================================

class LoomGatherableCheck
{
public:
    LoomGatherableCheck(WorldObject const* obj, float range)
        : _obj(obj), _range(range) {}

    bool operator()(GameObject* go)
    {
        if (!go || !go->IsInWorld())                                return false;
        if (go->GetGoType() != GAMEOBJECT_TYPE_CHEST)               return false;
        if (go->GetGoState() != GO_STATE_READY)                     return false;
        if (!_obj->IsWithinDistInMap(go, _range, true))             return false;
        return true;
    }

private:
    WorldObject const* _obj;
    float _range;
};

static void ProcessAutoGather(Player* player)
{
    if (!player || !player->IsInWorld()) return;
    if (player->IsInCombat()) return;
    if (player->IsMounted())  return;
    if (!player->IsAlive())   return;

    float range = g_LoomConfig.AutoGatherRange;

    // AzerothCore-standard grid search for nearby chest-type GOs
    std::list<GameObject*> nearby;
    LoomGatherableCheck check(player, range);
    Acore::GameObjectListSearcher<LoomGatherableCheck> searcher(player, nearby, check);
    Cell::VisitObjects(player, searcher, range);

    if (nearby.empty()) return;

    for (GameObject* go : nearby)
    {
        // Re-check state in case a sibling iteration consumed it
        if (!go || !go->IsInWorld()) continue;
        if (go->GetGoState() != GO_STATE_READY) continue;

        // Type-agnostic lock ID accessor
        uint32 lockId = go->GetGOInfo()->GetLockId();

        bool isHerb  = false;
        bool isMine  = false;
        bool isChest = false;
        uint32 reqSkillValue = 0;

        if (lockId > 0)
        {
            LockEntry const* lockInfo = sLockStore.LookupEntry(lockId);
            if (lockInfo)
            {
                for (uint8 i = 0; i < MAX_LOCK_CASE; ++i)
                {
                    if (lockInfo->Type[i] == LOCK_KEY_SKILL)
                    {
                        uint32 skillId = lockInfo->Index[i];
                        if      (skillId == SKILL_HERBALISM) { isHerb = true; reqSkillValue = lockInfo->Skill[i]; }
                        else if (skillId == SKILL_MINING)    { isMine = true; reqSkillValue = lockInfo->Skill[i]; }
                    }
                }
            }
        }
        if (!isHerb && !isMine) isChest = true;

        // Filter by config
        if (isHerb  && !g_LoomConfig.AutoGatherHerb) continue;
        if (isMine  && !g_LoomConfig.AutoGatherMine) continue;
        if (isChest && !g_LoomConfig.AutoChest)      continue;

        // Skill / bypass gating
        if (isHerb)
        {
            bool hasBypass = player->HasSpell(g_LoomConfig.HerbBypassSpellId);
            if (!hasBypass && player->GetSkillValue(SKILL_HERBALISM) < reqSkillValue) continue;
            if (hasBypass && player->GetSkillValue(SKILL_HERBALISM) == 0)
                player->SetSkill(SKILL_HERBALISM, 1, 1, std::max<uint16>(75, static_cast<uint16>(reqSkillValue)));
        }
        else if (isMine)
        {
            // No mining bypass passive in scope. Skill required.
            if (player->GetSkillValue(SKILL_MINING) < reqSkillValue) continue;
        }

        // Dispatch:
        //   - Skill-locked nodes: SendLoot directly with LOOT_SKINNING.
        //   - Normal chests: Use() works fine (no skill cast needed).
        if (isHerb || isMine)
        {
            // Mark the node as in-use so simultaneous players don't double-loot
            go->SetLootState(GO_ACTIVATED, player);

            // Trigger gather skill update + send loot window
            uint32 skill = isHerb ? SKILL_HERBALISM : SKILL_MINING;
            uint16 currentSkill = player->GetSkillValue(skill);
            player->UpdateGatherSkill(skill, currentSkill, reqSkillValue, 1);
            player->SendLoot(go->GetGUID(), LOOT_SKINNING);
        }
        else
        {
            // Plain chest
            go->Use(player);
        }
    }
}

// ============================================================================
// One-time migration: wipe phantom random-properties IDs from items stamped
// with the deprecated ITEM_FIELD_RANDOM_PROPERTIES_ID = -9901..-9905 approach.
//
// Items previously processed by an older build of this module had fake DBC IDs
// in that field, causing the client to render phantom "+0 Stat" lines on the
// item tooltip. This cleanup runs once per player login and clears the field
// for any item that has both a tier stamp (in PERM_ENCHANTMENT_SLOT) AND a
// random_properties_id in the deprecated range.
//
// Safe to run repeatedly — only modifies items matching the exact stale
// pattern. Items with legitimate ItemRandomSuffix.dbc IDs (set by other
// systems) are untouched.
// ============================================================================

static void MigrateOneItem(Player* player, Item* item)
{
    if (!player || !item) return;

    // (a) Clear the deprecated phantom ITEM_FIELD_RANDOM_PROPERTIES_ID stamps
    //     (-9901..-9905) left by a much older build, on any tiered item.
    LootTier tier = LoomLoot_GetItemTier(item);
    if (tier != LOOM_TIER_NORMAL)
    {
        int32 propId = static_cast<int32>(item->GetUInt32Value(ITEM_FIELD_RANDOM_PROPERTIES_ID));
        bool isStaleId = (propId == -9901 || propId == -9902 || propId == -9903
                      || propId == -9904 || propId == -9905);
        if (isStaleId)
        {
            item->SetUInt32Value(ITEM_FIELD_RANDOM_PROPERTIES_ID, 0);
            item->SetState(ITEM_CHANGED, player);
        }
    }

    // (b) IG-3 migration: (re)stamp the PROP-slot stat enchants from the item's
    //     tier + affix data. Idempotent (RebuildItemStatEnchants clears PROP
    //     7-11 first), so safe to run on every login; it brings pre-IG-3 items
    //     up to date and is a no-op in net effect for already-stamped items.
    //     Only Uncommon+ gear (or shirts of any rarity) ever carries tier/affix
    //     stats — same centralised gate as the rebuild itself, so a GM-affixed
    //     grey shirt re-projects its persisted affix rows on login.
    ItemTemplate const* proto = item->GetTemplate();
    if (LoomLoot_ItemCanCarryAffixes(proto))
        LoomLoot_RebuildItemStatEnchants(item, player);
}

static void MigrateAllPlayerItems(Player* player)
{
    if (!player) return;

    // Equipped slots
    for (uint8 slot = EQUIPMENT_SLOT_START; slot < EQUIPMENT_SLOT_END; ++slot)
    {
        Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (item) MigrateOneItem(player, item);
    }

    // Main backpack
    for (uint8 slot = INVENTORY_SLOT_ITEM_START; slot < INVENTORY_SLOT_ITEM_END; ++slot)
    {
        Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (item) MigrateOneItem(player, item);
    }

    // Bag slots
    for (uint8 bag = INVENTORY_SLOT_BAG_START; bag < INVENTORY_SLOT_BAG_END; ++bag)
    {
        if (Bag* pBag = player->GetBagByPos(bag))
        {
            for (uint32 i = 0; i < pBag->GetBagSize(); ++i)
            {
                Item* item = player->GetItemByPos(bag, i);
                if (item) MigrateOneItem(player, item);
            }
        }
    }

    // Bank slots
    for (uint8 slot = BANK_SLOT_ITEM_START; slot < BANK_SLOT_ITEM_END; ++slot)
    {
        Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (item) MigrateOneItem(player, item);
    }

    for (uint8 bag = BANK_SLOT_BAG_START; bag < BANK_SLOT_BAG_END; ++bag)
    {
        if (Bag* pBag = player->GetBagByPos(bag))
        {
            for (uint32 i = 0; i < pBag->GetBagSize(); ++i)
            {
                Item* item = player->GetItemByPos(bag, i);
                if (item) MigrateOneItem(player, item);
            }
        }
    }
}

// ============================================================================
// WorldScript — config load + queue drain
// ============================================================================

// ============================================================================
// Schema self-heal — the per-affix child table is created on fresh DBs by the
// base SQL, but existing realms need it created at runtime (base SQL only
// auto-applies to fresh installs). Also migrates legacy single prefix+suffix
// rows from loom_loot_item_affixes into the new one-row-per-affix table.
// Idempotent: CREATE IF NOT EXISTS + INSERT IGNORE, safe to run on every boot
// and on .reload config. MySQL 8.4 safe (no MariaDB-only syntax, no USE).
// ============================================================================
static void LoomLoot_EnsureSchema()
{
    CharacterDatabase.DirectExecute(
        "CREATE TABLE IF NOT EXISTS `loom_loot_item_affix_slots` ("
        "`item_guid` BIGINT UNSIGNED NOT NULL,"
        "`slot_idx`  TINYINT UNSIGNED NOT NULL,"
        "`kind`      TINYINT UNSIGNED NOT NULL DEFAULT 0,"
        "`affix_id`  INT UNSIGNED NOT NULL DEFAULT 0,"
        "`stat_type` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
        "`magnitude` INT NOT NULL DEFAULT 0,"
        "`tier`      TINYINT UNSIGNED NOT NULL DEFAULT 0,"
        "`rank`      TINYINT UNSIGNED NOT NULL DEFAULT 1,"
        "`rolled_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
        "PRIMARY KEY (`item_guid`,`slot_idx`), KEY `idx_tier` (`tier`)"
        ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");

    // B2 self-heal: existing realms have the table WITHOUT the `rank` column. MySQL 8
    // has no `ADD COLUMN IF NOT EXISTS`, so probe information_schema then ALTER once.
    if (QueryResult qc = CharacterDatabase.Query(
            "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = DATABASE() "
            "AND table_name = 'loom_loot_item_affix_slots' AND column_name = 'rank'"))
    {
        if (qc->Fetch()[0].Get<uint64>() == 0)
            CharacterDatabase.DirectExecute(
                "ALTER TABLE `loom_loot_item_affix_slots` "
                "ADD COLUMN `rank` TINYINT UNSIGNED NOT NULL DEFAULT 1 AFTER `tier`");
    }

    // One-time migration from the legacy table, if it still exists. stat_type is
    // left 0 and recovered from the pool at load time (LoadAffixCacheForPlayer).
    // rank starts from the migrated tier (min 1), matching a fresh roll's start rank.
    if (CharacterDatabase.Query(
            "SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() "
            "AND table_name = 'loom_loot_item_affixes' LIMIT 1"))
    {
        CharacterDatabase.DirectExecute(
            "INSERT IGNORE INTO loom_loot_item_affix_slots "
            "(item_guid, slot_idx, kind, affix_id, stat_type, magnitude, tier, `rank`) "
            "SELECT item_guid, 0, 0, prefix_id, 0, prefix_magnitude, tier, GREATEST(1, tier) "
            "FROM loom_loot_item_affixes WHERE prefix_id > 0");
        CharacterDatabase.DirectExecute(
            "INSERT IGNORE INTO loom_loot_item_affix_slots "
            "(item_guid, slot_idx, kind, affix_id, stat_type, magnitude, tier, `rank`) "
            "SELECT item_guid, 1, 1, suffix_id, 0, suffix_magnitude, tier, GREATEST(1, tier) "
            "FROM loom_loot_item_affixes WHERE suffix_id > 0");
    }
}

// ============================================================================
// Client affix-label push (CS 316 -> SS 515)
//   On request, send one small message per affixed item the player holds, keyed
//   by its client tooltip slot:  "I<n>"  = equipped (SetInventoryItem slot n),
//   "<bag>_<slot>" = bags (bag 0 = backpack). Body: "<slotKey>\t<tier>\t<label>".
//   One message per item keeps every frame single-chunk (the standalone client
//   addon does not reassemble chunks). The client clears its cache on request.
// ============================================================================
static void OnRequestAffixLabels(Player* player, std::string const& /*body*/)
{
    if (!player || !g_LoomConfig.Enable)
        return;

    auto send = [&](Item* item, std::string const& key)
    {
        if (!item)
            return;
        LoomItemAffixRoll const* roll = LoomLoot_GetItemAffixes(item->GetGUID().GetCounter());
        if (!roll || roll->affixes.empty())
            return;
        ItemTemplate const* proto = item->GetTemplate();
        if (!proto)
            return;
        std::string label = LoomLoot_ComposeAffixedItemLabel(proto, roll);
        Loom::Send(player, Loom::SS::SEND_ITEM_AFFIX_LABELS,
                   key + "\t" + std::to_string(uint32(roll->tier)) + "\t" + label);
    };

    // Equipped (server slots 0..18 in container 255) -> client SetInventoryItem slot n = slot+1.
    for (uint8 s = EQUIPMENT_SLOT_START; s < EQUIPMENT_SLOT_END; ++s)
        send(player->GetItemByPos(INVENTORY_SLOT_BAG_0, s), "I" + std::to_string(s + 1));
    // Backpack (server slots 23..38 in container 255) -> client bag 0, slot serverSlot-22.
    for (uint8 s = INVENTORY_SLOT_ITEM_START; s < INVENTORY_SLOT_ITEM_END; ++s)
        send(player->GetItemByPos(INVENTORY_SLOT_BAG_0, s),
             "0_" + std::to_string(s - INVENTORY_SLOT_ITEM_START + 1));
    // Equipped bags (containers 19..22) -> client bags 1..4.
    for (uint8 b = INVENTORY_SLOT_BAG_START; b < INVENTORY_SLOT_BAG_END; ++b)
    {
        Bag* bag = player->GetBagByPos(b);
        if (!bag)
            continue;
        uint8 clientBag = uint8(b - INVENTORY_SLOT_BAG_START + 1);
        for (uint32 j = 0; j < bag->GetBagSize(); ++j)
            send(player->GetItemByPos(b, uint8(j)),
                 std::to_string(clientBag) + "_" + std::to_string(j + 1));
    }
}

class LoomLootWorldScript : public WorldScript
{
public:
    LoomLootWorldScript() : WorldScript("LoomLootWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        LoomLoot_LoadConfig();
    }

    void OnAfterConfigLoad(bool /*reload*/) override
    {
        LoomLoot_EnsureSchema();
        LoomLoot_LoadAffixDefinitions();
        if (g_LoomConfig.Enable)
            Loom::RegisterHandler(Loom::CS::REQUEST_ITEM_AFFIX_LABELS, OnRequestAffixLabels);
    }

    void OnUpdate(uint32 diff) override
    {
        if (!g_LoomConfig.Enable) return;

        // Auto-loot drain
        if (g_LoomConfig.AutoLootOnKill && !g_LoomAutoLootQueue.empty())
        {
            std::vector<std::pair<ObjectGuid, ObjectGuid>> toProcess;
            {
                std::lock_guard<std::mutex> lock(g_LoomMutex);
                auto it = g_LoomAutoLootQueue.begin();
                while (it != g_LoomAutoLootQueue.end())
                {
                    it->elapsed += diff;
                    if (it->elapsed >= LoomAutoLootPending::TIMEOUT_MS)
                    { it = g_LoomAutoLootQueue.erase(it); continue; }

                    Player* p = ObjectAccessor::FindPlayer(it->playerGuid);
                    if (!p || !p->IsInWorld())
                    { it = g_LoomAutoLootQueue.erase(it); continue; }

                    Creature* c = p->GetMap()->GetCreature(it->creatureGuid);
                    if (!c)
                    { it = g_LoomAutoLootQueue.erase(it); continue; }

                    if (!c->HasDynamicFlag(UNIT_DYNFLAG_LOOTABLE))
                    { ++it; continue; }

                    toProcess.emplace_back(it->playerGuid, it->creatureGuid);
                    it = g_LoomAutoLootQueue.erase(it);
                }
            }

            for (auto const& [pguid, cguid] : toProcess)
            {
                Player* player = ObjectAccessor::FindPlayer(pguid);
                if (!player || !player->IsInWorld()) continue;
                Creature* creature = player->GetMap()->GetCreature(cguid);
                if (!creature) continue;
                if (!LoomLoot_IsValidAutoLootTarget(player, creature)) continue;
                LoomLoot_ProcessCreatureLoot(player, creature);
            }
        }

        // Auto-skin drain
        if (g_LoomConfig.AutoSkin && !g_LoomAutoSkinQueue.empty())
        {
            std::vector<std::pair<ObjectGuid, ObjectGuid>> toSkin;
            {
                std::lock_guard<std::mutex> lock(g_LoomMutex);
                auto it = g_LoomAutoSkinQueue.begin();
                while (it != g_LoomAutoSkinQueue.end())
                {
                    it->elapsed += diff;
                    if (it->elapsed >= LoomAutoSkinPending::TIMEOUT_MS)
                    { it = g_LoomAutoSkinQueue.erase(it); continue; }

                    Player* p = ObjectAccessor::FindPlayer(it->playerGuid);
                    if (!p || !p->IsInWorld())
                    { it = g_LoomAutoSkinQueue.erase(it); continue; }

                    Creature* c = p->GetMap()->GetCreature(it->creatureGuid);
                    if (!c)
                    { it = g_LoomAutoSkinQueue.erase(it); continue; }

                    if (c->HasDynamicFlag(UNIT_DYNFLAG_LOOTABLE))
                    { ++it; continue; }

                    toSkin.emplace_back(it->playerGuid, it->creatureGuid);
                    it = g_LoomAutoSkinQueue.erase(it);
                }
            }

            for (auto const& [pguid, cguid] : toSkin)
            {
                Player* player = ObjectAccessor::FindPlayer(pguid);
                if (!player || !player->IsInWorld()) continue;
                Creature* creature = player->GetMap()->GetCreature(cguid);
                if (!creature) continue;
                ProcessAutoSkin(player, creature);
            }
        }

        // Auto-sell summary flush — consolidated and immediate (no 3s delay).
        // Items auto-sold this tick (from the auto-loot drain above) or since the
        // previous tick (manual loot via OnPlayerLootItem) are accumulated in
        // g_LoomPendingSells. Flush each affected player ONCE here so they get a
        // single "[Auto-Sell] Sold N items" message right away, instead of
        // per-item spam or a report deferred until they leave combat.
        if (!g_LoomPendingSells.empty())
        {
            std::vector<ObjectGuid> toFlush;
            {
                std::lock_guard<std::mutex> lock(g_LoomMutex);
                for (auto const& kv : g_LoomPendingSells)
                    if (!kv.second.empty())
                        toFlush.push_back(kv.first);
            }
            for (ObjectGuid guid : toFlush)
            {
                Player* p = ObjectAccessor::FindPlayer(guid);
                if (p && p->IsInWorld())
                    LoomLoot_FlushAutoSellSummary(p);
            }
        }
    }
};

// ============================================================================
// PlayerScript
// ============================================================================

class LoomLootPlayerScript : public PlayerScript
{
public:
    LoomLootPlayerScript() : PlayerScript("LoomLootPlayerScript") {}

    void OnPlayerCreatureKill(Player* player, Creature* creature) override
    {
        if (!g_LoomConfig.Enable || !player || !creature) return;
        if (!creature->hasLootRecipient()) return;
        if (!creature->isTappedBy(player)) return;

        std::lock_guard<std::mutex> lock(g_LoomMutex);

        if (g_LoomConfig.AutoLootOnKill)
        {
            LoomAutoLootPending e;
            e.playerGuid   = player->GetGUID();
            e.creatureGuid = creature->GetGUID();
            g_LoomAutoLootQueue.push_back(e);
        }

        if (g_LoomConfig.AutoSkin && creature->GetCreatureTemplate()
            && creature->GetCreatureTemplate()->SkinLootId != 0)
        {
            LoomAutoSkinPending s;
            s.playerGuid   = player->GetGUID();
            s.creatureGuid = creature->GetGUID();
            g_LoomAutoSkinQueue.push_back(s);
        }
    }

    void OnPlayerLootItem(Player* player, Item* item,
                          uint32 /*count*/, ObjectGuid /*lootguid*/) override
    {
        if (!g_LoomConfig.Enable || !item || !player) return;
        if (!item->IsInWorld()) return;

        ItemTemplate const* proto = item->GetTemplate();
        if (!proto) return;

        // Auto-sell: record-only now — the actual pay/destroy is DEFERRED to the per-tick flush
        // (LoomLoot_FlushAutoSellSummary), so the looted item is NOT freed here. The IsInWorld guard
        // stays as cheap defense-in-depth should any earlier hook ever free it.
        LoomLoot_HandleAutoSellItem(player, item, proto);
        if (!item->IsInWorld()) return;

        if (proto->Quality < ITEM_QUALITY_UNCOMMON) return;
        if (!g_LoomConfig.TiersEnable) return;

        LootTier tier = LoomLoot_RollTier();
        LoomLoot_StampTier(item, player, tier);
        LoomLoot_RollAndPersistAffixes(player, item, tier);

        LoomItemAffixRoll const* roll = LoomLoot_GetItemAffixes(item->GetGUID().GetCounter());
        std::string label = LoomLoot_ComposeAffixedItemLabel(proto, roll);

        if (tier > LOOM_TIER_NORMAL)
            ChatHandler(player->GetSession()).PSendSysMessage("{} {}",
                LOOM_TIER_LABELS[tier], label);

        bool announce = false;
        if (tier == LOOM_TIER_RAMFORGED  && g_LoomConfig.AnnounceRamforged)  announce = true;
        if (tier == LOOM_TIER_SYLESTRIAL && g_LoomConfig.AnnounceSylestrial) announce = true;

        if (announce)
        {
            std::string msg = fmt::format("{} {} has obtained {}!",
                LOOM_TIER_LABELS[tier], player->GetName(), label);
            WorldSessionMgr::SessionMap const& sessions = sWorldSessionMgr->GetAllSessions();
            for (auto const& [id, ws] : sessions)
                if (ws && ws->GetPlayer() && ws->GetPlayer()->IsInWorld())
                    ChatHandler(ws).PSendSysMessage("{}", msg);
        }
    }

    void OnPlayerLeaveCombat(Player* player) override
    {
        if (!g_LoomConfig.Enable || !g_LoomConfig.AutoSellEnable) return;
        LoomLoot_FlushAutoSellSummary(player);
    }

    void OnPlayerEquip(Player* player, Item* item, uint8 /*bag*/, uint8 /*slot*/, bool /*update*/) override
    {
        if (!g_LoomConfig.Enable || !player || !item) return;
        // IG-3: the engine's _ApplyItemMods already applied the item's PROP-slot
        // stat enchants live by the time this hook fires (EquipItem applies mods
        // BEFORE OnPlayerEquip). RebuildItemStatEnchants is idempotent on an
        // equipped item — it reverses the current PROP enchants and re-applies
        // the derived set — so calling it here both (a) self-heals a legacy item
        // that was never stamped (stamps + applies it for the first time) and
        // (b) leaves a correctly-stamped item unchanged in net stats. No ledger,
        // no stacking.
        LoomLoot_RebuildItemStatEnchants(item, player);
        LoomLoot_UpdateLoomPassives(player);
        LoomLoot_AnnounceEquipBonuses(player, item);
        // B2: recompute affix EFFECT auras (proc carriers / spell-eff markers) from the
        // full equipped set. Runs after the cache is already warm (login loaded it).
        LoomAffixEffects_Recompute(player);
    }

    void OnPlayerUnequip(Player* player, Item* item) override
    {
        if (!g_LoomConfig.Enable || !player || !item) return;
        // IG-3: stats are item-resident. The engine removes the item's PROP-slot
        // enchant effects automatically when the item leaves its equipment slot
        // (_RemoveAllItemMods -> ApplyEnchantment(false)), so there is nothing
        // for us to reverse here. The enchant ids stay on the item (persisted in
        // item_instance.enchantments) and re-apply on the next equip.
        LoomLoot_UpdateLoomPassives(player);
        // B2: affix effect auras are PLAYER-resident (not item-resident), so unlike the
        // PROP stat enchants the engine will NOT tear them down on unequip — recompute.
        LoomAffixEffects_Recompute(player);
    }

    void OnPlayerLogin(Player* player) override
    {
        if (!g_LoomConfig.Enable || !player) return;
        LoomLoot_LoadAffixCacheForPlayer(player);
        // One-time legacy migration: stamp the IG-3 PROP-slot enchants onto items
        // that predate IG-3 (and clear the deprecated phantom random-properties
        // ids). After migration the enchants persist natively in
        // item_instance.enchantments and re-apply on equip — no login re-derive
        // of stats is needed (the retired LoomLoot_RefreshAllTieredStats is gone).
        MigrateAllPlayerItems(player);
        LoomLoot_UpdateLoomPassives(player);
        // B2: grant affix effect auras for the already-equipped set now that the affix
        // cache is loaded (after MigrateAllPlayerItems so CanModifyStats is settled).
        LoomAffixEffects_Recompute(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!g_LoomConfig.Enable || !player) return;
        LoomLoot_PurgeAffixCacheForPlayer(player);
        // IG-3: no applied-tier ledger to clear — stats live on the item and the
        // engine tears down their effects with the Player. Just drop the loot
        // bookkeeping so a future login for this GUID starts clean.
        std::lock_guard<std::mutex> lock(g_LoomMutex);
        g_LoomGatherTimers.erase(player->GetGUID());
        g_LoomPendingSells.erase(player->GetGUID());
    }
};

// ============================================================================
// GlobalScript — purge affix rows when item is destroyed
// ============================================================================

class LoomLootGlobalScript : public GlobalScript
{
public:
    LoomLootGlobalScript() : GlobalScript("LoomLootGlobalScript") {}

    void OnItemDelFromDB(CharacterDatabaseTransaction trans, ObjectGuid::LowType itemGuid) override
    {
        if (!g_LoomConfig.Enable) return;
        if (trans)
        {
            trans->Append("DELETE FROM loom_loot_item_affixes WHERE item_guid = {}", itemGuid);
            trans->Append("DELETE FROM loom_loot_item_affix_slots WHERE item_guid = {}", itemGuid);
        }
        else
        {
            CharacterDatabase.Execute("DELETE FROM loom_loot_item_affixes WHERE item_guid = {}", itemGuid);
            CharacterDatabase.Execute("DELETE FROM loom_loot_item_affix_slots WHERE item_guid = {}", itemGuid);
        }

        std::lock_guard<std::mutex> lock(g_LoomMutex);
        g_LoomAffixCache.erase(itemGuid);
    }
};

// ============================================================================
// AllMapScript — per-tick gather scan, throttled
// ============================================================================

class LoomLootGatherAllMapScript : public AllMapScript
{
public:
    LoomLootGatherAllMapScript()
        : AllMapScript("LoomLootGatherAllMapScript",
            { ALLMAPHOOK_ON_MAP_UPDATE })
    {}

    void OnMapUpdate(Map* map, uint32 diff) override
    {
        if (!g_LoomConfig.Enable) return;
        if (!g_LoomConfig.AutoGatherHerb && !g_LoomConfig.AutoGatherMine
            && !g_LoomConfig.AutoChest) return;

        Map::PlayerList const& players = map->GetPlayers();
        if (players.IsEmpty()) return;

        for (auto itr = players.begin(); itr != players.end(); ++itr)
        {
            Player* player = itr->GetSource();
            if (!player || !player->IsInWorld() || !player->IsAlive()) continue;

            ObjectGuid guid = player->GetGUID();
            g_LoomGatherTimers[guid] += diff;
            if (g_LoomGatherTimers[guid] < g_LoomConfig.AutoGatherTickMs) continue;
            g_LoomGatherTimers[guid] = 0;

            ProcessAutoGather(player);
        }
    }
};

// ============================================================================
// Script registration
// ============================================================================

// Jack of All Trades (JoAT) — rank cache + 10-min gold + material fortune + .joat command.
void AddSC_loom_joat();

void AddSC_mod_loom_loot()
{
    new LoomLootWorldScript();
    new LoomLootPlayerScript();
    new LoomLootGlobalScript();
    new LoomLootGatherAllMapScript();

    // GM .loomloot command suite (force-apply rarity tier + affixes).
    AddSC_loom_loot_commandscript();

    // AD-23 — affix-purchase castable spell (600300-600304). Adds one affix to a
    // targeted item up to its tier cap, charging gold by tier.
    AddSC_loom_loot_affixpurchase();

    // Affix Collection — account-wide gold-unlock store + free chosen-affix apply
    // + GM grant-all (opcodes CS/SS 2600-2603; table account_loom_affixes) +
    // per-item affix rank upgrade (opcode 2605, gold + Emblem of Frost).
    AddSC_loom_loot_affixcollection();

    // B2 — affix EFFECT dispatcher: proc/percent carrier auras, Double Shot proc
    // AuraScript, and the +% aura-duration AllSpellScript hook (LoomAffixEffects.cpp).
    AddSC_loom_affix_effects();

    // CoffingQuest Crafting Suite (WS5) — disenchant/mill/prospect-all,
    // craft-doubler tome, professions gossip NPC, addon transport.
    AddSC_loom_craft();

    // Jack of All Trades — the 10-rank "Jack of All Trades" Utility PERK (materials / bonus affix /
    // passive gold). Rank now comes from mod-loom's Perks system (perk_id 9640028), not a local table.
    AddSC_loom_joat();
}
