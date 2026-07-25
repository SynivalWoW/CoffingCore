/*
 * mod-loom — LoomAdvancement.cpp   (see LoomAdvancement.h)
 *
 * Character Advancement backend for the !LoomAscensionShim grid client. Owns the
 * catalog stream, per-character known ranks (+locked flags), the AE/TE currency
 * (items 1278048 / 1278049, flagged as 3.3.5a currency tokens so they live in the
 * character-sheet Currency tab — CurrencyTypes 901 / 902 — not the bags) granted
 * per level, learn/unlearn/lock/apply-build reconciliation, and online inspect.
 *
 * IG-6: AE/TE are TRUE CURRENCIES. 3.3.5a has no ModifyCurrency(currencyId, n)
 * API (that is Cataclysm+); a WotLK currency IS an item whose BagFamily carries
 * BAG_FAMILY_MASK_CURRENCY_TOKENS (0x2000), routed by PlayerStorage to the hidden
 * currency slots (118-150) and shown in the Currency tab. So grant/spend/refund
 * still go through AddItem / DestroyItemCount / GetItemCount on the two item ids
 * (the precision is 1:1 — a raw count, no 100x scaling). Login reveals both at 0
 * via Player::AddKnownCurrency() and one-time-migrates any pre-IG-6 bag stacks.
 *
 * Wire formats (must match !LoomAscensionShim/advancement.lua exactly):
 *   SS 2100 SEND_ADV_CATALOG       ONE logical message of newline-separated kind
 *                                  lines, payload at sub(3):
 *                                    "C|<id>,<name>,<icon>;..."
 *                                    "Q|<id>,<name>,<r>,<g>,<b>,<limit>;..."
 *                                    "E|<entry>,<name>,<cat>,<qual>,<row>,<col>,
 *                                       <maxRank>,<ae>,<te>,<cp>,<isTalent>,
 *                                       <spell>[,<spell>...];..."
 *                                  E lines before L lines; no links table exists,
 *                                  so no L lines are sent (client degrades fine).
 *   SS 2101 SEND_ADV_KNOWN         "<ae>,<te>,<cp>|<entry>:<rank>:<locked>;..."
 *                                  (the '|' is mandatory even with an empty list)
 *   SS 2102 SEND_ADV_ACTION_RESULT "<entry>,<1|0>,<reason>" — exactly ONE per
 *                                  2102/2103/2104 request and ONE per 2106 batch;
 *                                  the client ignores the body and re-pulls 2101.
 *   SS 2105 SEND_ADV_INSPECT       "<guidLow>,<ae>,<te>,<cp>|<entry>:<rank>:<locked>;..."
 *                                  on success; "0,ERR" on failure.
 */
