/*
 * mod-loom — LoomLootRules.cpp   (see LoomLootRules.h)
 *
 * Per-character Loot Filter RULE ENGINE (the Synastria "Lootfilter" rule editor).
 * The player builds an ORDERED list of rules; every item the AUTO-LOOT path would
 * store is run through the list and the FIRST matching rule decides: action 0 =
 * loot it, action 1 = don't loot (skip). No rule matches -> default LOOT. Manual
 * looting (the normal loot window) is never consulted — the predicate is called
 * only from mod-loom-loot's auto-loot/auto-skin drains.
 *
 * A rule is an AND of its conditions (each defaults to "any"):
 *   zone_id        0 = everywhere, else the rule only applies while the player's
 *                  GetZoneId() equals it (the Synastria "Zone" condition)
 *   quality_min/max  item quality band 0..7 (Poor..Heirloom)
 *   item_class     -1 = any, else ItemTemplate.Class   (Weapon/Armor/Trade Goods/...)
 *   item_subclass  -1 = any, else ItemTemplate.SubClass (the "Weapon type"/"Armor
 *                  type" conditions)
 *   name_substring '' = any, else case-insensitive substring of the item name
 *                  (the "Specific item" condition, loosened to a substring)
 *   bind_type      -1 = any, else ItemTemplate.Bonding (0 none / 1 BoP / 2 BoE /
 *                  3 BoU / 4 quest)
 * Simplifications vs the Synastria panel (3.3.5-sane): one implicit AND per rule
 * (no any/all toggle, no per-condition negate), actions reduced to Loot/Don't-loot
 * (disposition — sell/destroy/bank — is the sibling LoomLootFilter.cpp engine),
 * no bag targeting, no export/import strings.
 *
 * Wire (LoomComm.h):
 *   CS 73 REQUEST_LOOTRULES, body = subcommand:
 *     "list"                                    -> full list push
 *     "save|<id>|<en>|<zone>|<act>|<qmin>|<qmax>|<class>|<sub>|<bind>|<label>|<substr>"
 *         id 0 = create (server assigns the next id). <zone> is "0"/"" =
 *         everywhere, all-digits = a raw zone id (round-tripped from a previous
 *         list), else a ZONE NAME the server resolves via AreaTable (the client
 *         picker works in names — GetMapZones gives no ids on 3.3.5).
 *     "delete|<id>"
 *     "reorder|<id1>,<id2>,..."                 full permutation of the player's
 *         rule ids; rows are renumbered 1..N in that order (first-match-wins
 *         order IS ascending rule_id).
 *   SS 120 SEND_LOOTRULES — newline-joined protocol lines (chunked by Loom::Send;
 *   the client reassembles), LootDB/Stronghold pattern:
 *     MSG|<1|0>|<text>                          (only after a mutation)
 *     BEG|<count>|<curZoneId>|<curZoneName>     (the "Current Zone" picker entry)
 *     R|<id>|<en>|<zoneId>|<zoneName>|<act>|<qmin>|<qmax>|<class>|<sub>|<bind>|<label>|<substr>
 *     END
 *
 * Persistence: characters.loom_loot_filter_rules, PK (guid, rule_id); cached per
 * character on login / first use, dropped on logout, rebuilt on every change.
 * Gated by Loom.LootFilter.Enable (shared with the disposition engine) + Loom.Enable.
 */
