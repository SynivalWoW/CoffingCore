/*
 * mod-loom — LoomWarbandsCacheExporter.cpp   (see LoomWarbandsCacheExporter.h)
 *
 * Character-select glue cache exporter for Warbands account-wide data. Same
 * problem LoomFullNames.cpp and mod-dualclass's DualClassCacheExporter.cpp
 * solve: the glue screen has no live server connection (no WorldSession, no
 * addon-message channel — CHAT_MSG_ADDON needs an active world session), so a
 * WorldScript periodically exports the whole table to a flat Lua file
 *   <server_root>/warbands_export/warbands_cache.lua
 * defining
 *   CQ_WarbandsCache = {
 *     ["CharName"] = { gold = 1234567, tabsUnlocked = 3, nextTabCostCopper = 3125000,
 *                       altCount = 2, xpBonusPct = 10, repSummary = "3 Exalted, 5 Revered" },
 *     ...
 *   }
 * which the GlueXML patch (CharacterSelect.lua's CQ_UpdateWarbandsHeader(), fed
 * via the AccountLogin.xml <Script> include) reads at character select.
 *
 * KEYED BY CHARACTER NAME, NOT ACCOUNT ID — same reasoning as CQ_FullNameCache/
 * CQ_DualClassCache: GetCharacterInfo(idx) at the glue screen only ever exposes
 * a character name, never an account id. Every character on the same account
 * gets an IDENTICAL payload written under its own name key (the account-id ->
 * character-name fan-out join happens once here, server-side).
 *
 * This file does NOT own any wire opcodes (no CS/SS handlers) — Warbands'
 * live in-world data already flows over CS 2026-2029/SS 2036 etc. in
 * LoomWarbands.cpp; this is purely the char-select-time snapshot mechanism,
 * a second file specifically so LoomWarbands.cpp doesn't have to carry
 * std::ofstream/std::filesystem includes for a concern that's entirely about
 * the glue screen, not live gameplay (same separation DualClassCacheExporter.cpp
 * keeps from mod-dualclass's live wire-handler files).
 *
 * Reputation summary: bucketed into standard WotLK 3.3.5 tier thresholds
 * (Friendly/Honored/Revered/Exalted — matching LoomWarbandReputation.cpp's own
 * EXALTED_STANDING = 42000 constant) into a short "N Exalted, M Revered"
 * string, queried directly against account_loom_warband_reputation (there is
 * no reusable query surface in LoomWarbandReputation.cpp to call into — it
 * only exposes a private, wire-only SendState()).
 *
 * Alt-count / XP-bonus: via LoomWarbands_GetCachedAltCount() /
 * LoomWarbands_GetMentorBonusPct() (LoomWarbands.h) — these wrap
 * LoomWarbands.cpp's own anonymous-namespace CachedAltCount()/MentorBonusPct(),
 * keeping the mentor-bonus formula's single source of truth there.
 *
 * Export trigger: WorldScript::OnUpdate at a slow interval (default 5 minutes,
 * configurable) — periodic-only for v1, no debounced-on-mutation hook. Gold/
 * tab/rep changes landing exactly while someone sits at character select is a
 * rare edge case; add a dirty-hook later only if playtesting shows staleness
 * is annoying.
 *
 * DISTRIBUTION NOTE (same open question as fullnames_cache.lua/dualclass_cache.lua):
 * writing warbands_cache.lua on the WORLD server does not get the file onto
 * players' clients. It needs the existing distribution channel (folded into
 * patch-enUS-z.mpq alongside the loose GlueXML files).
 */
#include "LoomWarbandsCacheExporter.h"
#include "LoomWarbands.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "ScriptMgr.h"
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

namespace
{
    bool g_enabled = true;

    uint32 g_exportAccumulator = 0;
    uint32 g_exportIntervalMs  = 300000;      // 5 minutes default, conf-overridden

    // Minimal Lua double-quoted-string escape — same approach as
    // LoomFullNames.cpp's EscapeLua(). repSummary is the only string field.
    std::string EscapeLua(std::string const& s)
    {
        std::string out;
        out.reserve(s.size());
        for (char c : s)
        {
            if (c == '\\' || c == '"')
                out.push_back('\\');
            if (c == '\n' || c == '\r')
                continue;
            out.push_back(c);
        }
        return out;
    }

    // Standard WotLK 3.3.5 reputation tier boundaries (matches
    // LoomWarbandReputation.cpp's EXALTED_STANDING = 42000). Only the top
    // four tiers are surfaced in the summary — Warbands reputation is meant
    // to highlight progress, not call out low standings.
    std::string ComposeRepSummary(std::vector<std::pair<uint32, int32>> const& standings)
    {
        constexpr int32 FRIENDLY = 3000, HONORED = 9000, REVERED = 21000, EXALTED = 42000;
        uint32 nExalted = 0, nRevered = 0, nHonored = 0, nFriendly = 0;
        for (auto const& entry : standings)
        {
            int32 standing = entry.second;
            if (standing >= EXALTED)        ++nExalted;
            else if (standing >= REVERED)   ++nRevered;
            else if (standing >= HONORED)   ++nHonored;
            else if (standing >= FRIENDLY)  ++nFriendly;
        }

        std::vector<std::string> parts;
        if (nExalted)  parts.push_back(std::to_string(nExalted)  + " Exalted");
        if (nRevered)  parts.push_back(std::to_string(nRevered)  + " Revered");
        if (nHonored)  parts.push_back(std::to_string(nHonored)  + " Honored");
        if (nFriendly) parts.push_back(std::to_string(nFriendly) + " Friendly");

        std::string out;
        for (size_t i = 0; i < parts.size(); ++i)
        {
            if (i)
                out += ", ";
            out += parts[i];
        }
        return out;
    }

