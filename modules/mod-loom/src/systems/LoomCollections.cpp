/*
 * mod-loom — LoomCollections.cpp
 *
 * Appearance Collections / transmog wardrobe (see LoomCollections.h).
 *
 *  - Catalog: built once (lazily) from the loaded item_template store, gated by
 *    IsTransmoggable (real wearable armor/weapons only), deduped by displayID
 *    with a deterministic representative (highest Quality, then lowest entry)
 *    and grouped by InventoryType. Served on CS 2000. `.wardrobe rebuild`
 *    (admin) rebuilds it after an item_template reload.
 *  - Collection: account-wide, `account_loom_appearances`, mirrored into a
 *    per-account in-memory set while online (no sync SELECTs on the world
 *    thread; writes are async INSERT IGNOREs). Acquire-to-collect via the item
 *    hooks + OnPlayerEquip catch-all + a silent login backfill scan covering
 *    bags AND bank. Served on CS 2001 with a count+FNV-1a delta check so an
 *    up-to-date client costs one "#" frame instead of a full snapshot.
 *  - Application: per equipment slot, `character_loom_transmog`. Validated by a
 *    server-authoritative slot<->InventoryType compatibility matrix, applied by
 *    overriding the player's visible-item entry (PLAYER_VISIBLE_ITEM_*_ENTRYID),
 *    reapplied on login + after every equip (OnPlayerAfterSetVisibleItemSlot).
 *    Served on CS 2002; the full per-slot state is pushed as a SS 2002 "*" body
 *    on login, after every successful set, and after answering any CS 2001.
 *
 * On 3.3.5 the client renders any displayID for the wearer's race/gender by
 * itself, so a transmog is just "show item E's display in slot S" — no
 * per-race/gender authoring is needed for items that already exist.
 */
#include "LoomCollections.h"
#include "LoomComm.h"
#include "Bag.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectGuid.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "Timer.h"
#include "UpdateData.h"
#include "UpdateFields.h"
#include "World.h"
#include "WorldPacket.h"
#include <algorithm>
#include <array>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace Acore::ChatCommands;

namespace
{
    struct Config
    {
        bool   enable      = true;
        bool   announce    = true;   // chat line when a new appearance is collected
        bool   strictClass = false;  // require same item class/subclass to transmog
        uint32 costCopper  = 0;      // gold cost per transmog (0 = free)
        uint32 maxPerCat   = 5000;   // safety cap on appearances streamed per category
        uint32 illusionCost = 500;   // Realm Coins to buy a weapon illusion (AD-16)

        void Load()
        {
            enable      = sConfigMgr->GetOption<bool>("Loom.Enable", true) &&
                          sConfigMgr->GetOption<bool>("Loom.Collections.Enable", true);
            announce    = sConfigMgr->GetOption<bool>("Loom.Collections.AnnounceNew", true);
            strictClass = sConfigMgr->GetOption<bool>("Loom.Collections.StrictArmorClass", false);
            costCopper  = sConfigMgr->GetOption<uint32>("Loom.Collections.CostCopper", 0);
            maxPerCat   = sConfigMgr->GetOption<uint32>("Loom.Collections.MaxPerCategory", 5000);
            illusionCost = sConfigMgr->GetOption<uint32>("Loom.Collections.IllusionCost", 500);
        }
    };
    Config g_cfg;

    // AD-16 illusion vendor: illusions are bought with the shared Realm currency
    // (Manastorm Coins, item 1297307) — the same faucet Manastorm grants and the
    // Emporium/Bazaar spend, counted via GetItemCount/DestroyItemCount.
    constexpr uint32 ITEM_REALM_COIN = 1297307;

    // Strict uint32 parse (G14): non-empty, digits only, no overflow. Unlike atoi,
    // malformed input never silently folds to 0.
    bool ParseU32Strict(std::string const& s, uint32& out)
    {
        if (s.empty() || s.size() > 10)
            return false;
        uint64 v = 0;
        for (char c : s)
        {
            if (c < '0' || c > '9')
                return false;
            v = v * 10 + uint64(c - '0');
        }
        if (v > 0xFFFFFFFFull)
            return false;
        out = uint32(v);
        return true;
    }

    // ── catalog (built once from the item template store) ─────────────────────
    struct CatItem { uint32 displayId; uint32 entry; uint8 quality; };

    std::unordered_map<uint32, std::vector<CatItem>> g_byCat;      // category -> items
    std::unordered_map<uint32, uint32>               g_dispToEntry; // displayID -> representative item entry
    bool g_catalogBuilt = false;

    // Per-character active transmog cache (slot -> displayID, 0 = none), so the
    // reapply-on-equip hook never hits the DB. Loaded on login, evicted on logout.
    std::unordered_map<uint32, std::array<uint32, EQUIPMENT_SLOT_END>> g_xmog;

    // ── illusions (AD-14: weapon visible-enchant glows) ───────────────────────
    // An "illusion" is the standard WotLK visible weapon-enchant subfield —
    // illusionId == SpellItemEnchantment.dbc id; the client renders the glow from
    // SpellItemEnchantment[id].ItemVisual -> ItemVisuals.dbc. No new entity, no new
    // DBC rows for the v1 set (all 37 ids already exist in the deployed DBC).
    //
    // Per-character applied-illusion cache (weapon slot -> enchant id, 0 = none),
    // mirrors g_xmog so the reapply-on-equip hook never hits the DB. Loaded on
    // login, evicted on logout.
    std::unordered_map<uint32, std::array<uint32, EQUIPMENT_SLOT_END>> g_illusion;

    // Per-account collected illusion set (RAM mirror of account_loom_illusions),
    // mirrors the appearance g_collected pattern: loaded once at login, every
    // apply-time ownership check is RAM-only. Erased at logout.
    std::unordered_map<uint32, std::unordered_set<uint32>> g_illusionsByAccount;

    // Static source-of-truth catalog (37 marquee ids §1.3). Drives unlockall's
    // grant loop and is the universe of grantable illusions. The matching client
    // grid lives in db/IllusionsDB.lua; a SQL mod_loom_illusions table is an
    // optional future data-drive hook, not consulted by v1.
    struct IllusionEntry { uint32 enchantId; char const* name; };
    constexpr IllusionEntry g_illusionCatalog[] =
    {
        {  803, "Fiery Weapon"                   },
        { 1894, "Icy Weapon"                     },
        { 1898, "Lifestealing"                   },
        { 1899, "Unholy Weapon"                  },
        { 1900, "Crusader"                       },
        { 2673, "Mongoose"                       },
        { 2674, "Spellsurge"                     },
        { 2675, "Battlemaster"                   },
        { 3225, "Executioner"                    },
        { 3239, "Icebreaker Weapon"              },
        { 3241, "Lifeward"                       },
        { 3251, "Giantslaying"                   },
        { 3273, "Deathfrost"                     },
        {  912, "Demonslaying"                   },
        {  249, "Beastslaying"                   },
        {  853, "Elemental Slayer"               },
        { 3247, "Righteous"                      },
        { 3322, "Frozen Rune Weapon"             },
        { 3364, "Empower Rune Weapon"            },
        { 3365, "Rune of Swordshattering"        },
        { 3366, "Rune of Lichbane"               },
        { 3367, "Rune of Spellshattering"        },
        { 3368, "Rune of the Fallen Crusader"    },
        { 3369, "Rune of Cinderglacier"          },
        { 3594, "Rune of Swordbreaking"          },
        { 3595, "Rune of Spellbreaking"          },
        { 3789, "Berserking"                     },
        { 3790, "Black Magic"                    },
        { 3847, "Rune of the Stoneskin Gargoyle" },
        { 3869, "Blade Ward"                     },
        { 3870, "Blood Draining"                 },
        { 3883, "Rune of the Nerubian Carapace"  },
        { 3341, "Rune of Razorice"               },
        { 3342, "Rune of Razorice II"            },
        { 3343, "Rune of Razorice III"           },
        { 3344, "Rune of Razorice IV"            },
        { 3370, "Rune of Razorice V"             },
    };

    // The three weapon slots an illusion can live on: MAINHAND(15), OFFHAND(16),
    // RANGED(17). Apply is rejected for any other slot.
    bool IsWeaponSlot(uint8 slot)
    {
        return slot == EQUIPMENT_SLOT_MAINHAND ||
               slot == EQUIPMENT_SLOT_OFFHAND ||
               slot == EQUIPMENT_SLOT_RANGED;
    }

    // True if the enchant id is one of the catalog (grantable) illusions. Guards
    // against a client asking to apply an arbitrary enchant id it never collected.
    bool IsCatalogIllusion(uint32 enchantId)
    {
        for (IllusionEntry const& e : g_illusionCatalog)
            if (e.enchantId == enchantId)
                return true;
        return false;
    }

