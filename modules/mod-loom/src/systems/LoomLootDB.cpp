/*
 * mod-loom — LoomLootDB.cpp   (see LoomLootDB.h)
 *
 * Loot Database (the Synastria "Loot Database", greenfield on CoffingQuest). A searchable "where does
 * this item drop" lookup. LIVE-QUERY design (no baked generator): the client sends a name fragment, the
 * server searches item_template + creature_loot_template at runtime and pushes back matching items with
 * their creature drop sources. Rendered by the CoffingQuest_LootDB LoomPanel addon.
 *
 * Wire (LoomComm.h):
 *   CS 66 REQUEST_LOOTDB_SEARCH  "<name fragment>"   -> SS 114
 *   SS 114 SEND_LOOTDB_RESULTS   "<entry>,<name>,<src1~pct1|src2~pct2|...>;..."  (up to 40 items)
 *          Each source carries its creature_loot_template drop chance to 1 decimal ("~34.2");
 *          pct 0 = group-rolled/reference chance the direct row doesn't state (client omits the %).
 *
 * Read-only (no table). The search term is charset-restricted + EscapeString'd + length-capped before
 * it touches the LIKE, so a malicious client can't inject. Triggered on Enter (not per keystroke).
 */
#include "LoomLootDB.h"
#include "LoomComm.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "WorldSession.h"
#include <algorithm>
#include <cctype>
#include <string>

namespace
{
    bool g_enabled = true;

    // keep only letters/digits/space/apostrophe/hyphen (covers real item names like "Aman'Thul's");
    // everything else (%, _, quotes, ; , |) is dropped so the value is a safe literal substring.
    std::string Sanitize(std::string const& in)
    {
        std::string out;
        for (char c : in)
        {
            if (std::isalnum((unsigned char)c) || c == ' ' || c == '\'' || c == '-')
                out.push_back(c);
            if (out.size() >= 50) break;
        }
        // trim leading/trailing spaces
        size_t a = out.find_first_not_of(' ');
        size_t b = out.find_last_not_of(' ');
        return (a == std::string::npos) ? "" : out.substr(a, b - a + 1);
    }

    // strip the wire delimiters out of DB text so a name with , ; | ~ can't corrupt the payload
    // (~ separates a source's name from its drop chance since the pct extension).
    std::string Clean(std::string s)
    {
        for (char& c : s) if (c == ',' || c == ';' || c == '|' || c == '~') c = ' ';
        return s;
    }

    void OnSearch(Player* player, std::string const& body)
    {
        if (!player) return;
        std::string q = Sanitize(body);
        if (q.size() < 2)
        {
            Loom::Send(player, Loom::SS::SEND_LOOTDB_RESULTS, "");
            return;
        }
        std::string esc = q;
        WorldDatabase.EscapeString(esc);

        std::string payload;
        // Each source is "<name>~<chance>": the creature name is delimiter-scrubbed IN SQL
        // (the C++ Clean() would eat the ~ separators if run over the concatenated string),
        // and the chance is the direct creature_loot_template row's Chance — ABS() because
        // AC stores "ignore loot-rate multipliers" drops as negative; FORMAT(...,1) pins one
        // decimal. Chance 0 (group-rolled/reference rows) is sent as "0.0" and the client
        // omits the % for those. No reference_loot_template walking (matches the old query).
        if (QueryResult r = WorldDatabase.Query(
                "SELECT it.entry, it.name, "
                "GROUP_CONCAT(DISTINCT CONCAT("
                "REPLACE(REPLACE(REPLACE(REPLACE(ct.name, ',', ' '), ';', ' '), '|', ' '), '~', ' '), "
                "'~', FORMAT(ABS(clt.Chance), 1)) "
                "ORDER BY ABS(clt.Chance) DESC SEPARATOR '|') AS sources "
                "FROM item_template it "
                "LEFT JOIN creature_loot_template clt ON clt.Item = it.entry "
                "LEFT JOIN creature_template ct ON ct.entry = clt.Entry "
                "WHERE it.name LIKE '%{}%' "
                "GROUP BY it.entry, it.name "
                "ORDER BY it.Quality DESC, it.name LIMIT 40", esc))
        {
            do
            {
                Field* f = r->Fetch();
                uint32 entry = f[0].Get<uint32>();
                std::string name = Clean(f[1].Get<std::string>());
                std::string sources = f[2].IsNull() ? "" : f[2].Get<std::string>();  // already scrubbed in SQL
                if (!payload.empty()) payload += ";";
                payload += std::to_string(entry) + "," + name + "," + sources;
            } while (r->NextRow());
        }
        Loom::Send(player, Loom::SS::SEND_LOOTDB_RESULTS, payload);
    }
}

class LoomLootDBWorldScript : public WorldScript
{
public:
    LoomLootDBWorldScript() : WorldScript("LoomLootDBWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.LootDB.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: loot database {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled) return;
        Loom::RegisterHandler(Loom::CS::REQUEST_LOOTDB_SEARCH, OnSearch);
    }
};

void AddSC_loom_loot_db()
{
    new LoomLootDBWorldScript();
}
