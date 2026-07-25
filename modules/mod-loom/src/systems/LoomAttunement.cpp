/*
 * mod-loom — LoomAttunement.cpp   (see LoomAttunement.h)
 *
 * Item Attunement (the Synastria system, greenfield on CoffingQuest — Synastria's is client-native).
 * MODEL (user-decided): an attunable gear item accrues attunement PROGRESS over time while it is
 * EQUIPPED (full rate) or merely carried in the player's INVENTORY (50% rate). At 100% the item ENTRY
 * is ATTUNED account-wide (permanent). Account-wide unlock; rendered by the CoffingQuest_Attunement
 * LoomPanel addon (Attuned-Items browser + the Equip-Attunables / Vendor-Attuned side-rail + the
 * Bag/Equipped attune-% meters).
 *
 * Attunable = an equippable item with a real inventory slot: ARMOR of COMMON+ quality, or WEAPON of
 * UNCOMMON+ quality (common armor was added 2026-06-23; common/poor weapons stay non-attunable).
 * Per-event progress is SCALED per item by Quality x iLvl x forged-Tier (see the GOAL FORMULA block
 * near IsAttunable below).
 *
 * Wire (LoomComm.h):
 *   CS 70 REQUEST_ATTUNE_STATE   ""                 -> SS 116 (+ SS 117 meters)
 *   CS 71 REQUEST_ATTUNE_ACTION  "equip" | "vendor"  (equip un-attuned attunables / sell attuned)
 *   SS 116 SEND_ATTUNE_STATE     "<entry>:<progress>;..."   (this account's attunable progress)
 *   SS 117 SEND_ATTUNE_METERS    "bagPct,bagN,equipPct,equipN,attunablesInBags"
 *
 * Progress accrues in memory (loaded from character_loom_attunement on demand), flushed every few
 * minutes + on logout, so the per-minute tick never hammers the DB.
 *
 * SCOPE: PER-CHARACTER since 2026-07-17. It was account-wide (`account_loom_attunement`), but
 * Dual-Class is character-keyed and its activation wipes all attunements — account-keyed, that would
 * wipe every character on the account and destroy the 50%-attunement gate the player's other
 * characters had earned. Migration + rationale: mod_loom_attunement_rekey_character_characters.sql.
 * NOTE: prestige rank remains ACCOUNT-scoped (Loom::Prestige::GetRank) — do not conflate the two keys.
 *
 * DIVIDEND (LIVE, PER FORGED TIER — user-locked 2026-06-24): every ACTIVE (100%) attuned entry the
 * account owns grants (base + additional[tier]) % of that item's OWN stats to the logged-in character
 * — base 5% for every attuned item (the UNFORGED DEFAULT), rising per forged tier to 7/9/11/13/15/
 * 20/22.5/25 % (Titanforged..Sylestrial). The forged tier is read off the live item's
 * PERM_ENCHANTMENT_SLOT sentinel (100..108 -> tier 0..8), the same source LoomLoot_GetItemTier uses.
 * This is a real, reversible stat application that mirrors Player::_ApplyItemBonuses. The per-item
 * tier fraction is folded in at the BuildDividend accumulation site, so the aggregate it produces IS
 * the final granted amount. Stats are aggregated, snapshotted per-player, and reapplied each login
 * (recompute = remove the old aggregate then add the new, so there is no leak across recompute and no
 * double-apply). The mods are runtime-only (gone on logout with the Player). The dividend is also
 * reported per ARMOR CATEGORY (Cloth/Leather/Mail/Plate/Weapon/Misc) over SS 118 so the panel mirrors
 * reality exactly (the same per-tier fractions drive apply AND payload). Config: Base + per-tier knobs
 * (replaces the retired flat Loom.Attunement.DividendPct).
 */
#include "LoomAttunement.h"
#include "LoomComm.h"
#include "LoomPrestige.h"   // Loom::Prestige::GetRank — prestige-10 inventory-attune gate
#include "Bag.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "DBCStores.h"   // sScalingStatDistributionStore / sScalingStatValuesStore (heirloom SSD scaling); pulls in DBCStructure.h
#include "Log.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "QuestDef.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "Unit.h"
#include "World.h"
#include "WorldSession.h"
#include <array>
#include <cmath>
#include <cstdlib>          // std::abs(long long) for the gate-catalog drift check
#include <map>
#include <string>
#include <unordered_map>
#include <unordered_set>    // gate catalog membership set
#include <vector>

namespace
{
    bool   g_enabled       = true;
    uint32 g_tickMs        = 60000;   // DB-flush cadence (the OnUpdate driver; no longer accrues)
    uint32 g_flushEveryTicks = 5;     // flush to DB every N ticks
    // LIVE reward dividend — now PER FORGED TIER (user-locked 2026-06-24). Each fully-attuned item
    // grants  (base + additional[tier]) %  of its OWN stats, where base=5% and additional rises by
    // tier: {tier0:0, Titanforged:2, Lightforged:4, Warforged:6, Doomforged:8, Loomforged:10,
    // Synforged:15, Ramforged:17.5, Sylestrial:20} -> effective 5/7/9/11/13/15/20/22.5/25 %. An
    // attuned item with NO forged tier (tier 0) gets the base 5%. These replace the old flat 10%
    // (the single g_dividendPct scalar). Both are config-overridable (see OnBeforeConfigLoad).
    float  g_dividendBasePct = 5.0f;  // base dividend % every attuned item gets (PERCENT, e.g. 5.0)
    // additional dividend % ON TOP of base, indexed by forged tier 0..8 (Titanforged..Sylestrial).
    float  g_dividendTierAdd[9] = { 0.0f, 2.0f, 4.0f, 6.0f, 8.0f, 10.0f, 15.0f, 17.5f, 20.0f };
    // FLAT dividend model (user 2026-07-17) — SUPERSEDES the per-forged-tier ladder above for the LIVE
    // grant. An attuned item grants this % of its OWN STATS as a passive dividend: 10% for a single-class
    // character, 5% once DUAL-CLASSED. It applies ONLY when the item's armor/weapon TYPE is in the class's
    // NORMAL proficiency (ProficiencyAllows) — INDEPENDENT of the Ambidexterity / Titan's Grip / all-armor
    // EQUIP perks (those change what can be worn/wielded, never what counts for attunement). Stats only
    // (AccumulateItemStats never reads weapon damage/speed). g_dividendBasePct/TierAdd are now vestigial
    // (still read for back-compat; no longer drive the live grant).
    float  g_dividendPctSingle = 10.0f;  // % of item stats, single class
    float  g_dividendPctDual   = 5.0f;   // % of item stats, dual-classed

    // Kill/quest-driven accrual amounts (per attunable ENTRY the player carries —
    // EQUIPPED gets the full add, BAGGED-only gets the bagged add).
    // Base per-event progress. RESCALED 3x on 2026-07-17 when the Quality/iLvl/Tier factors were
    // INVERTED to reciprocals (<=1.0): they used to multiply UP (base was the floor), now they
    // multiply DOWN (base is the ceiling), so the old 1/1/5/3 floored everything above a green to
    // add=1. 3x restores resolution and yields a monotonic 6..100-event curve (plateau at ilvl 400).
    uint32 g_killEquipped   = 3;      // +progress per equipped attunable on a creature kill
    uint32 g_killBagged     = 3;      // +progress per bagged-only attunable on a creature kill
    uint32 g_questEquipped  = 15;     // +progress per equipped attunable on quest completion
    uint32 g_questBagged    = 9;      // +progress per bagged-only attunable on quest completion
    uint32 g_killMinLevelDelta = 10;  // grey cutoff: skip kills where (playerLevel - victimLevel) >= this

    // QUEST-REWARD ATTUNE-ALL (user 2026-06-24): when a quest offers MULTIPLE choice-reward items, the
    // player keeps only the one they pick — the rest are lost. With this ON, on quest completion we ALSO
    // (REMOVED 2026-07-17) The quest-reward AUTO-attune-on-completion (g_questRewardAttuneAll /
    // g_questRewardGrantPct + GrantQuestRewardAttunes) is gone. Quest rewards are now a POOL: attuning
    // any one attunable reward of a quest attunes the rest (see EnsureQuestPools / CompletePoolsFor).
    // The conf keys Loom.Attunement.QuestRewardAttuneAll / .QuestRewardGrantPct are RETIRED (ignored).

    // prog  = entry -> attunement progress (0..100).
    // tier  = entry -> PERSISTED highest forged tier (0..8) ever seen for that entry (attune-once-keep).
    //         Read by BuildDividend so the live dividend survives vendoring the carried copy.
    struct CharState
    {
        std::unordered_map<uint32, uint8> prog;
        std::unordered_map<uint32, uint8> tier;
        bool dirty = false;
        bool loaded = false;

        // GATE numerator cache (2026-07-17). Recounting walks `prog` and hits the item store per
        // entry, so it is computed lazily and only when something actually reached 100. Now that
        // state is per-character the class filter is constant for this entry, so the COUNT itself is
        // cacheable. Any writer that can push an entry to 100 must set gateDirty = true.
        uint32 gateAttuned = 0;
        bool   gateDirty   = true;
    };
    // RE-KEYED PER-CHARACTER 2026-07-17 (was accountId -> CharState).
    // Attunement used to be account-wide, but Dual-Class is character-keyed and its activation wipes
    // all attunements — on an account-keyed map that wipes every character on the account and destroys
    // the 50%-attunement gate the player's OTHER characters earned (circular). Now guid-keyed, so the
    // gate and the wipe are both character-scoped. See mod_loom_attunement_rekey_character_characters.sql.
    // Side benefit: OnPlayerLogout's g_state.erase() is now correct — it used to drop the ACCOUNT's
    // cache even while another character on that account was still online.
    std::unordered_map<ObjectGuid::LowType, CharState> g_state;   // guid -> per-entry progress (0..100)

    // Attunement state key. NOT the account — see the re-key note above.
    ObjectGuid::LowType GuidOf(Player* p) { return p ? p->GetGUID().GetCounter() : 0; }

    // Still needed for genuinely ACCOUNT-scoped lookups (e.g. Loom::Prestige::GetRank, which is
    // account-ranked). Do not use this as the attunement key.
    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    bool IsAttunable(ItemTemplate const* p)
    {
        if (!p) return false;
        if (p->Class != ITEM_CLASS_ARMOR && p->Class != ITEM_CLASS_WEAPON) return false;
        if (p->InventoryType == INVTYPE_NON_EQUIP) return false;
        // COMMON-ARMOR EXTENSION (user 2026-06-23, "Common Armor: +Armor"): ARMOR is attunable from
        // COMMON quality up (QualityMult 1.0 at common). WEAPONS keep the UNCOMMON floor; common/poor
        // weapons are NOT attunable. POOR(grey, 0) is excluded for BOTH classes — only COMMON(NORMAL=1)+.
        uint32 floor = (p->Class == ITEM_CLASS_ARMOR) ? ITEM_QUALITY_NORMAL : ITEM_QUALITY_UNCOMMON;
        if (p->Quality < floor) return false;
        return true;
    }

    // ── GATE CATALOG (2026-07-17) ─────────────────────────────────────────────────────────────────
    // The Dual-Class unlock gates on "% of all attunable items attuned". IsAttunable() above matches
    // ~39,340 item templates server-wide, so a literal 50% would be ~19,670 attunes — unshippable.
    // The GATE therefore uses a NARROWER predicate: attunable AND at/above a quality+ilvl floor. The
    // per-class denominator additionally filters by class usability (below).
    //
    // IsAttunable() itself is deliberately untouched — ACCRUAL behaviour must not change.
    uint32 g_gateQualityFloor = 2;   // ITEM_QUALITY_UNCOMMON: kills the ~15k common-armor mass
    uint32 g_gateIlvlFloor    = 0;   // 0 = no ilvl floor
    uint32 g_gateDriftWarnPct = 2;   // warn when the catalog total moves more than this %

