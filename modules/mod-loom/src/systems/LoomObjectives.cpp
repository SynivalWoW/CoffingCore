/*
 * mod-loom — LoomObjectives.cpp   (see LoomObjectives.h)
 *
 * Ebonhold run objectives: the Objectives Board offers 3 persisted proposal
 * cards (kill-N-creatures rolled from the player's current zone), the player
 * selects one by 0-based list index, kills are tracked live, and completion
 * grants Rune Embers + gold. Also owns the Unstuck service (CS 202) used by
 * the Knowledge Base button and the blocked death frame.
 *
 * Wire formats (must match objectives_service.lua / deathFrame.lua exactly):
 *   SS 101 SEND_OBJECTIVES_PROPOSALS  records joined by ';'; each record is 18
 *          comma fields: questId,title,objectiveText,zoneOrSort,questType,
 *          normalAshes,hc1Ashes,hc2Ashes,hc3Ashes,hc4Ashes,
 *          normalXp,hc1Xp,hc2Xp,hc3Xp,hc4Xp,
 *          targetMapId,targetX,targetY
 *          (no ';' inside any field; no ',' in title; commas OK in text only.
 *          fields 16-18 are the target spawn location for the world-map pin;
 *          the client tolerates the tail being absent for old records.)
 *   SS 102 SEND_CURRENT_OBJECTIVE     ONE identical 18-field record, no ';'
 *                                     ("" = no active objective, clears tracker)
 *   SS 900 SEND_PLAYER_IS_BLOCKED     "" — marks the dead player stuck so the
 *                                     death frame collapses to one Unstuck button
 */