#include "LoomLootRules.h"
#include "LoomComm.h"
#include "Config.h"
#include "DBCStores.h"
#include "DBCStructure.h"
#include "DatabaseEnv.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
    bool g_enabled = true;

    constexpr uint32 MAX_RULES        = 60;   // per character — plenty for the panel
    constexpr size_t MAX_LABEL_LEN    = 48;
    constexpr size_t MAX_SUBSTR_LEN   = 64;

    struct Rule
    {
        uint32      id           = 0;
        bool        enabled      = true;
        uint32      zoneId       = 0;    // 0 = everywhere
        uint8       action       = 0;    // 0 = loot, 1 = don't loot
        uint8       qualityMin   = 0;
        uint8       qualityMax   = 7;
        int16       itemClass    = -1;   // -1 = any
        int16       itemSubclass = -1;   // -1 = any
        int8        bindType     = -1;   // -1 = any (ItemTemplate.Bonding)
        std::string label;               // display name ("Skip greys", ...)
        std::string nameSub;             // raw substring ('' = any)
        std::string nameSubLower;        // precomputed lowercase for matching
    };

    struct RuleSet
    {
        bool loaded = false;
        std::vector<Rule> rules;         // ascending rule_id = evaluation order
    };

    std::unordered_map<uint32, RuleSet> g_cache;   // guidLow -> rules

    std::string Lower(std::string s)
    {
        std::transform(s.begin(), s.end(), s.begin(),
                       [](unsigned char c) { return char(std::tolower(c)); });
        return s;
    }

    // Free-text fields (label / substring / zone name) travel pipe-delimited and are
    // embedded in SQL via the {} formatter (which does NOT escape) — so restrict them
    // to a safe charset first (defense) and EscapeString before persisting (belt).
    std::string Sanitize(std::string const& in, size_t maxLen)
    {
        static char const* extra = " '&().,:!%#+_/-";
        std::string out;
        out.reserve(std::min(in.size(), maxLen));
        for (char c : in)
        {
            if (out.size() >= maxLen) break;
            if (std::isalnum(static_cast<unsigned char>(c)) || strchr(extra, c))
                out += c;
        }
        // trim edge spaces
        while (!out.empty() && out.front() == ' ') out.erase(out.begin());
        while (!out.empty() && out.back() == ' ')  out.pop_back();
        return out;
    }

    std::string ZoneName(uint32 zoneId)
    {
        if (!zoneId) return "";
        if (AreaTableEntry const* a = sAreaTableStore.LookupEntry(zoneId))
            return a->area_name[0] ? a->area_name[0] : "";
        return "";
    }

    // Resolve a zone NAME to a zone-level AreaTable id (entries with zone == 0,
    // matching Player::GetZoneId()). Case-insensitive; prefers true zones but
    // falls back to any area match (sub-areas share names with zones rarely).
    uint32 ZoneIdByName(std::string const& name)
    {
        if (name.empty()) return 0;
        std::string want = Lower(name);
        uint32 areaFallback = 0;
        for (uint32 i = 0; i < sAreaTableStore.GetNumRows(); ++i)
        {
            AreaTableEntry const* a = sAreaTableStore.LookupEntry(i);
            if (!a || !a->area_name[0]) continue;
            if (Lower(a->area_name[0]) != want) continue;
            if (a->zone == 0) return a->ID;         // a real zone — done
            if (!areaFallback) areaFallback = a->zone; // sub-area: its parent zone
        }
        return areaFallback;
    }

    RuleSet& GetRules(uint32 guidLow)
    {
        RuleSet& set = g_cache[guidLow];
        if (set.loaded) return set;
        set.rules.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT rule_id, enabled, zone_id, action, quality_min, quality_max, "
                "item_class, item_subclass, bind_type, label, name_substring "
                "FROM loom_loot_filter_rules WHERE guid = {} ORDER BY rule_id ASC", guidLow))
        {
            do
            {
                Field* f = r->Fetch();
                Rule rule;
                rule.id           = f[0].Get<uint32>();
                rule.enabled      = f[1].Get<uint8>() != 0;
                rule.zoneId       = f[2].Get<uint32>();
                rule.action       = f[3].Get<uint8>() ? 1 : 0;
                rule.qualityMin   = std::min<uint8>(f[4].Get<uint8>(), 7);
                rule.qualityMax   = std::min<uint8>(f[5].Get<uint8>(), 7);
                rule.itemClass    = f[6].Get<int16>();
                rule.itemSubclass = f[7].Get<int16>();
                rule.bindType     = f[8].Get<int8>();
                rule.label        = f[9].Get<std::string>();
                rule.nameSub      = f[10].Get<std::string>();
                rule.nameSubLower = Lower(rule.nameSub);
                set.rules.push_back(std::move(rule));
            }
            while (r->NextRow());
        }
        set.loaded = true;
        return set;
    }

    void Invalidate(uint32 guidLow) { g_cache.erase(guidLow); }

    // ── wire helpers ─────────────────────────────────────────────────────────────
    void AppendRuleLine(std::ostringstream& o, Rule const& r)
    {
        o << "R|" << r.id << '|' << (r.enabled ? 1 : 0) << '|' << r.zoneId << '|'
          << ZoneName(r.zoneId) << '|' << uint32(r.action) << '|'
          << uint32(r.qualityMin) << '|' << uint32(r.qualityMax) << '|'
          << r.itemClass << '|' << r.itemSubclass << '|' << int32(r.bindType) << '|'
          << r.label << '|' << r.nameSub << '\n';
    }

    void SendList(Player* player, std::string const& msg = "", bool ok = true)
    {
        if (!player) return;
        RuleSet const& set = GetRules(player->GetGUID().GetCounter());
        std::ostringstream o;
        if (!msg.empty())
            o << "MSG|" << (ok ? 1 : 0) << '|' << msg << '\n';
        uint32 zone = player->GetZoneId();
        o << "BEG|" << set.rules.size() << '|' << zone << '|' << ZoneName(zone) << '\n';
        for (Rule const& r : set.rules)
            AppendRuleLine(o, r);
        o << "END";
        Loom::Send(player, Loom::SS::SEND_LOOTRULES, o.str());
    }

    void Fail(Player* player, std::string const& why) { SendList(player, why, false); }

    // ── persistence ──────────────────────────────────────────────────────────────
    void PersistRule(uint32 guidLow, Rule const& r)
    {
        std::string escLabel = r.label, escSub = r.nameSub;
        CharacterDatabase.EscapeString(escLabel);
        CharacterDatabase.EscapeString(escSub);
        CharacterDatabase.Execute(
            "INSERT INTO loom_loot_filter_rules "
            "(guid, rule_id, enabled, zone_id, action, quality_min, quality_max, "
            "item_class, item_subclass, name_substring, bind_type, label) "
            "VALUES ({}, {}, {}, {}, {}, {}, {}, {}, {}, '{}', {}, '{}') "
            "ON DUPLICATE KEY UPDATE enabled = {}, zone_id = {}, action = {}, "
            "quality_min = {}, quality_max = {}, item_class = {}, item_subclass = {}, "
            "name_substring = '{}', bind_type = {}, label = '{}'",
            guidLow, r.id, r.enabled ? 1 : 0, r.zoneId, uint32(r.action),
            uint32(r.qualityMin), uint32(r.qualityMax), r.itemClass, r.itemSubclass,
            escSub, int32(r.bindType), escLabel,
            r.enabled ? 1 : 0, r.zoneId, uint32(r.action),
            uint32(r.qualityMin), uint32(r.qualityMax), r.itemClass, r.itemSubclass,
            escSub, int32(r.bindType), escLabel);
    }

    // ── CS 73 handler ────────────────────────────────────────────────────────────
    void OnRequest(Player* player, std::string const& body)
    {
        if (!g_enabled || !player) return;
        uint32 guidLow = player->GetGUID().GetCounter();

        std::vector<std::string> f = Loom::Split(body, '|');
        std::string cmd = f.empty() ? "list" : f[0];

        if (cmd.empty() || cmd == "list")
        {
            SendList(player);
            return;
        }

        if (cmd == "save")
        {
            // save|id|en|zone|act|qmin|qmax|class|sub|bind|label|substr  (12 fields)
            if (f.size() < 12) { Fail(player, "Malformed rule."); return; }

            Rule r;
            r.id      = uint32(std::max(0L, atol(f[1].c_str())));
            r.enabled = atoi(f[2].c_str()) != 0;

            // zone: "" / "0" = everywhere; all-digits = raw id; else a name to resolve.
            std::string const& z = f[3];
            if (z.empty() || z == "0")
                r.zoneId = 0;
            else if (z.find_first_not_of("0123456789") == std::string::npos)
                r.zoneId = uint32(atol(z.c_str()));
            else
            {
                std::string zn = Sanitize(z, 64);
                r.zoneId = ZoneIdByName(zn);
                if (!r.zoneId) { Fail(player, "Unknown zone: " + zn); return; }
            }

            r.action       = atoi(f[4].c_str()) ? 1 : 0;
            r.qualityMin   = uint8(std::clamp(atoi(f[5].c_str()), 0, 7));
            r.qualityMax   = uint8(std::clamp(atoi(f[6].c_str()), 0, 7));
            if (r.qualityMin > r.qualityMax) std::swap(r.qualityMin, r.qualityMax);
            r.itemClass    = int16(std::clamp(atoi(f[7].c_str()), -1, 16));
            r.itemSubclass = int16(std::clamp(atoi(f[8].c_str()), -1, 32));
            r.bindType     = int8(std::clamp(atoi(f[9].c_str()), -1, 4));
            r.label        = Sanitize(f[10], MAX_LABEL_LEN);
            // substring is the LAST field; a stray '|' inside it would have split —
            // rejoin any tail fields, then sanitize (which strips nothing pipe-ish
            // anyway, '|' is not in the whitelist).
            std::string sub = f[11];
            for (size_t i = 12; i < f.size(); ++i) sub += f[i];
            r.nameSub      = Sanitize(sub, MAX_SUBSTR_LEN);
            r.nameSubLower = Lower(r.nameSub);

            RuleSet& set = GetRules(guidLow);
            if (r.id == 0)   // create
            {
                if (set.rules.size() >= MAX_RULES)
                { Fail(player, "Rule limit reached (60)."); return; }
                uint32 maxId = 0;
                for (Rule const& e : set.rules) maxId = std::max(maxId, e.id);
                r.id = maxId + 1;
                if (r.label.empty()) r.label = "Unnamed Rule";
            }
            else             // update must target an existing rule
            {
                bool found = false;
                for (Rule const& e : set.rules) if (e.id == r.id) { found = true; break; }
                if (!found) { Fail(player, "No such rule."); return; }
            }

            PersistRule(guidLow, r);
            Invalidate(guidLow);
            SendList(player, "Rule saved.");
            return;
        }

        if (cmd == "delete")
        {
            if (f.size() < 2) { Fail(player, "Malformed delete."); return; }
            uint32 id = uint32(std::max(0L, atol(f[1].c_str())));
            CharacterDatabase.Execute(
                "DELETE FROM loom_loot_filter_rules WHERE guid = {} AND rule_id = {}",
                guidLow, id);
            Invalidate(guidLow);
            SendList(player, "Rule deleted.");
            return;
        }

        if (cmd == "reorder")
        {
            if (f.size() < 2) { Fail(player, "Malformed reorder."); return; }
            std::vector<std::string> toks = Loom::Split(f[1], ',');
            RuleSet& set = GetRules(guidLow);

            // The submitted ids must be exactly the player's rule set (a permutation).
            std::vector<uint32> order;
            order.reserve(toks.size());
            for (std::string const& t : toks)
                if (!t.empty()) order.push_back(uint32(atol(t.c_str())));
            if (order.size() != set.rules.size())
            { Fail(player, "Reorder mismatch — list refreshed."); return; }
            std::vector<Rule const*> seq;
            seq.reserve(order.size());
            for (uint32 id : order)
            {
                Rule const* hit = nullptr;
                for (Rule const& e : set.rules) if (e.id == id) { hit = &e; break; }
                if (!hit) { Fail(player, "Reorder mismatch — list refreshed."); return; }
                seq.push_back(hit);
            }

            // Renumber 1..N in the submitted order. Delete + reinsert in ONE
            // transaction so a PK collision mid-renumber can never corrupt the set.
            CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
            trans->Append("DELETE FROM loom_loot_filter_rules WHERE guid = {}", guidLow);
            for (size_t i = 0; i < seq.size(); ++i)
            {
                Rule const& r = *seq[i];
                std::string escLabel = r.label, escSub = r.nameSub;
                CharacterDatabase.EscapeString(escLabel);
                CharacterDatabase.EscapeString(escSub);
                trans->Append(
                    "INSERT INTO loom_loot_filter_rules "
                    "(guid, rule_id, enabled, zone_id, action, quality_min, quality_max, "
                    "item_class, item_subclass, name_substring, bind_type, label) "
                    "VALUES ({}, {}, {}, {}, {}, {}, {}, {}, {}, '{}', {}, '{}')",
                    guidLow, uint32(i + 1), r.enabled ? 1 : 0, r.zoneId, uint32(r.action),
                    uint32(r.qualityMin), uint32(r.qualityMax), r.itemClass, r.itemSubclass,
                    escSub, int32(r.bindType), escLabel);
            }
            CharacterDatabase.CommitTransaction(trans);
            Invalidate(guidLow);
            SendList(player, "Rules reordered.");
            return;
        }

        Fail(player, "Unknown loot-rules request.");
    }
}