    bool IsGateAttunableImpl(ItemTemplate const* t)
    {
        if (!IsAttunable(t)) return false;
        if (t->Quality < g_gateQualityFloor) return false;
        if (g_gateIlvlFloor && t->ItemLevel < g_gateIlvlFloor) return false;
        return true;
    }

    // Class-mask usability, matching ClassCanUse()'s rule (AllowableClass==0 => any class) but usable
    // without a live Player so the catalog can be built once at startup.
    bool ClassMaskCanUse(uint32 classMask, ItemTemplate const* t)
    {
        return t && (t->AllowableClass == 0 || (uint32(t->AllowableClass) & classMask) != 0);
    }

    struct AttunableCatalog
    {
        uint32 total = 0;                                   // gate-eligible, all classes
        std::array<uint32, MAX_CLASSES + 1> perClass{};      // index by class id (1..MAX_CLASSES)
        std::unordered_set<uint32> entries;                  // membership test for the numerator
    };
    AttunableCatalog g_catalog;
    bool g_catalogBuilt = false;

    void EnsureAttunableCatalog()
    {
        if (g_catalogBuilt) return;
        g_catalogBuilt = true;

        ItemTemplateContainer const* store = sObjectMgr->GetItemTemplateStore();
        if (!store) return;
        for (auto const& kv : *store)
        {
            ItemTemplate const* t = &kv.second;
            if (!IsGateAttunableImpl(t)) continue;
            g_catalog.entries.insert(kv.first);
            ++g_catalog.total;
            for (uint8 c = 1; c <= MAX_CLASSES; ++c)
                if (ClassMaskCanUse(1u << (c - 1), t))
                    ++g_catalog.perClass[c];
        }

        // DRIFT GUARD. The denominator is derived from item_template, so importing items silently
        // re-tunes the gate under players who already earned their %. Persist the last total and warn
        // loudly when it moves; this is a heads-up, never an automatic behaviour change.
        uint32 prev = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT total FROM loom_attunable_catalog_meta WHERE id = 1"))
            prev = r->Fetch()[0].Get<uint32>();

        if (prev && g_catalog.total)
        {
            double delta = 100.0 * std::abs(int64(g_catalog.total) - int64(prev)) / double(prev);
            if (delta > double(g_gateDriftWarnPct))
                LOG_ERROR("module", "mod-loom: ATTUNEMENT GATE CATALOG DRIFT — denominator moved {} -> {} "
                          "({:.1f}%). Every player's gate % just shifted. Re-check the Dual-Class "
                          "unlock threshold against live data.", prev, g_catalog.total, delta);
        }
        CharacterDatabase.Execute(
            "INSERT INTO loom_attunable_catalog_meta (id, total) VALUES (1, {}) "
            "ON DUPLICATE KEY UPDATE total = {}", g_catalog.total, g_catalog.total);

        LOG_INFO("module", "mod-loom: attunement GATE catalog built — {} gate-eligible items "
                 "(qualityFloor={}, ilvlFloor={}); accrual set is unchanged.",
                 g_catalog.total, g_gateQualityFloor, g_gateIlvlFloor);
    }

    // CLASS-USABILITY test for the quest-reward grant + the dividend active/inactive split (so e.g. a
    // plate reward is NOT attuned-active for a mage). CLASS-ONLY by design (user 2026-06-24): it does NOT
    // gate on race, nor on level/skill/spell the way Player::CanUseItem does — attunement is a long-term
    // account unlock, so a race-restricted-but-class-usable reward still counts for any character of that
    // class, and a low-level character can still bank the attune for a high-level usable reward.
    // AllowableClass==0 (no restriction) is treated as "any class can use".
    bool ClassCanUse(Player* p, ItemTemplate const* t)
    {
        if (!p || !t) return false;
        if (t->AllowableClass != 0 && (t->AllowableClass & p->getClassMask()) == 0) return false;
        return true;
    }

    // ---- GOAL FORMULA (user-approved 2026-06-23, all config-gated) ----------------------------------
    //
    // For EACH carried attunable item, the per-EVENT progress add is:
    //     scaledAdd = max(1, lround( baseAdd * QualityMult(item) * IlvlFactor(item) * TierFactor(item) ))
    // where baseAdd is the equippedAdd (equipped) or baggedAdd (bagged-only) passed into AccrueAmount.
    // The result is added to that entry's progress, capped at 100, and the existing 100%-completion side
    // effects (toast / PlayDirectSound / RecomputeDividend / SendDividend) fire UNCHANGED. The min-of-1
    // guarantees every qualifying event still makes progress even when factors round small.
    //
    //   QualityMult: RECIPROCAL of the power ladder [INVERTED 2026-07-17] — better quality => LONGER.
    //                factor = 1/power: COMMON 1.0, UNCOMMON 0.667, RARE 0.5, EPIC 0.4, LEGENDARY 0.333,
    //                HEIRLOOM 0.333 (=7; ARTIFACT(6) not gear -> 1.0).
    //   IlvlFactor : clamp(IlvlBaseline / itemLevel, IlvlMinFactor, IlvlCap)  [INVERTED 2026-07-17].
    //                itemLevel = ItemTemplate::ItemLevel. Config Loom.Attunement.IlvlBaseline (100.0),
    //                Loom.Attunement.IlvlCap (5.0), Loom.Attunement.IlvlMinFactor (0.25).
    //                INTERPRETATION: an item at the baseline iLvl contributes a 1.0 factor. HIGHER item
    //                level gives a SMALLER factor => less progress per event => LONGER to attune (the
    //                intended "better gear takes longer"); the slowest is IlvlMinFactor (and the
    //                max(1,..) below still guarantees >=1 progress per event). LOWER item level gives a
    //                larger factor (faster), capped at IlvlCap.
    //                NOTE quality and forged tier are SEPARATE axes and still multiply UP (better =
    //                faster on those axes) — deliberately left unchanged; only the iLvl axis was inverted.
    //   TierFactor : RECIPROCAL of (1 + tierPct/100) [INVERTED 2026-07-17] — higher forged tier => LONGER.
    //                tierPct from {0,7,9,11,13,15,20,22.5,25} indexed by tier 0..8 (Titanforged..Sylestrial);
    //                untiered -> 1.0, Sylestrial -> 1/1.25 = 0.8. Tier is read from the LIVE Item instance's
    //                PERM_ENCHANTMENT_SLOT sentinel (value 100..108 -> tier 0..8), as LoomLoot_GetItemTier.
    //   NET (2026-07-17): ALL THREE axes now make better gear SLOWER — item level, quality and forged tier.
    //
    // QualityMult table indexed by ITEM_QUALITY_* (POOR..HEIRLOOM = 0..7).
    constexpr double k_qualityMult[MAX_ITEM_QUALITY] = {
        /*POOR     0*/ 1.0,
        /*NORMAL   1*/ 1.0,   // COMMON
        /*UNCOMMON 2*/ 1.5,
        /*RARE     3*/ 2.0,
        /*EPIC     4*/ 2.5,
        /*LEGENDARY5*/ 3.0,
        /*ARTIFACT 6*/ 1.0,   // not real gear; neutral
        /*HEIRLOOM 7*/ 3.0,
    };

    double QualityMult(ItemTemplate const* t)
    {
        if (!t) return 1.0;
        uint32 q = t->Quality;
        if (q >= MAX_ITEM_QUALITY) return 1.0;
        // INVERTED 2026-07-17 (user): better quality => LONGER to attune. k_qualityMult stays the
        // readable ascending POWER ladder (Common 1.0 .. Legendary 3.0); we return its RECIPROCAL so
        // the accrual factor DESCENDS (Common 1.0, Uncommon 0.667, Rare 0.5, Epic 0.4, Legendary 0.333).
        // Consistent with IlvlFactor (baseline/ilvl) and TierFactorForItem below — all three axes now
        // make "better gear" slower. Common (1.0) is the baseline/fastest.
        double p = k_qualityMult[q];
        return (p > 0.0) ? (1.0 / p) : 1.0;
    }

    // iLvl curve config (read in OnBeforeConfigLoad).
    float g_ilvlBaseline = 100.0f;
    float g_ilvlCap      = 5.0f;    // max IlvlFactor — post-inversion this caps LOW-ilvl (fastest)
    float g_ilvlMinFactor = 0.25f;  // min IlvlFactor — post-inversion this floors HIGH-ilvl (slowest)

    double IlvlFactor(ItemTemplate const* t)
    {
        if (!t || t->ItemLevel <= 0) return 1.0;
        double baseline = (g_ilvlBaseline > 0.0f) ? double(g_ilvlBaseline) : 100.0;
        // ── INVERTED 2026-07-17 (user): higher item level => SLOWER to attune ──────────────────────
        // Was `ItemLevel / baseline`, which RISES with item level — so high-ilvl gear attuned FASTER,
        // backwards from the intended "the better the gear, the longer the grind". Now `baseline /
        // ItemLevel`: an item at the baseline ilvl still contributes 1.0; higher ilvl gives a SMALLER
        // factor (less progress per event => longer), lower ilvl a larger factor (faster).
        //   g_ilvlCap       = max factor, now hit by LOW-ilvl items (their fastest attune speed).
        //   g_ilvlMinFactor = min factor, now hit by HIGH-ilvl items (their slowest attune speed);
        //                     the max(1, ...) in AccrueAmount still guarantees >=1 progress per event,
        //                     so the slowest any item can be is ~100 qualifying events.
        double f = baseline / double(t->ItemLevel);
        double cap   = (g_ilvlCap       > 0.0f) ? double(g_ilvlCap)       : 5.0;
        double floor = (g_ilvlMinFactor > 0.0f) ? double(g_ilvlMinFactor) : 0.25;
        if (floor > cap) floor = cap;   // guard against inverted config
        if (f < floor) f = floor;
        if (f > cap)   f = cap;
        return f;
    }

    // tier (0..8) -> percent bonus; factor = 1 + pct/100.
    constexpr double k_tierPct[9] = { 0.0, 7.0, 9.0, 11.0, 13.0, 15.0, 20.0, 22.5, 25.0 };

    // Read the forged tier off the LIVE Item via its PERM_ENCHANTMENT_SLOT sentinel (value 100..108 ->
    // tier 0..8), mirroring LoomLoot_GetItemTier (value-100). Maps tier -> TierFactor (1 + pct/100).
    double TierFactorForItem(Item const* item)
    {
        if (!item) return 1.0;
        uint32 v = item->GetEnchantmentId(PERM_ENCHANTMENT_SLOT);
        if (v < 100 || v > 108) return 1.0;   // untiered / out-of-range -> baseline (fastest)
        uint32 tier = v - 100;                // 0..8
        // INVERTED 2026-07-17 (user): higher forged tier => LONGER to attune. Reciprocal of the tier
        // POWER factor (1 + tierPct/100), so untiered = 1.0 and Sylestrial (tier 8, +25%) = 1/1.25 = 0.8.
        return 1.0 / (1.0 + k_tierPct[tier] / 100.0);
    }

    // Forged tier (0..8) off the LIVE Item's PERM_ENCHANTMENT_SLOT sentinel (value 100..108 -> 0..8),
    // mirroring LoomLoot_GetItemTier. Untiered / no item / out-of-range -> 0 (base tier).
    uint8 TierIndexForItem(Item const* item)
    {
        if (!item) return 0;
        uint32 v = item->GetEnchantmentId(PERM_ENCHANTMENT_SLOT);
        if (v < 100 || v > 108) return 0;
        return uint8(v - 100);
    }

