#ifndef MOD_LOOM_LOOT_H
#define MOD_LOOM_LOOT_H

/*
 * mod-loom-loot
 *   Standalone AzerothCore 3.3.5a loot system providing:
 *     - Auto-loot, auto-skin, auto-gather, auto-sell
 *     - 9-slot 'forged' rarity (Normal + 8 forged tiers:
 *       Titanforged / Lightforged / Warforged / Doomforged / Loomforged /
 *       Synforged / Ramforged / Sylestrial)
 *     - Optional internal affix system (toggleable; coexists with external affix systems)
 *     - Bypass passives sold by trainers (Botanist's Insight, Skinner's Edge)
 *     - Cosmetic Loom passives per tier (spellbook visibility, no stat work)
 *
 *   AzerothCore-facing entry point:
 *     Addmod_loom_lootScripts()    (folder mod-loom-loot, hyphens -> underscores)
 */

#include "Player.h"
#include "Creature.h"
#include "Item.h"
#include "Group.h"
#include "LootMgr.h"
#include "ObjectAccessor.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include <unordered_map>
#include <vector>
#include <string>
#include <mutex>
#include <array>

// ============================================================================
// Tier enumeration
// ============================================================================

enum LootTier : uint8
{
    LOOM_TIER_NORMAL          = 0,
    LOOM_TIER_TITANFORGED     = 1,
    LOOM_TIER_LIGHTFORGED     = 2,
    LOOM_TIER_WARFORGED       = 3,
    LOOM_TIER_DOOMFORGED      = 4,
    LOOM_TIER_LOOMFORGED      = 5,
    LOOM_TIER_SYNFORGED       = 6,
    LOOM_TIER_RAMFORGED       = 7,
    LOOM_TIER_SYLESTRIAL      = 8,
    LOOM_TIER_MAX             = 9,
};

// ============================================================================
// Spell IDs
// ============================================================================

// Cosmetic spellbook passives — one per tier (defined in spell_dbc 600100-600108).
constexpr uint32 LOOM_PASSIVE_BASE = 600100;

// Bypass passives — sold separately by trainers.
constexpr uint32 LOOM_BYPASS_HERBALISM = 60010;  // "Botanist's Insight"
constexpr uint32 LOOM_BYPASS_SKINNING  = 60011;  // "Skinner's Edge"

inline uint32 GetLoomPassiveForTier(LootTier tier)
{
    if (tier >= LOOM_TIER_MAX) return 0;
    return LOOM_PASSIVE_BASE + static_cast<uint32>(tier);
}

// ============================================================================
// Tier/affix eligibility gate
//   The base rule is "Uncommon quality or better carries tier + affix stats".
//   SHIRTS (INVTYPE_BODY) are EXEMPT from the quality floor: a shirt of ANY
//   rarity (Poor..Legendary) may carry tiers/affixes, because shirts are almost
//   always white (ITEM_QUALITY_NORMAL) yet are a deliberate cosmetic/utility
//   affix target (GM-applied, and the crafting auto-affix path). Centralising
//   the gate here keeps every call site (GM command, roll/add/chosen-apply, the
//   rebuild projection, the affix-purchase spell) consistent — relaxing it in
//   one place would otherwise let an affix row persist while the projection
//   silently early-outs and renders no stats.
// ============================================================================
inline bool LoomLoot_ItemCanCarryAffixes(ItemTemplate const* proto)
{
    if (!proto)
        return false;
    if (proto->InventoryType == INVTYPE_BODY)   // shirts: any rarity
        return true;
    return proto->Quality >= ITEM_QUALITY_UNCOMMON;
}

// ============================================================================
// Tier display tables (used in chat / item-name composition)
// Tier color/word comes from the server chat-label path (LOOM_TIER_LABELS) +
// item-name composition. The DEPRECATED -9901..-9908 ribbon ids below are NOT
// used; real tier STATS ride native ItemRandomSuffix ids 600-647 (see
// loom_tier_suffix_catalog.h).
// ============================================================================

