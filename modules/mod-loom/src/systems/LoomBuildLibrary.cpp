/*
 * mod-loom — LoomBuildLibrary.cpp   (see LoomBuildLibrary.h)
 *
 * The build library/creator backend for the !LoomAscensionShim build client.
 * Owns the shared build catalog (characters DB, loaded into memory at startup),
 * publish/get/rate/delete/bookmark, one-vote-per-account dedupe, and the
 * per-character bookmark set.
 *
 * Wire formats (must match buildcreator.lua exactly):
 *   SS 2900 SEND_BUILDS_LIST   "<id>,<name>,<class>,<spec>,<rating>,<owned>,<bookmarked>;..."
 *                              (pattern (%d+),([^,]*),(%d+),(%d+),(%-?%d+),([01]),([01]);
 *                               name must contain no ',' ';' or tab; empty body = empty list)
 *   SS 2901 SEND_BUILD_DETAIL  "<buildId>|<entry>:<rank>;..."  (empty node list is legal)
 *   SS 2902 SEND_BUILD_RESULT  "1,<newId>" ok / "0,<reason>" fail — the client ignores the
 *                              body and re-sends CS 2900 on receipt, so this is pushed after
 *                              EVERY mutation (save/rate/delete/bookmark); we additionally
 *                              push a refreshed 2900 list so the cache is correct even if
 *                              the re-query is dropped.
 *
 * Inbound (CS):
 *   2900 query "<filter>" (shim always sends "" — filtering is client-side)
 *   2901 get "<buildId>"
 *   2902 save "<name>\t<class>\t<spec>\t<entry>:<rank>;..."
 *   2903 rate "<buildId>" (toggle-upvote, one vote per ACCOUNT, non-owner only)
 *   2904 delete "<buildId>" (owner or GM only)
 *   2905 bookmark "<buildId>,<0|1>" (set/clear exactly as sent, per character)
 */