    // NOTE (2026-07-17): the per-forged-tier dividend fraction (DividendFractionForTier) is RETIRED —
    // the live grant is now a FLAT proficiency-gated 10%/5% (see g_dividendPctSingle/Dual + BuildDividend).
    // g_dividendBasePct / g_dividendTierAdd remain only for the boot-log line and config back-compat.

    // ---- LIVE stat-dividend -------------------------------------------------
    //
    // Categories the dividend is bucketed into (panel display). Order is STABLE and
    // is the wire order of the SS 118 payload.
    enum DivCat : uint8 { CAT_CLOTH = 0, CAT_LEATHER, CAT_MAIL, CAT_PLATE, CAT_WEAPON, CAT_MISC, CAT_COUNT };
    char const* const k_catName[CAT_COUNT] = { "Cloth", "Leather", "Mail", "Plate", "Weapon", "Misc" };

    DivCat CategoryOf(ItemTemplate const* t)
    {
        if (!t) return CAT_MISC;
        if (t->Class == ITEM_CLASS_WEAPON) return CAT_WEAPON;
        if (t->Class != ITEM_CLASS_ARMOR) return CAT_MISC;
        switch (t->InventoryType)
        {
            case INVTYPE_NECK:
            case INVTYPE_FINGER:
            case INVTYPE_TRINKET:
            case INVTYPE_CLOAK:
            case INVTYPE_HOLDABLE:
            case INVTYPE_SHIELD:
            case INVTYPE_RELIC:
                return CAT_MISC;
            default: break;
        }
        switch (t->SubClass)
        {
            case ITEM_SUBCLASS_ARMOR_CLOTH:   return CAT_CLOTH;
            case ITEM_SUBCLASS_ARMOR_LEATHER: return CAT_LEATHER;
            case ITEM_SUBCLASS_ARMOR_MAIL:    return CAT_MAIL;
            case ITEM_SUBCLASS_ARMOR_PLATE:   return CAT_PLATE;
            default:                          return CAT_MISC;
        }
    }

    // ── CURATED per-class attunement PROFICIENCY (user-approved 2026-07-17) ───────────────────────────
    // The dividend only rewards items whose armor tier + weapon subclass the class NORMALLY uses — the
    // SIGNATURE armor tier only (a Shaman attunes Mail, never cloth/leather) plus its real weapon set.
    // DELIBERATELY independent of the Ambidexterity / Titan's Grip / all-armor EQUIP perks: those change
    // what a character can wield/wear, never what counts for attunement. Dual-class = the UNION of both
    // classes' rows (Shaman+DK => Mail+Plate, both weapon sets, shields from Shaman).
    struct ClassProf
    {
        uint32 armorMask;    // bits = (1u << ITEM_SUBCLASS_ARMOR_*) for the signature tier(s)
        uint32 weaponMask;   // bits = (1u << ITEM_SUBCLASS_WEAPON_*) for the class's weapon subclasses
        bool   shield;       // may attune shields (Warrior / Paladin / Shaman)
    };

    ClassProf ProfFor(uint8 classId)
    {
        auto AW = [](uint32 sc) -> uint32 { return 1u << sc; };
        uint32 const CLOTH = AW(ITEM_SUBCLASS_ARMOR_CLOTH),  LEATHER = AW(ITEM_SUBCLASS_ARMOR_LEATHER),
                     MAIL  = AW(ITEM_SUBCLASS_ARMOR_MAIL),   PLATE   = AW(ITEM_SUBCLASS_ARMOR_PLATE);
        uint32 const AXE1 = AW(ITEM_SUBCLASS_WEAPON_AXE),    AXE2 = AW(ITEM_SUBCLASS_WEAPON_AXE2),
                     BOW  = AW(ITEM_SUBCLASS_WEAPON_BOW),    GUN  = AW(ITEM_SUBCLASS_WEAPON_GUN),
                     MAC1 = AW(ITEM_SUBCLASS_WEAPON_MACE),   MAC2 = AW(ITEM_SUBCLASS_WEAPON_MACE2),
                     POLE = AW(ITEM_SUBCLASS_WEAPON_POLEARM),SW1  = AW(ITEM_SUBCLASS_WEAPON_SWORD),
                     SW2  = AW(ITEM_SUBCLASS_WEAPON_SWORD2), STAF = AW(ITEM_SUBCLASS_WEAPON_STAFF),
                     FIST = AW(ITEM_SUBCLASS_WEAPON_FIST),   DAGR = AW(ITEM_SUBCLASS_WEAPON_DAGGER),
                     THRW = AW(ITEM_SUBCLASS_WEAPON_THROWN), XBOW = AW(ITEM_SUBCLASS_WEAPON_CROSSBOW),
                     WAND = AW(ITEM_SUBCLASS_WEAPON_WAND);
        switch (classId)
        {
            case CLASS_WARRIOR:      return { PLATE,   AXE1|AXE2|MAC1|MAC2|SW1|SW2|POLE|DAGR|FIST|STAF|BOW|GUN|XBOW|THRW, true  };
            case CLASS_PALADIN:      return { PLATE,   AXE1|AXE2|MAC1|MAC2|SW1|SW2|POLE,                                  true  };
            case CLASS_DEATH_KNIGHT: return { PLATE,   AXE1|AXE2|MAC1|MAC2|SW1|SW2|POLE,                                  false };
            case CLASS_HUNTER:       return { MAIL,    AXE1|AXE2|SW1|SW2|POLE|STAF|DAGR|FIST|BOW|GUN|XBOW|THRW,           false };
            case CLASS_SHAMAN:       return { MAIL,    MAC1|MAC2|AXE1|AXE2|DAGR|FIST|STAF,                                true  };
            case CLASS_ROGUE:        return { LEATHER, DAGR|SW1|MAC1|FIST|BOW|GUN|XBOW|THRW,                              false };
            case CLASS_DRUID:        return { LEATHER, STAF|MAC1|MAC2|DAGR|FIST|POLE,                                     false };
            case CLASS_PRIEST:       return { CLOTH,   STAF|WAND|MAC1|DAGR,                                               false };
            case CLASS_MAGE:         return { CLOTH,   STAF|WAND|SW1|DAGR,                                                false };
            case CLASS_WARLOCK:      return { CLOTH,   STAF|WAND|SW1|DAGR,                                                false };
            default:                 return { 0, 0, false };
        }
    }

    // Is an item eligible for THIS proficiency set? Accessories (neck/ring/trinket/cloak) are universal;
    // holdables/relics fall back to AllowableClass (checked separately via ClassCanUse), not tier-gated.
    bool ProficiencyAllows(ClassProf const& prof, ItemTemplate const* t)
    {
        if (!t) return false;
        if (t->Class == ITEM_CLASS_WEAPON)
            return (t->SubClass < 32) && (prof.weaponMask & (1u << t->SubClass)) != 0;
        if (t->Class == ITEM_CLASS_ARMOR)
        {
            switch (t->InventoryType)
            {
                case INVTYPE_NECK: case INVTYPE_FINGER: case INVTYPE_TRINKET: case INVTYPE_CLOAK:
                    return true;                 // universal accessories — every class
                case INVTYPE_SHIELD:
                    return prof.shield;
                case INVTYPE_HOLDABLE: case INVTYPE_RELIC:
                    return true;                 // class-specific via AllowableClass, not armor tier
                default: break;                  // body armor -> gate by signature tier
            }
            switch (t->SubClass)
            {
                case ITEM_SUBCLASS_ARMOR_CLOTH:
                case ITEM_SUBCLASS_ARMOR_LEATHER:
                case ITEM_SUBCLASS_ARMOR_MAIL:
                case ITEM_SUBCLASS_ARMOR_PLATE:
                    return (prof.armorMask & (1u << t->SubClass)) != 0;
                default:
                    return true;                 // misc armor subclass -> AllowableClass gates
            }
        }
        return true;                             // non-gear should not reach the dividend
    }