#include "LoomAdvancement.h"
#include "LoomComm.h"
#include "Bag.h"
#include "CharacterCache.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "DBCStores.h"
#include "Item.h"
#include "Log.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellMgr.h"
#include "World.h"
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
    bool   g_enabled      = true;
    // Per-category cap on entries streamed in any single SS 2100 message.
    // 0 = unlimited (serve every entry of the requested category). The boot
    // "header" request (empty body) also honors this as a global cap on the E
    // set it ships alongside the C|/Q| lines so a first-paint of the selector
    // is cheap; the grid then pulls each category in full on demand. The full
    // FULL-Ascension catalog is ~12k entries across ~93 categories (largest
    // single category ~2.6k), so the default is unlimited (0) and the FULL
    // catalog is reachable category-by-category.
    uint32 g_catalogLimit = 0;
    uint32 g_aePerLevel   = 10;
    uint32 g_tePerLevel   = 2;

    // AE/TE currency-token items (mod_loom_items_world.sql flips BagFamily=8192
    // so they show in the Currency tab, not the bags). The bundled Ascension UI
    // still reads them via GetItemCount(); ids are fixed by the client + the
    // CurrencyTypes.dbc rows (901/902 -> these ItemIds), do not renumber.
    constexpr uint32 ITEM_ABILITY_ESSENCE = 1278048;
    constexpr uint32 ITEM_TALENT_ESSENCE  = 1278049;

    // ── catalog (world.mod_loom_advancement_*), loaded lazily ────────────────
    struct AdvEntry
    {
        uint32      entryId  = 0;
        std::string name;
        uint32      category = 0;
        uint8       quality  = 0;
        int32       row      = 0;
        int32       col      = 0;
        uint8       maxRank  = 1;
        uint32      aeCost   = 0;
        uint32      teCost   = 0;
        uint32      cpCost   = 0;
        uint8       isTalent = 0;
        std::string className;            // Ascension class-organized UI: node's class (Mage, RebornRogue, ...)
        std::map<uint8, uint32> spells;   // rank -> spell_id (ascending)
    };
    struct AdvQuality { std::string name; float r = 1.f, g = 1.f, b = 1.f; uint32 limit = 0; };
    struct AdvCategory { std::string name; std::string icon; };

    std::unordered_map<uint32, AdvEntry> g_entries;
    std::vector<uint32>                  g_entryOrder;   // entry ids sorted ascending
    std::map<uint32, std::vector<uint32>> g_byCategory;  // category -> entry ids (ascending)
    std::map<uint32, AdvQuality>         g_qualities;
    std::map<uint32, AdvCategory>        g_categories;
    bool                                 g_catalogLoaded = false;

    // Boot/header SS 2100 body: C|/Q| lines + a (g_catalogLimit-capped) E set so
    // the selector paints immediately. Built once, invalidated on config reload.
    std::string g_catalogBody;
    bool        g_catalogSerialized = false;

    // Per-category SS 2100 bodies: E| lines ONLY (no C|/Q|), every entry of that
    // category (capped at g_catalogLimit; 0 = unlimited). Lazily serialized and
    // cached; a config reload that changes the cap clears the lot.
    std::unordered_map<uint32, std::string> g_categoryBody;

    // ── per-character live state (loaded on login) ───────────────────────────
    struct Known { uint8 rank = 0; bool locked = false; };
    std::unordered_map<uint32, std::unordered_map<uint32, Known>> g_known;   // guid -> entry -> known

    // ── helpers ───────────────────────────────────────────────────────────────
    uint32 ToUInt(std::string const& s)
    {
        return uint32(strtoul(s.c_str(), nullptr, 10));
    }

    void Sanitize(std::string& s)
    {
        // protect the wire framing: bodies are split on , ; | tabs and newlines
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    std::string Flt(float v)
    {
        char buf[32];
        snprintf(buf, sizeof(buf), "%.3f", v);
        return std::string(buf);
    }

    // ── catalog load ──────────────────────────────────────────────────────────
    void EnsureCatalog()
    {
        if (g_catalogLoaded)
            return;
        g_catalogLoaded = true;   // attempt once; empty tables simply yield an empty grid
        g_entries.clear();
        g_entryOrder.clear();
        g_byCategory.clear();
        g_qualities.clear();
        g_categories.clear();

        if (QueryResult r = WorldDatabase.Query(
                "SELECT category_id, name, icon FROM mod_loom_advancement_categories ORDER BY category_id"))
        {
            do
            {
                Field* f = r->Fetch();
                AdvCategory c;
                c.name = f[1].Get<std::string>();
                c.icon = f[2].Get<std::string>();
                g_categories[f[0].Get<uint32>()] = c;
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT quality_id, name, r, g, b, quality_limit FROM mod_loom_advancement_qualities ORDER BY quality_id"))
        {
            do
            {
                Field* f = r->Fetch();
                AdvQuality q;
                q.name  = f[1].Get<std::string>();
                q.r     = f[2].Get<float>();
                q.g     = f[3].Get<float>();
                q.b     = f[4].Get<float>();
                q.limit = f[5].Get<uint32>();
                g_qualities[f[0].Get<uint8>()] = q;
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT entry_id, name, category, quality, `row`, `col`, max_rank, ae_cost, te_cost, "
                "class_point_cost, is_talent, `class` FROM mod_loom_advancement_entries ORDER BY entry_id"))
        {
            do
            {
                Field* f = r->Fetch();
                AdvEntry e;
                e.entryId  = f[0].Get<uint32>();
                e.name     = f[1].Get<std::string>();
                e.category = f[2].Get<uint32>();
                e.quality  = f[3].Get<uint8>();
                e.row      = f[4].Get<int32>();
                e.col      = f[5].Get<int32>();
                e.maxRank  = std::max<uint8>(1, f[6].Get<uint8>());
                e.aeCost   = f[7].Get<uint32>();
                e.teCost   = f[8].Get<uint32>();
                e.cpCost   = f[9].Get<uint32>();
                e.isTalent = f[10].Get<uint8>() ? 1 : 0;
                e.className = f[11].Get<std::string>();
                g_entryOrder.push_back(e.entryId);
                g_entries[e.entryId] = std::move(e);
            } while (r->NextRow());
        }

        // Per-category index (entry_id ascending, mirroring g_entryOrder) so the
        // per-category serve path streams every entry of a category without a
        // full-catalog rescan.
        for (uint32 id : g_entryOrder)
            g_byCategory[g_entries[id].category].push_back(id);

        uint32 spellRows = 0;
        if (QueryResult r = WorldDatabase.Query(
                "SELECT entry_id, `rank`, spell_id FROM mod_loom_advancement_entry_spells ORDER BY entry_id, `rank`"))
        {
            do
            {
                Field* f = r->Fetch();
                auto it = g_entries.find(f[0].Get<uint32>());
                if (it != g_entries.end())
                {
                    it->second.spells[f[1].Get<uint8>()] = f[2].Get<uint32>();
                    ++spellRows;
                }
            } while (r->NextRow());
        }

        LOG_INFO("module", "mod-loom: advancement catalog loaded ({} entries, {} spell rows, {} categories, {} qualities).",
                 uint32(g_entries.size()), spellRows, uint32(g_categories.size()), uint32(g_qualities.size()));
    }

    // ── catalog serialization (cached; rebuilt on config reload) ──────────────
    // Serialize one entry as a wire E-record (no leading "E|", no trailing ';').
    std::string SerializeEntry(AdvEntry const& e)
    {
        std::string name = e.name;
        Sanitize(name);
        std::string rec = std::to_string(e.entryId) + "," + name + "," + std::to_string(e.category) + "," +
                          std::to_string(uint32(e.quality)) + "," + std::to_string(e.row) + "," +
                          std::to_string(e.col) + "," + std::to_string(uint32(e.maxRank)) + "," +
                          std::to_string(e.aeCost) + "," + std::to_string(e.teCost) + "," +
                          std::to_string(e.cpCost) + "," + (e.isTalent ? "1" : "0");
        // Ascension class-organized UI: node's class as field 12 (the client shim reads it to build the
        // per-class tabs + GetTalentsByClass/GetSpellsByClass). Single-word class names, but sanitize anyway.
        {
            std::string cls = e.className;
            Sanitize(cls);
            rec += "," + cls;
        }
        // Node name/icon are resolved CLIENT-SIDE from Spells[1] against the
        // deployed (merged) Spell.dbc — the server only needs to ship the spell
        // ids. Emit every rank's spell id (ascending) so the client can label and
        // grant each rank.
        for (auto const& sp : e.spells)
            rec += "," + std::to_string(sp.second);
        return rec;
    }

    // Boot header E-set bound. The header is ONE logical SS 2100 message and the
    // client purges a partial reassembly 15s after its first chunk; at ~160
    // frames/s drain (8 frames / 50ms) that window holds ~2400 chunks ≈ ~430k
    // bytes. Streaming the whole ~12k-entry catalog in the header (~720k) would
    // overrun that and never reassemble, so the header is bounded to a cheap
    // first-paint regardless of the per-category cap. Per-category serves are NOT
    // bounded by this (each category is its own message; the largest is ~2.6k
    // entries ≈ ~880 chunks, comfortably inside the window).
    constexpr uint32 kHeaderEntryCap = 1500;

    // Pack a list of entry ids into "E|<rec>;<rec>;..." lines (~30 records/line),
    // honoring a cap (0 = unlimited). Appends to `out`. Returns count served.
    uint32 PackEntries(std::string& out, std::vector<uint32> const& ids, uint32 cap)
    {
        uint32 served = 0;
        uint32 inLine = 0;
        std::string line;
        for (uint32 id : ids)
        {
            if (cap && served >= cap)
                break;
            auto it = g_entries.find(id);
            if (it == g_entries.end())
                continue;
            if (line.empty())
                line = "E|";
            line += SerializeEntry(it->second) + ";";
            ++served;
            if (++inLine >= 30)
            {
                out += line;
                out += '\n';
                line.clear();
                inLine = 0;
            }
        }
        if (!line.empty())
        {
            out += line;
            out += '\n';
        }
        return served;
    }

    // Boot/header body: C|/Q| lines + a (capped) E set so the category selector
    // paints on first request. The grid then pulls each category in full via the
    // per-category path; an unlimited cap (0) here also ships the whole catalog,
    // but the per-category path is the intended bulk transport.
    std::string const& CatalogBody()
    {
        EnsureCatalog();
        if (g_catalogSerialized)
            return g_catalogBody;
        g_catalogSerialized = true;
        g_catalogBody.clear();

        // C line — all categories.
        std::string line = "C|";
        for (auto const& kv : g_categories)
        {
            std::string name = kv.second.name;
            std::string icon = kv.second.icon;
            Sanitize(name);
            Sanitize(icon);
            line += std::to_string(kv.first) + "," + name + "," + icon + ";";
        }
        g_catalogBody += line;
        g_catalogBody += '\n';

        // Q line — all qualities.
        line = "Q|";
        for (auto const& kv : g_qualities)
        {
            std::string name = kv.second.name;
            Sanitize(name);
            line += std::to_string(kv.first) + "," + name + "," + Flt(kv.second.r) + "," +
                    Flt(kv.second.g) + "," + Flt(kv.second.b) + "," +
                    std::to_string(kv.second.limit) + ";";
        }
        g_catalogBody += line;
        g_catalogBody += '\n';

        // E lines — first N entries by entry_id, bounded to a cheap first-paint so
        // the header reassembles inside the 15s window. The per-category path
        // delivers each category in full afterward. No links table exists, so no L
        // lines are sent.
        uint32 headerCap = kHeaderEntryCap;
        if (g_catalogLimit && g_catalogLimit < headerCap)
            headerCap = g_catalogLimit;   // respect an explicit (smaller) admin throttle
        uint32 served = PackEntries(g_catalogBody, g_entryOrder, headerCap);

        LOG_INFO("module", "mod-loom: advancement header serialized ({} of {} entries, {} categories, {} bytes; header cap {}).",
                 served, uint32(g_entryOrder.size()), uint32(g_categories.size()),
                 uint32(g_catalogBody.size()), headerCap);
        return g_catalogBody;
    }

    // Per-category body: E| lines ONLY (additive on the client — no C|/Q| reset),
    // every entry of `cat` (capped at g_catalogLimit; 0 = unlimited). Cached.
    std::string const& CategoryBody(uint32 cat)
    {
        EnsureCatalog();
        auto cit = g_categoryBody.find(cat);
        if (cit != g_categoryBody.end())
            return cit->second;

        std::string& body = g_categoryBody[cat];
        auto bit = g_byCategory.find(cat);
        if (bit != g_byCategory.end())
        {
            uint32 served = PackEntries(body, bit->second, g_catalogLimit);
            LOG_INFO("module", "mod-loom: advancement category {} serialized ({} of {} entries, {} bytes; cap {}).",
                     cat, served, uint32(bit->second.size()), uint32(body.size()), g_catalogLimit);
        }
        return body;
    }

    // ── persistence ────────────────────────────────────────────────────────────
    void LoadCharacter(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        auto& kmap = g_known[guid];
        kmap.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT entry_id, `rank`, locked FROM character_loom_advancement WHERE guid = {}", guid))
        {
            do
            {
                Field* f = r->Fetch();
                Known k;
                k.rank   = f[1].Get<uint8>();
                k.locked = f[2].Get<uint8>() != 0;
                kmap[f[0].Get<uint32>()] = k;
            } while (r->NextRow());
        }
    }

    void EnsureKnownLoaded(Player* player)
    {
        if (g_known.find(player->GetGUID().GetCounter()) == g_known.end())
            LoadCharacter(player);
    }

    void SaveKnown(uint32 guid, uint32 entryId, Known const& k)
    {
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_advancement (guid, entry_id, `rank`, locked) VALUES ({}, {}, {}, {})",
            guid, entryId, uint32(k.rank), k.locked ? 1 : 0);
    }

    void DeleteKnown(uint32 guid, uint32 entryId)
    {
        CharacterDatabase.Execute(
            "DELETE FROM character_loom_advancement WHERE guid = {} AND entry_id = {}", guid, entryId);
    }

    // ── essence level grants (backfill + per level-up) ─────────────────────────
    // granted_level = highest level already paid out. A level DROP (prestige run
    // reset) lowers it so the climb back up pays out again.
    void GrantEssence(Player* player)
    {
        uint32 guid  = player->GetGUID().GetCounter();
        uint32 level = player->GetLevel();

        uint32 granted = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT granted_level FROM character_loom_advancement_state WHERE guid = {}", guid))
            granted = r->Fetch()[0].Get<uint32>();
        else
            CharacterDatabase.Execute(
                "INSERT IGNORE INTO character_loom_advancement_state (guid, granted_level) VALUES ({}, 0)", guid);

        if (level > granted)
        {
            uint32 diff    = level - granted;
            uint32 aeCount = diff * g_aePerLevel;
            uint32 teCount = diff * g_tePerLevel;
            // Both grants must fit or we leave granted_level untouched so the
            // payout retries on the next login/level-up.
            ItemPosCountVec dest;
            if (aeCount && player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, ITEM_ABILITY_ESSENCE, aeCount) != EQUIP_ERR_OK)
                return;
            dest.clear();
            if (teCount && player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, ITEM_TALENT_ESSENCE, teCount) != EQUIP_ERR_OK)
                return;
            bool okAe = !aeCount || player->AddItem(ITEM_ABILITY_ESSENCE, aeCount);
            bool okTe = !teCount || player->AddItem(ITEM_TALENT_ESSENCE, teCount);
            if (okAe && okTe)
                CharacterDatabase.Execute(
                    "UPDATE character_loom_advancement_state SET granted_level = {} WHERE guid = {}", level, guid);
        }
        else if (level < granted)
            CharacterDatabase.Execute(
                "UPDATE character_loom_advancement_state SET granted_level = {} WHERE guid = {}", level, guid);
    }

    // ── currency init + one-time bag→currency migration (IG-6) ─────────────────
    // Currencies must appear in the tab even at 0: AddKnownCurrency sets the
    // KNOWN bit (CurrencyTypes.dbc keys the lookup by ItemId, so we pass the item
    // ids). Migration: any AE/TE the player still holds in a real bag slot (pre-
    // IG-6, before BagFamily flipped them to tokens) is re-homed into the currency
    // slots — GetItemCount spans every slot, so we destroy the lot and re-add it;
    // because the items are now currency tokens, AddItem routes the restock into
    // the hidden currency slots (118-150) instead of the bags.
    void MigrateOneEssence(Player* player, uint32 itemId)
    {
        uint32 have = player->GetItemCount(itemId, false);   // false = exclude bank
        if (!have)
            return;
        // Only re-home if a stack is actually sitting in a NON-currency slot;
        // otherwise this is a no-op and we avoid churning the token slots.
        bool inBag = false;
        for (uint8 i = INVENTORY_SLOT_ITEM_START; i < INVENTORY_SLOT_ITEM_END && !inBag; ++i)
            if (Item* it = player->GetItemByPos(INVENTORY_SLOT_BAG_0, i))
                if (it->GetEntry() == itemId)
                    inBag = true;
        for (uint8 bag = INVENTORY_SLOT_BAG_START; bag < INVENTORY_SLOT_BAG_END && !inBag; ++bag)
            if (Bag* pBag = player->GetBagByPos(bag))
                for (uint32 j = 0; j < pBag->GetBagSize() && !inBag; ++j)
                    if (Item* it = pBag->GetItemByPos(j))
                        if (it->GetEntry() == itemId)
                            inBag = true;
        if (!inBag)
            return;

        player->DestroyItemCount(itemId, have, true);
        if (!player->AddItem(itemId, have))
            LOG_ERROR("module", "mod-loom: advancement currency migration failed to re-home {} x{} (guid {}).",
                      itemId, have, player->GetGUID().GetCounter());
    }

    void InitCurrencies(Player* player)
    {
        // Reveal both at 0 in the Currency tab even before any are earned.
        // Player::AddKnownCurrency is private to the core, so replicate it inline.
        for (uint32 curId : { ITEM_ABILITY_ESSENCE, ITEM_TALENT_ESSENCE })
            if (CurrencyTypesEntry const* ct = sCurrencyTypesStore.LookupEntry(curId))
                player->SetFlag64(PLAYER_FIELD_KNOWN_CURRENCIES, (1LL << (ct->BitIndex - 1)));
        MigrateOneEssence(player, ITEM_ABILITY_ESSENCE);
        MigrateOneEssence(player, ITEM_TALENT_ESSENCE);
    }

    // ── outbound ────────────────────────────────────────────────────────────────
    std::string KnownList(uint32 guid)
    {
        std::string s;
        auto it = g_known.find(guid);
        if (it != g_known.end())
            for (auto const& kv : it->second)
                if (kv.second.rank)
                    s += std::to_string(kv.first) + ":" + std::to_string(uint32(kv.second.rank)) + ":" +
                         (kv.second.locked ? "1" : "0") + ";";
        return s;
    }

    void PushKnown(Player* player)
    {
        EnsureKnownLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        // "<ae>,<te>,<cp>|..." — pools are AVAILABLE amounts (live item counts);
        // cp (class points) is unused on CoffingQuest, always 0. The '|' is
        // mandatory even when the known list is empty.
        std::string body = std::to_string(player->GetItemCount(ITEM_ABILITY_ESSENCE)) + "," +
                           std::to_string(player->GetItemCount(ITEM_TALENT_ESSENCE)) + ",0|" +
                           KnownList(guid);
        Loom::Send(player, Loom::SS::SEND_ADV_KNOWN, body);
    }

    void Ack(Player* player, uint32 entryId, bool ok, std::string const& reason)
    {
        // ONE SS 2102 per request/batch; the client ignores the body and re-pulls 2101.
        Loom::Send(player, Loom::SS::SEND_ADV_ACTION_RESULT,
                   std::to_string(entryId) + "," + (ok ? "1" : "0") + "," + reason);
    }

    // ── learn / unlearn core (shared by 2102/2103 and the 2106 batch) ──────────
    bool TryLearn(Player* player, uint32 entryId, std::string& reason)
    {
        EnsureCatalog();
        EnsureKnownLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();

        auto eit = g_entries.find(entryId);
        if (eit == g_entries.end())
        {
            reason = "NOENT";
            return false;
        }
        AdvEntry const& e = eit->second;

        auto& kmap = g_known[guid];
        uint8 cur    = 0;
        bool  locked = false;
        auto kit = kmap.find(entryId);
        if (kit != kmap.end())
        {
            cur    = kit->second.rank;
            locked = kit->second.locked;
        }

        if (cur >= e.maxRank)
        {
            reason = "MAXRANK";
            return false;
        }

        // Quality limit counts DISTINCT known entries of that quality (0 = unlimited);
        // only gates picking a NEW entry, not ranking up one already known.
        if (cur == 0)
        {
            auto qit = g_qualities.find(e.quality);
            if (qit != g_qualities.end() && qit->second.limit)
            {
                uint32 cnt = 0;
                for (auto const& kv : kmap)
                {
                    if (!kv.second.rank)
                        continue;
                    auto oe = g_entries.find(kv.first);
                    if (oe != g_entries.end() && oe->second.quality == e.quality)
                        ++cnt;
                }
                if (cnt >= qit->second.limit)
                {
                    reason = "QLIMIT";
                    return false;
                }
            }
        }

        if (e.aeCost && player->GetItemCount(ITEM_ABILITY_ESSENCE) < e.aeCost)
        {
            reason = "NOAE";
            return false;
        }
        if (e.teCost && player->GetItemCount(ITEM_TALENT_ESSENCE) < e.teCost)
        {
            reason = "NOTE";
            return false;
        }

        uint32 newSpell = 0;
        uint32 prevSpell = 0;
        auto sit = e.spells.find(uint8(cur + 1));
        if (sit != e.spells.end())
            newSpell = sit->second;
        if (cur)
        {
            auto pit = e.spells.find(cur);
            if (pit != e.spells.end())
                prevSpell = pit->second;
        }
        // The staged grid references PTR-only spells — refuse rather than learn a ghost.
        if (newSpell && !sSpellMgr->GetSpellInfo(newSpell))
        {
            reason = "NOSPELL";
            return false;
        }

        if (e.aeCost)
            player->DestroyItemCount(ITEM_ABILITY_ESSENCE, e.aeCost, true);
        if (e.teCost)
            player->DestroyItemCount(ITEM_TALENT_ESSENCE, e.teCost, true);

        if (prevSpell && prevSpell != newSpell && player->HasSpell(prevSpell))
            player->removeSpell(prevSpell, SPEC_MASK_ALL, false);
        if (newSpell && !player->HasSpell(newSpell))
            player->learnSpell(newSpell);

        Known& k  = kmap[entryId];
        k.rank    = cur + 1;
        k.locked  = locked;
        SaveKnown(guid, entryId, k);
        return true;
    }

    bool TryUnlearn(Player* player, uint32 entryId, std::string& reason)
    {
        EnsureCatalog();
        EnsureKnownLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();

        auto& kmap = g_known[guid];
        auto kit = kmap.find(entryId);
        if (kit == kmap.end() || !kit->second.rank)
        {
            reason = "UNKNOWN";
            return false;
        }
        if (kit->second.locked)
        {
            reason = "LOCKED";
            return false;
        }

        uint8 cur = kit->second.rank;
        auto eit = g_entries.find(entryId);
        if (eit != g_entries.end())
        {
            AdvEntry const& e = eit->second;
            // Refunds must fit or we abort before any state mutation.
            ItemPosCountVec destAE, destTE;
            if (e.aeCost && player->CanStoreNewItem(NULL_BAG, NULL_SLOT, destAE, ITEM_ABILITY_ESSENCE, e.aeCost) != EQUIP_ERR_OK)
            {
                reason = "BAGFULL";
                return false;
            }
            if (e.teCost && player->CanStoreNewItem(NULL_BAG, NULL_SLOT, destTE, ITEM_TALENT_ESSENCE, e.teCost) != EQUIP_ERR_OK)
            {
                reason = "BAGFULL";
                return false;
            }
            uint32 curSpell   = 0;
            uint32 lowerSpell = 0;
            auto sit = e.spells.find(cur);
            if (sit != e.spells.end())
                curSpell = sit->second;
            if (cur > 1)
            {
                auto lit = e.spells.find(uint8(cur - 1));
                if (lit != e.spells.end())
                    lowerSpell = lit->second;
            }
            if (curSpell && curSpell != lowerSpell && player->HasSpell(curSpell))
                player->removeSpell(curSpell, SPEC_MASK_ALL, false);
            if (lowerSpell && sSpellMgr->GetSpellInfo(lowerSpell) && !player->HasSpell(lowerSpell))
                player->learnSpell(lowerSpell);
            // Refund the rank's currency (pre-validated above; log if it still fails).
            if (e.aeCost && !player->AddItem(ITEM_ABILITY_ESSENCE, e.aeCost))
                LOG_ERROR("module", "mod-loom: advancement unlearn AE refund failed (guid {}, entry {}, count {}).",
                          guid, entryId, e.aeCost);
            if (e.teCost && !player->AddItem(ITEM_TALENT_ESSENCE, e.teCost))
                LOG_ERROR("module", "mod-loom: advancement unlearn TE refund failed (guid {}, entry {}, count {}).",
                          guid, entryId, e.teCost);
        }
        // Entry gone from the catalog: still drop the row (no refund, no spell change).

        kit->second.rank = cur - 1;
        if (kit->second.rank)
            SaveKnown(guid, entryId, kit->second);
        else
        {
            kmap.erase(kit);
            DeleteKnown(guid, entryId);
        }
        return true;
    }

    // Re-learn the CURRENT rank spell of every known entry (guards manual wipes;
    // learnSpell on an already-known spell is skipped via HasSpell).
    void RelearnAll(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        auto it = g_known.find(guid);
        if (it == g_known.end())
            return;
        for (auto const& kv : it->second)
        {
            if (!kv.second.rank)
                continue;
            auto eit = g_entries.find(kv.first);
            if (eit == g_entries.end())
                continue;
            auto sit = eit->second.spells.find(kv.second.rank);
            if (sit == eit->second.spells.end())
                continue;
            uint32 spell = sit->second;
            if (spell && sSpellMgr->GetSpellInfo(spell) && !player->HasSpell(spell))
                player->learnSpell(spell);
        }
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────
    void OnCatalogReq(Player* player, std::string const& body)
    {
        if (!player)
            return;

        // Per-category request: body is "#<categoryId>". Serve EVERY entry of that
        // one category (uncapped by default) as an additive E|-only message. The
        // client merges it into its cache without resetting categories/qualities,
        // so the FULL ~12k-entry catalog is reachable category-by-category without
        // the boot header ever streaming it all at once.
        std::string trimmed = body;
        while (!trimmed.empty() && (trimmed.front() == ' ' || trimmed.front() == '\t'))
            trimmed.erase(trimmed.begin());
        if (!trimmed.empty() && trimmed[0] == '#')
        {
            uint32 cat = ToUInt(trimmed.substr(1));
            Loom::Send(player, Loom::SS::SEND_ADV_CATALOG, CategoryBody(cat));
            return;
        }

        // Header request (empty body): C|/Q| lines + a capped E set for the selector.
        Loom::Send(player, Loom::SS::SEND_ADV_CATALOG, CatalogBody());
    }

    void OnKnownReq(Player* player, std::string const&)
    {
        if (!player)
            return;
        PushKnown(player);
    }

    void OnLearn(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 entryId = ToUInt(body);
        std::string reason = "OK";
        bool ok = TryLearn(player, entryId, reason);
        Ack(player, entryId, ok, ok ? "OK" : reason);
        // FIX #4: proactively push the fresh known+pools payload right after a
        // successful learn. TryLearn has already mutated the in-memory g_known
        // rank and spent the AE/TE currency synchronously (the SaveKnown DB write
        // is async, but PushKnown reads live in-memory/item state, not the DB), so
        // the client receives correct state and skips the extra REQUEST_ADV_KNOWN
        // round-trip the 2102 ack would otherwise trigger.
        if (ok)
            PushKnown(player);
    }

    void OnUnlearn(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 entryId = ToUInt(body);
        std::string reason = "OK";
        bool ok = TryUnlearn(player, entryId, reason);
        Ack(player, entryId, ok, ok ? "OK" : reason);
    }

    void OnLock(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureKnownLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();

        std::vector<std::string> parts = Loom::Split(body, ',');
        uint32 entryId = parts.size() >= 1 ? ToUInt(parts[0]) : 0;
        uint32 flag    = parts.size() >= 2 ? ToUInt(parts[1]) : 0;

        auto& kmap = g_known[guid];
        auto it = kmap.find(entryId);
        if (it == kmap.end() || !it->second.rank)
        {
            Ack(player, entryId, false, "UNKNOWN");
            return;
        }
        it->second.locked = flag != 0;
        SaveKnown(guid, entryId, it->second);
        Ack(player, entryId, true, "OK");
    }

    void OnApplyBuild(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureCatalog();
        EnsureKnownLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();

        // "<entry>:<targetRank>;..." — targetRank is an ABSOLUTE desired rank.
        // Reconcile each entry up/down as a batch; exactly ONE ack for the whole
        // batch (per-entry acks would storm the client's 2101 re-request).
        uint32 failOps = 0;
        for (std::string const& rec : Loom::Split(body, ';'))
        {
            std::vector<std::string> kv = Loom::Split(rec, ':');
            if (kv.size() < 2)
                continue;
            uint32 entryId = ToUInt(kv[0]);
            uint32 target  = ToUInt(kv[1]);
            auto eit = g_entries.find(entryId);
            if (eit == g_entries.end())
            {
                ++failOps;
                continue;
            }
            target = std::min<uint32>(target, eit->second.maxRank);

            uint32 cur = 0;
            auto kit = g_known[guid].find(entryId);
            if (kit != g_known[guid].end())
                cur = kit->second.rank;

            std::string reason;
            while (cur < target)
            {
                if (!TryLearn(player, entryId, reason))
                {
                    ++failOps;
                    break;
                }
                ++cur;
            }
            while (cur > target)
            {
                if (!TryUnlearn(player, entryId, reason))
                {
                    ++failOps;
                    break;
                }
                --cur;
            }
        }
        Ack(player, 0, failOps == 0, failOps == 0 ? "BUILD" : "PARTIAL");
    }

    void OnInspect(Player* player, std::string const& body)
    {
        if (!player)
            return;
        std::string name = body;
        Sanitize(name);
        while (!name.empty() && name.back() == ' ')
            name.pop_back();
        while (!name.empty() && name.front() == ' ')
            name.erase(name.begin());

        Player* target = nullptr;
        if (!name.empty())
        {
            ObjectGuid tguid = sCharacterCache->GetCharacterGuidByName(name);
            if (!tguid.IsEmpty())
                target = ObjectAccessor::FindPlayer(tguid);
        }
        if (!target)
        {
            // failure = any pre-'|' header that is not 4 numbers
            Loom::Send(player, Loom::SS::SEND_ADV_INSPECT, "0,ERR");
            return;
        }

        EnsureKnownLoaded(target);
        uint32 tg = target->GetGUID().GetCounter();
        std::string out = std::to_string(tg) + "," +
                          std::to_string(target->GetItemCount(ITEM_ABILITY_ESSENCE)) + "," +
                          std::to_string(target->GetItemCount(ITEM_TALENT_ESSENCE)) + ",0|" +
                          KnownList(tg);
        Loom::Send(player, Loom::SS::SEND_ADV_INSPECT, out);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomAdvancementPlayerScript : public PlayerScript
{
public:
    LoomAdvancementPlayerScript() : PlayerScript("LoomAdvancementPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        EnsureCatalog();
        LoadCharacter(player);
        InitCurrencies(player); // reveal AE/TE in the Currency tab + migrate old bag stacks
        GrantEssence(player);   // backfill: first row creation pays level * per-level
        RelearnAll(player);
        // No login push: the shim requests CS 2100 + 2101 itself at PLAYER_LOGIN.
    }

    void OnPlayerLevelChanged(Player* player, uint8 /*oldLevel*/) override
    {
        if (!g_enabled || !player)
            return;
        GrantEssence(player);
        // Unsolicited known push so open UIs refresh the AE/TE pools.
        PushKnown(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        g_known.erase(player->GetGUID().GetCounter());
    }
};

class LoomAdvancementWorldScript : public WorldScript
{
public:
    LoomAdvancementWorldScript() : WorldScript("LoomAdvancementWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled      = sConfigMgr->GetOption<bool>("Loom.Advancement.Enable", true) &&
                         sConfigMgr->GetOption<bool>("Loom.Enable", true);
        // Default 0 = unlimited per category (serve the FULL Ascension catalog
        // category-by-category). A positive value caps each per-category serve and
        // the boot header E set.
        g_catalogLimit = sConfigMgr->GetOption<uint32>("Loom.Advancement.CatalogLimit", 0);
        g_aePerLevel   = sConfigMgr->GetOption<uint32>("Loom.Advancement.AEPerLevel", 10);
        g_tePerLevel   = sConfigMgr->GetOption<uint32>("Loom.Advancement.TEPerLevel", 2);

        // A reload may change CatalogLimit — re-serialize header + per-category on
        // next request.
        g_catalogSerialized = false;
        g_catalogBody.clear();
        g_categoryBody.clear();

        LOG_INFO("module", "mod-loom: advancement {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_ADV_CATALOG,     OnCatalogReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_ADV_KNOWN,       OnKnownReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_ADV_LEARN,       OnLearn);
        Loom::RegisterHandler(Loom::CS::REQUEST_ADV_UNLEARN,     OnUnlearn);
        Loom::RegisterHandler(Loom::CS::REQUEST_ADV_LOCK,        OnLock);
        Loom::RegisterHandler(Loom::CS::REQUEST_ADV_INSPECT,     OnInspect);
        Loom::RegisterHandler(Loom::CS::REQUEST_ADV_APPLY_BUILD, OnApplyBuild);
    }

    void OnStartup() override
    {
        if (g_enabled)
            EnsureCatalog();
    }
};

void AddSC_loom_advancement()
{
    new LoomAdvancementPlayerScript();
    new LoomAdvancementWorldScript();
}