extern const char* LOOM_TIER_LABELS[LOOM_TIER_MAX];
extern const char* LOOM_TIER_NAMES[LOOM_TIER_MAX];
extern const char* LOOM_TIER_COLORS[LOOM_TIER_MAX];
// Two-stop gradient endpoints per tier: [tier][0]=startHex, [tier][1]=endHex (RRGGBB, no "|cff").
// Single-colour contexts use LOOM_TIER_COLORS; the client Affixes panel renders this gradient.
extern const char* LOOM_TIER_GRADIENT[LOOM_TIER_MAX][2];
// DEPRECATED — was used to write fake ItemRandomSuffix.dbc IDs into
// ITEM_FIELD_RANDOM_PROPERTIES_ID for a tier color ribbon. That approach
// caused the client to render phantom +0 stat lines on equipped items
// because the DBC IDs were never patched into the client's
// ItemRandomSuffix.dbc. The array is retained to avoid breaking the
// header API but is no longer referenced from the implementation.
extern const int32 LOOM_TIER_SUFFIX_DBC_ID[LOOM_TIER_MAX];

// ============================================================================
// Affix data structures
//   Hand-authored prefix pool with named themes.
//   Procedural suffix pool — runtime grade (I-V) appended per tier.
// ============================================================================

// B2 — proc/effect affixes. Most affixes are NAMING-ONLY (the native forged-tier
// ItemRandomSuffix carries the stats). A small set instead GRANT a scripted effect
// aura on equip via the LoomAffixEffects dispatcher. effectKind picks the effect;
// grantSpellId is the carrier/marker spell; maxPct is the effect strength at rank 8
// (per-rank strength = maxPct/8 * rank, rank 1..8, starting rank = item forged tier).
enum LoomAffixEffectKind : uint8
{
    LOOM_AFX_EFFECT_NONE       = 0,   // naming-only affix (stats come from the tier suffix)
    LOOM_AFX_EFFECT_DOUBLE_SHOT = 1,  // ranged proc: chance to fire a free extra shot
    LOOM_AFX_EFFECT_SPELL_EFF   = 2,  // passive: +% spell dmg/heal + aura duration
    LOOM_AFX_EFFECT_TWINSOUL    = 3,  // dual-class: grant a FLAT amount of the OFF-class's key stat
    LOOM_AFX_EFFECT_CONVERGENCE = 4,  // dual-class: +X% of your primary-class key stat as the OFF-class stat
    LOOM_AFX_EFFECT_FARCASTER   = 5,  // dual-class: +yards to the combo-buff proximity radius (mod-dualclass reads it)
    LOOM_AFX_EFFECT_CROSSFIRE   = 6,  // dual-class: proc chance to free-cast a random unlocked signature ability
    LOOM_AFX_EFFECT_RESONANT    = 7,  // dual-class: +% to your broadcast combo-buff value (mod-dualclass reads it)
    LOOM_AFX_EFFECT_SIGIL       = 8,  // dual-class: -% cost & cooldown of your signature abilities (carrier 611006)
    LOOM_AFX_EFFECT_MERCURIAL   = 9,  // dual-class: proc chance to refund a signature's resource cost (carrier 611007)
    // ── role affixes (2026-07-18) ──
    LOOM_AFX_EFFECT_VICIOUS     = 10, // DPS:    +% damage done (carrier 611020)
    LOOM_AFX_EFFECT_WRATH       = 11, // DPS:    proc chance on dealing damage to unleash an arcane burst (611025)
    LOOM_AFX_EFFECT_STALWART    = 12, // TANK:   -% damage taken (carrier 611021)
    LOOM_AFX_EFFECT_FORTITUDE   = 13, // TANK:   +% maximum health (carrier 611022)
    LOOM_AFX_EFFECT_BLESSED     = 14, // HEALER: +% healing done (carrier 611023)
    LOOM_AFX_EFFECT_RENEWAL     = 15, // HEALER: +% healing received (carrier 611024)
    // ── dual-class capstone / set (2026-07-18) ──
    LOOM_AFX_EFFECT_TWIN_BANNERS = 16, // dual-class: broadcast BOTH combo buffs at reduced potency (mod-dualclass reads it)
    LOOM_AFX_EFFECT_PANOPLY      = 17  // dual-class SET: escalating +% dmg & healing per equipped piece (carrier 611027)
};