    // dualclass_character lives in the CHARACTERS DB (mod-dualclass). Query it directly (no header
    // dependency on mod-dualclass) so mod-loom stays buildable without it. Presence checked once.
    bool g_dualClassTableChecked = false;
    bool g_dualClassTablePresent = false;
    void EnsureDualClassTableFlag()
    {
        if (g_dualClassTableChecked) return;
        g_dualClassTableChecked = true;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COUNT(*) FROM information_schema.TABLES "
                "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'dualclass_character'"))
            g_dualClassTablePresent = r->Fetch()[0].Get<uint64>() > 0;
    }

    // Active dual-class + secondary class for this character (enabled, valid, != primary).
    bool IsDualActive(Player* p, uint8& secondary)
    {
        secondary = 0;
        if (!p) return false;
        EnsureDualClassTableFlag();
        if (!g_dualClassTablePresent) return false;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT secondary_class, enabled FROM dualclass_character WHERE guid = {}", GuidOf(p)))
        {
            Field* f = r->Fetch();
            uint8 sec = f[0].Get<uint8>();
            if (f[1].Get<uint8>() != 0 && sec != 0 && sec != p->getClass()) { secondary = sec; return true; }
        }
        return false;
    }

    // This character's effective proficiency: single class, or the UNION of both when dual-classed.
    ClassProf ProfForPlayer(Player* p, bool& dualActive)
    {
        uint8 sec = 0;
        dualActive = IsDualActive(p, sec);
        ClassProf prof = ProfFor(p->getClass());
        if (dualActive)
        {
            ClassProf s = ProfFor(sec);
            prof.armorMask  |= s.armorMask;
            prof.weaponMask |= s.weaponMask;
            prof.shield      = prof.shield || s.shield;
        }
        return prof;
    }

    // A summed stat map: ITEM_MOD_* -> scaled value. Armor is keyed under -1; resistances
    // under -2..-7 (HOLY..ARCANE) so we keep one flat container per category.
    static int32 const KEY_ARMOR     = -1;
    static int32 const KEY_RES_HOLY  = -2;  // -2 - (SPELL_SCHOOL_HOLY..ARCANE) packs cleanly; explicit below.
    static int32 const KEY_RES_FIRE  = -3;
    static int32 const KEY_RES_NATURE= -4;
    static int32 const KEY_RES_FROST = -5;
    static int32 const KEY_RES_SHADOW= -6;
    static int32 const KEY_RES_ARCANE= -7;

    // DECIMAL ACCUMULATION (user 2026-07-05): values are DOUBLES so fractional per-item
    // contributions (e.g. a +1 stat * 5% = 0.05) accumulate across every attuned item instead
    // of each rounding to 0 and vanishing. Rounded to an int exactly once, at apply/serialize.
    using StatMap = std::map<int32, double>;  // ordered for a deterministic payload

    // Sum one item's stat contribution into 'out', each stat pre-scaled by 'scale' (the per-item
    // dividend fraction in the tier-aware path; 1.0 for a raw sum). lround keeps values integral and
    // matches the old apply/serialize rounding. With scale==0 the item contributes nothing.
    //
    // SCALING-STAT AWARE (fix 2026-06-24): a heirloom / scaling item (e.g. the 9100x Dreadmist rings)
    // carries NO static ItemStat[] entries — its real stats live in the ScalingStatDistribution DBC and
    // are derived at equip by Player::_ApplyItemBonuses (statType = ssd->StatMod[i], magnitude =
    // ssv->getssdMultiplier(SSV) * ssd->Modifier[i] / 10000, both scaled by the wearer's level). Reading
    // only t->ItemStat[] for such an item summed ALL ZEROS, so a fully-attuned heirloom granted NOTHING
    // (and showed nothing in the SS118 panel). We now derive the level-scaled stats from the SSD/SSV
    // stores when the proto is a scaling item (mirroring _ApplyItemBonuses exactly), passing the wearing
    // character's level; ordinary fixed-stat gear keeps reading the static ItemStat[] block.
    void AccumulateItemStats(ItemTemplate const* t, StatMap& out, double scale, uint32 wearerLevel)
    {
        if (!t || scale == 0.0) return;
        auto add = [&](int32 key, int32 raw)
        {
            if (raw == 0) return;
            // Accumulate the FRACTIONAL contribution (raw * scale) with NO per-item rounding, so a
            // +1 stat (0.05 at the 5% base tier) still counts instead of rounding to 0 and vanishing
            // (user 2026-07-05: "even +1 stat grants a bonus, decimals ok, like Synastria"). The sum
            // across every attuned item is rounded exactly once, at apply/serialize time.
            out[key] += double(raw) * scale;
        };

        ScalingStatDistributionEntry const* ssd =
            t->ScalingStatDistribution
                ? sScalingStatDistributionStore.LookupEntry(t->ScalingStatDistribution)
                : nullptr;

        if (ssd)
        {
            // Mirror Player::_ApplyItemBonuses: clamp the wearer level to the SSD max, look up the SSV
            // row for that level, and derive each populated slot's type + scaled value.
            uint32 ssdLevel = wearerLevel ? wearerLevel : 1;
            if (ssdLevel > ssd->MaxLevel) ssdLevel = ssd->MaxLevel;
            ScalingStatValuesEntry const* ssv =
                t->ScalingStatValue ? sScalingStatValuesStore.LookupEntry(ssdLevel) : nullptr;
            if (ssv)
            {
                for (uint8 i = 0; i < MAX_ITEM_PROTO_STATS; ++i)
                {
                    if (ssd->StatMod[i] < 0) continue;
                    int32 val = int32((ssv->getssdMultiplier(t->ScalingStatValue) * ssd->Modifier[i]) / 10000);
                    add(int32(ssd->StatMod[i]), val);
                }
            }
            // SSD items also scale armor from the SSV armorMod table, but the attunement dividend has
            // historically only rewarded the explicit stat block; armor scaling is left to the gear
            // itself (no SSD-armor double-count here). Static armor/resist below still apply for any
            // scaling item that also carries fixed armor/resist (none of the 9100x rings do).
        }
        else
        {
            for (uint32 i = 0; i < t->StatsCount && i < MAX_ITEM_PROTO_STATS; ++i)
                add(int32(t->ItemStat[i].ItemStatType), t->ItemStat[i].ItemStatValue);
        }
        add(KEY_ARMOR,      int32(t->Armor));
        add(KEY_RES_HOLY,   int32(t->HolyRes));
        add(KEY_RES_FIRE,   int32(t->FireRes));
        add(KEY_RES_NATURE, int32(t->NatureRes));
        add(KEY_RES_FROST,  int32(t->FrostRes));
        add(KEY_RES_SHADOW, int32(t->ShadowRes));
        add(KEY_RES_ARCANE, int32(t->ArcaneRes));
    }

    // Per-player runtime snapshot of the last-APPLIED aggregate (the dividend-scaled, summed-over-all-
    // active-items total). Removed-before-add on recompute; never persisted. Keyed by player GUID.
    std::unordered_map<ObjectGuid, StatMap> g_applied;

    // Apply (or remove, apply=false) one aggregated stat map to the player. MIRRORS the per-ITEM_MOD_*
    // dispatch in Player::_ApplyItemBonuses so the dividend behaves exactly like real gear stats.
    void ApplyAggregate(Player* p, StatMap const& agg, bool apply)
    {
        if (!p) return;
        for (auto const& kv : agg)
        {
            int32 statType = kv.first;
            int32 val      = int32(std::lround(kv.second));  // sum-across-items rounded exactly once here
            if (val == 0) continue;

            if (statType == KEY_ARMOR)        { p->HandleStatFlatModifier(UNIT_MOD_ARMOR, TOTAL_VALUE, float(val), apply); continue; }
            if (statType == KEY_RES_HOLY)     { p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_HOLY,   BASE_VALUE, float(val), apply); continue; }
            if (statType == KEY_RES_FIRE)     { p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_FIRE,   BASE_VALUE, float(val), apply); continue; }
            if (statType == KEY_RES_NATURE)   { p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_NATURE, BASE_VALUE, float(val), apply); continue; }
            if (statType == KEY_RES_FROST)    { p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_FROST,  BASE_VALUE, float(val), apply); continue; }
            if (statType == KEY_RES_SHADOW)   { p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_SHADOW, BASE_VALUE, float(val), apply); continue; }
            if (statType == KEY_RES_ARCANE)   { p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_ARCANE, BASE_VALUE, float(val), apply); continue; }

            switch (statType)
            {
                case ITEM_MOD_MANA:          p->HandleStatFlatModifier(UNIT_MOD_MANA,   BASE_VALUE, float(val), apply); break;
                case ITEM_MOD_HEALTH:        p->HandleStatFlatModifier(UNIT_MOD_HEALTH, BASE_VALUE, float(val), apply); break;
                case ITEM_MOD_AGILITY:       p->HandleStatFlatModifier(UNIT_MOD_STAT_AGILITY,   BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_AGILITY);   break;
                case ITEM_MOD_STRENGTH:      p->HandleStatFlatModifier(UNIT_MOD_STAT_STRENGTH,  BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_STRENGTH);  break;
                case ITEM_MOD_INTELLECT:     p->HandleStatFlatModifier(UNIT_MOD_STAT_INTELLECT, BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_INTELLECT); break;
                case ITEM_MOD_SPIRIT:        p->HandleStatFlatModifier(UNIT_MOD_STAT_SPIRIT,    BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_SPIRIT);    break;
                case ITEM_MOD_STAMINA:       p->HandleStatFlatModifier(UNIT_MOD_STAT_STAMINA,   BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_STAMINA);   break;
                case ITEM_MOD_DEFENSE_SKILL_RATING:    p->ApplyRatingMod(CR_DEFENSE_SKILL, val, apply); break;
                case ITEM_MOD_DODGE_RATING:            p->ApplyRatingMod(CR_DODGE, val, apply); break;
                case ITEM_MOD_PARRY_RATING:            p->ApplyRatingMod(CR_PARRY, val, apply); break;
                case ITEM_MOD_BLOCK_RATING:            p->ApplyRatingMod(CR_BLOCK, val, apply); break;
                case ITEM_MOD_HIT_MELEE_RATING:        p->ApplyRatingMod(CR_HIT_MELEE, val, apply); break;
                case ITEM_MOD_HIT_RANGED_RATING:       p->ApplyRatingMod(CR_HIT_RANGED, val, apply); break;
                case ITEM_MOD_HIT_SPELL_RATING:        p->ApplyRatingMod(CR_HIT_SPELL, val, apply); break;
                case ITEM_MOD_CRIT_MELEE_RATING:       p->ApplyRatingMod(CR_CRIT_MELEE, val, apply); break;
                case ITEM_MOD_CRIT_RANGED_RATING:      p->ApplyRatingMod(CR_CRIT_RANGED, val, apply); break;
                case ITEM_MOD_CRIT_SPELL_RATING:       p->ApplyRatingMod(CR_CRIT_SPELL, val, apply); break;
                case ITEM_MOD_HIT_TAKEN_MELEE_RATING:  p->ApplyRatingMod(CR_HIT_TAKEN_MELEE, val, apply); break;
                case ITEM_MOD_HIT_TAKEN_RANGED_RATING: p->ApplyRatingMod(CR_HIT_TAKEN_RANGED, val, apply); break;
                case ITEM_MOD_HIT_TAKEN_SPELL_RATING:  p->ApplyRatingMod(CR_HIT_TAKEN_SPELL, val, apply); break;
                case ITEM_MOD_CRIT_TAKEN_MELEE_RATING: p->ApplyRatingMod(CR_CRIT_TAKEN_MELEE, val, apply); break;
                case ITEM_MOD_CRIT_TAKEN_RANGED_RATING:p->ApplyRatingMod(CR_CRIT_TAKEN_RANGED, val, apply); break;
                case ITEM_MOD_CRIT_TAKEN_SPELL_RATING: p->ApplyRatingMod(CR_CRIT_TAKEN_SPELL, val, apply); break;
                case ITEM_MOD_HASTE_MELEE_RATING:      p->ApplyRatingMod(CR_HASTE_MELEE, val, apply); break;
                case ITEM_MOD_HASTE_RANGED_RATING:     p->ApplyRatingMod(CR_HASTE_RANGED, val, apply); break;
                case ITEM_MOD_HASTE_SPELL_RATING:      p->ApplyRatingMod(CR_HASTE_SPELL, val, apply); break;
                case ITEM_MOD_HIT_RATING:
                    p->ApplyRatingMod(CR_HIT_MELEE, val, apply);
                    p->ApplyRatingMod(CR_HIT_RANGED, val, apply);
                    p->ApplyRatingMod(CR_HIT_SPELL, val, apply); break;
                case ITEM_MOD_CRIT_RATING:
                    p->ApplyRatingMod(CR_CRIT_MELEE, val, apply);
                    p->ApplyRatingMod(CR_CRIT_RANGED, val, apply);
                    p->ApplyRatingMod(CR_CRIT_SPELL, val, apply); break;
                case ITEM_MOD_HIT_TAKEN_RATING:
                    p->ApplyRatingMod(CR_HIT_TAKEN_MELEE, val, apply);
                    p->ApplyRatingMod(CR_HIT_TAKEN_RANGED, val, apply);
                    p->ApplyRatingMod(CR_HIT_TAKEN_SPELL, val, apply); break;
                case ITEM_MOD_CRIT_TAKEN_RATING:
                case ITEM_MOD_RESILIENCE_RATING:
                    p->ApplyRatingMod(CR_CRIT_TAKEN_MELEE, val, apply);
                    p->ApplyRatingMod(CR_CRIT_TAKEN_RANGED, val, apply);
                    p->ApplyRatingMod(CR_CRIT_TAKEN_SPELL, val, apply); break;
                case ITEM_MOD_HASTE_RATING:
                    p->ApplyRatingMod(CR_HASTE_MELEE, val, apply);
                    p->ApplyRatingMod(CR_HASTE_RANGED, val, apply);
                    p->ApplyRatingMod(CR_HASTE_SPELL, val, apply); break;
                case ITEM_MOD_EXPERTISE_RATING:        p->ApplyRatingMod(CR_EXPERTISE, val, apply); break;
                case ITEM_MOD_ATTACK_POWER:
                    p->HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER, TOTAL_VALUE, float(val), apply);
                    p->HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER_RANGED, TOTAL_VALUE, float(val), apply); break;
                case ITEM_MOD_RANGED_ATTACK_POWER:     p->HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER_RANGED, TOTAL_VALUE, float(val), apply); break;
                case ITEM_MOD_MANA_REGENERATION:       p->ApplyManaRegenBonus(val, apply); break;
                case ITEM_MOD_ARMOR_PENETRATION_RATING:p->ApplyRatingMod(CR_ARMOR_PENETRATION, val, apply); break;
                case ITEM_MOD_SPELL_POWER:             p->ApplySpellPowerBonus(val, apply); break;
                case ITEM_MOD_HEALTH_REGEN:            p->ApplyHealthRegenBonus(val, apply); break;
                case ITEM_MOD_SPELL_PENETRATION:       p->ApplySpellPenetrationBonus(val, apply); break;
                case ITEM_MOD_SPELL_HEALING_DONE:      p->ApplySpellHealingBonus(val, apply); break;
                case ITEM_MOD_SPELL_DAMAGE_DONE:       p->ApplySpellDamageBonus(val, apply); break;
                default: break;  // ITEM_MOD_BLOCK_VALUE etc. intentionally skipped (shield block handled by gear only)
            }
        }
    }

    // Per-entry attunable info: best location (equipped wins) + a representative LIVE Item* for that
    // entry (so the per-item scale can read the forged-tier sentinel off PERM_ENCHANTMENT_SLOT).
    // The equipped copy is preferred as the representative when present. (Defined here — ABOVE
    // BuildDividend — because BuildDividend now resolves each attuned entry's tier from these.)
    struct AttunInfo { bool equipped = false; Item* item = nullptr; };

    // collect the player's attunable item entries -> AttunInfo (best location + a live Item*).
    void CollectAttunables(Player* p, std::map<uint32, AttunInfo>& out)
    {
        auto consider = [&](Item* item, bool equipped)
        {
            if (!item) return;
            ItemTemplate const* t = item->GetTemplate();
            if (!IsAttunable(t)) return;
            auto& e = out[t->ItemId];
            // equipped wins for both the rate AND the representative Item* (so tier reads the worn copy).
            if (equipped && !e.equipped) e.item = item;
            else if (!e.item)           e.item = item;
            e.equipped = e.equipped || equipped;
        };
        for (uint8 s = EQUIPMENT_SLOT_START; s < EQUIPMENT_SLOT_END; ++s)
            consider(p->GetItemByPos(INVENTORY_SLOT_BAG_0, s), true);
        for (uint8 i = INVENTORY_SLOT_ITEM_START; i < INVENTORY_SLOT_ITEM_END; ++i)
            consider(p->GetItemByPos(INVENTORY_SLOT_BAG_0, i), false);
        for (uint8 b = INVENTORY_SLOT_BAG_START; b < INVENTORY_SLOT_BAG_END; ++b)
            if (Bag* bag = p->GetBagByPos(b))
                for (uint32 sl = 0; sl < bag->GetBagSize(); ++sl)
                    consider(bag->GetItemByPos(uint8(sl)), false);
    }

    // Forward decl — defined after State() since it reads the prog map.
    void BuildDividend(Player* p, std::array<StatMap, CAT_COUNT>& activeOut,
                       std::array<StatMap, CAT_COUNT>& inactiveOut,
                       std::array<uint32, CAT_COUNT>& activeCountOut);

    // Recompute + apply the LIVE dividend: remove the old applied aggregate, build the fresh one,
    // apply it, store the new snapshot, then UpdateAllStats(). Guarantees no leak, no double-apply.
    void RecomputeDividend(Player* p)
    {
        if (!p || !p->GetSession()) return;

        // 1) remove the previously-applied aggregate (apply=false), if any.
        auto old = g_applied.find(p->GetGUID());
        if (old != g_applied.end())
        {
            ApplyAggregate(p, old->second, false);
            g_applied.erase(old);
        }

        // 2) build the fresh dividend (active blocks only feed the live application).
        std::array<StatMap, CAT_COUNT> active, inactive;
        std::array<uint32, CAT_COUNT> counts{};
        BuildDividend(p, active, inactive, counts);

        // 3) collapse all categories' ACTIVE blocks into one applied aggregate. The per-item tier
        //    dividend fraction is ALREADY folded in by BuildDividend (PER-TIER, 5%..25%), so these
        //    are the final granted amounts — no flat-pct multiply here anymore.
        StatMap agg;
        for (uint8 c = 0; c < CAT_COUNT; ++c)
            for (auto const& kv : active[c])
                if (kv.second != 0.0) agg[kv.first] += kv.second;

        // 4) apply fresh + snapshot + recalc.
        if (!agg.empty())
        {
            ApplyAggregate(p, agg, true);
            g_applied[p->GetGUID()] = std::move(agg);
        }
        p->UpdateAllStats();
    }

    CharState& State(ObjectGuid::LowType guid)
    {
        auto& s = g_state[guid];
        if (!s.loaded)
        {
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT item_entry, progress, forged_tier FROM character_loom_attunement WHERE guid = {}", guid))
                do
                {
                    Field* f = r->Fetch();
                    uint32 entry = f[0].Get<uint32>();
                    s.prog[entry] = f[1].Get<uint8>();
                    s.tier[entry] = f[2].Get<uint8>();
                } while (r->NextRow());
            s.loaded = true;
        }
        return s;
    }

    // Build the per-category dividend accumulators from the account's attune progress map.
    // PER-TIER DIVIDEND (2026-06-24): each item's stats are PRE-SCALED at accumulation by its own
    // tier fraction = (base + additional[tier])/100 (5%..25%), so the summed activeOut values ARE the
    // already-granted amounts (no later flat-pct multiply). The forged tier of each attuned ENTRY is
    // read from the PERSISTED account_loom_attunement.forged_tier column (attune-once-keep) — NOT the
    // carried live copy — so the dividend is independent of whether a copy is currently carried; rows
    // predating the column fall back to tier 0 -> the base 5% (the UNFORGED DEFAULT). ACTIVE (progress>=100) -> activeOut + count
    // (feeds the LIVE application, already scaled). INACTIVE (0<prog<100) -> inactiveOut (DISPLAY ONLY,
    // same per-tier scaling so the panel previews the exact would-be grant).
    void BuildDividend(Player* p, std::array<StatMap, CAT_COUNT>& activeOut,
                       std::array<StatMap, CAT_COUNT>& inactiveOut,
                       std::array<uint32, CAT_COUNT>& activeCountOut)
    {
        for (uint8 c = 0; c < CAT_COUNT; ++c) { activeOut[c].clear(); inactiveOut[c].clear(); activeCountOut[c] = 0; }
        ObjectGuid::LowType guid = GuidOf(p);
        if (!guid) return;

        CharState& s = State(guid);

        // FLAT proficiency-gated dividend (user 2026-07-17): ONE fraction for the whole character —
        // 10% single-class / 5% dual — of each PROFICIENCY-usable item's stats. `prof` is the class's
        // normal armor/weapon set (dual-class = union of both). Perk-independent (Ambidexterity /
        // Titan's Grip / all-armor change equipping, never attunement). Replaces the per-forged-tier
        // fraction that used to be computed per item below.
        bool dualActive = false;
        ClassProf prof = ProfForPlayer(p, dualActive);
        double frac = (dualActive ? double(g_dividendPctDual) : double(g_dividendPctSingle)) / 100.0;

        for (auto const& kv : s.prog)
        {
            uint8 prog = kv.second;
            if (prog == 0) continue;
            ItemTemplate const* t = sObjectMgr->GetItemTemplate(kv.first);
            if (!t) continue;
            DivCat cat = CategoryOf(t);
            // ACTIVE/INACTIVE CLASS-FILTER (user 2026-06-24): attunement is account-wide, so a quest
            // attunes its WHOLE reward set INCLUDING items THIS character's class/race cannot use. Such
            // off-class entries are ATTUNED (kept account-wide) but INACTIVE for the current character —
            // they must contribute ZERO to this character's live dividend, and ACTIVATE only when the
            // player logs onto a character that CAN use the item. So a fully-attuned (prog>=100) entry
            // only feeds activeOut when ClassCanUse(p, t); otherwise it is routed to inactiveOut (the
            // DISPLAY-ONLY preview bucket) exactly like an in-progress entry, contributing nothing to
            // the applied aggregate. The per-character active set is recomputed at login/equip/quest-grant.
            //
            // PROFICIENCY GATE (user 2026-07-17): additionally require the item's armor tier / weapon
            // subclass to be in this class's NORMAL proficiency (dual-class = union). Off-proficiency
            // attuned items (e.g. plate for a Shaman, even one equipped via the all-armor perk) route to
            // the inactive bucket and contribute ZERO stats — independent of the equip perks.
            bool usable = ClassCanUse(p, t) && ProficiencyAllows(prof, t);
            // Wearer level for SSD/heirloom stat scaling (mirrors _ApplyItemBonuses). The dividend is
            // for THIS logged-in character, so scaling gear contributes its stats AT this character's
            // level (a level-1 character banks an inactive heirloom's level-1 stats, etc.).
            uint32 wearerLevel = p ? p->GetLevel() : 1;
            if (prog >= 100 && usable)
            {
                AccumulateItemStats(t, activeOut[cat], frac, wearerLevel);
                ++activeCountOut[cat];
            }
            else // 0 < prog < 100  (in progress)  OR  fully attuned but off-class for THIS character
            {
                AccumulateItemStats(t, inactiveOut[cat], frac, wearerLevel);
            }
        }
    }

    // Serialize one StatMap into "<key>:<val>," tokens, scaled by 'scale' (the dividend pct, or 1.0
    // for the raw inactive preview — caller decides). Empty map -> empty string.
    std::string SerializeStats(StatMap const& m, double scale)
    {
        std::string out;
        for (auto const& kv : m)
        {
            int32 v = int32(std::lround(double(kv.second) * scale));
            if (v == 0) continue;
            if (!out.empty()) out += ",";
            out += std::to_string(kv.first) + ":" + std::to_string(v);
        }
        return out;
    }

    // SS 118 — the per-category LIVE dividend dump. The active + inactive stats are ALREADY the
    // per-item tier-scaled granted amounts (BuildDividend folded in each item's (base+tierAdd)%),
    // so we serialize them verbatim (scale 1.0). The header pct is the BASE dividend % (the unforged
    // floor every attuned item gets, default 5) — the per-stat numbers carry the true per-tier grant.
    void SendDividend(Player* player)
    {
        if (!player) return;
        std::array<StatMap, CAT_COUNT> active, inactive;
        std::array<uint32, CAT_COUNT> counts{};
        BuildDividend(player, active, inactive, counts);

        // header: the APPLICABLE flat dividend pct (10 single / 5 dual). The per-stat numbers below are
        // the exact granted amounts; this is just the headline % the panel shows.
        uint8 _hdrSec = 0;
        int32 pctInt = int32(std::lround(double(
            IsDualActive(player, _hdrSec) ? g_dividendPctDual : g_dividendPctSingle)));
        std::string body = std::to_string(pctInt) + "|";
        for (uint8 c = 0; c < CAT_COUNT; ++c)
        {
            if (c) body += "~";
            body += std::string(k_catName[c]) + "#" + std::to_string(counts[c]) + "#"
                  + SerializeStats(active[c], 1.0) + "#"
                  + SerializeStats(inactive[c], 1.0);
        }
        Loom::Send(player, Loom::SS::SEND_ATTUNE_DIVIDEND, body);
    }

    void OnDividend(Player* player, std::string const& /*body*/) { SendDividend(player); }

    void Flush(ObjectGuid::LowType guid)
    {
        auto it = g_state.find(guid);
        if (it == g_state.end() || !it->second.dirty) return;
        CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
        for (auto const& kv : it->second.prog)
        {
            // Persist progress AND the captured forged tier. forged_tier is monotonic — GREATEST keeps
            // the HIGHEST tier ever attuned for this entry, so re-attuning a higher-forged copy raises
            // it and a lower/untiered copy never lowers it.
            auto ti = it->second.tier.find(kv.first);
            uint32 tier = (ti != it->second.tier.end()) ? uint32(ti->second) : 0u;
            trans->Append(
                "INSERT INTO character_loom_attunement (guid, item_entry, progress, forged_tier) VALUES ({}, {}, {}, {}) "
                "ON DUPLICATE KEY UPDATE progress = GREATEST(progress, {}), forged_tier = GREATEST(forged_tier, {})",
                guid, kv.first, uint32(kv.second), tier, uint32(kv.second), tier);
        }
        CharacterDatabase.CommitTransaction(trans);
        it->second.dirty = false;
    }

    // fwd (defined below) — AccrueAmount pushes these so an OPEN panel tracks progress live.
    void SendState(Player* player);
    void SendMeters(Player* player);

    // Apply a unit of progress to every attunable ENTRY the player currently carries.
    // EQUIPPED-ONLY by default (user 2026-07-05: bagged items must NOT grind attunement).
    // PRESTIGE-10 EXCEPTION: at account prestige >= 10, BAGGED-only items also attune, but at
    // 20% of the normal rate — equipped stays at the full rate simultaneously (user choice). Since
    // progress is an integer 0..100, "20%" is realized as the full add applied on 1 of every 5
    // accrual events (a shared tick) rather than a fractional per-event add that would round to 0
    // at the small base rates. The 100%-completion side effects (item-link toast, PlayDirectSound
    // 8455, RecomputeDividend, SendDividend) are kept VERBATIM. Live-driven from OnPlayerGiveXP
    // (below max level) + the kill/quest hooks (at max level, where no XP is gained).
    // ── QUEST-REWARD ATTUNE POOLS (2026-07-17) ──────────────────────────────────────────────────
    // NEW MODEL (user): quest completion NO LONGER auto-attunes the reward set (that was
    // GrantQuestRewardAttunes, now removed). Instead each quest's attunable reward set is a POOL:
    // attuning ANY item a quest can reward attunes EVERY attunable item in that quest's reward pool
    // at once. The player never needs to complete the quest — the pool is just "items that share a
    // quest reward source". Built once, lazily, from the quest templates.
    struct QuestPools
    {
        std::vector<std::vector<uint32>> pools;                       // each = attunable reward entries of ONE quest (>=2)
        std::unordered_map<uint32, std::vector<uint16>> itemToPools;  // entry -> indices into `pools`
    };
    QuestPools g_questPools;
    bool g_questPoolsBuilt = false;

    void EnsureQuestPools()
    {
        if (g_questPoolsBuilt) return;
        g_questPoolsBuilt = true;
        auto const& quests = sObjectMgr->GetQuestTemplates();
        for (auto const& kv : quests)
        {
            Quest const* q = kv.second;
            if (!q) continue;
            std::vector<uint32> pool;
            auto consider = [&](uint32 e)
            {
                if (!e) return;
                if (!IsAttunable(sObjectMgr->GetItemTemplate(e))) return;   // keep the accrual floor
                for (uint32 x : pool) if (x == e) return;                   // de-dup
                pool.push_back(e);
            };
            for (uint32 i = 0; i < q->GetRewChoiceItemsCount() && i < QUEST_REWARD_CHOICES_COUNT; ++i)
                consider(q->RewardChoiceItemId[i]);
            for (uint32 i = 0; i < q->GetRewItemsCount() && i < QUEST_REWARDS_COUNT; ++i)
                consider(q->RewardItemId[i]);
            if (pool.size() < 2) continue;   // a single-item pool has nothing to link
            uint16 idx = uint16(g_questPools.pools.size());
            g_questPools.pools.push_back(pool);
            for (uint32 e : pool) g_questPools.itemToPools[e].push_back(idx);
        }
        LOG_INFO("module", "mod-loom: attunement quest-reward pools built — {} multi-item pools.",
                 uint32(g_questPools.pools.size()));
    }

    // When `entry` has just reached 100, attune every OTHER attunable item in each quest-reward pool
    // it belongs to. Appends the entries it freshly set to 100 to `out`. NO CASCADE: pool-completed
    // items do NOT re-trigger further pools (bounded — one hop only). The CALLER must NOT hold a live
    // reference into s.prog across this call (it inserts keys => the map can rehash) and owns the
    // dirty / gateDirty / dividend refresh afterward.
    void CompletePoolsFor(CharState& s, uint32 entry, std::vector<uint32>& out)
    {
        EnsureQuestPools();
        auto it = g_questPools.itemToPools.find(entry);
        if (it == g_questPools.itemToPools.end()) return;
        for (uint16 poolIdx : it->second)
        {
            for (uint32 other : g_questPools.pools[poolIdx])
            {
                if (other == entry) continue;
                uint8& cur = s.prog[other];
                (void)s.tier[other];      // seed a tier-0 slot for a brand-new entry
                if (cur >= 100) continue;
                cur = 100;
                out.push_back(other);
            }
        }
    }

    void AccrueAmount(Player* p, uint32 equippedAdd)
    {
        // NOTE: two DIFFERENT keys here. Prestige rank is ACCOUNT-scoped (Loom::Prestige::GetRank takes
        // an accountId); attunement state is now CHARACTER-scoped (the 2026-07-17 re-key). Do not
        // collapse these into one variable.
        uint32 accountId = AccountOf(p);
        ObjectGuid::LowType guid = GuidOf(p);
        if (!accountId || !guid) return;
        std::map<uint32, AttunInfo> items;
        CollectAttunables(p, items);
        if (items.empty()) return;

        uint32 prestigeRank = Loom::Prestige::GetRank(accountId);   // account-scoped, intentionally
        static uint32 s_bagTick = 0;
        bool bagThisTick = (prestigeRank >= 10) && ((++s_bagTick % 5) == 0);  // ~20% of events

        CharState& s = State(guid);
        bool progressChanged = false;
        std::vector<uint32> justAttuned;   // entries that hit 100 THIS pass -> drive quest-pool linkage
        for (auto const& kv : items)
        {
            // CAPTURE (attune-once-keep): record the HIGHEST forged tier ever seen for this entry from
            // the carried live copy, regardless of progress. Raising it when a higher-forged copy of an
            // ALREADY-attuned entry is carried lets re-attuning a stronger copy bump the persisted tier
            // (the 100%-complete entry below is `continue`d, so this is the only place that catches it).
            uint8 carriedTier = TierIndexForItem(kv.second.item);
            uint8& storedTier = s.tier[kv.first];
            if (carriedTier > storedTier) { storedTier = carriedTier; s.dirty = true; }

            uint8& cur = s.prog[kv.first];
            if (cur >= 100) continue;
            // EQUIPPED-ONLY, except prestige-10 bags on their 1-in-5 tick. Everything gets the full add.
            if (!kv.second.equipped && !bagThisTick) continue;
            uint32 baseAdd = equippedAdd;
            if (baseAdd == 0) continue;
            // GOAL FORMULA: scale the flat baseAdd by Quality x iLvl x forged-Tier, min 1 (always progresses).
            ItemTemplate const* tt = sObjectMgr->GetItemTemplate(kv.first);
            double scaled = double(baseAdd) * QualityMult(tt) * IlvlFactor(tt) * TierFactorForItem(kv.second.item);
            uint32 add = uint32(std::max<int64>(1, std::lround(scaled)));
            uint32 nv = std::min<uint32>(100, uint32(cur) + add);
            if (nv != cur)
            {
                progressChanged = true;
                bool justDone = (cur < 100 && nv >= 100);
                cur = uint8(nv);
                s.dirty = true;
                // An entry reaching 100 changes the GATE numerator; invalidate its cache. (Only the
                // 0->100 transition matters — sub-100 progress never counts toward the gate.)
                if (justDone) { s.gateDirty = true; justAttuned.push_back(kv.first); }
                if (justDone && p->GetSession())
                {
                    // Build a clickable item hyperlink so the toast NAMES the item that just attuned.
                    // fmtlib (Acore StringFormat) needs {} placeholders, not printf %s — the prior
                    // %s printed literally and dropped the name. Quality-colored |cff..|Hitem:..|h[Name]|h|r.
                    ItemTemplate const* t = sObjectMgr->GetItemTemplate(kv.first);
                    std::string link;
                    if (t)
                    {
                        uint32 q = t->Quality < MAX_ITEM_QUALITY ? t->Quality : ITEM_QUALITY_NORMAL;
                        link = Acore::StringFormat(
                            "|c{:08x}|Hitem:{}:0:0:0:0:0:0:0:0|h[{}]|h|r",
                            ItemQualityColors[q], kv.first, t->Name1);
                    }
                    else
                        link = "the item";
                    ChatHandler(p->GetSession()).PSendSysMessage(
                        "|cff9966ff[Attunement]|r fully attuned: {}!", link);
                    p->PlayDirectSound(8455 /*level-up-ish*/, p);
                    // An entry FRESHLY reached 100% — recompute the LIVE dividend (remove-before-add)
                    // and push the refreshed per-category dump so the panel == reality.
                    RecomputeDividend(p);
                    SendDividend(p);
                }
            }
        }
        // QUEST-REWARD POOL LINKAGE (done AFTER the loop so we never insert into s.prog while a
        // `uint8& cur = s.prog[..]` reference from the loop is live — that could rehash and dangle).
        // Any entry that just reached 100 completes its quest-reward pool(s).
        if (!justAttuned.empty())
        {
            std::vector<uint32> pooled;
            for (uint32 e : justAttuned)
                CompletePoolsFor(s, e, pooled);
            if (!pooled.empty())
            {
                s.dirty = true;
                s.gateDirty = true;
                progressChanged = true;
                if (p->GetSession())
                {
                    ChatHandler(p->GetSession()).PSendSysMessage(
                        "|cff9966ff[Attunement]|r quest-reward pool linked — {} more item(s) attuned.",
                        uint32(pooled.size()));
                    RecomputeDividend(p);
                    SendDividend(p);
                }
            }
        }
        // LIVE PANEL REFRESH (user 2026-07-05: "attunement not updating as the player gains XP"):
        // push progress + meters whenever anything advanced, so an OPEN panel tracks live instead
        // of only refreshing when an item hits 100%. Small payload, ~one push per XP event.
        if (progressChanged && p->GetSession()) { SendState(p); SendMeters(p); }
    }


    // Grey-mob cutoff for the kill hooks: a victim is "grey" (skipped) when it is
    // a critter, or far enough below the killer that it gives no XP — i.e.
    // (killerLevel - victimLevel) >= g_killMinLevelDelta. A delta of 0 disables the
    // grey cutoff entirely (every non-critter kill counts).
    bool KillCounts(Player* killer, Creature* killed)
    {
        if (!killer || !killed) return false;
        if (killed->IsCritter()) return false;
        if (g_killMinLevelDelta != 0)
        {
            uint32 kl = killer->GetLevel();
            uint32 vl = killed->GetLevel();
            if (kl > vl && (kl - vl) >= g_killMinLevelDelta)
                return false;
        }
        return true;
    }

    void SendState(Player* player)
    {
        if (!player) return;
        CharState& s = State(GuidOf(player));
        std::string body;
        for (auto const& kv : s.prog)
        {
            if (!body.empty()) body += ";";
            body += std::to_string(kv.first) + ":" + std::to_string(uint32(kv.second));
        }
        Loom::Send(player, Loom::SS::SEND_ATTUNE_STATE, body);
    }

    void SendMeters(Player* player)
    {
        if (!player) return;
        CharState& s = State(GuidOf(player));
        // (SendMeters rescans slots directly below; no CollectAttunables aggregate needed here.)
        // equipped meters
        uint32 eqN = 0, eqDone = 0, bagN = 0, bagDone = 0, attunablesInBags = 0;
        for (uint8 sl = EQUIPMENT_SLOT_START; sl < EQUIPMENT_SLOT_END; ++sl)
            if (Item* it = player->GetItemByPos(INVENTORY_SLOT_BAG_0, sl))
                if (IsAttunable(it->GetTemplate()))
                {
                    ++eqN;
                    auto p = s.prog.find(it->GetEntry());
                    if (p != s.prog.end() && p->second >= 100) ++eqDone;
                }
        auto bagScan = [&](Item* it) {
            if (it && IsAttunable(it->GetTemplate())) {
                ++bagN; ++attunablesInBags;
                auto p = s.prog.find(it->GetEntry());
                if (p != s.prog.end() && p->second >= 100) ++bagDone;
            }
        };
        for (uint8 i = INVENTORY_SLOT_ITEM_START; i < INVENTORY_SLOT_ITEM_END; ++i)
            bagScan(player->GetItemByPos(INVENTORY_SLOT_BAG_0, i));
        for (uint8 b = INVENTORY_SLOT_BAG_START; b < INVENTORY_SLOT_BAG_END; ++b)
            if (Bag* bag = player->GetBagByPos(b))
                for (uint32 sl = 0; sl < bag->GetBagSize(); ++sl)
                    bagScan(bag->GetItemByPos(uint8(sl)));
        uint32 eqPct  = eqN  ? (eqDone  * 100 / eqN)  : 0;
        uint32 bagPct = bagN ? (bagDone * 100 / bagN) : 0;
        Loom::Send(player, Loom::SS::SEND_ATTUNE_METERS,
            std::to_string(bagPct) + "," + std::to_string(bagN) + "," +
            std::to_string(eqPct) + "," + std::to_string(eqN) + "," + std::to_string(attunablesInBags));
    }

    void OnState(Player* player, std::string const& /*body*/) { SendState(player); SendMeters(player); SendDividend(player); }

    void OnAction(Player* player, std::string const& body)
    {
        if (!player) return;
        CharState& s = State(GuidOf(player));
        if (body == "vendor")
        {
            // Sell fully-attuned items sitting in BAGS only (the entry is already unlocked account-wide).
            // Destroy the SPECIFIC bag slot — never DestroyItemCount(entry,...), which would also nuke
            // the equipped copy of the same entry.
            struct Sellable { uint8 bag; uint8 slot; uint32 count; uint32 price; };
            std::vector<Sellable> list;
            auto scan = [&](Item* it, uint8 bag, uint8 slot) {
                if (!it) return;
                ItemTemplate const* t = it->GetTemplate();
                if (!IsAttunable(t) || t->SellPrice == 0) return;
                auto p = s.prog.find(t->ItemId);
                if (p != s.prog.end() && p->second >= 100)
                    list.push_back({ bag, slot, it->GetCount(), t->SellPrice });
            };
            for (uint8 i = INVENTORY_SLOT_ITEM_START; i < INVENTORY_SLOT_ITEM_END; ++i)
                scan(player->GetItemByPos(INVENTORY_SLOT_BAG_0, i), INVENTORY_SLOT_BAG_0, i);
            for (uint8 b = INVENTORY_SLOT_BAG_START; b < INVENTORY_SLOT_BAG_END; ++b)
                if (Bag* bag = player->GetBagByPos(b))
                    for (uint32 sl = 0; sl < bag->GetBagSize(); ++sl)
                        scan(bag->GetItemByPos(uint8(sl)), b, uint8(sl));
            uint32 sold = 0;
            for (auto const& se : list)
            {
                player->ModifyMoney(int32(se.price * se.count));
                player->DestroyItem(se.bag, se.slot, true);
                sold += se.count;
            }
            ChatHandler(player->GetSession()).PSendSysMessage("|cff9966ff[Attunement]|r vendored {} attuned item(s).", sold);
        }
        // "equip" is handled client-side (equipping is a protected action); server just resyncs.
        SendState(player); SendMeters(player);
    }
}

