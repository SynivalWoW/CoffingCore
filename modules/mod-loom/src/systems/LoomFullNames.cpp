/*
 * mod-loom — LoomFullNames.cpp   (see LoomFullNames.h)
 *
 * Full Character Names (RPHeaven-style First / Middle / Last). RPHeaven did the
 * entry on a (now-gone) website; CoffingQuest does it IN-GAME via the
 * CoffingQuest_FullName addon, and shows the result at CHARACTER SELECT.
 *
 * Two halves in this one unit:
 *
 *   1) LoomComm responder — GET/SET over the normal addon-message transport:
 *        CS 2940 REQUEST_FULLNAME_GET  ""            -> own full name
 *                                      "<charName>"  -> by-name (tooltips later)
 *        CS 2941 REQUEST_FULLNAME_SET  "<first>|<middle>|<last>"
 *                                      (middle may be empty; validation below)
 *        SS 2940 SEND_FULLNAME         "<charName>|<first>|<middle>|<last>"
 *                                      (all-empty fields = no record)
 *        SS 2941 SEND_FULLNAME_RESULT  "1,<msg>" | "0,<msg>"  (status toast)
 *      Storage: characters-DB table loom_full_names (guid PK) — see
 *      data/sql/db-characters/base/mod_loom_fullnames_characters.sql.
 *      Validation: first + last REQUIRED, middle optional; each present field
 *      1-15 chars, letters plus ' and - only (matches the VARCHAR(15) columns
 *      and keeps the Lua/SQL escaping surface trivial).
 *
 *   2) Char-select glue cache exporter — mirrors mod-dualclass's
 *      DualClassCacheExporter.cpp exactly: the glue screen has no live server
 *      connection (no WorldSession, no addon channel), so a WorldScript
 *      periodically exports the whole table to a flat Lua file
 *        <server_root>/fullnames_export/fullnames_cache.lua
 *      defining
 *        CQ_FullNameCache = { ["CharName"] = "First 'Middle' Last", ... }
 *      which the GlueXML patch (CharacterSelect.lua + the AccountLogin.xml
 *      <Script> include, AutoLogin-style) reads at character select.
 *
 *      Export trigger: WorldScript::OnUpdate at a slow interval (default
 *      5 minutes, configurable) PLUS a short-debounced immediate re-export
 *      after any successful SET (5s, so one edit lands fast but a burst of
 *      edits doesn't thrash disk I/O).
 *
 *      DISTRIBUTION NOTE (flagged, not solved by this file — same open
 *      question as dualclass_cache.lua): writing fullnames_cache.lua on the
 *      WORLD server does not get the file onto players' clients. It needs an
 *      existing distribution channel (launcher patch-check download, or
 *      bundled into a periodically rebuilt patch MPQ). Wiring that channel is
 *      outside this module's scope.
 */
#include "LoomFullNames.h"
#include "LoomComm.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>

namespace
{
    bool g_enabled = true;

    // --- exporter state -----------------------------------------------------
    uint32 g_exportAccumulator = 0;
    uint32 g_exportIntervalMs  = 300000;      // 5 minutes default, conf-overridden
    // Debounced "export soon" after a SET: 0 = nothing pending, else ms left.
    uint32 g_dirtyDebounceMs   = 0;
    constexpr uint32 kDirtyDebounceMs = 5000; // one edit lands within ~5s

    constexpr size_t kMaxFieldLen = 15;       // matches VARCHAR(15)