#include "LoomObjectives.h"
#include "LoomComm.h"
#include "LoomEconomy.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "GameTime.h"
#include "Log.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "World.h"
#include <cstdlib>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace
{
    bool   g_enabled         = true;
    uint32 g_unstuckCooldown = 30;   // seconds between CS 202 uses

    // ── per-character objective state ──────────────────────────────────────────
    struct ObjectiveDef
    {
        uint32 questId       = 0;   // synthetic id; the client matches SS 102 to a card by it
        std::string title;          // no ',' / ';' (fixed wire position)
        std::string text;           // commas allowed, no ';'
        uint32 zoneId        = 0;   // zoneOrSort wire field
        uint8  questType     = 1;   // 1 Open World / 2 Dungeon / 3 Raid / 4 Profession
        uint32 creatureEntry = 0;   // kill target
        uint32 killCount     = 0;   // kills required (8-15)
        uint32 emberReward   = 0;   // normal-tier Rune Embers granted on completion
        uint32 goldReward    = 0;   // copper granted on completion
        uint32 xpReward      = 0;   // display-only wire field (gold at level >= 80)
        uint32 targetMapId   = 0;   // server map id of a nearby target spawn (0 EK / 1 Kalimdor / 530 Outland / 571 Northrend)
        float  targetX       = 0.f; // world position_x of that spawn (continent coords)
        float  targetY       = 0.f; // world position_y of that spawn (continent coords)
    };

    struct ActiveObjective
    {
        ObjectiveDef def;
        uint32 progress = 0;
    };

    std::unordered_map<uint32, std::vector<ObjectiveDef>> g_proposals;  // guid -> ordered slots 0..2
    std::unordered_map<uint32, ActiveObjective>           g_active;     // guid -> accepted objective
    std::unordered_set<uint32>                            g_loaded;     // guids with DB state in memory
    std::unordered_map<uint32, uint64>                    g_unstuckAt;  // guid -> last unstuck (unix s)

    // ── wire-delimiter sanitation (mirror LoomEnchants::Sanitize) ──────────────
    // Titles ride a fixed comma position: strip every framing char including ','.
    void SanitizeTitle(std::string& s)
    {
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    // Objective text is re-joined client-side, commas are allowed inside it.
    void SanitizeText(std::string& s)
    {
        for (char& c : s)
            if (c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    // ── reward maths ────────────────────────────────────────────────────────────
    // Tier t (0 Normal .. 4 Hardcore IV) = +25% per tier, display-only; the
    // server grants the Normal tier (mod-torment's Grant multiplier hook already
    // scales embers by the active Torment tier).
    uint32 Tier(uint32 base, uint32 t)
    {
        return base * (4 + t) / 4;
    }

    // ── schema self-heal ────────────────────────────────────────────────────────
    // The base SQL (mod_loom_objectives_characters.sql) only applies to FRESH
    // characters DBs. An already-installed realm never gets the location columns
    // added later, so guard them at module load. MySQL 8.4 has no
    // "ADD COLUMN IF NOT EXISTS", so probe INFORMATION_SCHEMA first (a single
    // synchronous query) and issue a plain ALTER only when the column is absent.
    // Doing the decision in C++ avoids relying on session-scoped @vars / PREPARE
    // surviving across separate pooled DirectExecute calls.
    void EnsureColumn(char const* table, char const* column, char const* ddl)
    {
        QueryResult r = CharacterDatabase.Query(
            "SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS "
            "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '{}' AND COLUMN_NAME = '{}'",
            table, column);
        if (r && (*r)[0].Get<uint64>() > 0)
            return;   // already present
        CharacterDatabase.DirectExecute("ALTER TABLE `{}` ADD COLUMN {}", table, ddl);
    }

    void EnsureSchema()
    {
        // Tables ship in the base SQL but recreate here so a realm missing the
        // whole feature still self-heals (mirrors LoomSkillTree::LoadNodeData).
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_loom_objective_proposals` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`slot` TINYINT UNSIGNED NOT NULL,"
            "`quest_id` INT UNSIGNED NOT NULL,"
            "`title` VARCHAR(120) NOT NULL DEFAULT '',"
            "`objective_text` VARCHAR(240) NOT NULL DEFAULT '',"
            "`zone_id` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`quest_type` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "`creature_entry` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`kill_count` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`ember_reward` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`gold_reward` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`xp_reward` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`target_map_id` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`target_x` FLOAT NOT NULL DEFAULT 0,"
            "`target_y` FLOAT NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`guid`, `slot`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_loom_objective_active` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`quest_id` INT UNSIGNED NOT NULL,"
            "`title` VARCHAR(120) NOT NULL DEFAULT '',"
            "`objective_text` VARCHAR(240) NOT NULL DEFAULT '',"
            "`zone_id` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`quest_type` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "`creature_entry` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`kill_count` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`ember_reward` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`gold_reward` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`xp_reward` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`target_map_id` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`target_x` FLOAT NOT NULL DEFAULT 0,"
            "`target_y` FLOAT NOT NULL DEFAULT 0,"
            "`progress` INT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`guid`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // Add the location columns to pre-existing tables (older installs).
        EnsureColumn("character_loom_objective_proposals", "target_map_id", "`target_map_id` INT UNSIGNED NOT NULL DEFAULT 0");
        EnsureColumn("character_loom_objective_proposals", "target_x",      "`target_x` FLOAT NOT NULL DEFAULT 0");
        EnsureColumn("character_loom_objective_proposals", "target_y",      "`target_y` FLOAT NOT NULL DEFAULT 0");
        EnsureColumn("character_loom_objective_active",    "target_map_id", "`target_map_id` INT UNSIGNED NOT NULL DEFAULT 0");
        EnsureColumn("character_loom_objective_active",    "target_x",      "`target_x` FLOAT NOT NULL DEFAULT 0");
        EnsureColumn("character_loom_objective_active",    "target_y",      "`target_y` FLOAT NOT NULL DEFAULT 0");
    }

    // ── persistence ─────────────────────────────────────────────────────────────
    void SaveProposals(uint32 guid)
    {
        CharacterDatabase.Execute("DELETE FROM character_loom_objective_proposals WHERE guid = {}", guid);
        auto it = g_proposals.find(guid);
        if (it == g_proposals.end())
            return;
        uint32 slot = 0;
        for (ObjectiveDef const& o : it->second)
        {
            std::string title = o.title;
            std::string text  = o.text;
            CharacterDatabase.EscapeString(title);
            CharacterDatabase.EscapeString(text);
            CharacterDatabase.Execute(
                "INSERT INTO character_loom_objective_proposals "
                "(guid, slot, quest_id, title, objective_text, zone_id, quest_type, creature_entry, kill_count, ember_reward, gold_reward, xp_reward, target_map_id, target_x, target_y) "
                "VALUES ({}, {}, {}, '{}', '{}', {}, {}, {}, {}, {}, {}, {}, {}, {}, {})",
                guid, slot, o.questId, title, text, o.zoneId, uint32(o.questType),
                o.creatureEntry, o.killCount, o.emberReward, o.goldReward, o.xpReward,
                o.targetMapId, o.targetX, o.targetY);
            ++slot;
        }
    }

    void SaveActive(uint32 guid)
    {
        auto it = g_active.find(guid);
        if (it == g_active.end())
            return;
        ObjectiveDef const& o = it->second.def;
        std::string title = o.title;
        std::string text  = o.text;
        CharacterDatabase.EscapeString(title);
        CharacterDatabase.EscapeString(text);
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_objective_active "
            "(guid, quest_id, title, objective_text, zone_id, quest_type, creature_entry, kill_count, ember_reward, gold_reward, xp_reward, target_map_id, target_x, target_y, progress) "
            "VALUES ({}, {}, '{}', '{}', {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {})",
            guid, o.questId, title, text, o.zoneId, uint32(o.questType),
            o.creatureEntry, o.killCount, o.emberReward, o.goldReward, o.xpReward,
            o.targetMapId, o.targetX, o.targetY,
            it->second.progress);
    }

    void DeleteActive(uint32 guid)
    {
        g_active.erase(guid);
        CharacterDatabase.Execute("DELETE FROM character_loom_objective_active WHERE guid = {}", guid);
    }

    void LoadCharacter(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        g_loaded.insert(guid);

        auto& props = g_proposals[guid];
        props.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT quest_id, title, objective_text, zone_id, quest_type, creature_entry, "
                "kill_count, ember_reward, gold_reward, xp_reward, target_map_id, target_x, target_y "
                "FROM character_loom_objective_proposals WHERE guid = {} ORDER BY slot ASC", guid))
        {
            do
            {
                Field* f = r->Fetch();
                ObjectiveDef o;
                o.questId       = f[0].Get<uint32>();
                o.title         = f[1].Get<std::string>();
                o.text          = f[2].Get<std::string>();
                o.zoneId        = f[3].Get<uint32>();
                o.questType     = f[4].Get<uint8>();
                o.creatureEntry = f[5].Get<uint32>();
                o.killCount     = f[6].Get<uint32>();
                o.emberReward   = f[7].Get<uint32>();
                o.goldReward    = f[8].Get<uint32>();
                o.xpReward      = f[9].Get<uint32>();
                o.targetMapId   = f[10].Get<uint32>();
                o.targetX       = f[11].Get<float>();
                o.targetY       = f[12].Get<float>();
                props.push_back(o);
            } while (r->NextRow());
        }

        g_active.erase(guid);
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT quest_id, title, objective_text, zone_id, quest_type, creature_entry, "
                "kill_count, ember_reward, gold_reward, xp_reward, target_map_id, target_x, target_y, progress "
                "FROM character_loom_objective_active WHERE guid = {}", guid))
        {
            Field* f = r->Fetch();
            ActiveObjective a;
            a.def.questId       = f[0].Get<uint32>();
            a.def.title         = f[1].Get<std::string>();
            a.def.text          = f[2].Get<std::string>();
            a.def.zoneId        = f[3].Get<uint32>();
            a.def.questType     = f[4].Get<uint8>();
            a.def.creatureEntry = f[5].Get<uint32>();
            a.def.killCount     = f[6].Get<uint32>();
            a.def.emberReward   = f[7].Get<uint32>();
            a.def.goldReward    = f[8].Get<uint32>();
            a.def.xpReward      = f[9].Get<uint32>();
            a.def.targetMapId   = f[10].Get<uint32>();
            a.def.targetX       = f[11].Get<float>();
            a.def.targetY       = f[12].Get<float>();
            a.progress          = f[13].Get<uint32>();
            g_active[guid] = a;
        }
    }

    // ── objective generation (v1: kill-N-creatures from the current zone) ───────
    // A pool candidate carries the kill target plus one representative spawn
    // location (map + continent x/y) so the client can drop a world-map pin.
    struct CreaturePick
    {
        uint32      entry = 0;
        std::string name;
        uint32      mapId = 0;
        float       x     = 0.f;
        float       y     = 0.f;
    };

    std::vector<CreaturePick> QueryCreaturePool(Player* player)
    {
        uint32 lvl  = player->GetLevel();
        uint32 minL = lvl > 3 ? lvl - 3 : 1;
        uint32 maxL = lvl + 2;
        std::vector<CreaturePick> pool;

        // The per-entry MIN(guid) subquery picks ONE deterministic spawn so we can
        // surface its map/x/y; the entry stays DISTINCT for variety across cards.
        auto collect = [&pool](QueryResult r)
        {
            if (!r)
                return;
            do
            {
                Field* f = r->Fetch();
                CreaturePick p;
                p.entry = f[0].Get<uint32>();
                p.name  = f[1].Get<std::string>();
                p.mapId = f[2].Get<uint32>();
                p.x     = f[3].Get<float>();
                p.y     = f[4].Get<float>();
                pool.emplace_back(std::move(p));
            } while (r->NextRow());
        };

        // 1) Killable, level-appropriate creatures actually spawned near the player
        //    (same-map proximity box; creature.zoneId is unpopulated on stock DBs).
        collect(WorldDatabase.Query(
            "SELECT ct.entry, ct.name, c.map, c.position_x, c.position_y "
            "FROM creature c JOIN creature_template ct ON ct.entry = c.id "
            "JOIN (SELECT id, MIN(guid) AS guid FROM creature GROUP BY id) pick "
            "ON pick.id = c.id AND pick.guid = c.guid "
            "WHERE c.map = {} AND ABS(c.position_x - {}) < 600 AND ABS(c.position_y - {}) < 600 "
            "AND ct.maxlevel >= {} AND ct.minlevel <= {} "
            "AND ct.npcflag = 0 AND ct.`rank` <= 1 AND (ct.unit_flags & 0x102) = 0 "
            "AND (ct.flags_extra & 0x80) = 0 AND ct.faction <> 35 "
            "ORDER BY RAND() LIMIT 9",
            player->GetMapId(), player->GetPositionX(), player->GetPositionY(), minL, maxL));

        // 2) Fallback: widen the box so sparse zones still resolve locally.
        if (pool.empty())
            collect(WorldDatabase.Query(
                "SELECT ct.entry, ct.name, c.map, c.position_x, c.position_y "
                "FROM creature c JOIN creature_template ct ON ct.entry = c.id "
                "JOIN (SELECT id, MIN(guid) AS guid FROM creature GROUP BY id) pick "
                "ON pick.id = c.id AND pick.guid = c.guid "
                "WHERE c.map = {} AND ABS(c.position_x - {}) < 1200 AND ABS(c.position_y - {}) < 1200 "
                "AND ct.maxlevel >= {} AND ct.minlevel <= {} "
                "AND ct.npcflag = 0 AND ct.`rank` <= 1 AND (ct.unit_flags & 0x102) = 0 "
                "AND (ct.flags_extra & 0x80) = 0 AND ct.faction <> 35 "
                "ORDER BY RAND() LIMIT 9",
                player->GetMapId(), player->GetPositionX(), player->GetPositionY(), minL, maxL));

        // 3) Fallback: anywhere on the player's current map.
        if (pool.empty())
            collect(WorldDatabase.Query(
                "SELECT ct.entry, ct.name, c.map, c.position_x, c.position_y "
                "FROM creature c JOIN creature_template ct ON ct.entry = c.id "
                "JOIN (SELECT id, MIN(guid) AS guid FROM creature GROUP BY id) pick "
                "ON pick.id = c.id AND pick.guid = c.guid "
                "WHERE c.map = {} AND ct.maxlevel >= {} AND ct.minlevel <= {} "
                "AND ct.npcflag = 0 AND ct.`rank` <= 1 AND (ct.unit_flags & 0x102) = 0 "
                "AND (ct.flags_extra & 0x80) = 0 AND ct.faction <> 35 "
                "ORDER BY RAND() LIMIT 9",
                player->GetMapId(), minL, maxL));

        // 4) Last resort: any level-appropriate template (may not be spawned nearby).
        //    No spawn row here, so the card simply carries no location (mapId 0).
        if (pool.empty())
            collect(WorldDatabase.Query(
                "SELECT entry, name, 0 AS map, 0 AS position_x, 0 AS position_y "
                "FROM creature_template "
                "WHERE maxlevel >= {} AND minlevel <= {} "
                "AND npcflag = 0 AND `rank` = 0 AND (unit_flags & 0x102) = 0 "
                "AND (flags_extra & 0x80) = 0 AND faction <> 35 "
                "ORDER BY RAND() LIMIT 9",
                minL, maxL));

        return pool;
    }

    uint32 RollQuestId(uint32 guid, std::vector<ObjectiveDef> const& set)
    {
        for (uint32 tries = 0; tries < 50; ++tries)
        {
            uint32 id = 700000 + urand(0, 199999);
            bool clash = false;
            for (ObjectiveDef const& o : set)
                if (o.questId == id)
                    clash = true;
            auto it = g_active.find(guid);
            if (it != g_active.end() && it->second.def.questId == id)
                clash = true;
            if (!clash)
                return id;
        }
        return 700000 + urand(200000, 299999);
    }

    std::vector<ObjectiveDef> Generate(Player* player)
    {
        std::vector<ObjectiveDef> out;
        auto pool = QueryCreaturePool(player);
        if (pool.empty())
            return out;

        uint32 guid = player->GetGUID().GetCounter();
        uint32 lvl  = player->GetLevel();
        uint32 zone = player->GetZoneId();

        char const* verbs[4] = { "Cull", "Hunt", "Purge", "Banish" };

        for (uint32 slot = 0; slot < 3; ++slot)
        {
            // The DISTINCT pool has up to 9 entries; spread the first picks so the
            // 3 cards differ whenever the pool allows it.
            auto const& pick = pool[slot % pool.size()];

            std::string name = pick.name;
            SanitizeTitle(name);   // creature names go into the title too — strip commas

            uint32 count = urand(8, 15);

            ObjectiveDef o;
            o.questId       = RollQuestId(guid, out);
            o.title         = std::string(verbs[urand(0, 3)]) + ": " + name;
            o.text          = "Slay " + std::to_string(count) + " x " + name + ".";
            o.zoneId        = zone;
            o.questType     = 1;   // Open World
            o.creatureEntry = pick.entry;
            o.killCount     = count;
            o.emberReward   = lvl * 6 + count * 4;
            o.goldReward    = lvl * lvl * 10 + lvl * 60;   // copper; below the reroll cost
            o.xpReward      = o.goldReward * 10 / 6;       // so the lvl>=80 gold display matches
            o.targetMapId   = pick.mapId;
            o.targetX       = pick.x;
            o.targetY       = pick.y;
            out.push_back(o);
        }
        return out;
    }

    void EnsureLoaded(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        if (!g_loaded.count(guid))
            LoadCharacter(player);
        if (g_proposals[guid].empty())
        {
            std::vector<ObjectiveDef> fresh = Generate(player);
            if (!fresh.empty())
            {
                g_proposals[guid] = fresh;
                SaveProposals(guid);
            }
        }
    }

    // ── outbound pushes ─────────────────────────────────────────────────────────
    // 18 comma-separated fields; progress >= 0 appends "(p/N)" to the text (SS 102).
    // Fields 1-15 are the legacy record (questId,title,text,zone,type,5×ash,5×xp);
    // fields 16-18 append the target spawn location (targetMapId,targetX,targetY)
    // so the client can render a world-map waypoint. The client tolerates the tail
    // being absent, so older records still parse.
    std::string FormatRecord(ObjectiveDef const& o, int32 progress)
    {
        std::string title = o.title;
        std::string text  = o.text;
        SanitizeTitle(title);
        SanitizeText(text);
        if (progress >= 0)
            text += " (" + std::to_string(progress) + "/" + std::to_string(o.killCount) + ")";

        std::string r = std::to_string(o.questId) + "," + title + "," + text + "," +
                        std::to_string(o.zoneId) + "," + std::to_string(uint32(o.questType));
        for (uint32 t = 0; t < 5; ++t)
            r += "," + std::to_string(Tier(o.emberReward, t));
        for (uint32 t = 0; t < 5; ++t)
            r += "," + std::to_string(Tier(o.xpReward, t));
        // Location tail (fields 16-18). std::to_string(float) gives a fixed 6-dp
        // decimal — fine for the client's tonumber() parse.
        r += "," + std::to_string(o.targetMapId) +
             "," + std::to_string(o.targetX) +
             "," + std::to_string(o.targetY);
        return r;
    }

    void PushProposals(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        std::string body;
        auto it = g_proposals.find(guid);
        if (it != g_proposals.end())
            for (ObjectiveDef const& o : it->second)
                body += FormatRecord(o, -1) + ";";
        Loom::Send(player, Loom::SS::SEND_OBJECTIVES_PROPOSALS, body);
    }

    void PushActive(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        auto it = g_active.find(guid);
        if (it == g_active.end())
        {
            Loom::Send(player, Loom::SS::SEND_CURRENT_OBJECTIVE, "");   // "" = none, hides tracker
            return;
        }
        Loom::Send(player, Loom::SS::SEND_CURRENT_OBJECTIVE,
                   FormatRecord(it->second.def, int32(it->second.progress)));
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────
    // CS 200: reply SS 101, then SS 102 so the board can mark the active card.
    void OnProposalsReq(Player* player, std::string const&)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        PushProposals(player);
        PushActive(player);
    }

    // CS 201: "<index>" — ZERO-BASED index into the ordered proposal list.
    void OnSelect(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();

        if (g_active.count(guid))
        {
            // One objective at a time — the client greys the buttons, but enforce here.
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Objectives]|r You already have an active objective.");
            PushActive(player);
            return;
        }

        if (body.empty() || body[0] < '0' || body[0] > '9')
        {
            PushProposals(player);
            PushActive(player);
            return;
        }

        uint32 idx = uint32(strtoul(body.c_str(), nullptr, 10));
        auto& props = g_proposals[guid];
        if (idx >= props.size())
        {
            PushProposals(player);   // stale board — resync
            PushActive(player);
            return;
        }

        ActiveObjective a;
        a.def      = props[idx];
        a.progress = 0;
        g_active[guid] = a;
        SaveActive(guid);

        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff66ccff[Objectives]|r Objective accepted: {}.", a.def.title);
        PushActive(player);   // SS 102 with the chosen record marks the card Current
    }

    // CS 206: charge level^2*15 + level*100 copper, regenerate, push SS 101.
    void OnReroll(Player* player, std::string const&)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        uint32 lvl  = player->GetLevel();
        uint32 cost = lvl * lvl * 15 + lvl * 100;   // copper — must match the client formula

        if (!player->HasEnoughMoney(cost))
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Objectives]|r You cannot afford the reroll ({} silver).", cost / 100);
            PushProposals(player);
            return;
        }

        std::vector<ObjectiveDef> fresh = Generate(player);
        if (fresh.empty())
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Objectives]|r No suitable hunting targets here — try another zone.");
            PushProposals(player);
            return;
        }

        player->ModifyMoney(-int32(cost));
        g_proposals[guid] = fresh;
        SaveProposals(guid);

        PushProposals(player);   // rerolling is allowed while an objective is active;
        PushActive(player);      // the active one persists (board just shows no Current card)
    }

    // CS 202 REQUEST_UNLOCK_PLAYER: the Unstuck service (Knowledge Base button +
    // blocked death frame). Teleport to homebind; resurrect first when dead.
    void OnUnstuck(Player* player, std::string const&)
    {
        if (!player || !player->IsInWorld())
            return;

        if (player->IsInFlight() || player->IsInCombat())
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Unstuck]|r You cannot do that right now.");
            return;
        }

        uint32 guid = player->GetGUID().GetCounter();
        uint64 now  = uint64(GameTime::GetGameTime().count());
        auto it = g_unstuckAt.find(guid);
        if (it != g_unstuckAt.end() && now < it->second + g_unstuckCooldown)
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Unstuck]|r Please wait {} seconds.",
                uint32(it->second + g_unstuckCooldown - now));
            return;
        }
        g_unstuckAt[guid] = now;

        if (!player->IsAlive())
        {
            // Stuck-corpse case: SS 900 collapses the death frame to the single
            // Unstuck button while the rescue lands; the resurrect below fires
            // PLAYER_ALIVE which clears the client's blocked flag again.
            Loom::Send(player, Loom::SS::SEND_PLAYER_IS_BLOCKED, "");
            player->ResurrectPlayer(0.5f);
            player->SpawnCorpseBones();
        }

        player->TeleportTo(player->m_homebindMapId, player->m_homebindX,
                           player->m_homebindY, player->m_homebindZ, player->GetOrientation());
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff66ccff[Unstuck]|r Returning you to your home inn.");
    }

    // ── kill tracking + completion ──────────────────────────────────────────────
    void HandleKill(Player* player, Creature* killed)
    {
        uint32 guid = player->GetGUID().GetCounter();
        auto it = g_active.find(guid);
        if (it == g_active.end())
            return;

        ActiveObjective& a = it->second;
        if (!killed || killed->GetEntry() != a.def.creatureEntry || a.progress >= a.def.killCount)
            return;

        ++a.progress;
        if (a.progress < a.def.killCount)
        {
            SaveActive(guid);
            PushActive(player);   // live tracker update "(p/N)"
            return;
        }

        // Completed: grant an openable Manastorm Cache (archetype Reliquary token,
        // class-scaled by band) plus a level-scaled copper purse. Rune Embers are
        // retired here in favor of the cache.
        Loom::Manastorm::GrantCacheForLevel(player, 0);
        uint32 lvl = player->GetLevel();
        uint32 copper = lvl * lvl * 25u + lvl * 150u;
        if (copper)
            player->ModifyMoney(int32(copper));
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff66ccff[Objectives]|r Objective complete! You receive a Manastorm Cache and +{}g {}s {}c.",
            copper / 10000, (copper % 10000) / 100, copper % 100);

        DeleteActive(guid);

        // Roll a fresh proposal set for the next board visit (keep the old set if
        // the current zone yields no targets).
        std::vector<ObjectiveDef> fresh = Generate(player);
        if (!fresh.empty())
        {
            g_proposals[guid] = fresh;
            SaveProposals(guid);
        }
        PushProposals(player);
        Loom::Send(player, Loom::SS::SEND_CURRENT_OBJECTIVE, "");   // empty = completed, hide tracker
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomObjectivesPlayerScript : public PlayerScript
{
public:
    LoomObjectivesPlayerScript() : PlayerScript("LoomObjectivesPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        // Preload (generate-or-load) so the client's PLAYER_ENTERING_WORLD CS 200
        // gets a stable, persisted proposal set; the reply itself is request-driven.
        EnsureLoaded(player);
    }

    void OnPlayerCreatureKill(Player* killer, Creature* killed) override
    {
        if (!g_enabled || !killer)
            return;
        HandleKill(killer, killed);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        g_proposals.erase(guid);
        g_active.erase(guid);
        g_loaded.erase(guid);
        g_unstuckAt.erase(guid);
    }
};

class LoomObjectivesWorldScript : public WorldScript
{
public:
    LoomObjectivesWorldScript() : WorldScript("LoomObjectivesWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Objectives.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_unstuckCooldown = sConfigMgr->GetOption<uint32>("Loom.Objectives.UnstuckCooldownSecs", 30);
        LOG_INFO("module", "mod-loom: objectives {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        EnsureSchema();   // self-heal the location columns on already-installed realms

        Loom::RegisterHandler(Loom::CS::REQUEST_OBJECTIVES_PROPOSALS, OnProposalsReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_SELECT_OBJECTIVE,     OnSelect);
        Loom::RegisterHandler(Loom::CS::REQUEST_UNLOCK_PLAYER,        OnUnstuck);
        Loom::RegisterHandler(Loom::CS::REQUEST_REROLL_OBJECTIVES,    OnReroll);
    }
};

void AddSC_loom_objectives()
{
    new LoomObjectivesPlayerScript();
    new LoomObjectivesWorldScript();
}