// ── PUBLIC GATE API ───────────────────────────────────────────────────────────────────────────────
// Lives in this TU so it can reach the anonymous-namespace State()/GuidOf()/RecomputeDividend()
// (internal linkage is still visible within the same translation unit). See LoomAttunement.h for the
// contract and why the gate uses a narrower predicate than accrual.
namespace Loom
{
    namespace Attunement
    {
        bool IsGateAttunable(ItemTemplate const* t) { return IsGateAttunableImpl(t); }

        uint32 GetAttunableTotal()
        {
            EnsureAttunableCatalog();
            return g_catalog.total;
        }

        uint32 GetAttunableTotalFor(Player* p)
        {
            if (!p) return 0;
            EnsureAttunableCatalog();
            uint8 cls = p->getClass();
            if (cls == 0 || cls > MAX_CLASSES) return g_catalog.total;
            return g_catalog.perClass[cls];
        }

        uint32 GetAttunedCount(Player* p)
        {
            if (!p) return 0;
            EnsureAttunableCatalog();
            ObjectGuid::LowType guid = GuidOf(p);
            if (!guid) return 0;

            CharState& s = State(guid);
            if (!s.gateDirty)
                return s.gateAttuned;

            uint32 mask = p->getClassMask();
            uint32 n = 0;
            for (auto const& kv : s.prog)
            {
                // TRAP: rows != attunes. Merely CARRYING an attunable item default-constructs a
                // progress entry at 0 (see AccrueAmount), and Flush persists every map entry — so a
                // COUNT(*) over the table would wildly overstate this. Only 100 counts.
                if (kv.second < 100) continue;
                // Must be in the gate's (narrower) catalog, not just the accrual set.
                if (!g_catalog.entries.count(kv.first)) continue;
                // Apply the SAME class filter as the denominator. The quest-reward grant banks
                // off-class items at 100, so without this the ratio could exceed 100%.
                ItemTemplate const* t = sObjectMgr->GetItemTemplate(kv.first);
                if (!ClassMaskCanUse(mask, t)) continue;
                ++n;
            }
            s.gateAttuned = n;
            s.gateDirty = false;
            return n;
        }