struct LoomAffixPrefix
{
    uint32 id = 0;
    std::string name;
    uint8  statType = 0;        // ITEM_MOD_*
    int32  magMin   = 0;
    int32  magMax   = 0;
    std::array<uint16, LOOM_TIER_MAX> tierWeights{};
    // B2 effect fields (default 0 => naming-only; unchanged for every existing affix)
    uint32 grantSpellId = 0;    // carrier/marker spell the dispatcher applies on equip
    uint8  effectKind   = 0;    // LoomAffixEffectKind
    uint16 maxPct       = 0;    // effect strength at rank 8; per-rank = maxPct/8 * rank
};

struct LoomAffixSuffix
{
    uint32 id = 0;
    std::string namePattern;    // "of Power" — grade appended at display time
    uint8  statType = 0;
    int32  magMin   = 0;
    int32  magMax   = 0;
    std::array<uint16, LOOM_TIER_MAX> tierWeights{};
    // B2 effect fields (default 0 => naming-only; unchanged for every existing affix)
    uint32 grantSpellId = 0;
    uint8  effectKind   = 0;
    uint16 maxPct       = 0;
};

// LOOM_AFFIX_KIND_ABSORBED (2): a SYNTHETIC affix row, NOT a chosen prefix/suffix.
// It exists only to PERSIST the per-stat amounts folded out of an item's random
// property/suffix by LoomLoot_AbsorbRandomProperty (IG-3 absorb). Once the random
// property is cleared (single-shot), these rows carry the absorbed stats forward so
// the affix-rebuild (step 2b) re-derives them on every future rebuild. Absorbed
// rows always carry a resolved statType + magnitude and affixId == 0; they are
// EXEMPT from the affix CAP and from stat-dedupe (they are not chosen affixes and
// must never consume a buyable affix slot nor block a chosen affix sharing a stat).
enum LoomAffixKind : uint8 { LOOM_AFFIX_PREFIX = 0, LOOM_AFFIX_SUFFIX = 1, LOOM_AFFIX_KIND_ABSORBED = 2 };

// One rolled affix on an item. Higher rarity rolls more of these (up to 3).
struct LoomAffixInstance
{
    uint8  kind      = LOOM_AFFIX_PREFIX;  // naming role: prefix (leading word) / suffix (trailing "of X") / absorbed (synthetic)
    uint32 affixId   = 0;                  // id within loom_loot_affix_prefix / _suffix (0 for absorbed rows)
    uint8  statType  = 0;                  // cached ITEM_MOD_* (0 => recover from pool at use)
    int32  magnitude = 0;
    // B2 — per-instance effect rank 1..8 (starting rank = item forged tier). Only
    // meaningful for effect affixes (effectKind != 0); naming-only affixes ignore it.
    uint8  rank      = 1;
};

// True for the synthetic 'absorbed' kind — a persisted random-property stat that
// must NOT count toward the affix cap or participate in chosen-affix stat-dedupe.
inline bool LoomLoot_IsAbsorbedAffix(LoomAffixInstance const& a) { return a.kind == LOOM_AFFIX_KIND_ABSORBED; }

struct LoomItemAffixRoll
{
    uint64 itemGuid = 0;                     // ObjectGuid::GetCounter()
    uint8  tier     = 0;
    std::vector<LoomAffixInstance> affixes;  // 0..3 entries; count governed by tier
};

// ============================================================================
// Configuration
// ============================================================================

struct LoomLootConfig
{
    bool   Enable = true;

    // Auto-actions
    bool   AutoLootOnKill       = true;
    bool   AutoLootShareGold    = true;
    float  AutoLootShareRange   = 60.0f;
    bool   AutoSkin             = true;
    bool   AutoGatherHerb       = true;
    bool   AutoGatherMine       = true;
    bool   AutoChest            = true;
    float  AutoGatherRange      = 30.0f;
    uint32 AutoGatherTickMs     = 1000;

    // Auto-sell
    bool   AutoSellEnable       = true;
    bool   AutoSellGrayItems    = true;
    bool   AutoSellWhiteItems   = true;

    // Tier scaling
    bool   TiersEnable          = true;
    bool   ScalingEnable        = true;
    // Index by LootTier: Normal + 8 forged (Titan/Light/War/Doom/Loom/Syn/Ram/Syl).
    // NB: TierMultiplier is the item STAT scaling, NOT the deferred attunement-XP %.
    float  TierMultiplier[LOOM_TIER_MAX] = { 1.00f, 1.10f, 1.20f, 1.32f, 1.45f, 1.60f, 1.78f, 2.00f, 2.30f };
    uint32 TierChance[LOOM_TIER_MAX]     = { 50,    22,    14,    8,     4,     2,     1,     1,     1 };

