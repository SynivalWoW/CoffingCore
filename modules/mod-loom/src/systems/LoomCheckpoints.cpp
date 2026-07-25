/*
 * mod-loom — LoomCheckpoints.cpp   (see LoomCheckpoints.h)
 *
 * The Ebonhold teleport-checkpoint backend. Owns the per-character unlocked
 * set (auto-unlock per faction at req_level, evaluated at login + level-up),
 * the SS 800 snapshot pushes, and the CS 801 validated teleport.
 *
 * Wire formats (must match checkpoint_service.lua exactly):
 *   CS 800 REQUEST_CHECKPOINTS_DATA   (empty body) -> reply SS 800
 *   CS 801 REQUEST_USE_CHECKPOINT     "<checkpointId>" -> NO reply opcode;
 *          server validates (exists, unlocked, faction, not in combat) and
 *          teleports, or rejects with a chat error + SS 800 resync.
 *   SS 800 SEND_CHECKPOINTS_DATA      "<id>;<id>;..." unlocked checkpoint ids
 *          (TaxiNodes.dbc node ids from the client's checkpointDefinitions
 *          table; empty body = nothing unlocked). Also pushed UNSOLICITED
 *          whenever the set grows — the client diffs old vs new and fires the
 *          "New Checkpoint Unlocked" banner per new id.
 */