        float GetGatePct(Player* p)
        {
            uint32 total = GetAttunableTotalFor(p);
            if (!total) return 0.0f;
            return (100.0f * float(GetAttunedCount(p))) / float(total);
        }

        bool IsEntryAttuned(Player* p, uint32 entry)
        {
            if (!p) return false;
            ObjectGuid::LowType guid = GuidOf(p);
            if (!guid) return false;
            CharState& s = State(guid);
            auto it = s.prog.find(entry);
            return it != s.prog.end() && it->second >= 100;
        }

        void Recompute(Player* p)
        {
            if (p) RecomputeDividend(p);
        }

        // GM test/support tool: fully attune EVERY item this player's class can use.
        uint32 GmAttuneAllForClass(Player* p)
        {
            if (!p) return 0;
            ObjectGuid::LowType guid = GuidOf(p);
            if (!guid) return 0;
            ItemTemplateContainer const* store = sObjectMgr->GetItemTemplateStore();
            if (!store) return 0;

            CharState& s = State(p->GetGUID().GetCounter());  // ensure loaded
            uint32 n = 0;
            for (auto const& kv : *store)
            {
                ItemTemplate const* t = &kv.second;
                if (!IsAttunable(t)) continue;      // the full accrual set (armor COMMON+, weapons UNCOMMON+)
                if (!ClassCanUse(p, t)) continue;   // class-usable only
                uint8& cur = s.prog[kv.first];
                (void)s.tier[kv.first];             // seed a tier-0 slot for a new entry
                if (cur >= 100) continue;
                cur = 100;
                ++n;
            }
            if (n)
            {
                s.dirty = true;
                s.gateDirty = true;
                Flush(guid);                        // persist now so the GM can verify immediately
                RecomputeDividend(p);
                if (p->GetSession()) { SendState(p); SendMeters(p); SendDividend(p); }
            }
            return n;
        }