    // Affix system — toggleable so an external affix system can take over.
    // When AffixesEnable = 0, this module skips its own prefix/suffix rolls
    // and writes nothing to loom_loot_item_affixes. Tier stamping still
    // happens (PERM_ENCHANTMENT_SLOT and ITEM_FIELD_RANDOM_PROPERTIES_ID)
    // so an external system can read the rolled tier.
    bool   AffixesEnable        = true;
    uint32 AffixPrefixChance    = 100;
    uint32 AffixSuffixChance    = 100;

    // Crafting auto-affix: when a player CRAFTS profession armor/bags, auto-apply
    // N affixes scaled by the crafter's skill in that profession's SkillLine
    // (N = min(5, floor(skill / 75))). Off => crafted gear rolls no affixes.
    bool   CraftAutoApply       = true;
    // Rarity governs how many affixes an item rolls at once (highest tier = 5).
    // Index by LootTier: Normal + 8 forged (Titan/Light/War/Doom/Loom/Syn/Ram/Syl).
    uint32 TierAffixCount[LOOM_TIER_MAX] = { 0, 1, 1, 2, 2, 3, 4, 4, 5 };

    // Loom cosmetic passives
    bool   LoomPassivesEnable   = true;

    // Announcements — server-wide broadcast for the top two forged tiers.
    bool   AnnounceRamforged    = true;
    bool   AnnounceSylestrial   = true;

    // Bypass spell IDs
    uint32 HerbBypassSpellId    = LOOM_BYPASS_HERBALISM;
    uint32 SkinBypassSpellId    = LOOM_BYPASS_SKINNING;

    void Load();
};

// ============================================================================
// Auto-sell summary entry
// ============================================================================

struct LoomAutoSellEntry
{
    std::string name;
    uint32      sellPrice = 0;
    uint32      count     = 1;
    uint32      entry     = 0;   // item entry; the ModifyMoney+destroy is DEFERRED to the per-tick flush
};

// ============================================================================
// Deferred queue entries
//   Loot is generated by Creature::JustDied(), which fires AFTER
//   PlayerScript::OnPlayerCreatureKill. A direct loot processing call from
//   the kill hook would read an empty Loot vector. The queues hold the work
//   until WorldScript::OnUpdate observes UNIT_DYNFLAG_LOOTABLE on the corpse.
// ============================================================================

struct LoomAutoLootPending
{
    ObjectGuid playerGuid;
    ObjectGuid creatureGuid;
    uint32     elapsed = 0;
    static constexpr uint32 TIMEOUT_MS = 500;
};

struct LoomAutoSkinPending
{
    ObjectGuid playerGuid;
    ObjectGuid creatureGuid;
    uint32     elapsed = 0;
    static constexpr uint32 TIMEOUT_MS = 3000;
};

// ============================================================================
// Globals (defined in mod_loom_loot.cpp)
// ============================================================================

extern LoomLootConfig                                         g_LoomConfig;
extern std::mutex                                             g_LoomMutex;
extern std::vector<LoomAffixPrefix>                          g_LoomAffixPrefixes;
extern std::vector<LoomAffixSuffix>                          g_LoomAffixSuffixes;
extern std::unordered_map<uint64, LoomItemAffixRoll>         g_LoomAffixCache;
extern std::unordered_map<ObjectGuid, std::vector<LoomAutoSellEntry>> g_LoomPendingSells;
extern std::vector<LoomAutoLootPending>                      g_LoomAutoLootQueue;
extern std::vector<LoomAutoSkinPending>                      g_LoomAutoSkinQueue;
extern std::unordered_map<ObjectGuid, uint32>                g_LoomGatherTimers;

// NOTE (IG-3): the old per-player applied-tier ledger (g_LoomAppliedTierSlot)
// is RETIRED. Tier + affix stats now live ON the item as custom
// SpellItemEnchantment rows stamped into PROP slots 7-11 (see
// LoomLoot_RebuildItemStatEnchants), so the engine — not this module — applies
// and removes them on equip/unequip. With no player aura there is nothing to
// stack and no idempotency ledger to maintain.