    void RunExport()
    {
        // Driving set: every account that owns at least one character, plus
        // its Warbands gold/tabs in the same pass (both confirmed to live in
        // CharacterDatabase alongside `characters` — no cross-database join).
        QueryResult accountsResult = CharacterDatabase.Query(
            "SELECT DISTINCT c.account, COALESCE(g.copper, 0), COALESCE(t.tabs_unlocked, 1) "
            "FROM characters c "
            "LEFT JOIN account_loom_warband_gold g ON g.account_id = c.account "
            "LEFT JOIN account_loom_warband_bank_tabs t ON t.account_id = c.account");

        std::ostringstream lua;
        lua << "-- AUTO-GENERATED by mod-loom LoomWarbandsCacheExporter.cpp. DO NOT EDIT.\n";
        lua << "CQ_WarbandsCache = {\n";

        uint32 accountCount = 0, charCount = 0;
        if (accountsResult)
        {
            do
            {
                Field* fields       = accountsResult->Fetch();
                uint32 accountId     = fields[0].Get<uint32>();
                uint64 gold          = fields[1].Get<uint64>();
                uint32 tabsUnlocked  = fields[2].Get<uint32>();

                uint64 nextTabCost = LoomWarbands_GetNextTabCost(tabsUnlocked);
                uint32 altCount    = LoomWarbands_GetCachedAltCount(accountId);
                uint32 xpBonusPct  = LoomWarbands_GetMentorBonusPct(altCount);

                std::vector<std::pair<uint32, int32>> standings;
                if (QueryResult r = CharacterDatabase.Query(
                        "SELECT faction_id, standing FROM account_loom_warband_reputation WHERE account_id = {}",
                        accountId))
                    do
                    {
                        Field* f = r->Fetch();
                        standings.emplace_back(f[0].Get<uint32>(), f[1].Get<int32>());
                    } while (r->NextRow());
                std::string repSummary = ComposeRepSummary(standings);

                // Fan this identical payload out to every character name on the account.
                if (QueryResult names = CharacterDatabase.Query(
                        "SELECT name FROM characters WHERE account = {}", accountId))
                {
                    do
                    {
                        std::string charName = names->Fetch()[0].Get<std::string>();
                        lua << "  [\"" << EscapeLua(charName) << "\"] = { "
                            << "gold = " << gold << ", "
                            << "tabsUnlocked = " << tabsUnlocked << ", "
                            << "nextTabCostCopper = " << nextTabCost << ", "
                            << "altCount = " << altCount << ", "
                            << "xpBonusPct = " << xpBonusPct << ", "
                            << "repSummary = \"" << EscapeLua(repSummary) << "\" },\n";
                        ++charCount;
                    } while (names->NextRow());
                }
                ++accountCount;
            } while (accountsResult->NextRow());
        }

        lua << "}\n";

        std::string outputPath = sConfigMgr->GetOption<std::string>(
            "Loom.Warbands.CacheExportPath", "warbands_export/warbands_cache.lua");

        // The export dir won't exist on a fresh deploy (relative to the
        // worldserver CWD) — create it instead of failing the export.
        std::error_code ec;
        std::filesystem::path parent = std::filesystem::path(outputPath).parent_path();
        if (!parent.empty())
            std::filesystem::create_directories(parent, ec);

        std::ofstream outFile(outputPath, std::ios::out | std::ios::trunc);
        if (!outFile.is_open())
        {
            LOG_ERROR("module", "mod-loom: Warbands cache exporter failed to write to '{}'. "
                      "Check Loom.Warbands.CacheExportPath and directory permissions.", outputPath);
            return;
        }

        outFile << lua.str();
        outFile.close();

        LOG_INFO("module", "mod-loom: Warbands cache exporter wrote {} account(s) / {} character entries to '{}'.",
                 accountCount, charCount, outputPath);
    }
}

class LoomWarbandsCacheExportWorldScript : public WorldScript
{
public:
    LoomWarbandsCacheExportWorldScript() : WorldScript("LoomWarbandsCacheExportWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Warbands.CacheExport.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Warbands.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: Warbands cache exporter {}.", g_enabled ? "ENABLED" : "DISABLED");
    }

    void OnStartup() override
    {
        if (!g_enabled)
            return;
        g_exportIntervalMs = sConfigMgr->GetOption<uint32>("Loom.Warbands.CacheExportIntervalMs", 300000);
        RunExport();
    }

    void OnUpdate(uint32 diff) override
    {
        if (!g_enabled)
            return;

        g_exportAccumulator += diff;
        if (g_exportAccumulator < g_exportIntervalMs)
            return;
        g_exportAccumulator = 0;
        RunExport();
    }
};

void AddSC_loom_warbands_cache_exporter()
{
    new LoomWarbandsCacheExportWorldScript();
}