        uint32 ResetAll(Player* p, std::string const& reason)
        {
            if (!p) return 0;
            ObjectGuid::LowType guid = GuidOf(p);
            if (!guid) return 0;

            // Load first, so we replace a KNOWN map rather than merging into a half-populated one
            // (a later lazy load would otherwise re-read the rows we are about to delete).
            CharState& s = State(guid);

            uint32 wipedAttuned = 0;
            for (auto const& kv : s.prog)
                if (kv.second >= 100) ++wipedAttuned;
            size_t wipedRows = s.prog.size();

            s.prog.clear();
            s.tier.clear();
            s.loaded = true;
            // ── CRITICAL ──────────────────────────────────────────────────────────────────────────
            // dirty MUST be false. The periodic Flush (every few ticks) re-INSERTs the whole in-memory
            // map with ON DUPLICATE KEY UPDATE ... GREATEST(...). If dirty were left true, the flush
            // would write the pre-wipe map straight back and silently undo this — and because the
            // persist is GREATEST-monotonic it could never be corrected by lowering values either.
            s.dirty = false;
            s.gateAttuned = 0;
            s.gateDirty = false;

            CharacterDatabase.Execute("DELETE FROM character_loom_attunement WHERE guid = {}", guid);

            // Drop the live stat dividend NOW rather than at next relog: RecomputeDividend removes the
            // previously-applied aggregate and rebuilds from the (now empty) state, so it applies
            // nothing. Without this the wiped bonus would linger for the rest of the session.
            RecomputeDividend(p);
            if (p->GetSession()) { SendState(p); SendMeters(p); SendDividend(p); }

            LOG_INFO("module", "mod-loom: ATTUNEMENT WIPED for {} (guid {}) — {} rows, {} fully attuned [{}].",
                     p->GetName(), guid, uint32(wipedRows), wipedAttuned, reason);
            return wipedAttuned;
        }
    }
}

class LoomAttunementPlayerScript : public PlayerScript
{
public:
    LoomAttunementPlayerScript() : PlayerScript("LoomAttunementPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!player || !g_enabled) return;
        // BACKFILL (best-effort): rows that predate the persisted-tier column have forged_tier=0. If the
        // player currently CARRIES a forged copy of an already-attuned entry, opportunistically seed the
        // column from it (raise-only) so legacy 100% rows recover their tier without waiting for a kill/
        // quest. Only seeds entries this CHARACTER already owns; never lowers a stored tier.
        if (ObjectGuid::LowType guid = GuidOf(player))
        {
            std::map<uint32, AttunInfo> carried;
            CollectAttunables(player, carried);
            CharState& s = State(guid);
            for (auto const& kv : carried)
            {
                auto pi = s.prog.find(kv.first);
                if (pi == s.prog.end() || pi->second == 0) continue; // only entries with real progress
                uint8 carriedTier = TierIndexForItem(kv.second.item);
                uint8& storedTier = s.tier[kv.first];
                if (carriedTier > storedTier) { storedTier = carriedTier; s.dirty = true; }
            }
        }
        // Apply the LIVE dividend fresh for this character (mods are runtime-only — reapplied each login).
        RecomputeDividend(player);
    }

    // LIVE XP-DRIVEN ACCRUAL (user 2026-07-05: "attunement not updating as the player gains XP").
    // Every XP gain — from kills AND quest turn-ins — ticks the player's EQUIPPED attunables (and,
    // at prestige 10, bagged items on their 1-in-5 tick). This is the primary driver below max
    // level; it naturally skips no-XP kills (greys) since no XP event fires for them, so the old
    // KillCounts grey-cutoff is no longer needed on this path. Signature matches the branch's
    // OnPlayerGiveXP (see LoomPerks.cpp): (Player*, uint32& amount, Unit* victim, uint8 xpSource).
    void OnPlayerGiveXP(Player* player, uint32& amount, Unit* /*victim*/, uint8 /*xpSource*/) override
    {
        if (!g_enabled || !player || amount == 0) return;
        AccrueAmount(player, g_killEquipped);
    }