// ============================================================================
// Public API
// ============================================================================

void     LoomLoot_LoadConfig();
void     LoomLoot_LoadAffixDefinitions();

LootTier LoomLoot_RollTier();
void     LoomLoot_StampTier(Item* item, Player* player, LootTier tier);
LootTier LoomLoot_GetItemTier(Item const* item);

void     LoomLoot_RollAndPersistAffixes(Player* player, Item* item, LootTier tier);
LoomItemAffixRoll const* LoomLoot_GetItemAffixes(uint64 itemGuidLow);

// AD-23 — affix-purchase castable spell support.
//   LoomLoot_GetItemAffixCount    : how many affixes this item currently carries.
//   LoomLoot_GetTierAffixCap      : the per-tier affix cap (g_LoomConfig.TierAffixCount).
//   LoomLoot_AddOneAffix          : APPENDS a single affix of `affixTier` to the
//       item WITHOUT rerolling the existing ones, capped at the item's own tier
//       affix cap. Distinct from LoomLoot_RollAndPersistAffixes (which REPLACES
//       all affixes). Returns true and writes the new affix's display name into
//       `outAffixName` on success; false (at cap / no candidate / wrong quality)
//       otherwise. Persists the new affix row, updates the runtime cache, and —
//       if the item is currently equipped — re-applies the slot bonus so the new
//       stat goes live immediately. Used by the affix-purchase SpellScript.
uint32   LoomLoot_GetItemAffixCount(Item const* item);
uint32   LoomLoot_GetTierAffixCap(LootTier tier);
bool     LoomLoot_AddOneAffix(Player* player, Item* item, LootTier affixTier, std::string& outAffixName);

// Affix Collection — apply a SPECIFIC, player-CHOSEN affix (not random) to an
// item, free of charge. A deterministic fork of LoomLoot_AddOneAffix: identical
// front (Uncommon+ check, item-tier cap snapshot, stat-dedupe) and identical
// tail (persist row + cache write-back + live slot-bonus refresh if equipped),
// but the middle looks up the one requested affix instead of weighted-rolling
// the candidate pool. `kind` = LOOM_AFFIX_PREFIX/SUFFIX, `poolId` = id within
// loom_loot_affix_prefix / _suffix. Caller (the 2602 handler) is responsible for
// account-ownership verification; this function enforces the item-tier cap, the
// stat-dedupe rule, and affix validity. Returns true and writes the affix's
// display name into `outAffixName` on success; on failure returns false and sets
// `outReason` to one of: "item" / "full" / "dupe" / "bad".
bool     LoomLoot_ApplyChosenAffix(Player* player, Item* item, uint8 kind,
                                   uint32 poolId, std::string& outAffixName,
                                   std::string& outReason);
void     LoomLoot_LoadAffixCacheForPlayer(Player* player);
void     LoomLoot_PurgeAffixCacheForPlayer(Player* player);

// B2 — public pool lookups (the static FindPrefix/FindSuffix are file-local to
// mod_loom_loot.cpp; these expose the same lookup to LoomAffixEffects.cpp).
LoomAffixPrefix const* LoomLoot_FindPrefix(uint32 id);
LoomAffixSuffix const* LoomLoot_FindSuffix(uint32 id);

// B2 — affix EFFECT dispatcher (LoomAffixEffects.cpp). Walks the player's equipped
// items, aggregates each effectKind's rank across all pieces, and grants/removes the
// carrier/marker auras "remove-prior-then-apply-fresh" (mirrors LoomPerkEffects).
// Call after login (once the affix cache is loaded), on equip, and on unequip.
void     LoomAffixEffects_Recompute(Player* player);
// Per-player aggregated Double-Shot proc chance (0..100), read by the proc AuraScript's
// CheckProc. Returns 0 when the player has no Double-Shot affix equipped.
uint32   LoomAffix_GetDoubleShotChance(Player* player);
// Per-player aggregated Crossfire proc chance (0..100), read by the Crossfire AuraScript.
uint32   LoomAffix_GetCrossfireChance(Player* player);
// Per-player aggregated Mercurial refund chance (0..100), read by the Mercurial AuraScript.
uint32   LoomAffix_GetMercurialChance(Player* player);
// Per-player aggregated Wrath (DPS) proc chance (0..100), read by the Wrath AuraScript.
uint32   LoomAffix_GetWrathChance(Player* player);