    // InventoryType -> wardrobe category (== the client's categoryID). Ranged-right
    // (guns/crossbows/wands) and thrown fold into Ranged; robes fold into Chest
    // (§3b canon — the client rail has no robe tab, so cat 20 must never be
    // emitted or robes become unbrowsable). 0 = not a transmoggable slot.
    uint32 InvTypeToCategory(uint32 invType)
    {
        switch (invType)
        {
            case INVTYPE_HEAD:           return 1;
            case INVTYPE_SHOULDERS:      return 3;
            case INVTYPE_BODY:           return 4;   // shirt
            case INVTYPE_CHEST:          return 5;
            case INVTYPE_WAIST:          return 6;
            case INVTYPE_LEGS:           return 7;
            case INVTYPE_FEET:           return 8;
            case INVTYPE_WRISTS:         return 9;
            case INVTYPE_HANDS:          return 10;
            case INVTYPE_WEAPON:         return 13;  // one-hand
            case INVTYPE_SHIELD:         return 14;
            case INVTYPE_RANGED:         return 15;  // bows
            case INVTYPE_RANGEDRIGHT:    return 15;  // guns / crossbows / wands
            case INVTYPE_THROWN:         return 15;
            case INVTYPE_CLOAK:          return 16;
            case INVTYPE_2HWEAPON:       return 17;
            case INVTYPE_TABARD:         return 19;
            case INVTYPE_ROBE:           return 5;   // robes fold into Chest (§3b)
            case INVTYPE_WEAPONMAINHAND: return 21;
            case INVTYPE_WEAPONOFFHAND:  return 22;
            case INVTYPE_HOLDABLE:       return 23;  // held in off-hand
            default:                     return 0;
        }
    }

    // Wardrobe category -> equipment slot to transmog. 0xFF = invalid.
    uint8 CategoryToEquipSlot(uint32 cat)
    {
        switch (cat)
        {
            case 1:  return EQUIPMENT_SLOT_HEAD;
            case 3:  return EQUIPMENT_SLOT_SHOULDERS;
            case 4:  return EQUIPMENT_SLOT_BODY;     // shirt
            case 5:  return EQUIPMENT_SLOT_CHEST;
            case 20: return EQUIPMENT_SLOT_CHEST;    // legacy robe cat (clients send 5)
            case 6:  return EQUIPMENT_SLOT_WAIST;
            case 7:  return EQUIPMENT_SLOT_LEGS;
            case 8:  return EQUIPMENT_SLOT_FEET;
            case 9:  return EQUIPMENT_SLOT_WRISTS;
            case 10: return EQUIPMENT_SLOT_HANDS;
            case 16: return EQUIPMENT_SLOT_BACK;
            case 19: return EQUIPMENT_SLOT_TABARD;
            case 13: return EQUIPMENT_SLOT_MAINHAND;
            case 21: return EQUIPMENT_SLOT_MAINHAND;
            case 17: return EQUIPMENT_SLOT_MAINHAND;
            case 22: return EQUIPMENT_SLOT_OFFHAND;
            case 23: return EQUIPMENT_SLOT_OFFHAND;  // held in off-hand
            case 14: return EQUIPMENT_SLOT_OFFHAND;
            case 15: return EQUIPMENT_SLOT_RANGED;
            default: return 0xFF;
        }
    }

    // Slot <-> source-InventoryType compatibility matrix (contract §3c step 8,
    // AppearanceBuddy semantics verbatim). Server-authoritative and UNCONDITIONAL
    // (not config-gated) — closes the sword-on-head exploit (G1) and supplies the
    // real weapon rules (G2): MH={1H,2H,MH}, OH={1H,shield,2H,OH,holdable},
    // Ranged={bow,thrown,gun/xbow/wand}.
    bool InvTypeAllowedForSlot(uint8 slot, uint32 invType)
    {
        switch (slot)
        {
            case EQUIPMENT_SLOT_HEAD:      return invType == INVTYPE_HEAD;            // 1
            case EQUIPMENT_SLOT_SHOULDERS: return invType == INVTYPE_SHOULDERS;       // 3
            case EQUIPMENT_SLOT_BODY:      return invType == INVTYPE_BODY;            // 4
            case EQUIPMENT_SLOT_CHEST:     return invType == INVTYPE_CHEST ||         // 5
                                                  invType == INVTYPE_ROBE;            // 20
            case EQUIPMENT_SLOT_WAIST:     return invType == INVTYPE_WAIST;           // 6
            case EQUIPMENT_SLOT_LEGS:      return invType == INVTYPE_LEGS;            // 7
            case EQUIPMENT_SLOT_FEET:      return invType == INVTYPE_FEET;            // 8
            case EQUIPMENT_SLOT_WRISTS:    return invType == INVTYPE_WRISTS;          // 9
            case EQUIPMENT_SLOT_HANDS:     return invType == INVTYPE_HANDS;           // 10
            case EQUIPMENT_SLOT_BACK:      return invType == INVTYPE_CLOAK;           // 16
            case EQUIPMENT_SLOT_MAINHAND:  return invType == INVTYPE_WEAPON ||        // 13
                                                  invType == INVTYPE_2HWEAPON ||      // 17
                                                  invType == INVTYPE_WEAPONMAINHAND;  // 21
            case EQUIPMENT_SLOT_OFFHAND:   return invType == INVTYPE_WEAPON ||        // 13
                                                  invType == INVTYPE_SHIELD ||        // 14
                                                  invType == INVTYPE_2HWEAPON ||      // 17
                                                  invType == INVTYPE_WEAPONOFFHAND || // 22
                                                  invType == INVTYPE_HOLDABLE;        // 23
            case EQUIPMENT_SLOT_RANGED:    return invType == INVTYPE_RANGED ||        // 15
                                                  invType == INVTYPE_THROWN ||        // 25
                                                  invType == INVTYPE_RANGEDRIGHT;     // 26
            case EQUIPMENT_SLOT_TABARD:    return invType == INVTYPE_TABARD;          // 19
            default:                       return false;
        }
    }

    // ── catalog/collection gate (G4) ──────────────────────────────────────────
    // Case-insensitive prefix blacklist for Monster/test/deprecated junk rows.
    bool NameHasBlacklistedPrefix(std::string const& name)
    {
        static char const* const prefixes[] =
            { "Monster - ", "Deprecated", "[PH]", "[UNUSED]", "TEST ", "QA " };
        for (char const* p : prefixes)
        {
            size_t const len = std::strlen(p);
            if (name.size() < len)
                continue;
            bool match = true;
            for (size_t i = 0; i < len && match; ++i)
                match = std::tolower(uint8(name[i])) == std::tolower(uint8(p[i]));
            if (match)
                return true;
        }
        return false;
    }

    // Only real wearable armor/weapons enter the catalog AND the collection. The
    // InvTypeToCategory mapping already excludes the contract's banned inventory
    // types (0, neck, finger, trinket, bag, ammo, quiver, relic).
    bool IsTransmoggable(ItemTemplate const& t)
    {
        if (t.DisplayInfoID == 0)
            return false;
        if (t.Class != ITEM_CLASS_WEAPON && t.Class != ITEM_CLASS_ARMOR)
            return false;
        if (InvTypeToCategory(t.InventoryType) == 0)
            return false;
        return !NameHasBlacklistedPrefix(t.Name1);
    }

    void EnsureCatalog()
    {
        if (g_catalogBuilt)
            return;
        g_catalogBuilt = true;

        ItemTemplateContainer const* store = sObjectMgr->GetItemTemplateStore();
        if (!store)
            return;

        // Dedupe by displayID with a deterministic representative (G4): highest
        // Quality, then lowest entry — not "first store-iteration item wins".
        struct Rep { uint32 entry; uint8 quality; uint32 cat; };
        std::unordered_map<uint32, Rep> best; // displayID -> representative
        for (auto const& pair : *store)
        {
            ItemTemplate const& t = pair.second;
            if (!IsTransmoggable(t))
                continue;
            auto it = best.find(t.DisplayInfoID);
            if (it == best.end() ||
                uint8(t.Quality) > it->second.quality ||
                (uint8(t.Quality) == it->second.quality && pair.first < it->second.entry))
                best[t.DisplayInfoID] = { pair.first, uint8(t.Quality), InvTypeToCategory(t.InventoryType) };
        }

        for (auto const& kv : best)
        {
            g_dispToEntry[kv.first] = kv.second.entry;
            g_byCat[kv.second.cat].push_back({ kv.first, kv.second.entry, kv.second.quality });
        }

        for (auto& kv : g_byCat)
            std::sort(kv.second.begin(), kv.second.end(),
                      [](CatItem const& a, CatItem const& b) { return a.displayId < b.displayId; });

        uint32 total = 0;
        for (auto const& kv : g_byCat)
            total += uint32(kv.second.size());
        LOG_INFO("module", "mod-loom: Collections catalog built — {} appearances across {} categories.",
                 total, uint32(g_byCat.size()));
    }