// ── the exported auto-loot predicate (called from mod-loom-loot) ─────────────────
bool LoomLootRules_ShouldAutoLoot(Player* player, uint32 itemEntry)
{
    if (!g_enabled || !player)
        return true;
    RuleSet const& set = GetRules(player->GetGUID().GetCounter());
    if (set.rules.empty())
        return true;
    ItemTemplate const* proto = sObjectMgr->GetItemTemplate(itemEntry);
    if (!proto)
        return true;

    uint32 zone = player->GetZoneId();
    for (Rule const& r : set.rules)      // ascending rule_id = first-match-wins
    {
        if (!r.enabled) continue;
        if (r.zoneId && r.zoneId != zone) continue;
        if (proto->Quality < r.qualityMin || proto->Quality > r.qualityMax) continue;
        if (r.itemClass >= 0 && int32(proto->Class) != int32(r.itemClass)) continue;
        if (r.itemSubclass >= 0 && int32(proto->SubClass) != int32(r.itemSubclass)) continue;
        if (r.bindType >= 0 && int32(proto->Bonding) != int32(r.bindType)) continue;
        if (!r.nameSubLower.empty())
        {
            std::string name = proto->Name1;
            std::transform(name.begin(), name.end(), name.begin(),
                           [](unsigned char c) { return char(std::tolower(c)); });
            if (name.find(r.nameSubLower) == std::string::npos) continue;
        }
        return r.action == 0;            // 0 = loot, 1 = don't loot
    }
    return true;                         // default: loot
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomLootRulesPlayerScript : public PlayerScript
{
public:
    LoomLootRulesPlayerScript() : PlayerScript("LoomLootRulesPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (g_enabled && player)
            GetRules(player->GetGUID().GetCounter());   // warm the cache
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            Invalidate(player->GetGUID().GetCounter());
    }
};

class LoomLootRulesWorldScript : public WorldScript
{
public:
    LoomLootRulesWorldScript() : WorldScript("LoomLootRulesWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        // Shares the Loot Filter gate — the rule engine is the same player-facing
        // feature family as the disposition engine (LoomLootFilter.cpp).
        g_enabled = sConfigMgr->GetOption<bool>("Loom.LootFilter.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_cache.clear();                                // config reload -> lazy refill
        LOG_INFO("module", "mod-loom: loot filter RULES {}.",
                 g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled) return;

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `loom_loot_filter_rules` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`rule_id` INT UNSIGNED NOT NULL,"
            "`enabled` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "`zone_id` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`action` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`quality_min` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`quality_max` TINYINT UNSIGNED NOT NULL DEFAULT 7,"
            "`item_class` SMALLINT NOT NULL DEFAULT -1,"
            "`item_subclass` SMALLINT NOT NULL DEFAULT -1,"
            "`name_substring` VARCHAR(64) NOT NULL DEFAULT '',"
            "`bind_type` TINYINT NOT NULL DEFAULT -1,"
            "`label` VARCHAR(48) NOT NULL DEFAULT '',"
            "PRIMARY KEY (`guid`, `rule_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        Loom::RegisterHandler(Loom::CS::REQUEST_LOOTRULES, OnRequest);
    }
};

void AddSC_loom_loot_rules()
{
    new LoomLootRulesPlayerScript();
    new LoomLootRulesWorldScript();
}
