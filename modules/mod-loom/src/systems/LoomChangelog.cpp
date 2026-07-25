/*
 * mod-loom — LoomChangelog.cpp   (see LoomChangelog.h)
 *
 * In-game Changelog (the Synastria "Updates" panel). A plain dark scroll frame listing dated
 * release entries with "+ bullet" body lines. LIVE-QUERY design (mirrors LoomLootDB.cpp): the
 * client requests on first open, the server reads the loom_changelog world table at runtime and
 * pushes back the visible entries newest-first. Rendered by the CoffingQuest_Changelog addon.
 *
 * Wire (LoomComm.h):
 *   CS 69  REQUEST_CHANGELOG  ""            -> all visible entries
 *                             "<sinceId>"   -> only entries with id > sinceId
 *   SS 119 SEND_CHANGELOG     newline-joined protocol lines, newest entry first:
 *                               E|<id>|<yyyy-mm-dd>   starts an entry
 *                               B|<body line>         one body line of that entry
 *                             (chunked by the normal Loom::Send path; client reassembles)
 *
 * Read-only over table loom_changelog (id / release_date / body / visible) —
 * seeded + maintained via data/sql/db-world/base/mod_loom_changelog_world.sql.
 */
#include "LoomChangelog.h"
#include "LoomComm.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "WorldSession.h"
#include <cctype>
#include <string>

namespace
{
    bool g_enabled = true;

    // Hard caps so a runaway table can't flood the addon-message pipe (the client
    // purges partial chunk reassemblies ~15s after the first chunk).
    constexpr uint32 kMaxEntries      = 20;
    constexpr size_t kMaxPayloadBytes = 24 * 1024;

    // The request body is either empty (everything) or a plain "since id".
    uint32 ParseSinceId(std::string const& body)
    {
        uint32 v = 0;
        for (char c : body)
        {
            if (!std::isdigit((unsigned char)c))
                return 0;                     // anything non-numeric -> full dump
            v = v * 10 + uint32(c - '0');
            if (v > 1000000) return 0;        // absurd -> full dump
        }
        return v;
    }

    // Append one entry's body as B| lines. \r is dropped; each \n-split line
    // becomes its own B| record so the wire stays line-framed and unambiguous.
    void AppendBody(std::string& payload, std::string const& body)
    {
        std::string line;
        for (char c : body)
        {
            if (c == '\r') continue;
            if (c == '\n')
            {
                payload += "B|" + line + "\n";
                line.clear();
            }
            else
                line.push_back(c);
        }
        if (!line.empty())
            payload += "B|" + line + "\n";
    }

    void OnRequest(Player* player, std::string const& body)
    {
        if (!player) return;
        uint32 sinceId = ParseSinceId(body);

        std::string payload;
        QueryResult r = sinceId
            ? WorldDatabase.Query(
                  "SELECT id, DATE_FORMAT(release_date, '%Y-%m-%d'), body FROM loom_changelog "
                  "WHERE visible = 1 AND id > {} "
                  "ORDER BY release_date DESC, id DESC LIMIT {}", sinceId, kMaxEntries)
            : WorldDatabase.Query(
                  "SELECT id, DATE_FORMAT(release_date, '%Y-%m-%d'), body FROM loom_changelog "
                  "WHERE visible = 1 "
                  "ORDER BY release_date DESC, id DESC LIMIT {}", kMaxEntries);
        if (r)
        {
            do
            {
                Field* f = r->Fetch();
                uint32 id        = f[0].Get<uint32>();
                std::string date = f[1].Get<std::string>();
                std::string text = f[2].Get<std::string>();
                payload += "E|" + std::to_string(id) + "|" + date + "\n";
                AppendBody(payload, text);
                if (payload.size() >= kMaxPayloadBytes)
                    break;
            } while (r->NextRow());
        }
        Loom::Send(player, Loom::SS::SEND_CHANGELOG, payload);
    }
}

class LoomChangelogWorldScript : public WorldScript
{
public:
    LoomChangelogWorldScript() : WorldScript("LoomChangelogWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Changelog.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: changelog {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled) return;
        Loom::RegisterHandler(Loom::CS::REQUEST_CHANGELOG, OnRequest);
    }
};

void AddSC_loom_changelog()
{
    new LoomChangelogWorldScript();
}