    // ── schema self-heal ──────────────────────────────────────────────────────
    // Create both tables at module load if an existing characters DB never had the
    // module SQL applied (so the wardrobe can't silently sit at "0/0" because the
    // tables are missing). Idempotent, MySQL 8.4-safe (no MariaDB-only syntax), and
    // additive: a column-presence probe via INFORMATION_SCHEMA adds any column a
    // stale table is missing rather than dropping/recreating it.
    bool ColumnExists(char const* table, char const* column)
    {
        QueryResult r = CharacterDatabase.Query(
            "SELECT 1 FROM INFORMATION_SCHEMA.COLUMNS "
            "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '{}' AND COLUMN_NAME = '{}'",
            table, column);
        return r != nullptr;
    }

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
            "CREATE TABLE IF NOT EXISTS `character_loom_transmog` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`slot` TINYINT UNSIGNED NOT NULL,"
            "`display_id` INT UNSIGNED NOT NULL,"
            "PRIMARY KEY (`guid`, `slot`),"
            "KEY `idx_guid` (`guid`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // AD-14 illusions: per-character applied illusion per weapon slot.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_loom_illusion` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`slot` TINYINT UNSIGNED NOT NULL,"   // EQUIPMENT_SLOT_MAINHAND(15)/OFFHAND(16)/RANGED(17)
            "`enchant_id` INT UNSIGNED NOT NULL," // SpellItemEnchantment id; 0/no-row = none
            "PRIMARY KEY (`guid`, `slot`),"
            "KEY `idx_guid` (`guid`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // AD-14 illusions: account-wide collected illusion set.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_illusions` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`enchant_id` INT UNSIGNED NOT NULL," // SpellItemEnchantment id
            "`collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "PRIMARY KEY (`account`, `enchant_id`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // AD-15 saved OUTFITS: account-wide named transmog sets (so they roam across
        // every character on the account, unlike the old client-only SavedVariable).
        // payload is opaque to the server (the client encodes/decodes its per-slot
        // appearance+illusion data); the server only persists/lists/roams it.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_outfit` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`outfit_id` INT UNSIGNED NOT NULL,"
            "`name` VARCHAR(48) NOT NULL DEFAULT '',"
            "`payload` TEXT NOT NULL,"
            "PRIMARY KEY (`account`, `outfit_id`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // Heal stale tables that predate a column (additive ALTER only).
        if (!ColumnExists("account_loom_appearances", "collected_at"))
            CharacterDatabase.DirectExecute(
                "ALTER TABLE `account_loom_appearances` "
                "ADD COLUMN `collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP");
        if (!ColumnExists("character_loom_transmog", "display_id"))
            CharacterDatabase.DirectExecute(
                "ALTER TABLE `character_loom_transmog` "
                "ADD COLUMN `display_id` INT UNSIGNED NOT NULL DEFAULT 0");
        if (!ColumnExists("character_loom_illusion", "enchant_id"))
            CharacterDatabase.DirectExecute(
                "ALTER TABLE `character_loom_illusion` "
                "ADD COLUMN `enchant_id` INT UNSIGNED NOT NULL DEFAULT 0");
        if (!ColumnExists("account_loom_illusions", "collected_at"))
            CharacterDatabase.DirectExecute(
                "ALTER TABLE `account_loom_illusions` "
                "ADD COLUMN `collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP");

        LOG_INFO("module", "mod-loom: Collections schema verified (account_loom_appearances, "
                 "character_loom_transmog, character_loom_illusion, account_loom_illusions).");
    }

    // ── per-account in-memory collected set (G5/G13) ──────────────────────────
    // Loaded once per login, erased at logout (alongside g_xmog). Every ownership
    // and membership check while online hits RAM; DB writes are async fire-and-
    // forget INSERT IGNOREs. count + FNV-1a hash power the CS 2001 delta check.
    struct AccountCollection
    {
        std::unordered_set<uint32> ids;
        uint32 fnv        = 0;
        bool   fnvDirty   = true;
        uint32 lastSnapMs = 0; // getMSTime() of the last full '=' snapshot (anti-spam)
    };
    std::unordered_map<uint32, AccountCollection> g_collected; // account -> set