#include "LoomCheckpoints.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <set>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
    bool g_enabled = true;

    // ── catalog (world.mod_loom_checkpoints), loaded lazily ──────────────────
    // faction: 0 = both, 1 = alliance only, 2 = horde only.
    struct CheckpointDef
    {
        uint32      id       = 0;
        std::string name;
        uint32      map      = 0;
        float       x        = 0.0f;
        float       y        = 0.0f;
        float       z        = 0.0f;
        float       o        = 0.0f;
        uint32      reqLevel = 1;
        uint8       faction  = 0;
    };
    std::unordered_map<uint32, CheckpointDef> g_catalog;
    bool                                      g_catalogLoaded = false;

    // ── per-character live state (loaded on login) ───────────────────────────
    std::unordered_map<uint32, std::set<uint32>> g_unlocked;   // guid -> unlocked ids

    // ── catalog load ─────────────────────────────────────────────────────────
    void EnsureCatalog()
    {
        if (g_catalogLoaded)
            return;
        g_catalogLoaded = true;   // attempt once; an empty table simply yields no checkpoints
        g_catalog.clear();
        if (QueryResult r = WorldDatabase.Query(
                "SELECT id, name, map, x, y, z, o, req_level, faction FROM mod_loom_checkpoints"))
        {
            do
            {
                Field* f = r->Fetch();
                CheckpointDef d;
                d.id       = f[0].Get<uint32>();
                d.name     = f[1].Get<std::string>();
                d.map      = f[2].Get<uint32>();
                d.x        = f[3].Get<float>();
                d.y        = f[4].Get<float>();
                d.z        = f[5].Get<float>();
                d.o        = f[6].Get<float>();
                d.reqLevel = f[7].Get<uint32>();
                d.faction  = f[8].Get<uint8>();
                g_catalog[d.id] = d;
            } while (r->NextRow());
        }
        LOG_INFO("module", "mod-loom: checkpoints catalog loaded ({} entries).", uint32(g_catalog.size()));
    }

    // ── persistence ──────────────────────────────────────────────────────────
    void LoadCharacter(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        std::set<uint32>& set = g_unlocked[guid];   // creates the (possibly empty) entry = "loaded"
        set.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT checkpoint_id FROM character_loom_checkpoints WHERE guid = {}", guid))
        {
            do
            {
                set.insert(r->Fetch()[0].Get<uint32>());
            } while (r->NextRow());
        }
    }

    void SaveUnlock(uint32 guid, uint32 checkpointId)
    {
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO character_loom_checkpoints (guid, checkpoint_id) VALUES ({}, {})",
            guid, checkpointId);
    }

    // ── eligibility + unlock evaluation ──────────────────────────────────────
    bool FactionAllowed(CheckpointDef const& d, Player* player)
    {
        if (d.faction == 0)
            return true;
        TeamId team = player->GetTeamId();
        return (d.faction == 1 && team == TEAM_ALLIANCE) ||
               (d.faction == 2 && team == TEAM_HORDE);
    }

    // Unlocks everything the character now qualifies for (faction match +
    // req_level reached). Returns true if the set grew.
    bool EvaluateUnlocks(Player* player)
    {
        EnsureCatalog();
        uint32 guid = player->GetGUID().GetCounter();
        std::set<uint32>& set = g_unlocked[guid];
        bool grew = false;
        for (auto const& kv : g_catalog)
        {
            CheckpointDef const& d = kv.second;
            if (set.count(d.id))
                continue;
            if (!FactionAllowed(d, player))
                continue;
            if (player->GetLevel() < d.reqLevel)
                continue;
            set.insert(d.id);
            SaveUnlock(guid, d.id);
            grew = true;
        }
        return grew;
    }

    // ── outbound push ────────────────────────────────────────────────────────
    // SS 800 — full unlocked-id snapshot "<id>;<id>;..." (empty = none).
    void PushCheckpoints(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        std::string body;
        auto it = g_unlocked.find(guid);
        if (it != g_unlocked.end())
            for (uint32 id : it->second)
            {
                if (!body.empty())
                    body += ";";
                body += std::to_string(id);
            }
        Loom::Send(player, Loom::SS::SEND_CHECKPOINTS_DATA, body);
    }

    void EnsureLoaded(Player* player)
    {
        if (g_unlocked.find(player->GetGUID().GetCounter()) == g_unlocked.end())
        {
            LoadCharacter(player);
            EvaluateUnlocks(player);
        }
    }

    // ── opcode handlers ──────────────────────────────────────────────────────
    // CS 800 — client asks for its unlocked set once per session.
    void OnCheckpointsReq(Player* player, std::string const&)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        PushCheckpoints(player);
    }

    // CS 801 — "<checkpointId>". No reply opcode: teleport on success; on
    // rejection send a chat error and (for lock-state mismatches) resync SS 800.
    void OnUseCheckpoint(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded(player);

        uint32 id = uint32(strtoul(body.c_str(), nullptr, 10));
        EnsureCatalog();
        auto it = g_catalog.find(id);
        if (!id || it == g_catalog.end())
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Checkpoints]|r Unknown checkpoint.");
            PushCheckpoints(player);   // resync — client lock state is cosmetic only
            return;
        }
        CheckpointDef const& d = it->second;

        uint32 guid = player->GetGUID().GetCounter();
        if (!g_unlocked[guid].count(id) || !FactionAllowed(d, player))
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Checkpoints]|r That checkpoint is not unlocked for you.");
            PushCheckpoints(player);   // resync — a stale/forged client clicked a locked pin
            return;
        }

        if (player->IsInCombat())
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Checkpoints]|r You cannot travel while in combat.");
            return;
        }

        player->TeleportTo(d.map, d.x, d.y, d.z, d.o);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomCheckpointsPlayerScript : public PlayerScript
{
public:
    LoomCheckpointsPlayerScript() : PlayerScript("LoomCheckpointsPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        EnsureCatalog();
        LoadCharacter(player);
        EvaluateUnlocks(player);
        // No push here — the client requests CS 800 itself on PLAYER_ENTERING_WORLD,
        // and announcing before its first snapshot would be lost anyway.
    }

    void OnPlayerLevelChanged(Player* player, uint8 /*oldLevel*/) override
    {
        if (!g_enabled || !player)
            return;
        EnsureLoaded(player);
        if (EvaluateUnlocks(player))
            PushCheckpoints(player);   // unsolicited push — client diffs + announces new unlocks
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        g_unlocked.erase(player->GetGUID().GetCounter());
    }
};

class LoomCheckpointsWorldScript : public WorldScript
{
public:
    LoomCheckpointsWorldScript() : WorldScript("LoomCheckpointsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Checkpoints.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: checkpoints {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_CHECKPOINTS_DATA, OnCheckpointsReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_USE_CHECKPOINT,   OnUseCheckpoint);
    }

    void OnStartup() override
    {
        if (g_enabled)
            EnsureCatalog();
    }
};

void AddSC_loom_checkpoints()
{
    new LoomCheckpointsPlayerScript();
    new LoomCheckpointsWorldScript();
}