    // MAX-LEVEL fallback: a max-level player gains no XP, so OnPlayerGiveXP never fires. Drive
    // accrual from the kill/quest events themselves ONLY at max level (below max, the XP hook
    // already covers these — gating here prevents double-counting).
    void OnPlayerCreatureKill(Player* killer, Creature* killed) override
    {
        if (!g_enabled || !killer) return;
        if (killer->GetLevel() < sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL)) return;
        if (!KillCounts(killer, killed)) return;
        AccrueAmount(killer, g_killEquipped);
    }

    void OnPlayerCreatureKilledByPet(Player* owner, Creature* killed) override
    {
        if (!g_enabled || !owner) return;
        if (owner->GetLevel() < sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL)) return;
        if (!KillCounts(owner, killed)) return;
        AccrueAmount(owner, g_killEquipped);
    }

    void OnPlayerCompleteQuest(Player* player, Quest const* quest) override
    {
        if (!g_enabled || !player) return;
        // Below max level the quest reward XP already accrued via OnPlayerGiveXP; only accrue here
        // at max level (no XP granted). Repeatable/daily quests use the smaller kill-tier add.
        if (player->GetLevel() >= sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL))
        {
            bool farmable = quest && (quest->IsRepeatable() || quest->IsDaily());
            AccrueAmount(player, farmable ? g_killEquipped : g_questEquipped);
        }
        // NOTE 2026-07-17 (user): quest completion NO LONGER auto-attunes the reward set. The old
        // GrantQuestRewardAttunes call is removed. Reward items are now linked as a POOL instead —
        // attuning any one of a quest's attunable rewards (through normal accrual) attunes the rest
        // (see CompletePoolsFor, driven from AccrueAmount). The quest just needs to be a source of a
        // pooled reward; completing it is not what grants the attune.
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player) return;
        ObjectGuid::LowType guid = GuidOf(player);
        // Drop the runtime mod snapshot (the Player object is going away; mods vanish with it — we
        // intentionally do NOT persist them). No need to ApplyAggregate(false) on a teardown.
        g_applied.erase(player->GetGUID());
        Flush(guid);
        // Drop this CHARACTER's cache. (Pre-2026-07-17 this was account-keyed and erased the whole
        // account's cache here even when another character on it was still online — the re-key fixes
        // that: one entry per character, so this only drops the one that is logging out.)
        g_state.erase(guid);
    }
};

class LoomAttunementWorldScript : public WorldScript
{
public:
    LoomAttunementWorldScript() : WorldScript("LoomAttunementWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled     = sConfigMgr->GetOption<bool>("Loom.Attunement.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
        // TickMs is now ONLY the DB-flush cadence (accrual is event-driven). The old
        // Loom.Attunement.ProgressPerTick knob is retired/ignored.
        g_tickMs      = sConfigMgr->GetOption<uint32>("Loom.Attunement.TickMs", 60000);
        // Kill/quest accrual amounts (per carried attunable entry; equipped vs bagged).
        g_killEquipped      = sConfigMgr->GetOption<uint32>("Loom.Attunement.KillProgress", 3);
        g_killBagged        = sConfigMgr->GetOption<uint32>("Loom.Attunement.KillProgressBagged", 3);
        g_questEquipped     = sConfigMgr->GetOption<uint32>("Loom.Attunement.QuestProgress", 15);
        g_questBagged       = sConfigMgr->GetOption<uint32>("Loom.Attunement.QuestProgressBagged", 9);
        g_killMinLevelDelta = sConfigMgr->GetOption<uint32>("Loom.Attunement.KillMinLevelDelta", 10);
        // (RETIRED 2026-07-17) Loom.Attunement.QuestRewardAttuneAll / .QuestRewardGrantPct no longer
        // read — quest rewards are now pool-linked, not auto-attuned on completion.

        // GATE (the "% of all attunable items" denominator; Dual-Class unlocks at 50%). These narrow
        // the ~39,340-item accrual set down to something a 50% gate can mean. Changing them moves every
        // player's gate %, so the catalog logs its total and warns on drift.
        g_gateQualityFloor = sConfigMgr->GetOption<uint32>("Loom.Attunement.Gate.QualityFloor", 2);
        g_gateIlvlFloor    = sConfigMgr->GetOption<uint32>("Loom.Attunement.Gate.IlvlFloor", 0);
        g_gateDriftWarnPct = sConfigMgr->GetOption<uint32>("Loom.Attunement.Gate.DriftWarnPct", 2);
        // GOAL-FORMULA iLvl curve (INVERTED 2026-07-17):
        //   IlvlFactor = clamp(IlvlBaseline / itemLevel, IlvlMinFactor, IlvlCap)
        // Higher item level -> smaller factor -> LONGER to attune.
        g_ilvlBaseline      = sConfigMgr->GetOption<float>("Loom.Attunement.IlvlBaseline", 100.0f);
        g_ilvlCap           = sConfigMgr->GetOption<float>("Loom.Attunement.IlvlCap", 5.0f);
        g_ilvlMinFactor     = sConfigMgr->GetOption<float>("Loom.Attunement.IlvlMinFactor", 0.25f);
        if (g_ilvlBaseline <= 0.0f) g_ilvlBaseline = 100.0f;
        if (g_ilvlCap <= 0.0f)      g_ilvlCap = 5.0f;
        if (g_ilvlMinFactor <= 0.0f) g_ilvlMinFactor = 0.25f;
        if (g_ilvlMinFactor > g_ilvlCap) g_ilvlMinFactor = g_ilvlCap;
        // PER-TIER LIVE dividend (2026-06-24). Values are PERCENTS. Base applies to every attuned item
        // (unforged default 5); each forged tier adds on top via per-tier knobs (Titanforged..Sylestrial),
        // defaulting to {2,4,6,8,10,15,17.5,20} -> effective 7/9/11/13/15/20/22.5/25 %. The legacy single
        // Loom.Attunement.DividendPct knob is RETIRED (superseded by the per-tier ladder below). If an
        // operator still has it set, it is ignored — Base + per-tier own the dividend now.
        g_dividendBasePct = sConfigMgr->GetOption<float>("Loom.Attunement.DividendBasePct", 5.0f);
        if (g_dividendBasePct < 0.0f) g_dividendBasePct = 0.0f;
        // FLAT dividend model (2026-07-17): % of proficiency-usable item STATS. Single / dual-class.
        // These drive the LIVE grant now (the per-tier DividendBasePct/Add block below is vestigial).
        g_dividendPctSingle = sConfigMgr->GetOption<float>("Loom.Attunement.DividendPctSingle", 10.0f);
        g_dividendPctDual   = sConfigMgr->GetOption<float>("Loom.Attunement.DividendPctDual",    5.0f);
        if (g_dividendPctSingle < 0.0f) g_dividendPctSingle = 0.0f;
        if (g_dividendPctDual   < 0.0f) g_dividendPctDual   = 0.0f;
        {
            static char const* const k_tierKey[9] = {
                "Loom.Attunement.DividendAdd.Untiered",     // tier 0 (default 0 -> base only)
                "Loom.Attunement.DividendAdd.Titanforged",  // 1
                "Loom.Attunement.DividendAdd.Lightforged",  // 2
                "Loom.Attunement.DividendAdd.Warforged",    // 3
                "Loom.Attunement.DividendAdd.Doomforged",   // 4
                "Loom.Attunement.DividendAdd.Loomforged",   // 5
                "Loom.Attunement.DividendAdd.Synforged",    // 6
                "Loom.Attunement.DividendAdd.Ramforged",    // 7
                "Loom.Attunement.DividendAdd.Sylestrial",   // 8
            };
            float const k_tierDef[9] = { 0.0f, 2.0f, 4.0f, 6.0f, 8.0f, 10.0f, 15.0f, 17.5f, 20.0f };
            for (uint8 t = 0; t < 9; ++t)
            {
                g_dividendTierAdd[t] = sConfigMgr->GetOption<float>(k_tierKey[t], k_tierDef[t]);
                if (g_dividendTierAdd[t] < 0.0f) g_dividendTierAdd[t] = 0.0f;
            }
        }
        if (g_tickMs < 5000) g_tickMs = 5000;
        LOG_INFO("module", "mod-loom: item attunement {} (flush {}ms; kill +{}/{}, quest +{}/{}, grey>={}; "
                 "dividend {:.0f}% single / {:.0f}% dual, class-proficiency gated, stats only).",
                 g_enabled ? "ENABLED" : "DISABLED", g_tickMs,
                 g_killEquipped, g_killBagged, g_questEquipped, g_questBagged,
                 g_killMinLevelDelta, g_dividendPctSingle, g_dividendPctDual);
        if (!g_enabled) return;
        // PER-CHARACTER table (re-key 2026-07-17; was `account_loom_attunement`). The shipped
        // migration mod_loom_attunement_rekey_character_characters.sql creates this AND fans the old
        // account-wide rows out to every character on the account; this CREATE only self-heals clean
        // installs. The legacy account table is intentionally left in place as the rollback path.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_loom_attunement` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`item_entry` INT UNSIGNED NOT NULL,"
            "`progress` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`forged_tier` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`guid`,`item_entry`), KEY `idx_guid` (`guid`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        // Self-heal the persisted-tier column on installs whose table predates it (CREATE IF NOT EXISTS
        // above won't add a column to an existing table). INFORMATION_SCHEMA-guarded so it is idempotent
        // and MySQL-8.4 safe (no MariaDB ADD COLUMN IF NOT EXISTS). Mirrors the shipped guarded ALTER in
        // mod_loom_attunement_tier_characters.sql.
        {
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
                    "AND TABLE_NAME = 'character_loom_attunement' AND COLUMN_NAME = 'forged_tier'"))
            {
                if (r->Fetch()[0].Get<uint64>() == 0)
                    CharacterDatabase.DirectExecute(
                        "ALTER TABLE `character_loom_attunement` "
                        "ADD COLUMN `forged_tier` TINYINT UNSIGNED NOT NULL DEFAULT 0");
            }
        }
        Loom::RegisterHandler(Loom::CS::REQUEST_ATTUNE_STATE,    OnState);
        Loom::RegisterHandler(Loom::CS::REQUEST_ATTUNE_ACTION,   OnAction);
        Loom::RegisterHandler(Loom::CS::REQUEST_ATTUNE_DIVIDEND, OnDividend);
    }

    // OnUpdate is now PURELY the DB-flush driver. Progress accrues event-driven via
    // the PlayerScript kill/quest hooks (AccrueAmount); the old per-player passive
    // tick loop was removed. The periodic flush of dirty account state stays here.
    void OnUpdate(uint32 diff) override
    {
        if (!g_enabled) return;
        _acc += diff;
        if (_acc < g_tickMs) return;
        _acc = 0;
        ++_tickCount;
        if (_tickCount % g_flushEveryTicks == 0)
            for (auto& kv : g_state)
                Flush(kv.first);
    }
private:
    uint32 _acc = 0;
    uint32 _tickCount = 0;
};

using namespace Acore::ChatCommands;

// GM test/support command: `.loom attune all [target]` -> fully attune every item the target's class
// can use. `.loom` is a shared root (LoomPerks + LoomPrestige also contribute subtables to it); the
// framework merges them. The handler MUST be static (or a free function): the ChatCommandTable takes a
// plain function pointer, so a non-static member is C3867 ("use '&' to create a pointer to member").
class LoomAttunementCommandScript : public CommandScript
{
public:
    LoomAttunementCommandScript() : CommandScript("LoomAttunementCommandScript") {}

    static bool HandleAttuneAll(ChatHandler* handler, char const* /*args*/)
    {
        Player* target = handler->getSelectedPlayerOrSelf();
        if (!target)
        {
            handler->SendSysMessage("|cffff4444[Attunement]|r No target player.");
            handler->SetSentErrorMessage(true);
            return false;
        }
        uint32 n = Loom::Attunement::GmAttuneAllForClass(target);
        handler->PSendSysMessage("|cff9966ff[Attunement]|r Fully attuned {} class-usable item(s) for {}.",
                                 n, target->GetName());
        return true;
    }

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable attuneTable =
        {
            { "all", HandleAttuneAll, SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable loomTable =
        {
            { "attune", attuneTable },
        };
        static ChatCommandTable commandTable =
        {
            { "loom", loomTable },
        };
        return commandTable;
    }
};

void AddSC_loom_attunement()
{
    new LoomAttunementPlayerScript();
    new LoomAttunementWorldScript();
    new LoomAttunementCommandScript();
}