    AccountCollection& GetOrLoadCollected(uint32 account)
    {
        auto it = g_collected.find(account);
        if (it != g_collected.end())
            return it->second;
        AccountCollection& col = g_collected[account];
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT display_id FROM account_loom_appearances WHERE account = {}", account))
        {
            do { col.ids.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        }
        col.fnvDirty = true;
        return col;
    }

    // R2-3: the catalog-valid view of an account's collected set. Stale
    // account_loom_appearances rows (displayIDs no longer in g_dispToEntry, e.g.
    // items removed from item_template since they were collected) otherwise make
    // the panel show collected > total. Every count/hash/stream sent to the
    // client goes through this filter so the panel's numerator only counts ids
    // the catalog (the denominator) actually contains.
    //
    // We deliberately do NOT delete the stale DB rows: they may become valid
    // again when the anniversary/Ascension catalog lands in wave C, at which
    // point this filter transparently re-admits them.
    std::vector<uint32> ValidCollectedIds(AccountCollection const& col)
    {
        EnsureCatalog();
        std::vector<uint32> ids;
        ids.reserve(col.ids.size());
        for (uint32 id : col.ids)
            if (g_dispToEntry.find(id) != g_dispToEntry.end())
                ids.push_back(id);
        std::sort(ids.begin(), ids.end());
        return ids;
    }

    // FNV-1a 32-bit over the ASCII decimal displayIds in ascending order joined by
    // single spaces (no trailing space) — must match the client cache hash (§3b).
    // Recomputed lazily after any unlock (cheap even at unlockall sizes).
    // R2-3: hashed over the VALID-filtered set only — the client hashes the set it
    // was streamed, and the '=' snapshot is filtered, so hashing the raw set here
    // would permanently fail the delta check and force a snapshot per CS 2001.
    uint32 CollectionHash(AccountCollection& col)
    {
        if (!col.fnvDirty)
            return col.fnv;
        std::vector<uint32> ids = ValidCollectedIds(col);
        uint32 h = 0x811C9DC5u;                                       // FNV offset basis
        auto mix = [&h](char c) { h ^= uint8(c); h *= 0x01000193u; }; // FNV prime
        char buf[16];
        bool first = true;
        for (uint32 id : ids)
        {
            if (!first)
                mix(' ');
            first = false;
            int n = std::snprintf(buf, sizeof(buf), "%u", id);
            for (int i = 0; i < n; ++i)
                mix(buf[i]);
        }
        col.fnv = h;
        col.fnvDirty = false;
        return h;
    }

    // In-memory membership insert. Returns true if newly collected (the caller
    // owns the DB write + client push). Pre-login events (inventory-load equips
    // fire OnPlayerEquip BEFORE OnPlayerLogin loads the set) are skipped here —
    // the login backfill scan mops them up moments later.
    bool CollectInMemory(uint32 account, uint32 displayId)
    {
        if (displayId == 0)
            return false;
        auto it = g_collected.find(account);
        if (it == g_collected.end())
            return false;
        if (!it->second.ids.insert(displayId).second)
            return false;
        it->second.fnvDirty = true;
        return true;
    }

    // ── per-account collected illusion set (AD-14) ─────────────────────────────
    // Mirrors GetOrLoadCollected for appearances: one sync SELECT per login into a
    // RAM set so every apply-time ownership check is RAM-only; erased at logout.
    // v1 grant policy: a fresh account owns nothing until granted via `unlockall`
    // (§2.6) or future drop/quest hooks.
    std::unordered_set<uint32>& GetOrLoadIllusions(uint32 account)
    {
        auto it = g_illusionsByAccount.find(account);
        if (it != g_illusionsByAccount.end())
            return it->second;
        std::unordered_set<uint32>& set = g_illusionsByAccount[account];
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT enchant_id FROM account_loom_illusions WHERE account = {}", account))
        {
            do { set.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        }
        return set;
    }

    // Live single acquisition (loot / store / craft / quest reward / equip).
    void CollectFromItem(Player* player, Item* item)
    {
        if (!g_cfg.enable || !player || !item || !player->GetSession())
            return;
        ItemTemplate const* t = item->GetTemplate();
        if (!t || !IsTransmoggable(*t))
            return;
        uint32 account = player->GetSession()->GetAccountId();
        if (!CollectInMemory(account, t->DisplayInfoID))
            return;
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO account_loom_appearances (account, display_id) VALUES ({}, {})",
            account, t->DisplayInfoID);
        if (g_cfg.announce)
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff00ccff[Wardrobe]|r New appearance collected: |cffffffff{}|r.", t->Name1);
        // Incremental push (no '=' prefix) — the client merges it and fires APPEARANCE_COLLECTED.
        // R2-3: only push catalog-valid ids — between `.reload item_template` and
        // `.wardrobe rebuild` a new item can pass IsTransmoggable while its
        // displayID isn't in the (stale) catalog yet; pushing it would make the
        // panel count exceed the total. The DB row + RAM set keep it regardless;
        // the next post-rebuild '=' snapshot streams it.
        EnsureCatalog();
        if (g_dispToEntry.find(t->DisplayInfoID) != g_dispToEntry.end())
            Loom::Send(player, 2001, std::to_string(t->DisplayInfoID));
    }

    // Silent, batched backfill of everything the player currently holds: equipped
    // gear, backpack, equipped bags, and (G3) bank + bank bags. New displayIds are
    // deduped through the in-memory set, written as ONE batched multi-VALUES
    // INSERT IGNORE (async), and pushed as ONE merged incremental SS 2001.
    void ScanInventory(Player* player)
    {
        if (!player->GetSession())
            return;
        uint32 account = player->GetSession()->GetAccountId();
        std::vector<uint32> fresh;

        auto consider = [&](Item* it)
        {
            if (!it)
                return;
            ItemTemplate const* t = it->GetTemplate();
            if (!t || !IsTransmoggable(*t))
                return;
            if (CollectInMemory(account, t->DisplayInfoID))
                fresh.push_back(t->DisplayInfoID);
        };

        // equipped (0..18), equipped bag containers (19..22, skipped as non-armor),
        // and the backpack (23..38) all live under bag 255.
        for (uint8 s = EQUIPMENT_SLOT_START; s < INVENTORY_SLOT_ITEM_END; ++s)
            consider(player->GetItemByPos(INVENTORY_SLOT_BAG_0, s));

        // contents of each equipped bag
        for (uint8 b = INVENTORY_SLOT_BAG_START; b < INVENTORY_SLOT_BAG_END; ++b)
            if (Bag* bag = player->GetBagByPos(b))
                for (uint32 j = 0; j < bag->GetBagSize(); ++j)
                    consider(player->GetItemByPos(b, uint8(j)));

        // bank main slots (39..66)
        for (uint8 s = BANK_SLOT_ITEM_START; s < BANK_SLOT_ITEM_END; ++s)
            consider(player->GetItemByPos(INVENTORY_SLOT_BAG_0, s));

        // bank bags (67..73) + their contents. Keyring skipped (keys fail
        // IsTransmoggable anyway).
        for (uint8 b = BANK_SLOT_BAG_START; b < BANK_SLOT_BAG_END; ++b)
            if (Bag* bag = player->GetBagByPos(b))
                for (uint32 j = 0; j < bag->GetBagSize(); ++j)
                    consider(player->GetItemByPos(b, uint8(j)));

        if (fresh.empty())
            return;

        // R2-3: the SQL insert keeps EVERY fresh id, but the client merge push only
        // carries catalog-valid ones (same g_dispToEntry filter as the '=' snapshot)
        // so the panel count can never exceed the catalog total.
        EnsureCatalog();
        std::ostringstream sql, push;
        bool firstPush = true;
        sql << "INSERT IGNORE INTO account_loom_appearances (account, display_id) VALUES ";
        for (size_t i = 0; i < fresh.size(); ++i)
        {
            if (i)
                sql << ',';
            sql << '(' << account << ',' << fresh[i] << ')';
            if (g_dispToEntry.find(fresh[i]) != g_dispToEntry.end())
            {
                if (!firstPush)
                    push << ' ';
                firstPush = false;
                push << fresh[i];
            }
        }
        CharacterDatabase.Execute(sql.str());
        if (!firstPush) // at least one catalog-valid id to merge (no '=' prefix)
            Loom::Send(player, 2001, push.str());
    }

    // Sentinel display_id stored in character_loom_transmog to mean "this slot is
    // explicitly HIDDEN" (the empty-display look), as distinct from "no row" (=show
    // the real equipped item). 0xFFFFFFFF is never a valid ItemDisplayInfo id.
    constexpr uint32 XMOG_HIDDEN = 0xFFFFFFFFu;

    // Write the client-visible item entry for a slot. `entry == 0` blanks the slot
    // (HIDE). This is the SAME primitive the core itself uses in
    // Player::SetVisibleItemSlot (PlayerStorage.cpp:2934): SetUInt32Value dirties
    // the PUBLIC field so the next object-update ships the new/blank displayID to
    // every client in range — including the wearer. We deliberately do NOT touch the
    // paired *_ENCHANTMENT subfields (weapon-enchant illusions aren't modeled).
    void ApplyVisible(Player* player, uint8 slot, uint32 entry)
    {
        player->SetUInt32Value(PLAYER_VISIBLE_ITEM_1_ENTRYID + (slot * 2), entry);
    }

    // Mirror of ApplyVisible, but writes the slot's paired ODD field —
    // *_ENCHANTMENT (TWO_SHORT, PUBLIC; UpdateFields.h: ENTRYID even, _ENCHANTMENT
    // the next odd field, stride 2). The visible/permanent-slot enchant id goes in
    // the LOW short — that is the value the client reads to render the weapon glow
    // (SpellItemEnchantment.ItemVisual). enchantId == 0 clears the glow. We write
    // ONLY the low short (offset 0) — exactly the core's own primitive in
    // Player::SetVisibleItemSlot (PlayerStorage.cpp:2955) — so the HIGH short
    // (TEMP_ENCHANTMENT_SLOT visual: poisons, sharpening stones, shaman imbues)
    // is preserved instead of being wiped by a full uint32 write. Because the
    // field is PUBLIC it ships in the same values-update as the transmog entry,
    // so RefreshSelf needs no change to flush it.
    void ApplyIllusion(Player* player, uint8 slot, uint32 enchantId)
    {
        player->SetUInt16Value(PLAYER_VISIBLE_ITEM_1_ENCHANTMENT + (slot * 2),
                               0, uint16(enchantId));
    }

    // Force the wearer's own client to re-render the model immediately. A bare
    // SetUInt32Value reaches in-range observers on the next visibility pass, but the
    // self-client can lag a tick on 3.3.5; re-sending our own values-update makes the
    // transmog appear at once instead of "after I move/zone". Cheap (one packet).
    // Mirrors Object::SendUpdateToPlayer (Object.cpp:235) but with a VALUES block.
    void RefreshSelf(Player* player)
    {
        if (!player || !player->IsInWorld())
            return;
        UpdateData upd;
        WorldPacket packet;
        player->BuildValuesUpdateBlockForPlayer(&upd, player);
        if (upd.HasData())
        {
            upd.BuildPacket(packet);
            player->SendDirectMessage(&packet);
        }
    }

    // SS 2002 "*" transmog-state push (§3b, G8): the FULL per-slot override map,
    // "*<slot>:<appId>;..." — slot = EQUIPMENT_SLOT 0..18, appId = active displayId
    // or 4294967295 (hidden). Slots with no override are absent; a bare "*" means
    // "no transmogs". Sent on login (after LoadAndApplyTransmog), after EVERY
    // successful CS 2002, and immediately after answering any CS 2001.
    void PushTransmogState(Player* player)
    {
        if (!player || !player->GetSession())
            return;
        std::ostringstream ss;
        ss << '*';
        auto it = g_xmog.find(player->GetGUID().GetCounter());
        if (it != g_xmog.end())
            for (uint8 slot = 0; slot < EQUIPMENT_SLOT_END; ++slot)
                if (uint32 disp = it->second[slot])
                    ss << uint32(slot) << ':' << disp << ';';
        Loom::Send(player, 2002, ss.str());
    }

    // SS 2003 "*" illusion-state push (§2.5): the FULL per-weapon-slot map,
    // "*<slot>:<enchantId>;..." — slot = EQUIPMENT_SLOT (15/16/17), enchantId =
    // active SpellItemEnchantment id. Slots with no illusion are absent; a bare "*"
    // means "no illusions". Mirror of PushTransmogState on a distinct opcode (2003)
    // — never overloads the 2000-2002 collections channel. Sent on login (after
    // LoadAndApplyTransmog) and after every successful CS 2003.
    void PushIllusionState(Player* player)
    {
        if (!player || !player->GetSession())
            return;
        std::ostringstream ss;
        ss << '*';
        auto it = g_illusion.find(player->GetGUID().GetCounter());
        if (it != g_illusion.end())
            for (uint8 slot = 0; slot < EQUIPMENT_SLOT_END; ++slot)
                if (uint32 ench = it->second[slot])
                    ss << uint32(slot) << ':' << ench << ';';
        Loom::Send(player, 2003, ss.str());
    }

    void LoadAndApplyTransmog(Player* player)
    {
        EnsureCatalog();
        uint32 guidLow = player->GetGUID().GetCounter();
        auto& cache = g_xmog[guidLow];
        cache.fill(0);

        if (QueryResult r = CharacterDatabase.Query(
                "SELECT slot, display_id FROM character_loom_transmog WHERE guid = {}", guidLow))
        {
            do
            {
                Field* f = r->Fetch();
                uint8 slot = f[0].Get<uint8>();
                uint32 disp = f[1].Get<uint32>();
                if (slot < EQUIPMENT_SLOT_END)
                    cache[slot] = disp;
            } while (r->NextRow());
        }

        // AD-14: load applied illusions for this character into the RAM cache.
        auto& ilCache = g_illusion[guidLow];
        ilCache.fill(0);
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT slot, enchant_id FROM character_loom_illusion WHERE guid = {}", guidLow))
        {
            do
            {
                Field* f = r->Fetch();
                uint8 slot = f[0].Get<uint8>();
                uint32 ench = f[1].Get<uint32>();
                if (slot < EQUIPMENT_SLOT_END)
                    ilCache[slot] = ench;
            } while (r->NextRow());
        }

        bool any = false;
        for (uint8 slot = 0; slot < EQUIPMENT_SLOT_END; ++slot)
        {
            uint32 disp = cache[slot];
            if (!disp)
                continue;                                  // no override -> real item
            if (!player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot))
                continue;                                  // nothing equipped to override
            if (disp == XMOG_HIDDEN)                        // explicit HIDE
            {
                ApplyVisible(player, slot, 0);
                any = true;
                continue;
            }
            auto de = g_dispToEntry.find(disp);
            if (de != g_dispToEntry.end())
            {
                ApplyVisible(player, slot, de->second);
                any = true;
            }
        }

        // AD-14: reapply illusions on the weapon slots that have an item equipped.
        // Shares the single RefreshSelf at the tail so the ENTRYID + ENCHANTMENT
        // subfields ship in one values-update packet.
        for (uint8 slot = 0; slot < EQUIPMENT_SLOT_END; ++slot)
        {
            uint32 ench = ilCache[slot];
            if (!ench || !IsWeaponSlot(slot))
                continue;
            if (!player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot))
                continue;                                  // nothing equipped to glow
            ApplyIllusion(player, slot, ench);
            any = true;
        }