    // Letters plus ' and - only. ASCII on purpose: character names on 3.3.5
    // are ASCII, the value round-trips through a Lua glue file, and it keeps
    // EscapeString a formality rather than a load-bearing defense.
    bool FieldCharsOk(std::string const& s)
    {
        for (char c : s)
            if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '\'' || c == '-'))
                return false;
        return true;
    }

    // required: 1-15 chars. optional: empty OR 1-15 chars.
    bool FieldOk(std::string const& s, bool required)
    {
        if (s.empty())
            return !required;
        return s.size() <= kMaxFieldLen && FieldCharsOk(s);
    }

    // "First 'Middle' Last" (RP-nickname style) or "First Last" when no middle.
    std::string ComposeDisplay(std::string const& first, std::string const& middle, std::string const& last)
    {
        if (middle.empty())
            return first + " " + last;
        return first + " '" + middle + "' " + last;
    }

    // Minimal Lua double-quoted-string escape. Validation restricts the charset
    // already; this is the belt so a future charset widening can't corrupt the
    // cache file.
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

    // --- glue cache export (DualClassCacheExporter pattern) -----------------
    void RunExport()
    {
        //                                                0       1        2         3
        QueryResult result = CharacterDatabase.Query(
            "SELECT c.name, f.`first`, f.`middle`, f.`last` "
            "FROM loom_full_names f "
            "INNER JOIN characters c ON c.guid = f.guid");

        std::ostringstream lua;
        lua << "-- AUTO-GENERATED by mod-loom LoomFullNames.cpp. DO NOT EDIT.\n";
        lua << "CQ_FullNameCache = {\n";

        uint32 count = 0;
        if (result)
        {
            do
            {
                Field* fields = result->Fetch();
                std::string charName = fields[0].Get<std::string>();
                std::string first    = fields[1].Get<std::string>();
                std::string middle   = fields[2].Get<std::string>();
                std::string last     = fields[3].Get<std::string>();
                if (first.empty() || last.empty())
                    continue; // half-rows never render

                lua << "  [\"" << EscapeLua(charName) << "\"] = \""
                    << EscapeLua(ComposeDisplay(first, middle, last)) << "\",\n";
                ++count;
            } while (result->NextRow());
        }

        lua << "}\n";

        std::string outputPath = sConfigMgr->GetOption<std::string>(
            "Loom.FullNames.CacheExportPath", "fullnames_export/fullnames_cache.lua");

        // The export dir won't exist on a fresh deploy (relative to the
        // worldserver CWD) — create it instead of failing the export. (Same
        // fix the dualclass exporter carries.)
        std::error_code ec;
        std::filesystem::path parent = std::filesystem::path(outputPath).parent_path();
        if (!parent.empty())
            std::filesystem::create_directories(parent, ec);

        std::ofstream outFile(outputPath, std::ios::out | std::ios::trunc);
        if (!outFile.is_open())
        {
            LOG_ERROR("module", "mod-loom: FullNames failed to write cache export to '{}'. "
                      "Check Loom.FullNames.CacheExportPath and directory permissions.", outputPath);
            return;
        }

        outFile << lua.str();
        outFile.close();

        LOG_INFO("module", "mod-loom: FullNames exported {} full-name entries to '{}'.", count, outputPath);
    }

    // --- wire handlers -------------------------------------------------------
    void SendRecord(Player* player, std::string const& charName,
                    std::string const& first, std::string const& middle, std::string const& last)
    {
        Loom::Send(player, Loom::SS::SEND_FULLNAME,
                   charName + "|" + first + "|" + middle + "|" + last);
    }

    // CS 2940: "" = own; "<charName>" = by-name (case-insensitive via the DB collation).
    void OnGet(Player* player, std::string const& body)
    {
        if (!player)
            return;

        QueryResult r;
        std::string charName;
        if (body.empty())
        {
            charName = player->GetName();
            r = CharacterDatabase.Query(
                "SELECT `first`, `middle`, `last` FROM loom_full_names WHERE guid = {}",
                player->GetGUID().GetCounter());  // backticked: first/last are MySQL keywords
        }
        else
        {
            // by-name lookup (tooltip/inspect use later). Charset-gate then
            // escape — same belt-and-suspenders as LoomLootDB's search term.
            charName = body;
            if (charName.size() > 12 || !FieldCharsOk(charName))
            {
                SendRecord(player, charName, "", "", "");
                return;
            }
            std::string esc = charName;
            CharacterDatabase.EscapeString(esc);
            r = CharacterDatabase.Query(
                "SELECT f.`first`, f.`middle`, f.`last` FROM loom_full_names f "
                "INNER JOIN characters c ON c.guid = f.guid WHERE c.name = '{}'", esc);
        }

        if (!r)
        {
            SendRecord(player, charName, "", "", "");
            return;
        }

        Field* f = r->Fetch();
        SendRecord(player, charName,
                   f[0].Get<std::string>(), f[1].Get<std::string>(), f[2].Get<std::string>());
    }

    // CS 2941: "<first>|<middle>|<last>" — validate, store, confirm, mark the
    // glue cache dirty for the debounced re-export.
    void OnSet(Player* player, std::string const& body)
    {
        if (!player)
            return;

        std::vector<std::string> parts = Loom::Split(body, '|');
        // Loom::Split keeps empty segments ("a||b" -> 3 parts), but a short
        // body ("First" with no pipes) yields fewer — normalize to 3 fields.
        while (parts.size() < 3)
            parts.emplace_back("");
        std::string first  = parts[0];
        std::string middle = parts[1];
        std::string last   = parts[2];

        if (parts.size() > 3 || !FieldOk(first, true) || !FieldOk(middle, false) || !FieldOk(last, true))
        {
            Loom::Send(player, Loom::SS::SEND_FULLNAME_RESULT,
                       "0,First and Last are required; each part 1-15 letters (' and - allowed).");
            return;
        }

        std::string escFirst = first, escMiddle = middle, escLast = last;
        CharacterDatabase.EscapeString(escFirst);
        CharacterDatabase.EscapeString(escMiddle);
        CharacterDatabase.EscapeString(escLast);

        CharacterDatabase.Execute(
            "REPLACE INTO loom_full_names (guid, `first`, `middle`, `last`) "
            "VALUES ({}, '{}', '{}', '{}')",
            player->GetGUID().GetCounter(), escFirst, escMiddle, escLast);

        g_dirtyDebounceMs = kDirtyDebounceMs;

        Loom::Send(player, Loom::SS::SEND_FULLNAME_RESULT,
                   "1,Full name saved: " + ComposeDisplay(first, middle, last));
        SendRecord(player, player->GetName(), first, middle, last);
    }
}

class LoomFullNamesWorldScript : public WorldScript
{
public:
    LoomFullNamesWorldScript() : WorldScript("LoomFullNamesWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.FullNames.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: full names {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;
        Loom::RegisterHandler(Loom::CS::REQUEST_FULLNAME_GET, OnGet);
        Loom::RegisterHandler(Loom::CS::REQUEST_FULLNAME_SET, OnSet);
    }

    void OnStartup() override
    {
        if (!g_enabled)
            return;
        g_exportIntervalMs = sConfigMgr->GetOption<uint32>("Loom.FullNames.CacheExportIntervalMs", 300000);
        RunExport();
    }

    void OnUpdate(uint32 diff) override
    {
        if (!g_enabled)
            return;

        // Debounced post-SET export: one edit lands within ~5s without letting
        // a burst of edits thrash disk I/O.
        if (g_dirtyDebounceMs)
        {
            if (g_dirtyDebounceMs <= diff)
            {
                g_dirtyDebounceMs = 0;
                g_exportAccumulator = 0; // the periodic clock restarts too
                RunExport();
            }
            else
                g_dirtyDebounceMs -= diff;
        }

        g_exportAccumulator += diff;
        if (g_exportAccumulator < g_exportIntervalMs)
            return;
        g_exportAccumulator = 0;
        RunExport();
    }
};

void AddSC_loom_fullnames()
{
    new LoomFullNamesWorldScript();
}