#include "LoomBuildLibrary.h"
#include "LoomComm.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include "WorldSession.h"
#include <algorithm>
#include <map>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace
{
    bool   g_enabled     = true;
    uint32 g_maxPerOwner = 20;    // Loom.BuildLibrary.MaxPerOwner
    uint32 g_maxEntries  = 400;   // Loom.BuildLibrary.MaxEntries (node pairs per build)
    uint32 g_maxNameLen  = 48;    // Loom.BuildLibrary.MaxNameLen

    // ── library (characters.loom_builds), loaded once at startup ──────────────
    struct Build
    {
        uint32      ownerGuid = 0;
        std::string name;
        uint32      classId   = 0;
        uint32      specId    = 0;
        int32       rating    = 0;
        std::string body;             // canonical "<entry>:<rank>;..." payload
    };

    std::map<uint32, Build>                                  g_builds;     // id -> build (ordered)
    std::unordered_map<uint32, std::unordered_set<uint32>>   g_votes;      // id -> voter accounts
    std::unordered_map<uint32, std::unordered_set<uint32>>   g_bookmarks;  // char guid -> build ids
    uint32                                                   g_nextId = 1;
    bool                                                     g_loaded = false;

    // ── sanitation ─────────────────────────────────────────────────────────────
    void Sanitize(std::string& s)
    {
        // protect the wire framing: bodies are split on , ; | and tabs
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    std::string CleanName(std::string name)
    {
        Sanitize(name);
        // trim leading/trailing whitespace
        size_t a = name.find_first_not_of(' ');
        size_t b = name.find_last_not_of(' ');
        name = (a == std::string::npos) ? "" : name.substr(a, b - a + 1);
        if (name.size() > g_maxNameLen)
            name.resize(g_maxNameLen);
        if (name.empty())
            name = "Build";
        return name;
    }

    // Parse "<entry>:<rank>;..." and rebuild it canonically (digits/':'/';' only,
    // deduped by entry) so what we store and echo is both regex- and SQL-safe.
    bool CanonicalBody(std::string const& raw, std::string& out)
    {
        std::map<uint32, uint32> nodes;
        for (std::string const& tok : Loom::Split(raw, ';'))
        {
            if (tok.empty())
                continue;
            size_t colon = tok.find(':');
            if (colon == std::string::npos)
                return false;
            std::string entryStr = tok.substr(0, colon);
            std::string rankStr  = tok.substr(colon + 1);
            if (entryStr.empty() || rankStr.empty())
                return false;
            if (entryStr.find_first_not_of("0123456789") != std::string::npos ||
                rankStr.find_first_not_of("0123456789")  != std::string::npos)
                return false;
            uint32 entry = uint32(strtoul(entryStr.c_str(), nullptr, 10));
            uint32 rank  = uint32(strtoul(rankStr.c_str(),  nullptr, 10));
            if (!entry || !rank)
                return false;
            nodes[entry] = std::min<uint32>(rank, 99);
            if (nodes.size() > g_maxEntries)
                return false;
        }
        out.clear();
        for (auto const& kv : nodes)
            out += std::to_string(kv.first) + ":" + std::to_string(kv.second) + ";";
        return !nodes.empty();
    }

    // ── load (characters DB) ────────────────────────────────────────────────────
    void EnsureLoaded()
    {
        if (g_loaded)
            return;
        g_loaded = true;   // attempt once; empty tables simply yield an empty library
        g_builds.clear();
        g_votes.clear();
        g_bookmarks.clear();
        g_nextId = 1;

        if (QueryResult r = CharacterDatabase.Query(
                "SELECT build_id, owner_guid, name, class, spec, rating, body FROM loom_builds"))
        {
            do
            {
                Field* f = r->Fetch();
                uint32 id = f[0].Get<uint32>();
                Build b;
                b.ownerGuid = f[1].Get<uint32>();
                b.name      = f[2].Get<std::string>();
                b.classId   = f[3].Get<uint32>();
                b.specId    = f[4].Get<uint32>();
                b.rating    = f[5].Get<int32>();
                b.body      = f[6].Get<std::string>();
                Sanitize(b.name);   // defense in depth — names are also sanitized on save
                g_builds[id] = b;
                g_nextId = std::max(g_nextId, id + 1);
            } while (r->NextRow());
        }

        if (QueryResult r = CharacterDatabase.Query(
                "SELECT build_id, account FROM loom_build_votes"))
        {
            do
            {
                Field* f = r->Fetch();
                g_votes[f[0].Get<uint32>()].insert(f[1].Get<uint32>());
            } while (r->NextRow());
        }

        if (QueryResult r = CharacterDatabase.Query(
                "SELECT guid, build_id FROM loom_build_bookmarks"))
        {
            do
            {
                Field* f = r->Fetch();
                g_bookmarks[f[0].Get<uint32>()].insert(f[1].Get<uint32>());
            } while (r->NextRow());
        }

        LOG_INFO("module", "mod-loom: build library loaded ({} builds).", uint32(g_builds.size()));
    }

    // ── helpers ─────────────────────────────────────────────────────────────────
    bool IsGM(Player* player)
    {
        return player && player->GetSession() &&
               player->GetSession()->GetSecurity() >= SEC_GAMEMASTER;
    }

    uint32 OwnedCount(uint32 guid)
    {
        uint32 n = 0;
        for (auto const& kv : g_builds)
            if (kv.second.ownerGuid == guid)
                ++n;
        return n;
    }

    // ── outbound pushes ─────────────────────────────────────────────────────────
    void PushList(Player* player)
    {
        EnsureLoaded();
        uint32 guid = player->GetGUID().GetCounter();
        auto bmIt = g_bookmarks.find(guid);

        std::string body;
        for (auto const& kv : g_builds)
        {
            Build const& b = kv.second;
            bool owned      = (b.ownerGuid == guid);
            bool bookmarked = (bmIt != g_bookmarks.end() && bmIt->second.count(kv.first) != 0);
            body += std::to_string(kv.first) + "," + b.name + "," +
                    std::to_string(b.classId) + "," + std::to_string(b.specId) + "," +
                    std::to_string(b.rating) + "," + (owned ? "1" : "0") + "," +
                    (bookmarked ? "1" : "0") + ";";
        }
        Loom::Send(player, Loom::SS::SEND_BUILDS_LIST, body);   // "" = empty list, legal
    }

    void PushResult(Player* player, bool ok, std::string const& detail)
    {
        // "1,<newId>" | "0,<reason>" — the client ignores the body and re-queries 2900,
        // but we keep the documented format for future UI.
        Loom::Send(player, Loom::SS::SEND_BUILD_RESULT,
                   ok ? ("1," + detail) : ("0," + detail));
        // The client refreshes on 2902; push the fresh list too so the cache is
        // correct even if its own re-query is lost.
        PushList(player);
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────
    void OnQuery(Player* player, std::string const& /*filter — client-side only*/)
    {
        if (!player)
            return;
        PushList(player);
    }

    void OnGet(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded();
        uint32 id = uint32(strtoul(body.c_str(), nullptr, 10));
        auto it = g_builds.find(id);
        // Unknown id still answers "<id>|" (empty node list is legal) so the
        // client's detail cache settles instead of waiting forever.
        std::string nodes = (it != g_builds.end()) ? it->second.body : "";
        Loom::Send(player, Loom::SS::SEND_BUILD_DETAIL, std::to_string(id) + "|" + nodes);
    }

    void OnSave(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded();
        uint32 guid = player->GetGUID().GetCounter();

        // "<name>\t<class>\t<spec>\t<entry>:<rank>;..." — exactly three tabs.
        std::vector<std::string> parts = Loom::Split(body, '\t');
        if (parts.size() != 4)
        {
            PushResult(player, false, "Malformed request");
            return;
        }

        std::string name = CleanName(parts[0]);
        uint32 classId   = uint32(strtoul(parts[1].c_str(), nullptr, 10));
        uint32 specId    = uint32(strtoul(parts[2].c_str(), nullptr, 10));

        std::string nodes;
        if (!CanonicalBody(parts[3], nodes))
        {
            PushResult(player, false, "Build has no valid spells");
            return;
        }

        if (OwnedCount(guid) >= g_maxPerOwner)
        {
            PushResult(player, false, "Build limit reached");
            return;
        }

        uint32 id = g_nextId++;
        Build b;
        b.ownerGuid = guid;
        b.name      = name;
        b.classId   = classId;
        b.specId    = specId;
        b.rating    = 0;
        b.body      = nodes;
        g_builds[id] = b;

        std::string escName = name;
        CharacterDatabase.EscapeString(escName);   // nodes are canonical digits/':'/';' — already safe
        CharacterDatabase.Execute(
            "INSERT INTO loom_builds (build_id, owner_guid, name, class, spec, rating, body) "
            "VALUES ({}, {}, '{}', {}, {}, 0, '{}')",
            id, guid, escName, classId, specId, nodes);

        PushResult(player, true, std::to_string(id));
    }

    void OnRate(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded();
        uint32 id = uint32(strtoul(body.c_str(), nullptr, 10));
        auto it = g_builds.find(id);
        if (it == g_builds.end())
        {
            PushResult(player, false, "No such build");
            return;
        }
        uint32 guid    = player->GetGUID().GetCounter();
        uint32 account = player->GetSession()->GetAccountId();
        if (it->second.ownerGuid == guid)
        {
            PushResult(player, false, "Cannot rate your own build");
            return;
        }

        // Toggle-upvote with one-vote-per-account dedupe (the shim drops the
        // up/down flag, so a repeat rate from the same account un-votes).
        std::unordered_set<uint32>& voters = g_votes[id];
        if (voters.erase(account))
        {
            it->second.rating -= 1;
            CharacterDatabase.Execute(
                "DELETE FROM loom_build_votes WHERE build_id = {} AND account = {}", id, account);
        }
        else
        {
            voters.insert(account);
            it->second.rating += 1;
            CharacterDatabase.Execute(
                "INSERT IGNORE INTO loom_build_votes (build_id, account) VALUES ({}, {})", id, account);
        }
        CharacterDatabase.Execute(
            "UPDATE loom_builds SET rating = {} WHERE build_id = {}", it->second.rating, id);

        PushResult(player, true, std::to_string(id));
    }

    void OnDelete(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded();
        uint32 id = uint32(strtoul(body.c_str(), nullptr, 10));
        auto it = g_builds.find(id);
        if (it == g_builds.end())
        {
            PushResult(player, false, "No such build");
            return;
        }
        uint32 guid = player->GetGUID().GetCounter();
        if (it->second.ownerGuid != guid && !IsGM(player))
        {
            PushResult(player, false, "Not the owner");
            return;
        }

        g_builds.erase(it);
        g_votes.erase(id);
        for (auto& kv : g_bookmarks)
            kv.second.erase(id);

        CharacterDatabase.Execute("DELETE FROM loom_builds          WHERE build_id = {}", id);
        CharacterDatabase.Execute("DELETE FROM loom_build_votes     WHERE build_id = {}", id);
        CharacterDatabase.Execute("DELETE FROM loom_build_bookmarks WHERE build_id = {}", id);

        PushResult(player, true, std::to_string(id));
    }

    void OnBookmark(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded();
        // "<buildId>,<0|1>" — set/clear exactly as sent.
        std::vector<std::string> parts = Loom::Split(body, ',');
        if (parts.size() != 2)
        {
            PushResult(player, false, "Malformed request");
            return;
        }
        uint32 id = uint32(strtoul(parts[0].c_str(), nullptr, 10));
        bool   on = (parts[1] == "1");
        if (g_builds.find(id) == g_builds.end())
        {
            PushResult(player, false, "No such build");
            return;
        }
        uint32 guid = player->GetGUID().GetCounter();
        if (on)
        {
            g_bookmarks[guid].insert(id);
            CharacterDatabase.Execute(
                "REPLACE INTO loom_build_bookmarks (guid, build_id) VALUES ({}, {})", guid, id);
        }
        else
        {
            g_bookmarks[guid].erase(id);
            CharacterDatabase.Execute(
                "DELETE FROM loom_build_bookmarks WHERE guid = {} AND build_id = {}", guid, id);
        }
        PushResult(player, true, std::to_string(id));
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomBuildLibraryWorldScript : public WorldScript
{
public:
    LoomBuildLibraryWorldScript() : WorldScript("LoomBuildLibraryWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.BuildLibrary.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_maxPerOwner = sConfigMgr->GetOption<uint32>("Loom.BuildLibrary.MaxPerOwner", 20);
        g_maxEntries  = sConfigMgr->GetOption<uint32>("Loom.BuildLibrary.MaxEntries", 400);
        g_maxNameLen  = std::min<uint32>(
            sConfigMgr->GetOption<uint32>("Loom.BuildLibrary.MaxNameLen", 48), 64);
        LOG_INFO("module", "mod-loom: build library {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_BUILDS_QUERY,   OnQuery);
        Loom::RegisterHandler(Loom::CS::REQUEST_BUILD_GET,      OnGet);
        Loom::RegisterHandler(Loom::CS::REQUEST_BUILD_SAVE,     OnSave);
        Loom::RegisterHandler(Loom::CS::REQUEST_BUILD_RATE,     OnRate);
        Loom::RegisterHandler(Loom::CS::REQUEST_BUILD_DELETE,   OnDelete);
        Loom::RegisterHandler(Loom::CS::REQUEST_BUILD_BOOKMARK, OnBookmark);
    }

    void OnStartup() override
    {
        if (g_enabled)
            EnsureLoaded();
    }
};

void AddSC_loom_buildlibrary()
{
    new LoomBuildLibraryWorldScript();
}