// Sum the equipped affix EFFECT amount for one effectKind (per-instance = maxPct/8*rank).
// The reusable "reverse seam": OTHER modules (e.g. mod-dualclass's proximity scan reading
// the Farcaster radius bonus) call this to query a player's affix effects. 0 if none.
uint32   LoomLoot_GetAffixEffectAmount(Player* player, uint8 effectKind);

// IG-3 — item-resident tier + affix stats.
//   Rebuild the item's PROP-slot (7-11) stat enchants from the AUTHORITATIVE
//   data: its tier (LoomLoot_GetItemTier) + its affixes
//   (loom_loot_item_affix_slots / g_LoomAffixCache). The tier bonus is a flat,
//   item-self snapshot — round(itemBaseStat * (TierMult-1)) per core stat —
//   summed with the affix flats per statType, then resolved to the IG-3
//   SpellItemEnchantment catalog (ig3_enchant_catalog.h). The derived enchants
//   carry the exact stats on the gear (tooltip + inspect) and the engine
//   applies/removes them on equip/unequip. Idempotent: it always CLEARS PROP
//   7-11 first, so repeated rebuilds converge and never double-apply. If the
//   item is currently equipped it re-applies the enchants live. Call this after
//   every mutation of the tier or affix data (roll / add / chosen-apply / tier
//   change) and on the migration pass; the contract is "DATA is authoritative,
//   the item enchant is a derived projection rebuilt from the DATA".
void     LoomLoot_RebuildItemStatEnchants(Item* item, Player* owner, uint32 targetItemLevel = 0);
void     LoomLoot_UpdateLoomPassives(Player* player);

// Torment open-world drop upscaler: stamp forged `tier` (1..8) + rebuild the tier
// stat package sized to `targetItemLevel` (0 = item's own ilvl). See mod_loom_loot.cpp.
void     LoomLoot_ApplyForgedTierScaled(Player* owner, Item* item, uint32 tier, uint32 targetItemLevel);

/// Emit a chat message to the player listing this item's tier and any rolled
/// affix stat bonuses. Called from OnPlayerEquip. Silent for non-tiered items.
void     LoomLoot_AnnounceEquipBonuses(Player* player, Item* item);

bool     LoomLoot_IsItemProtectedFromSell(ItemTemplate const* proto);
void     LoomLoot_HandleAutoSellItem(Player* player, Item* item, ItemTemplate const* proto);
void     LoomLoot_FlushAutoSellSummary(Player* player);
// Scan all bags and auto-sell eligible items — for loot that bypasses the loot
// window (e.g. mod-torment bonus loot via AutoStoreLoot). Safe no-op if autosell
// is disabled. Exposed for cross-module callers.
void     LoomLoot_AutoSellBags(Player* player);

bool     LoomLoot_IsValidAutoLootTarget(Player* player, Creature* creature);
void     LoomLoot_ProcessCreatureLoot(Player* player, Creature* creature);

std::string LoomLoot_FormatGold(uint32 copper);
std::string LoomLoot_ComposeAffixedItemLabel(ItemTemplate const* proto, LoomItemAffixRoll const* roll);

inline const char* LoomLoot_GetTierGrade(LootTier tier)
{
    static const char* GRADES[LOOM_TIER_MAX] = { "", "I", "II", "III", "IV", "V", "VI", "VII", "VIII" };
    return GRADES[tier];
}

// AzerothCore script registration (called by loader.cpp)
void AddSC_mod_loom_loot();
void AddSC_loom_loot_commandscript();   // GM .loomloot command (loom_loot_commandscript.cpp)
void AddSC_loom_loot_affixpurchase();   // AD-23 affix-purchase spell (loom_loot_affixpurchase.cpp)
void AddSC_loom_loot_affixcollection(); // Affix Collection store + opcodes (loom_loot_affixcollection.cpp)
void AddSC_loom_affix_effects();        // B2 proc/effect affixes + duration hook (LoomAffixEffects.cpp)

#endif // MOD_LOOM_LOOT_H