        if (any)
            RefreshSelf(player);
    }

    // ── CS handlers ───────────────────────────────────────────────────────────
    void HandleRequestCatalog(Player* player, std::string const& body)
    {
        if (!g_cfg.enable || !player)
            return;
        EnsureCatalog();

        // body is "<cat>" (legacy: whole category in one big reply) or "<cat>,<page>"
        // (paged: a small bounded reply). Paging keeps each reply to a few chunks so a
        // single dropped frame only loses one cheap page (the client re-requests it)
        // instead of bricking the whole category at "0 / 0".
        uint32 cat = uint32(atoi(body.c_str()));
        size_t comma = body.find(',');
        bool   paged = (comma != std::string::npos);
        uint32 page  = paged ? uint32(atoi(body.c_str() + comma + 1)) : 0;
        uint32 const CAT_PAGE = 200;

        auto it = g_byCat.find(cat);
        uint32 total = (it != g_byCat.end()) ? uint32(it->second.size()) : 0;
        if (g_cfg.maxPerCat && total > g_cfg.maxPerCat)
            total = g_cfg.maxPerCat;
        // TEMP DIAGNOSTIC (2026-07-03) — remove once the empty-wardrobe-catalog bug
        // is confirmed fixed. Pins down whether the request reaches here at all and
        // what total this specific category actually resolves to.
        LOG_INFO("module", "mod-loom: [WardrobeDiag] HandleRequestCatalog player={} body='{}' cat={} page={} paged={} total={} byCatSize={}",
                 player->GetName(), body, cat, page, paged, total, uint32(g_byCat.size()));

        std::ostringstream ss;
        if (paged)
        {
            ss << cat << ',' << page << ',' << total << '|';
            if (it != g_byCat.end())
            {
                uint32 start = page * CAT_PAGE;
                uint32 stop  = start + CAT_PAGE;
                if (stop > total) stop = total;
                for (uint32 i = start; i < stop; ++i)
                {
                    CatItem const& ci = it->second[i];
                    ss << ci.displayId << ',' << ci.entry << ',' << uint32(ci.quality) << ';';
                }
            }
        }
        else
        {
            ss << cat << '|';
            if (it != g_byCat.end())
            {
                uint32 n = 0;
                for (CatItem const& ci : it->second)
                {
                    if (g_cfg.maxPerCat && n >= g_cfg.maxPerCat)
                        break;
                    ss << ci.displayId << ',' << ci.entry << ',' << uint32(ci.quality) << ';';
                    ++n;
                }
            }
        }
        Loom::Send(player, 2000, ss.str());
    }

    void HandleRequestCollected(Player* player, std::string const& body)
    {
        if (!g_cfg.enable || !player || !player->GetSession())
            return;
        AccountCollection& col = GetOrLoadCollected(player->GetSession()->GetAccountId());

        // R2-3: everything the client sees (count compare, hash, snapshot) is the
        // catalog-valid subset — stale rows stay in col.ids/DB but never stream.
        std::vector<uint32> validIds = ValidCollectedIds(col);

        // Delta check (§3b, G13): body "<count>,<fnv32>" — count of the client's
        // cached set + FNV-1a %08x hash. Match -> "#" (client keeps its cache).
        // Mismatch, empty or malformed body -> full '=' snapshot.
        bool upToDate = false;
        size_t comma = body.find(',');
        if (comma != std::string::npos)
        {
            uint32 count = 0;
            std::string hex = body.substr(comma + 1);
            if (ParseU32Strict(body.substr(0, comma), count) &&
                !hex.empty() && hex.size() <= 8 &&
                hex.find_first_not_of("0123456789abcdefABCDEF") == std::string::npos)
            {
                uint32 fnv = uint32(strtoul(hex.c_str(), nullptr, 16));
                if (count == uint32(validIds.size()) && fnv == CollectionHash(col))
                    upToDate = true;
            }
        }

        if (upToDate)
            Loom::Send(player, 2001, "#");
        else
        {
            // Full-snapshot throttle: every mismatch costs a big chunked '=' push,
            // so CS 2001 spam re-asking within 2s of the last snapshot is silently
            // dropped — no snapshot, no '*' push (the client self-heals on its next
            // delta check). The matching '#' delta path above is never throttled.
            uint32 const nowMs = getMSTime();
            if (col.lastSnapMs && getMSTimeDiff(col.lastSnapMs, nowMs) < 2000)
                return;
            col.lastSnapMs = nowMs;

            // R2-3: stream the valid-filtered set (already sorted) — never stale ids.
            std::ostringstream ss;
            ss << '='; // snapshot — client resets its collected set then adds these
            for (uint32 id : validIds)
                ss << id << ' ';
            Loom::Send(player, 2001, ss.str());
        }
        PushTransmogState(player); // §3b: '*' push after answering any CS 2001
    }

    void HandleSetAppearance(Player* player, std::string const& body)
    {
        if (!g_cfg.enable || !player || !player->GetSession())
            return;
        EnsureCatalog();

        // 1. strict parse "<cat>,<appId>" (G14 — atoi silently folds junk to 0).
        uint32 cat = 0, appId = 0;
        size_t comma = body.find(',');
        bool catOk = ParseU32Strict(
            body.substr(0, comma == std::string::npos ? body.size() : comma), cat);

        auto fail = [&](char const* reason)
        {
            Loom::Send(player, 2002, std::to_string(cat) + ",0," + reason);
        };
        auto succeed = [&]()
        {
            // success echoes the applied appId (§3b), then pushes the full '*' state.
            Loom::Send(player, 2002,
                       std::to_string(cat) + ",1," + std::to_string(appId));
            PushTransmogState(player);
        };

        if (!catOk || comma == std::string::npos ||
            !ParseU32Strict(body.substr(comma + 1), appId))
        {
            fail("Malformed request");
            return;
        }

        // 2. category -> equip slot (legacy robe cat 20 still resolves to chest).
        uint8 slot = CategoryToEquipSlot(cat);
        if (slot == 0xFF)
        {
            fail("Invalid slot");
            return;
        }

        uint32 guidLow = player->GetGUID().GetCounter();
        auto& cache = g_xmog[guidLow];
        Item* equipped = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);

        // 3. RESTORE — drop the override row, re-show the real equipped item. No
        //    further checks (§3c step 3).
        if (appId == 0)
        {
            CharacterDatabase.Execute(
                "DELETE FROM character_loom_transmog WHERE guid = {} AND slot = {}", guidLow, uint32(slot));
            cache[slot] = 0;
            if (equipped)
            {
                ApplyVisible(player, slot, equipped->GetEntry());
                RefreshSelf(player);
            }
            succeed();
            return;
        }

        // 4. HIDE — blank the slot's visible item (the "no appearance" look).
        //    Always allowed (§3c step 4): no equipped/ownership/matrix checks
        //    (hiding reveals nothing). Persisted with the XMOG_HIDDEN sentinel so
        //    it survives relog + equip swaps.
        if (appId == XMOG_HIDDEN)
        {
            CharacterDatabase.Execute(
                "REPLACE INTO character_loom_transmog (guid, slot, display_id) VALUES ({}, {}, {})",
                guidLow, uint32(slot), XMOG_HIDDEN);
            cache[slot] = XMOG_HIDDEN;
            ApplyVisible(player, slot, 0);
            RefreshSelf(player);
            succeed();
            return;
        }

        // 5. an item must be equipped in the target slot to carry the appearance.
        if (!equipped)
        {
            fail("No item equipped in that slot");
            return;
        }

        // 6. ownership — per-account in-memory set (no sync SELECT, G5).
        AccountCollection& col = GetOrLoadCollected(player->GetSession()->GetAccountId());
        if (col.ids.find(appId) == col.ids.end())
        {
            fail("You have not collected this appearance");
            return;
        }

        // 7. catalog — resolve the representative source item.
        auto de = g_dispToEntry.find(appId);
        if (de == g_dispToEntry.end())
        {
            fail("Unknown appearance");
            return;
        }
        uint32 fakeEntry = de->second;

        // 8. compatibility matrix (G1/G2) — UNCONDITIONAL: the source item's
        //    InventoryType must be allowed in the target slot (no sword-on-head).
        ItemTemplate const* src = sObjectMgr->GetItemTemplate(fakeEntry);
        if (!src || !InvTypeAllowedForSlot(slot, src->InventoryType))
        {
            fail("That appearance cannot go in that slot");
            return;
        }

        if (g_cfg.strictClass)
        {
            ItemTemplate const* dst = equipped->GetTemplate();
            if (dst && (src->Class != dst->Class || src->SubClass != dst->SubClass))
            {
                fail("Appearance type does not match the equipped item");
                return;
            }
        }

        if (g_cfg.costCopper > 0)
        {
            if (!player->HasEnoughMoney(g_cfg.costCopper))
            {
                fail("You cannot afford this transmogrification");
                return;
            }
            player->ModifyMoney(-int32(g_cfg.costCopper));
        }

        // 9. persist + apply.
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_transmog (guid, slot, display_id) VALUES ({}, {}, {})",
            guidLow, uint32(slot), appId);
        cache[slot] = appId;
        ApplyVisible(player, slot, fakeEntry);
        RefreshSelf(player);
        succeed();
    }

    // CS 2003 (AD-14): apply / clear a weapon illusion. Body "<slot>,<enchantId>"
    //   <slot>      = EQUIPMENT_SLOT_MAINHAND(15)/OFFHAND(16)/RANGED(17)
    //   <enchantId> = SpellItemEnchantment id, or 0 to clear.
    // The WHO-owns-handler for opcode 2003; 2000-2002 stay owned by
    // !LoomShim/collections.lua and are never overloaded. On every exit path that
    // mutates state we push the full SS 2003 "*" map so the client mirror stays in
    // sync. Modeled on HandleSetAppearance.
    void HandleSetIllusion(Player* player, std::string const& body)
    {
        if (!g_cfg.enable || !player || !player->GetSession())
            return;

        // 1. strict-parse both fields (G14 — atoi silently folds junk to 0).
        uint32 slotU = 0, enchantId = 0;
        size_t comma = body.find(',');
        if (comma == std::string::npos ||
            !ParseU32Strict(body.substr(0, comma), slotU) ||
            !ParseU32Strict(body.substr(comma + 1), enchantId))
            return;                                        // malformed — silent drop

        // 2. validate slot is a weapon slot (check the full uint32 first so a value
        //    like 271 can't alias onto 15 via the uint8 narrowing).
        if (slotU > 0xFF || !IsWeaponSlot(uint8(slotU)))
            return;
        uint8 slot = uint8(slotU);

        // 2b. an item must be equipped in the target slot (a glow needs a weapon).
        if (!player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot))
            return;

        uint32 guidLow = player->GetGUID().GetCounter();
        auto& cache = g_illusion[guidLow];

        // 3. CLEAR — drop the row, blank the glow.
        if (enchantId == 0)
        {
            CharacterDatabase.Execute(
                "DELETE FROM character_loom_illusion WHERE guid = {} AND slot = {}",
                guidLow, uint32(slot));
            cache[slot] = 0;
            ApplyIllusion(player, slot, 0);
            RefreshSelf(player);
            PushIllusionState(player);
            return;
        }

        // 4. ownership — per-account in-memory set (no sync SELECT). Reject (no
        //    apply) any id the account has not collected, and any id outside the
        //    grantable catalog (defence in depth against arbitrary enchant ids).
        std::unordered_set<uint32>& owned = GetOrLoadIllusions(player->GetSession()->GetAccountId());
        if (!IsCatalogIllusion(enchantId) || owned.find(enchantId) == owned.end())
            return;

        // 5. persist + apply.
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_illusion (guid, slot, enchant_id) VALUES ({}, {}, {})",
            guidLow, uint32(slot), enchantId);
        cache[slot] = enchantId;
        ApplyIllusion(player, slot, enchantId);
        RefreshSelf(player);
        PushIllusionState(player);
    }

    // ── AD-16 illusion VENDOR (buy with Realm Coins) ─────────────────────────────
    // Add an illusion to the account-wide collected set (RAM + DB). Mirrors
    // CollectFromItem for appearances. Idempotent (INSERT IGNORE).
    void CollectIllusion(uint32 account, uint32 enchantId)
    {
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO account_loom_illusions (account, enchant_id) VALUES ({}, {})",
            account, enchantId);
        GetOrLoadIllusions(account).insert(enchantId);
    }

    // SS 2005 push: "<cost>|<id> <id> ...". The owned illusion set (space-separated
    // enchant ids) + the current buy price. Sent on login and after every purchase so
    // the client picker can mark owned vs locked and label the Buy action.
    void PushIllusionCollected(Player* player)
    {
        if (!player || !player->GetSession())
            return;
        std::unordered_set<uint32>& owned = GetOrLoadIllusions(player->GetSession()->GetAccountId());
        std::ostringstream ss;
        ss << g_cfg.illusionCost << '|';
        bool first = true;
        for (uint32 id : owned)
        {
            if (!first) ss << ' ';
            ss << id;
            first = false;
        }
        Loom::Send(player, 2005, ss.str());
    }

    // CS 2005: "<enchantId>" — buy one catalog illusion for Realm Coins. Rejects an
    // invalid/owned id or insufficient funds with "!<reason>" (the client toasts it).
    void HandleBuyIllusion(Player* player, std::string const& body)
    {
        if (!g_cfg.enable || !player || !player->GetSession())
            return;
        uint32 enchantId = 0;
        if (!ParseU32Strict(body, enchantId))
            return;
        if (!IsCatalogIllusion(enchantId))
        { Loom::Send(player, 2005, "!That illusion is not available."); return; }
        uint32 account = player->GetSession()->GetAccountId();
        std::unordered_set<uint32>& owned = GetOrLoadIllusions(account);
        if (owned.find(enchantId) != owned.end())
        { Loom::Send(player, 2005, "!You already own that illusion."); return; }
        // count bags+bank (inBankAlso=true) so the guard matches DestroyItemCount's reach —
        // a player with Coins in the bank isn't falsely told "Not enough".
        if (player->GetItemCount(ITEM_REALM_COIN, true) < g_cfg.illusionCost)
        { Loom::Send(player, 2005, "!Not enough Coins."); return; }
        player->DestroyItemCount(ITEM_REALM_COIN, g_cfg.illusionCost, true);
        CollectIllusion(account, enchantId);
        PushIllusionCollected(player);   // refreshed owned set = the success signal
    }

    // ── AD-15 saved OUTFITS (account-wide, roaming) ──────────────────────────────
    // The server persists/lists outfits so they roam across every character on the
    // account; the per-slot APPLY stays client-side (the client replays CS 2002 per
    // slot, which already works). payload is opaque to the server — encoded by the
    // client as its slot:appId;... data. Hard input sanitization (name strips
    // ,|;'"\ + control; payload restricted to [0-9:;]) makes the literal-quoted SQL
    // injection-proof without escaping.
    static constexpr uint32 OUTFIT_CAP = 50;   // per-account saved-outfit limit

    std::string SanitizeOutfitName(std::string const& s)
    {
        std::string out;
        for (char c : s)
        {
            if (c == ',' || c == '|' || c == ';' || c == '\'' || c == '"' || c == '\\' ||
                static_cast<unsigned char>(c) < ' ')
                continue;                       // strip framing / SQL-hazard / control chars
            out.push_back(c);
            if (out.size() >= 48)
                break;
        }
        return out;
    }

    std::string SanitizeOutfitPayload(std::string const& s)
    {
        std::string out;
        for (char c : s)
            if ((c >= '0' && c <= '9') || c == ':' || c == ';')   // strict: our slot:appId;... format
                out.push_back(c);
        return out;
    }

    void SendOutfits(Player* player)
    {
        if (!player || !player->GetSession())
            return;
        uint32 account = player->GetSession()->GetAccountId();
        // SS 2004: "<id>,<name>,<payload>|<id>,<name>,<payload>|..."  (empty = none)
        std::string body;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT outfit_id, name, payload FROM account_loom_outfit WHERE account = {} ORDER BY outfit_id",
                account))
            do {
                Field* f = r->Fetch();
                body += std::to_string(f[0].Get<uint32>()) + "," + f[1].Get<std::string>() + "," +
                        f[2].Get<std::string>() + "|";
            } while (r->NextRow());
        Loom::Send(player, 2004, body);
    }

    // CS 2004: "L" list · "S,<id>,<name>,<payload>" save (id 0 = new) · "D,<id>" delete.
    void HandleOutfits(Player* player, std::string const& body)
    {
        if (!g_cfg.enable || !player || !player->GetSession() || body.empty())
            return;
        uint32 account = player->GetSession()->GetAccountId();
        switch (body[0])
        {
            case 'L':
                SendOutfits(player);
                return;
            case 'D':
            {
                size_t c = body.find(',');
                uint32 id = 0;
                if (c == std::string::npos || !ParseU32Strict(body.substr(c + 1), id))
                    return;
                CharacterDatabase.Execute(
                    "DELETE FROM account_loom_outfit WHERE account = {} AND outfit_id = {}", account, id);
                SendOutfits(player);
                return;
            }
            case 'S':
            {
                // "S,<id>,<name>,<payload>" — payload (last field) is the only one that may hold ':'/';'.
                size_t c1 = body.find(',');
                size_t c2 = (c1 == std::string::npos) ? std::string::npos : body.find(',', c1 + 1);
                size_t c3 = (c2 == std::string::npos) ? std::string::npos : body.find(',', c2 + 1);
                if (c3 == std::string::npos)
                    return;                                   // malformed
                uint32 id = 0;
                if (!ParseU32Strict(body.substr(c1 + 1, c2 - c1 - 1), id))
                    return;
                std::string name    = SanitizeOutfitName(body.substr(c2 + 1, c3 - c2 - 1));
                std::string payload = SanitizeOutfitPayload(body.substr(c3 + 1));
                if (payload.empty())
                    return;                                   // an empty outfit is meaningless
                // An update (id>0) must target an EXISTING row; a phantom id (crafted client)
                // falls back to the new-outfit path so the cap can't be bypassed.
                if (id != 0)
                {
                    bool exists = false;
                    if (CharacterDatabase.Query(
                            "SELECT 1 FROM account_loom_outfit WHERE account = {} AND outfit_id = {}", account, id))
                        exists = true;
                    if (!exists)
                        id = 0;
                }
                if (id == 0)                                  // new — cap-gate + assign the next id
                {
                    if (QueryResult r = CharacterDatabase.Query(
                            "SELECT COUNT(*) FROM account_loom_outfit WHERE account = {}", account))
                        if (r->Fetch()[0].Get<uint32>() >= OUTFIT_CAP)
                            return;                           // cap reached
                    if (QueryResult r = CharacterDatabase.Query(
                            "SELECT COALESCE(MAX(outfit_id), 0) + 1 FROM account_loom_outfit WHERE account = {}",
                            account))
                        id = r->Fetch()[0].Get<uint32>();
                    if (!id)
                        id = 1;
                }
                CharacterDatabase.Execute(
                    "REPLACE INTO account_loom_outfit (account, outfit_id, name, payload) "
                    "VALUES ({}, {}, '{}', '{}')", account, id, name, payload);
                SendOutfits(player);
                return;
            }
            default:
                return;
        }
    }
}

namespace Loom
{
    namespace Collections
    {
        bool Enabled() { return g_cfg.enable; }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomCollectionsPlayerScript : public PlayerScript
{
public:
    LoomCollectionsPlayerScript() : PlayerScript("LoomCollectionsPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_cfg.enable || !player || !player->GetSession())
            return;
        GetOrLoadCollected(player->GetSession()->GetAccountId()); // one sync load per login
        GetOrLoadIllusions(player->GetSession()->GetAccountId()); // AD-14: illusion set
        LoadAndApplyTransmog(player);                             // loads + reapplies both
        PushTransmogState(player);  // §3b '*' push (1): login, after LoadAndApplyTransmog
        PushIllusionState(player);  // §2.5 '*' push: login illusion-state mirror
        PushIllusionCollected(player); // AD-16: push the owned illusion set + buy price
        SendOutfits(player);        // AD-15: push the account's saved outfits on login
        ScanInventory(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        g_xmog.erase(player->GetGUID().GetCounter());
        g_illusion.erase(player->GetGUID().GetCounter());
        if (player->GetSession())
        {
            g_collected.erase(player->GetSession()->GetAccountId());
            g_illusionsByAccount.erase(player->GetSession()->GetAccountId());
        }
    }

    // Re-apply our override after the core resets a slot's visible item (equip/unequip).
    // The core rewrites BOTH the entry and *_ENCHANTMENT subfields when a slot's
    // visible item changes, so the illusion reapply below is LOAD-BEARING: without
    // it the weapon glow vanishes on every swap (RISK §6.2).
    void OnPlayerAfterSetVisibleItemSlot(Player* player, uint8 slot, Item* item) override
    {
        if (!g_cfg.enable || !player || !item || slot >= EQUIPMENT_SLOT_END)
            return;
        uint32 guidLow = player->GetGUID().GetCounter();
        bool any = false;

        auto it = g_xmog.find(guidLow);
        if (it != g_xmog.end())
        {
            uint32 disp = it->second[slot];
            if (disp == XMOG_HIDDEN)                        // explicit HIDE
            {
                ApplyVisible(player, slot, 0);
                any = true;
            }
            else if (disp)
            {
                auto de = g_dispToEntry.find(disp);
                if (de != g_dispToEntry.end())
                {
                    ApplyVisible(player, slot, de->second);
                    any = true;
                }
            }
        }

        // AD-14: re-write the visible-enchant subfield the core just cleared.
        auto il = g_illusion.find(guidLow);
        if (il != g_illusion.end() && il->second[slot] && IsWeaponSlot(slot))
        {
            ApplyIllusion(player, slot, il->second[slot]);
            any = true;
        }

        // R2-9: flush to the wearer immediately — same tail call as
        // LoadAndApplyTransmog. Without it the re-equipped slot's override can
        // lag on the self-client until the next movement/zone values-update.
        if (any)
            RefreshSelf(player);
    }

    // ── acquire-to-collect hooks ──────────────────────────────────────────────
    void OnPlayerStoreNewItem(Player* player, Item* item, uint32 /*count*/) override { CollectFromItem(player, item); }
    void OnPlayerLootItem(Player* player, Item* item, uint32 /*count*/, ObjectGuid /*lootguid*/) override { CollectFromItem(player, item); }
    void OnPlayerCreateItem(Player* player, Item* item, uint32 /*count*/) override { CollectFromItem(player, item); }
    void OnPlayerQuestRewardItem(Player* player, Item* item, uint32 /*count*/) override { CollectFromItem(player, item); }

    // Mid-session catch-all (G3): trade/mail/AH acquisitions collect the moment
    // they're worn. Login-load equips fire before OnPlayerLogin loads the account
    // set and no-op in CollectInMemory; the login backfill covers them instead.
    void OnPlayerEquip(Player* player, Item* it, uint8 /*bag*/, uint8 /*slot*/, bool /*update*/) override
    {
        CollectFromItem(player, it);
    }
};

// ─────────────────────────────────────────────────────────────────────────────
class LoomCollectionsWorldScript : public WorldScript
{
public:
    LoomCollectionsWorldScript() : WorldScript("LoomCollectionsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_cfg.Load();
        Loom::RegisterHandler(2000, HandleRequestCatalog);
        Loom::RegisterHandler(2001, HandleRequestCollected);
        Loom::RegisterHandler(2002, HandleSetAppearance);
        Loom::RegisterHandler(2003, HandleSetIllusion);   // AD-14 illusions (single owner of CS 2003)
        Loom::RegisterHandler(2004, HandleOutfits);       // AD-15 saved outfits (list/save/delete)
        Loom::RegisterHandler(2005, HandleBuyIllusion);   // AD-16 illusion vendor (buy with Realm Coins)
        LOG_INFO("module", "mod-loom: Appearance Collections {} (cost {}c, strict-class {}).",
                 g_cfg.enable ? "ENABLED" : "DISABLED", g_cfg.costCopper, g_cfg.strictClass ? "on" : "off");
    }

    // Runs after the databases are connected — safe to touch CharacterDatabase here
    // (OnBeforeConfigLoad runs too early). Self-heals the two tables so an existing
    // realm DB that never had the module SQL applied still works out of the box.
    void OnStartup() override
    {
        if (g_cfg.enable)
            EnsureSchema();
    }
};

// ── player/GM commands: .wardrobe ────────────────────────────────────────────
namespace
{
    bool HandleWardrobeCount(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        EnsureCatalog();
        AccountCollection& col = GetOrLoadCollected(p->GetSession()->GetAccountId());
        // R2-3: count only ids still present in the catalog (g_dispToEntry) so
        // collected can never exceed total. Stale account_loom_appearances rows
        // are kept in the DB on purpose — they may become valid again when the
        // anniversary/Ascension catalog lands in wave C.
        uint32 valid = 0;
        for (uint32 id : col.ids)
            if (g_dispToEntry.find(id) != g_dispToEntry.end())
                ++valid;
        handler->PSendSysMessage("|cff00ccff[Wardrobe]|r You have collected |cffffffff{}|r of |cffffffff{}|r appearances.",
                                 valid, uint32(g_dispToEntry.size()));
        return true;
    }

    bool HandleWardrobeClear(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        uint32 guidLow = p->GetGUID().GetCounter();
        CharacterDatabase.Execute("DELETE FROM character_loom_transmog WHERE guid = {}", guidLow);
        auto& cache = g_xmog[guidLow];
        bool any = false;
        for (uint8 slot = 0; slot < EQUIPMENT_SLOT_END; ++slot)
        {
            if (cache[slot])
            {
                if (Item* it = p->GetItemByPos(INVENTORY_SLOT_BAG_0, slot))
                {
                    ApplyVisible(p, slot, it->GetEntry());
                    any = true;
                }
                cache[slot] = 0;
            }
        }
        if (any)
            RefreshSelf(p);
        PushTransmogState(p); // now an empty '*' — the client clears its rings/dots
        handler->PSendSysMessage("|cff00ccff[Wardrobe]|r All transmog appearances cleared.");
        return true;
    }

    bool HandleWardrobeCollectAll(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        EnsureCatalog();
        uint32 account = p->GetSession()->GetAccountId();
        AccountCollection& col = GetOrLoadCollected(account);
        CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
        for (auto const& kv : g_dispToEntry)
        {
            trans->Append("INSERT IGNORE INTO account_loom_appearances (account, display_id) VALUES ({}, {})",
                          account, kv.first);
            col.ids.insert(kv.first);
        }
        col.fnvDirty = true;   // refresh the delta hash alongside the in-memory set
        col.lastSnapMs = 0;    // explicit GM grant always pushes a fresh snapshot

        // AD-14 (§2.6): also grant every catalog illusion. There is no
        // item_template-style auto-build for enchant visuals, so the static
        // g_illusionCatalog[] is the grant source. Same transaction, same push.
        std::unordered_set<uint32>& illusions = GetOrLoadIllusions(account);
        for (IllusionEntry const& e : g_illusionCatalog)
        {
            trans->Append("INSERT IGNORE INTO account_loom_illusions (account, enchant_id) VALUES ({}, {})",
                          account, e.enchantId);
            illusions.insert(e.enchantId);
        }

        // grantall expansion: also unlock every COMPANION and TOY in the Emporium
        // catalog (the curated vanity universe — category 7 Companions / 6 Toys,
        // keyed by cosmetic_id == item entry) into the account ledgers
        // account_loom_companions / account_loom_toys, the SAME rows the Emporium
        // purchase path writes and the CoffingQuest_Vanity grid reads (LoomVanity).
        // We grant the LEDGER row (the collection unlock) — we deliberately do NOT
        // force the physical companion/toy bag items here (that needs bag room and
        // can half-fail); the vanity grid lights up from the ledger regardless.
        uint32 compGranted = 0, toyGranted = 0;
        auto grantCatalog = [&](uint8 category, char const* table, uint32& counter)
        {
            if (QueryResult r = WorldDatabase.Query(
                    "SELECT cosmetic_id FROM mod_loom_emporium_catalog WHERE category = {} "
                    "AND cosmetic_id <> 0", uint32(category)))
                do {
                    uint32 itemEntry = r->Fetch()[0].Get<uint32>();
                    // table is a compile-time literal (never client input) — safe to format.
                    trans->Append("INSERT IGNORE INTO {} (account, item_entry) VALUES ({}, {})",
                                  table, account, itemEntry);
                    ++counter;
                } while (r->NextRow());
        };
        grantCatalog(7, "account_loom_companions", compGranted);
        grantCatalog(6, "account_loom_toys",       toyGranted);

        CharacterDatabase.CommitTransaction(trans);

        // grantall expansion: learn every MOUNT (a spell that is an ability of the
        // SKILL_MOUNTS(777) skill line — the same classification LoomMounts grant-all
        // and the client GetCompanionInfo("MOUNT") use). learnSpell() fires the
        // COMPANION_LEARNED events the client mount grid listens on, and routes
        // through LoomMounts::OnPlayerLearnSpell which records each into the
        // account_loom_mounts ledger (so the mounts roam to every character).
        uint32 mountsLearned = 0;
        uint32 const storeSize = sSpellMgr->GetSpellInfoStoreSize();
        for (uint32 spellId = 1; spellId < storeSize; ++spellId)
        {
            SpellInfo const* spellInfo = sSpellMgr->GetSpellInfo(spellId);
            if (!spellInfo || !SpellMgr::IsSpellValid(spellInfo))
                continue;
            if (!spellInfo->IsAbilityOfSkillType(SKILL_MOUNTS))
                continue;
            if (p->HasSpell(spellId))
                continue;
            p->learnSpell(spellId);
            ++mountsLearned;
        }

        handler->PSendSysMessage(
            "|cff00ccff[Collections]|r Granted the full catalog to this account: "
            "{} appearances, {} illusions, {} companions, {} toys, {} new mounts.",
            uint32(g_dispToEntry.size()),
            uint32(sizeof(g_illusionCatalog) / sizeof(g_illusionCatalog[0])),
            compGranted, toyGranted, mountsLearned);
        HandleRequestCollected(p, ""); // push a fresh '=' snapshot (+ '*' state push)
        PushIllusionState(p);          // §2.6: push the granted illusion-state mirror
        PushIllusionCollected(p);      // AD-16: reflect the newly-owned illusion set in the picker
        return true;
    }

    // Rebuild the catalog without a restart (G6) — e.g. after `.reload item_template`.
    bool HandleWardrobeRebuild(ChatHandler* handler, char const* /*args*/)
    {
        g_byCat.clear();
        g_dispToEntry.clear();
        g_catalogBuilt = false;
        EnsureCatalog();
        // R2-3: CollectionHash now covers the catalog-VALID subset, so a rebuilt
        // catalog (changed g_dispToEntry membership) invalidates every cached fnv.
        for (auto& kv : g_collected)
            kv.second.fnvDirty = true;
        handler->PSendSysMessage("|cff00ccff[Wardrobe]|r Catalog rebuilt: |cffffffff{}|r appearances across |cffffffff{}|r categories.",
                                 uint32(g_dispToEntry.size()), uint32(g_byCat.size()));
        return true;
    }
}

class LoomCollectionsCommandScript : public CommandScript
{
public:
    LoomCollectionsCommandScript() : CommandScript("LoomCollectionsCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable collectionsTable =
        {
            { "",           HandleWardrobeCount,      SEC_PLAYER,        Console::No  },
            { "count",      HandleWardrobeCount,      SEC_PLAYER,        Console::No  },
            { "clear",      HandleWardrobeClear,      SEC_PLAYER,        Console::No  },
            { "grantall",   HandleWardrobeCollectAll, SEC_GAMEMASTER,    Console::No  }, // unlock every collection account-wide
            { "collectall", HandleWardrobeCollectAll, SEC_GAMEMASTER,    Console::No  }, // alias of grantall
            { "unlockall",  HandleWardrobeCollectAll, SEC_GAMEMASTER,    Console::No  }, // legacy alias of grantall
            { "rebuild",    HandleWardrobeRebuild,    SEC_ADMINISTRATOR, Console::Yes }, // no player needed
        };
        static ChatCommandTable commandTable =
        {
            { "collections", collectionsTable },
            { "wardrobe",    collectionsTable }, // legacy alias of .collections
        };
        return commandTable;
    }
};

void AddSC_loom_collections()
{
    new LoomCollectionsPlayerScript();
    new LoomCollectionsWorldScript();
    new LoomCollectionsCommandScript();
}
