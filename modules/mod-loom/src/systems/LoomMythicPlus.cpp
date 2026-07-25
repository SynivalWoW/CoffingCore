/*
 * mod-loom — LoomMythicPlus.cpp
 *
 * Server engine for Ascension's Mythic+ keystone system, ported to CoffingQuest.
 * Reconciled v1 port (from 04_CppModules_recompile) onto AzerothCore MAIN: each
 * character carries a persistent Mythic Keystone token (item 700000) whose
 * dungeon+level live in character_loom_mplus_keystone; socketing it inside the
 * matching dungeon starts a timed, affixed, HP/damage-scaled run tracked per
 * instance id. Catalog (dungeon roster / encounters / affixes / per-level
 * scaling) is data-driven from the world DB.
 *
 * Wire formats (must match !LoomAscensionShim/mythicplus.lua exactly):
 *   SS 2510 SEND_MPLUS_STATE
 *       "<active>,<lvl>,<dungeon>,<timeLeft>,<timeLimit>,<trashDead>,<trashReq>,
 *        <encDone>,<encReq>,<champDead>,<champReq>|<affix>;<affix>;..."
 *       (head: exactly 11 ints; inactive form "0,0,0,0,0,0,0,0,0,0,0|";
 *        <dungeon> is an LFGDungeons.dbc id — the UI feeds it to GetLFGDungeonInfo)
 *   SS 2511 SEND_MPLUS_ACTIVATE_RESULT  "1" ok / "0,<reason>" fail
 *       (the shim registers NO handler for 2511 — failures must ALSO be chat-messaged)
 *   SS 2512 SEND_KEYSTONE_INFO  "<keystoneItemId>,<level>,<dungeon>"
 *       (MUST echo the requested item id or the client cache never fills)
 *   SS 2513 SEND_MPLUS_MAPDATA  "<dungeon>,<finalEncounterId>,<trashRequired>|<id>:<name>;..."
 *
 * Push cadence: on request (client polls CS 2510 every PLAYER_ENTERING_WORLD),
 * on activate, and after every counted kill — the client extrapolates the timer
 * locally between pushes, so no periodic tick is needed.
 */
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "Group.h"
#include "GroupReference.h"
#include "Log.h"
#include "Map.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "World.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <ctime>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace
{
    bool   g_enabled       = true;
    uint32 g_keystoneItem  = 700000;  // persistent keystone token (Loom.Mplus.KeystoneItem)
    uint32 g_baseTimeLimit = 1800;    // fallback seconds when a dungeon row lacks time_limit
    uint32 g_startLevel    = 2;       // level of a freshly-granted keystone
    uint32 g_maxLevel      = 0;       // highest level with a scaling row (caps keystone progression)
    uint32 g_menuBaseLevel = 2;       // Mythic-menu fallback level when the player holds no keystone (Loom.Mplus.MenuBaseLevel)

    // ── Mythic intent (Option B — menu activation) ───────────────────────────
    // Per-player flag armed by the menu (REQUEST_MYTHIC_MENU_SET). When armed and
    // the player ENTERS a dungeon/raid, the entry hook arms a run via ArmRun using
    // the player's keystone level if held, else g_menuBaseLevel. The flag is keyed
    // by character guid (low) and is consumed on a successful entry-arm.
    std::unordered_map<uint32, bool> g_mythicIntent;
    std::mutex                       g_intentMutex;

    // ── catalog (world DB), loaded in OnBeforeConfigLoad ─────────────────────
    struct Dungeon   { uint32 mapId = 0; uint32 trashRequired = 0; uint32 timeLimit = 0; uint32 finalEncounter = 0; uint32 bossCount = 0; };
    struct Encounter { uint32 id = 0; std::string name; };
    struct Scaling   { float hpPct = 1.0f; float dmgPct = 1.0f; std::vector<uint32> affixes; };

    std::unordered_map<uint32, Dungeon>                g_dungeons;   // dungeonId (LFGDungeons.dbc) -> Dungeon
    std::unordered_map<uint32, std::vector<Encounter>> g_encounters; // dungeonId -> ordered encounters
    std::unordered_map<uint32, Scaling>                g_scaling;    // keystone level -> scaling
    std::unordered_map<uint32, std::string>            g_affixNames; // affixId -> name
    std::vector<uint32>                                g_dungeonIds; // roster keys (random keystone assignment)

    // ── active runs (in-memory only; keyed by instance id) ───────────────────
    struct Run
    {
        uint32 owner = 0;       // activating character guid (low)
        uint32 dungeon = 0;     // LFGDungeons.dbc id
        uint32 level = 0;
        uint32 timeLimit = 0;   // seconds
        time_t start = 0;
        uint32 trashDead = 0, trashReq = 0;
        uint32 encDone = 0, encReq = 0;
        uint32 finalEnc = 0;                  // mandatory final boss entry (gates the boss_count fallback path)
        uint32 champDead = 0, champReq = 0;   // never populated in v1 (UI shows it at +14 only)
        std::vector<uint32> affixes;          // affix ids (sent to client)
        bool fortified = false, tyrannical = false, bolstering = false;
        bool sanguine = false, raging = false, necrotic = false;
        uint32 bolsterStacks = 0;             // grows as trash dies (Bolstering)
        bool finished = false;
        std::unordered_set<uint32> credited;     // boss entries already credited (dedup respawns/cross-wing)
        std::unordered_set<ObjectGuid> scaled;   // creatures already scaled (re-activation must not compound)
    };
    std::unordered_map<uint32, Run> g_runs;   // instanceId -> Run
    std::mutex g_runsMutex;                   // guards g_runs: map workers and the destroy path touch it concurrently

    bool AffixActive(Run const& r, char const* name)
    {
        for (uint32 a : r.affixes)
        {
            auto it = g_affixNames.find(a);
            if (it != g_affixNames.end() && it->second == name)
                return true;
        }
        return false;
    }

    // Strip the wire delimiters from DB-sourced names before sending.
    std::string San(std::string s)
    {
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\n' || c == '\t')
                c = ' ';
        return s;
    }

    // ── catalog load ──────────────────────────────────────────────────────────
    void LoadCatalog()
    {
        g_dungeons.clear();
        g_encounters.clear();
        g_scaling.clear();
        g_affixNames.clear();
        g_dungeonIds.clear();
        g_maxLevel = 0;

        if (QueryResult r = WorldDatabase.Query(
                "SELECT dungeon_id, map_id, trash_required, time_limit, final_encounter, boss_count "
                "FROM mod_loom_mplus_dungeons"))
        {
            do
            {
                Field* f = r->Fetch();
                g_dungeons[f[0].Get<uint32>()] =
                    { f[1].Get<uint32>(), f[2].Get<uint32>(), f[3].Get<uint32>(),
                      f[4].Get<uint32>(), f[5].Get<uint32>() };
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT affix_id, name FROM mod_loom_mplus_affixes"))
        {
            do
            {
                Field* f = r->Fetch();
                g_affixNames[f[0].Get<uint32>()] = f[1].Get<std::string>();
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT dungeon_id, encounter_id, name FROM mod_loom_mplus_encounters ORDER BY dungeon_id, ordinal"))
        {
            do
            {
                Field* f = r->Fetch();
                g_encounters[f[0].Get<uint32>()].push_back({ f[1].Get<uint32>(), f[2].Get<std::string>() });
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT level, hp_pct, dmg_pct, affix1, affix2, affix3 FROM mod_loom_mplus_scaling"))
        {
            do
            {
                Field* f = r->Fetch();
                Scaling s;
                s.hpPct  = f[1].Get<float>();
                s.dmgPct = f[2].Get<float>();
                for (int i = 3; i <= 5; ++i)
                    if (uint32 a = f[i].Get<uint32>())
                        s.affixes.push_back(a);
                g_scaling[f[0].Get<uint32>()] = std::move(s);
                g_maxLevel = std::max(g_maxLevel, f[0].Get<uint32>());
            } while (r->NextRow());
        }

        for (auto const& kv : g_dungeons)
            g_dungeonIds.push_back(kv.first);

        LOG_INFO("module", "mod-loom: Mythic+ catalog — {} dungeons, {} affixes, {} scaling rows.",
                 uint32(g_dungeons.size()), uint32(g_affixNames.size()), uint32(g_scaling.size()));
    }

    // ── per-character keystone (character_loom_mplus_keystone) ────────────────
    struct Keystone { uint32 dungeon = 0; uint32 level = 0; };

    Keystone LoadKeystone(uint32 guid)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT dungeon, level FROM character_loom_mplus_keystone WHERE guid = {}", guid))
        {
            Field* f = r->Fetch();
            return { f[0].Get<uint32>(), f[1].Get<uint32>() };
        }
        return { 0, 0 };
    }

    void SaveKeystone(uint32 guid, uint32 dungeon, uint32 level)
    {
        CharacterDatabase.Execute(
            "INSERT INTO character_loom_mplus_keystone (guid, dungeon, level) VALUES ({}, {}, {}) "
            "ON DUPLICATE KEY UPDATE dungeon = {}, level = {}",
            guid, dungeon, level, dungeon, level);
    }

    // ── state push ────────────────────────────────────────────────────────────
    // Builds the wire body under g_runsMutex; the actual send happens unlocked
    // (never hold g_runsMutex across Loom::Send / chat / DB calls).
    std::string BuildStateBody(uint32 instanceId)
    {
        std::lock_guard<std::mutex> lock(g_runsMutex);
        auto it = g_runs.find(instanceId);
        if (it != g_runs.end() && !it->second.finished)
        {
            Run const& run = it->second;
            uint32 timeLimit = run.timeLimit;
            time_t elapsed   = time(nullptr) - run.start;
            uint32 timeLeft  = (uint32(elapsed) < timeLimit) ? uint32(timeLimit - elapsed) : 0;
            std::string body =
                   "1," + std::to_string(run.level) + "," + std::to_string(run.dungeon) + "," +
                   std::to_string(timeLeft) + "," + std::to_string(timeLimit) + "," +
                   std::to_string(run.trashDead) + "," + std::to_string(run.trashReq) + "," +
                   std::to_string(run.encDone) + "," + std::to_string(run.encReq) + "," +
                   std::to_string(run.champDead) + "," + std::to_string(run.champReq) + "|";
            for (uint32 a : run.affixes)
                body += std::to_string(a) + ";";
            return body;
        }
        return "0,0,0,0,0,0,0,0,0,0,0|";
    }

    void SendState(Player* player)
    {
        std::string body = player->GetMap()
            ? BuildStateBody(player->GetMap()->GetInstanceId())
            : std::string("0,0,0,0,0,0,0,0,0,0,0|");
        Loom::Send(player, Loom::SS::SEND_MPLUS_STATE, body);
    }

    // Push the run snapshot to every group member sharing the player's instance
    // (group members otherwise stay fresh only via their own entering-world poll).
    void SendStateToInstance(Player* player)
    {
        Group* group = player->GetGroup();
        if (!group)
        {
            SendState(player);
            return;
        }
        for (GroupReference* itr = group->GetFirstMember(); itr != nullptr; itr = itr->next())
            if (Player* member = itr->GetSource())
                if (member->GetMap() == player->GetMap())
                    SendState(member);
    }

    // ── creature scaling (HP/damage by keystone level + affixes) ──────────────
    struct ScaleParams
    {
        uint32 level = 0;
        bool fortified = false, tyrannical = false, bolstering = false;
        uint32 bolsterStacks = 0;
    };

    // Called UNDER g_runsMutex: claims a creature for scaling exactly once per
    // run (re-activation in the same instance must not compound multipliers)
    // and copies out what ApplyScaling needs so the creature work runs unlocked.
    bool ClaimScaling(Creature* c, Run& run, ScaleParams& out)
    {
        if (!run.scaled.insert(c->GetGUID()).second)
            return false;
        out.level         = run.level;
        out.fortified     = run.fortified;
        out.tyrannical    = run.tyrannical;
        out.bolstering    = run.bolstering;
        out.bolsterStacks = run.bolsterStacks;
        return true;
    }

    // Called OUTSIDE g_runsMutex with the claimed snapshot.
    void ApplyScaling(Creature* c, ScaleParams const& run)
    {
        // Over-cap keystones (scaling rows top out at g_maxLevel) scale at the
        // highest defined row instead of silently running unscaled.
        auto sit = g_scaling.find(g_maxLevel ? std::min(run.level, g_maxLevel) : run.level);
        if (sit == g_scaling.end())
            return;

        bool boss = c->GetCreatureTemplate() &&
                    (c->GetCreatureTemplate()->flags_extra & CREATURE_FLAG_EXTRA_DUNGEON_BOSS);

        float hpMul  = sit->second.hpPct  > 0 ? sit->second.hpPct  : 1.0f;
        float dmgMul = sit->second.dmgPct > 0 ? sit->second.dmgPct : 1.0f;

        // AFFIX scaling: Fortified buffs trash; Tyrannical buffs bosses.
        if (run.fortified && !boss)  { hpMul *= 1.20f; dmgMul *= 1.30f; }
        if (run.tyrannical && boss)  { hpMul *= 1.40f; dmgMul *= 1.15f; }
        // Bolstering accumulates on trash (see kill hook): +10% per stack.
        if (run.bolstering && !boss && run.bolsterStacks)
        {
            float b = 1.0f + 0.10f * float(run.bolsterStacks);
            hpMul *= b;
            dmgMul *= b;
        }

        if (hpMul != 1.0f)
        {
            uint32 max = uint32(c->GetMaxHealth() * hpMul);
            c->SetMaxHealth(max);
            c->SetHealth(max);
        }
        if (dmgMul != 1.0f)
        {
            // scale the melee damage range, then recompute physical damage
            c->SetBaseWeaponDamage(BASE_ATTACK, MINDAMAGE, c->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) * dmgMul);
            c->SetBaseWeaponDamage(BASE_ATTACK, MAXDAMAGE, c->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE) * dmgMul);
            c->UpdateDamagePhysical(BASE_ATTACK);
        }
        // NOTE: the Sanguine / Raging / Necrotic mechanics are NOT stat scaling —
        // they are event-driven (death pools, low-HP enrage, melee heal-absorb) and
        // live below in the "minor affix mechanics" section + the Unit/Map hooks.
    }

    // ════════════════════════════════════════════════════════════════════════
    //  MINOR AFFIX MECHANICS — Sanguine / Raging / Necrotic
    //  ----------------------------------------------------------------------
    //  These three affixes are event-driven rather than stat-scaled, so they
    //  hook combat / death / map-update instead of ApplyScaling. Every entry
    //  point is gated through ActiveRunAffixes(instanceId) so they fire ONLY
    //  inside an instance that currently has an active, non-finished Mythic run
    //  carrying that affix — never in normal dungeons and never after the run
    //  ends. Implemented in pure C++ (direct ModifyHealth + the stock Enrage
    //  spell 55285 for the enrage glow) so no custom Spell.dbc row is required;
    //  this keeps Mythic Phase 1's framework untouched.
    //
    //  Tunables scale with the keystone level so higher keys bite harder.
    // ════════════════════════════════════════════════════════════════════════

    // Stock Blizzard creature "Enrage" (+dmg + visual glow); present in base
    // spell_dbc on every 3.3.5a core. Used purely for the Raging visual — the
    // damage bonus itself is applied in C++ (RagingDamageMul) so the mechanic
    // works regardless of the DB row's exact value.
    constexpr uint32 ENRAGE_VISUAL_SPELL = 55285;

    // Sanguine ground pools: persistent areas left by slain non-boss trash that
    // damage players and heal enemies standing in them. Tracked in memory and
    // ticked from OnMapUpdate; no summon/spell needed.
    struct SanguinePool { uint32 instanceId; float x, y, z; uint32 remainingMs; };
    std::vector<SanguinePool>           g_sanguinePools;
    std::unordered_map<uint32, uint32>  g_sanguineTick;   // instanceId -> ms toward next 1s apply
    constexpr float  SANGUINE_RADIUS    = 5.0f;     // yards
    constexpr uint32 SANGUINE_DURATION  = 12000;    // ms a pool persists
    constexpr uint32 SANGUINE_TICK_MS   = 1000;     // ms between damage/heal applications
    constexpr float  SANGUINE_PCT       = 0.04f;    // 4% max-HP per tick (player dmg / enemy heal)

    // Raging: non-boss creatures enraged below a HP threshold. We remember which
    // creatures are enraged so OnDamage can boost their outgoing damage until they
    // die; the set self-prunes when the run/instance tears down.
    std::unordered_set<ObjectGuid>      g_ragingEnraged;
    constexpr float  RAGING_HP_THRESHOLD = 0.30f;   // enrage under 30% HP
    constexpr float  RAGING_DMG_MUL      = 1.50f;   // +50% damage while enraged

    // Necrotic: creature melee stacks a heal-absorb + periodic-damage debuff on the
    // struck player. Stacks tracked per (instance,player); ModifyHealReceived blocks
    // healing, OnMapUpdate ticks periodic damage once stacks are high.
    struct NecroticState { uint32 stacks = 0; uint32 tickTimer = 0; uint32 refreshMs = 0; };
    std::unordered_map<uint64, NecroticState> g_necrotic;   // player raw-guid -> state
    constexpr uint32 NECROTIC_MAX_STACKS  = 99;
    constexpr uint32 NECROTIC_REFRESH_MS  = 8000;   // a stack falls off this long after the last hit
    constexpr uint32 NECROTIC_TICK_MS     = 1000;   // periodic-damage cadence
    constexpr uint32 NECROTIC_TICK_FLOOR  = 5;      // stacks before periodic damage begins
    constexpr float  NECROTIC_DMG_PER_STK = 0.004f; // 0.4% max-HP per stack per tick (above floor)

    std::mutex g_affixMutex;   // guards g_sanguinePools / g_ragingEnraged / g_necrotic

    // Returns the affix flags of the active, non-finished run in this instance
    // (all-false if no run / finished). Read under g_runsMutex.
    struct RunAffixFlags { bool active=false, sanguine=false, raging=false, necrotic=false; uint32 level=0; };
    RunAffixFlags ActiveRunAffixes(uint32 instanceId)
    {
        RunAffixFlags out;
        std::lock_guard<std::mutex> lock(g_runsMutex);
        auto it = g_runs.find(instanceId);
        if (it != g_runs.end() && !it->second.finished)
        {
            out.active   = true;
            out.sanguine = it->second.sanguine;
            out.raging   = it->second.raging;
            out.necrotic = it->second.necrotic;
            out.level    = it->second.level;
        }
        return out;
    }

    bool IsAffixTargetCreature(Creature* c)
    {
        // Non-boss, real instance mobs only — never pets/totems/player summons.
        return c && c->GetMap() && c->GetMap()->IsDungeon() &&
               !c->IsPet() && !c->IsTotem() && !c->IsSummon() &&
               !c->IsDungeonBoss() &&
               !(c->GetCreatureTemplate() &&
                 (c->GetCreatureTemplate()->flags_extra & CREATURE_FLAG_EXTRA_DUNGEON_BOSS));
    }

    // ── SANGUINE ──────────────────────────────────────────────────────────────
    // On a non-boss creature death inside a Sanguine run, drop a ground pool.
    void Sanguine_OnCreatureDeath(Creature* c)
    {
        if (!c || !c->GetMap())
            return;
        RunAffixFlags f = ActiveRunAffixes(c->GetMap()->GetInstanceId());
        if (!f.active || !f.sanguine)
            return;
        if (!IsAffixTargetCreature(c))
            return;
        std::lock_guard<std::mutex> lock(g_affixMutex);
        g_sanguinePools.push_back({ c->GetMap()->GetInstanceId(),
                                    c->GetPositionX(), c->GetPositionY(), c->GetPositionZ(),
                                    SANGUINE_DURATION });
    }

    // Age + apply pools for one map; called from OnMapUpdate (Sanguine run only).
    void Sanguine_TickMap(Map* map, uint32 diff)
    {
        uint32 instanceId = map->GetInstanceId();

        // snapshot live pools for this instance, then age/prune under the lock
        std::vector<SanguinePool> here;
        {
            std::lock_guard<std::mutex> lock(g_affixMutex);
            for (SanguinePool& p : g_sanguinePools)
            {
                if (p.instanceId != instanceId)
                    continue;
                p.remainingMs = p.remainingMs > diff ? p.remainingMs - diff : 0;
                if (p.remainingMs > 0)
                    here.push_back(p);
            }
            std::erase_if(g_sanguinePools, [instanceId](SanguinePool const& p)
                { return p.instanceId == instanceId && p.remainingMs == 0; });
        }
        if (here.empty())
            return;

        // Apply damage/heal at a fixed 1s cadence (OnMapUpdate fires far more often,
        // so a per-instance accumulator prevents draining a player in a fraction of
        // a second). Pools still AGE every update above for smooth expiry.
        {
            std::lock_guard<std::mutex> lock(g_affixMutex);
            uint32& acc = g_sanguineTick[instanceId];
            acc += diff;
            if (acc < SANGUINE_TICK_MS)
                return;
            acc -= SANGUINE_TICK_MS;
        }

        auto inAnyPool = [&here](float x, float y) -> bool
        {
            for (SanguinePool const& p : here)
            {
                float dx = x - p.x, dy = y - p.y;
                if (std::sqrt(dx*dx + dy*dy) <= SANGUINE_RADIUS)
                    return true;
            }
            return false;
        };

        // Players in a pool take damage.
        for (auto const& ref : map->GetPlayers())
        {
            Player* player = ref.GetSource();
            if (!player || !player->IsAlive())
                continue;
            if (inAnyPool(player->GetPositionX(), player->GetPositionY()))
            {
                uint32 dmg = std::max<uint32>(1, uint32(player->GetMaxHealth() * SANGUINE_PCT));
                player->ModifyHealth(-int32(dmg));
            }
        }
        // Hostile creatures in a pool are healed.
        for (auto const& pr : map->GetCreatureBySpawnIdStore())
        {
            Creature* c = pr.second;
            if (!c || !c->IsInWorld() || !c->IsAlive() || !IsAffixTargetCreature(c))
                continue;
            if (c->GetHealth() >= c->GetMaxHealth())
                continue;
            if (inAnyPool(c->GetPositionX(), c->GetPositionY()))
            {
                uint32 heal = std::max<uint32>(1, uint32(c->GetMaxHealth() * SANGUINE_PCT));
                c->ModifyHealth(int32(heal));
            }
        }
    }

    // ── RAGING ────────────────────────────────────────────────────────────────
    // Low-HP enrage check; called when a Raging-run creature takes damage.
    void Raging_CheckEnrage(Creature* c)
    {
        if (!IsAffixTargetCreature(c) || !c->IsAlive())
            return;
        if (c->GetHealthPct() > RAGING_HP_THRESHOLD * 100.0f)
            return;
        bool firstTime;
        {
            std::lock_guard<std::mutex> lock(g_affixMutex);
            firstTime = g_ragingEnraged.insert(c->GetGUID()).second;
        }
        if (firstTime && !c->HasAura(ENRAGE_VISUAL_SPELL))
            c->CastSpell(c, ENRAGE_VISUAL_SPELL, true);   // visual glow only
    }

    bool Raging_IsEnraged(Creature* c)
    {
        std::lock_guard<std::mutex> lock(g_affixMutex);
        return g_ragingEnraged.count(c->GetGUID()) != 0;
    }

    void Raging_Forget(ObjectGuid guid)
    {
        std::lock_guard<std::mutex> lock(g_affixMutex);
        g_ragingEnraged.erase(guid);
    }

    // ── NECROTIC ──────────────────────────────────────────────────────────────
    // A Necrotic-run creature's melee landed on a player: add/refresh a stack.
    void Necrotic_OnMelee(Player* victim)
    {
        if (!victim)
            return;
        std::lock_guard<std::mutex> lock(g_affixMutex);
        NecroticState& st = g_necrotic[victim->GetGUID().GetRawValue()];
        if (st.stacks < NECROTIC_MAX_STACKS)
            ++st.stacks;
        st.refreshMs = NECROTIC_REFRESH_MS;
    }

    uint32 Necrotic_Stacks(Player* player)
    {
        std::lock_guard<std::mutex> lock(g_affixMutex);
        auto it = g_necrotic.find(player->GetGUID().GetRawValue());
        return it != g_necrotic.end() ? it->second.stacks : 0;
    }

    // Age stacks + apply periodic damage for one map (Necrotic run only).
    void Necrotic_TickMap(Map* map, uint32 diff)
    {
        for (auto const& ref : map->GetPlayers())
        {
            Player* player = ref.GetSource();
            if (!player)
                continue;
            uint64 guid = player->GetGUID().GetRawValue();

            uint32 stacks = 0;
            {
                std::lock_guard<std::mutex> lock(g_affixMutex);
                auto it = g_necrotic.find(guid);
                if (it == g_necrotic.end())
                    continue;
                NecroticState& st = it->second;

                // dead/offline players shed the debuff entirely
                if (!player->IsAlive())
                {
                    g_necrotic.erase(it);
                    continue;
                }

                // expire stacks if no refreshing hit recently
                if (st.refreshMs > diff)
                    st.refreshMs -= diff;
                else
                {
                    st.refreshMs = 0;
                    if (st.stacks > 0)
                        --st.stacks;     // bleed off one stack per refresh window
                    if (st.stacks == 0)
                    {
                        g_necrotic.erase(it);
                        continue;
                    }
                    st.refreshMs = NECROTIC_REFRESH_MS;
                }

                st.tickTimer += diff;
                if (st.tickTimer >= NECROTIC_TICK_MS && st.stacks > NECROTIC_TICK_FLOOR)
                {
                    st.tickTimer = 0;
                    stacks = st.stacks - NECROTIC_TICK_FLOOR;
                }
                else if (st.tickTimer >= NECROTIC_TICK_MS)
                    st.tickTimer = 0;
            }

            if (stacks)
            {
                uint32 dmg = std::max<uint32>(1, uint32(player->GetMaxHealth() * NECROTIC_DMG_PER_STK * stacks));
                player->ModifyHealth(-int32(dmg));
            }
        }
    }

    // Drop all affix state tied to an instance (run end / map unload).
    void ClearInstanceAffixState(Map* map)
    {
        if (!map)
            return;
        uint32 instanceId = map->GetInstanceId();
        std::lock_guard<std::mutex> lock(g_affixMutex);
        std::erase_if(g_sanguinePools, [instanceId](SanguinePool const& p){ return p.instanceId == instanceId; });
        g_sanguineTick.erase(instanceId);
        // Players in this map shed Necrotic stacks; the raging set self-prunes as
        // its creatures die, but anything still tracked from this instance can stay
        // until the GUIDs are reused (cheap). Clear necrotic by map membership:
        for (auto const& ref : map->GetPlayers())
            if (Player* p = ref.GetSource())
                g_necrotic.erase(p->GetGUID().GetRawValue());
    }

    // ── opcode handlers ───────────────────────────────────────────────────────
    void OnRequestState(Player* player, std::string const&)
    {
        if (player)
            SendState(player);
    }

    void OnRequestKeystoneInfo(Player* player, std::string const& body)
    {
        if (!player)
            return;
        // body = "<keystoneItemId>" — the single keystone token maps to this
        // character's keystone row; echo the requested id back EXACTLY or the
        // client cache entry never fills (mythicplus.lua:67-70).
        uint32 item = uint32(strtoul(body.c_str(), nullptr, 10));
        Keystone k  = LoadKeystone(player->GetGUID().GetCounter());
        Loom::Send(player, Loom::SS::SEND_KEYSTONE_INFO,
                   std::to_string(item ? item : g_keystoneItem) + "," +
                   std::to_string(k.level) + "," + std::to_string(k.dungeon));
    }

    void OnRequestMapData(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 dungeon = uint32(strtoul(body.c_str(), nullptr, 10));
        auto dit = g_dungeons.find(dungeon);
        uint32 finalEnc = dit != g_dungeons.end() ? dit->second.finalEncounter : 0;
        uint32 trashReq = dit != g_dungeons.end() ? dit->second.trashRequired : 0;
        std::string reply = std::to_string(dungeon) + "," + std::to_string(finalEnc) + "," +
                            std::to_string(trashReq) + "|";
        auto eit = g_encounters.find(dungeon);
        if (eit != g_encounters.end())
            for (Encounter const& e : eit->second)
                reply += std::to_string(e.id) + ":" + San(e.name) + ";";
        Loom::Send(player, Loom::SS::SEND_MPLUS_MAPDATA, reply);
    }

    // The shim registers no handler for SS 2511 — failure reasons would be
    // invisible, so every failure is ALSO sent as a system chat message.
    void FailActivate(Player* player, std::string const& reason)
    {
        Loom::Send(player, Loom::SS::SEND_MPLUS_ACTIVATE_RESULT, "0," + reason);
        ChatHandler(player->GetSession()).PSendSysMessage("|cffff4444[Mythic+]|r {}", reason);
    }

    // ── shared run construction ───────────────────────────────────────────────
    // ArmRun builds + installs an active Run in the player's CURRENT instance for
    // the given keystone level and dungeon id, retro-scaling the already-loaded
    // creature population. SHARED by BOTH activation surfaces:
    //   • the keystone-socket path (OnActivate), and
    //   • the Mythic-menu entry path (OnInstanceEntryArm).
    // Validation (in a dungeon, dungeon row exists + matches this map, level
    // clamp) is done here so both callers behave identically. On any failure it
    // calls FailActivate (which both wire-replies SS 2511 AND chat-messages) and
    // returns false; on success it pushes SS 2511 "1" + the run state and returns
    // true. Keystone-path behavior is UNCHANGED (same messages, same checks).
    bool ArmRun(Player* player, uint32 level, uint32 dungeonId)
    {
        if (!player)
            return false;
        if (!player->GetMap() || !player->GetMap()->IsDungeon())
        {
            FailActivate(player, "Not in a dungeon.");
            return false;
        }
        if (!dungeonId || !level)
        {
            FailActivate(player, "No keystone.");
            return false;
        }
        // clamp over-cap levels to the scaling table's top level
        if (g_maxLevel && level > g_maxLevel)
            level = g_maxLevel;

        auto dit = g_dungeons.find(dungeonId);
        if (dit == g_dungeons.end() || dit->second.mapId != player->GetMapId())
        {
            FailActivate(player, "Wrong dungeon for this keystone.");
            return false;
        }

        uint32 guid = player->GetGUID().GetCounter();
        Run run;
        run.owner     = guid;
        run.dungeon   = dungeonId;
        run.level     = level;
        run.timeLimit = dit->second.timeLimit ? dit->second.timeLimit : g_baseTimeLimit;
        run.start     = time(nullptr);
        run.trashReq  = dit->second.trashRequired;
        run.finalEnc  = dit->second.finalEncounter;
        auto eit = g_encounters.find(dungeonId);
        run.encReq = eit != g_encounters.end() ? uint32(eit->second.size()) : dit->second.bossCount;
        auto sit = g_scaling.find(level);
        if (sit != g_scaling.end())
            run.affixes = sit->second.affixes;
        // resolve affix flags once for fast checks in the hot hooks
        run.fortified  = AffixActive(run, "Fortified");
        run.tyrannical = AffixActive(run, "Tyrannical");
        run.bolstering = AffixActive(run, "Bolstering");
        run.sanguine   = AffixActive(run, "Sanguine");
        run.raging     = AffixActive(run, "Raging");
        run.necrotic   = AffixActive(run, "Necrotic");

        uint32 inst = player->GetMap()->GetInstanceId();
        bool alreadyActive = false;
        // Creatures spawned before activation never run OnCreatureAddWorld
        // again, so retro-scale the already-loaded DB-spawned population:
        // claim under the lock, apply after release.
        std::vector<std::pair<Creature*, ScaleParams>> retro;
        {
            std::lock_guard<std::mutex> lock(g_runsMutex);
            auto rit = g_runs.find(inst);
            if (rit != g_runs.end() && !rit->second.finished)
                alreadyActive = true;
            else
            {
                g_runs[inst] = std::move(run);
                Run& active = g_runs[inst];
                for (auto const& pr : player->GetMap()->GetCreatureBySpawnIdStore())
                {
                    Creature* c = pr.second;
                    if (c && c->IsInWorld() && c->IsAlive() && !c->IsPet() && !c->IsTotem() && !c->IsSummon())
                    {
                        ScaleParams sp;
                        if (ClaimScaling(c, active, sp))
                            retro.emplace_back(c, sp);
                    }
                }
            }
        }
        if (alreadyActive)
        {
            FailActivate(player, "A keystone run is already active in this instance.");
            return false;
        }
        for (auto const& rp : retro)
            ApplyScaling(rp.first, rp.second);

        Loom::Send(player, Loom::SS::SEND_MPLUS_ACTIVATE_RESULT, "1");
        SendStateToInstance(player);
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff00ccff[Mythic+]|r Keystone activated: +{}. The clock is running.", level);
        return true;
    }

    void OnActivate(Player* player, std::string const&)
    {
        if (!player)
            return;

        uint32 guid = player->GetGUID().GetCounter();
        Keystone k  = LoadKeystone(guid);
        // ArmRun re-validates everything (dungeon/level/map match) and emits the
        // same FailActivate messages; passing a zeroed keystone yields "No keystone."
        // The keystone item is a PERSISTENT token — not consumed on activate, so
        // abandoning a run never strands the player without a keystone. Its
        // dungeon/level live in character_loom_mplus_keystone and change only on
        // completion.
        ArmRun(player, k.level, k.dungeon);
    }

    // Snapshot of the fields needed to settle a finished run; copied out of the
    // Run under g_runsMutex so all DB/chat/send work happens unlocked.
    struct RunCompletion
    {
        uint32 owner = 0;       // activating character guid (low) — progression is THEIRS
        uint32 dungeon = 0;
        uint32 level = 0;
        uint32 elapsed = 0;     // seconds
        bool   inTime = false;
    };

    // Called OUTSIDE g_runsMutex (run.finished was already set under the lock).
    void CompleteRun(Player* killer, RunCompletion const& done)
    {
        // best-time record — credited to the run OWNER, not whoever landed the
        // final blow (a carried tagger must not inherit the key's progression)
        CharacterDatabase.Execute(
            "INSERT INTO character_loom_mplus_best (guid, dungeon, best_level, best_time) "
            "VALUES ({}, {}, {}, {}) ON DUPLICATE KEY UPDATE "
            "best_level = GREATEST(best_level, VALUES(best_level)), "
            "best_time = LEAST(best_time, VALUES(best_time))",
            done.owner, done.dungeon, done.level, done.elapsed);

        // Keystone steps up on a timed clear (capped at the highest scaling
        // row), down one (min 2) otherwise; a timed clear also rerolls a fresh
        // random dungeon (retail-like churn).
        uint32 newLevel = done.inTime ? done.level + 1 : (done.level > 2 ? done.level - 1 : 2);
        if (g_maxLevel)
            newLevel = std::min(newLevel, g_maxLevel);
        uint32 newDungeon = done.dungeon;
        if (done.inTime && !g_dungeonIds.empty())
            newDungeon = g_dungeonIds[urand(0, uint32(g_dungeonIds.size() - 1))];
        SaveKeystone(done.owner, newDungeon, newLevel);

        // Online-only pieces go to the owner; an offline owner's missing token
        // self-heals through the max-level login grant path.
        if (Player* owner = ObjectAccessor::FindPlayerByLowGUID(done.owner))
        {
            // keystone item is persistent; ensure they still hold one
            if (g_keystoneItem && !owner->HasItemCount(g_keystoneItem, 1))
                owner->AddItem(g_keystoneItem, 1);
            ChatHandler(owner->GetSession()).PSendSysMessage(
                "|cff00ccff[Mythic+]|r Dungeon complete in {}s ({}). Your keystone is now +{}.",
                done.elapsed, done.inTime ? "in time" : "depleted", newLevel);
        }
        SendStateToInstance(killer);   // finished run -> the inactive form clears the client UI
    }

    // Count kills inside an active run: dungeon bosses -> encounters, else trash.
    // Shared by the direct-kill and pet-kill hooks (player can be nullptr for
    // creature-owned pets/totems). g_runs work happens under the lock; the
    // completion settlement (DB/chat/sends) runs after release.
    void CountKill(Player* player, Creature* killed)
    {
        if (!g_enabled || !player || !killed || !player->GetMap())
            return;

        RunCompletion done;
        bool complete = false;
        {
            std::lock_guard<std::mutex> lock(g_runsMutex);
            auto it = g_runs.find(player->GetMap()->GetInstanceId());
            if (it == g_runs.end() || it->second.finished)
                return;
            Run& run = it->second;

            // Boss credit is entry-based and deduplicated: curated
            // mod_loom_mplus_encounters rows when present, else the
            // CREATURE_FLAG_EXTRA_DUNGEON_BOSS fallback (cross-wing/optional
            // bosses can pad encDone there, so completion additionally
            // requires the wing's mandatory final boss).
            uint32 entry = killed->GetEntry();
            bool curated = false;
            bool boss    = false;
            auto eit = g_encounters.find(run.dungeon);
            if (eit != g_encounters.end() && !eit->second.empty())
            {
                curated = true;
                for (Encounter const& e : eit->second)
                    if (e.id == entry)
                    {
                        boss = true;
                        break;
                    }
            }
            else
                boss = killed->GetCreatureTemplate() &&
                       (killed->GetCreatureTemplate()->flags_extra & CREATURE_FLAG_EXTRA_DUNGEON_BOSS);

            if (boss)
            {
                if (run.credited.insert(entry).second)
                    run.encDone = uint32(run.credited.size());
                // all encounters (and, on the fallback path, the final boss) end the run
                if (run.encReq && run.encDone >= run.encReq &&
                    (curated || !run.finalEnc || run.credited.count(run.finalEnc)))
                {
                    run.finished = true;
                    done.owner   = run.owner;
                    done.dungeon = run.dungeon;
                    done.level   = run.level;
                    done.elapsed = uint32(time(nullptr) - run.start);
                    done.inTime  = done.elapsed <= run.timeLimit;
                    complete = true;
                }
            }
            else
            {
                if (run.trashDead < run.trashReq)
                    ++run.trashDead;
                // AFFIX: Bolstering — each trash death empowers later-spawning packs
                // (approximation: a per-run stack applied in OnCreatureAddWorld; the
                // retail instant-buff of nearby live mobs needs a grid searcher).
                if (run.bolstering && run.bolsterStacks < 30)
                    ++run.bolsterStacks;
            }
        }

        if (complete)
        {
            CompleteRun(player, done);
            return;
        }
        SendStateToInstance(player);
    }

    // Grant the keystone token + assign a starter dungeon/level if the player
    // has none yet. Called on login / level-up at max level (acquisition).
    void GrantOrAssignKeystone(Player* player)
    {
        if (!g_keystoneItem || g_dungeonIds.empty())
            return;
        uint32 guid = player->GetGUID().GetCounter();
        Keystone k  = LoadKeystone(guid);
        if (k.dungeon == 0 || k.level == 0)
        {
            uint32 dungeon = g_dungeonIds[urand(0, uint32(g_dungeonIds.size() - 1))];
            SaveKeystone(guid, dungeon, g_startLevel);
        }
        if (!player->HasItemCount(g_keystoneItem, 1))
        {
            player->AddItem(g_keystoneItem, 1);
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff00ccff[Mythic+]|r A Mythic Keystone has found its way into your bags. "
                "Socket it inside a dungeon to begin.");
        }
    }

    // ── Mythic menu (Option B) ────────────────────────────────────────────────
    // The level the next menu-armed run would use: the player's keystone level if
    // held (clamped to the scaling cap), else g_menuBaseLevel (Loom.Mplus.MenuBaseLevel).
    uint32 MenuRunLevel(Player* player)
    {
        Keystone k = LoadKeystone(player->GetGUID().GetCounter());
        uint32 level = (k.level > 0) ? k.level : g_menuBaseLevel;
        if (g_maxLevel && level > g_maxLevel)
            level = g_maxLevel;
        return level ? level : g_menuBaseLevel;
    }

    bool IsMythicEligible(Player* player)
    {
        // Eligible to arm Mythic intent at max level (M+ is a max-level activity).
        return player &&
               player->GetLevel() >= sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL);
    }

    void SendMenuState(Player* player)
    {
        if (!player)
            return;
        bool armed;
        {
            std::lock_guard<std::mutex> lock(g_intentMutex);
            auto it = g_mythicIntent.find(player->GetGUID().GetCounter());
            armed = (it != g_mythicIntent.end() && it->second);
        }
        bool available = IsMythicEligible(player);
        Loom::Send(player, Loom::SS::SEND_MYTHIC_MENU_STATE,
                   std::string(armed ? "1" : "0") + "," +
                   (available ? "1" : "0") + "," +
                   std::to_string(MenuRunLevel(player)));
    }

    void OnRequestMythicMenuState(Player* player, std::string const&)
    {
        SendMenuState(player);
    }

    // Arm/disarm the player's Mythic intent for the NEXT dungeon/raid entry.
    // body = "1" arm / "0" disarm. Arming requires max level (the entry hook does
    // the real dungeon/raid validation). Reply is always SS 2530 menu state.
    void OnRequestMythicMenuSet(Player* player, std::string const& body)
    {
        if (!player)
            return;
        bool want = (!body.empty() && body[0] == '1');
        if (want && !IsMythicEligible(player))
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Mythic]|r You must be max level to arm a Mythic run.");
            SendMenuState(player);
            return;
        }
        {
            std::lock_guard<std::mutex> lock(g_intentMutex);
            g_mythicIntent[player->GetGUID().GetCounter()] = want;
        }
        ChatHandler(player->GetSession()).PSendSysMessage(
            want ? "|cff00ccff[Mythic]|r Mythic intent ARMED. Your next dungeon or raid entry will be Mythic."
                 : "|cff00ccff[Mythic]|r Mythic intent disarmed.");
        SendMenuState(player);
    }

    // Called from the instance-entry hook. If the player's Mythic intent is armed
    // and they have entered a dungeon/raid with NO run already active in the
    // instance, arm a run via ArmRun (keystone level if held, else MenuBaseLevel)
    // and consume the intent flag. Silent no-op otherwise so a normal entry by a
    // non-intent player is unaffected.
    void OnInstanceEntryArm(Player* player)
    {
        if (!g_enabled || !player || !player->GetMap() || !player->GetMap()->IsDungeon())
            return;

        uint32 guid = player->GetGUID().GetCounter();
        {
            std::lock_guard<std::mutex> lock(g_intentMutex);
            auto it = g_mythicIntent.find(guid);
            if (it == g_mythicIntent.end() || !it->second)
                return;   // no intent armed -> do nothing (normal entry)
        }

        // A run may already be active in this instance (e.g. armed by a group
        // member who entered first, or a socketed keystone). If so, just resync
        // and clear our intent — don't double-arm.
        bool runActive = false;
        {
            std::lock_guard<std::mutex> lock(g_runsMutex);
            auto rit = g_runs.find(player->GetMap()->GetInstanceId());
            runActive = (rit != g_runs.end() && !rit->second.finished);
        }
        if (runActive)
        {
            {
                std::lock_guard<std::mutex> lock(g_intentMutex);
                g_mythicIntent[guid] = false;
            }
            SendState(player);
            SendMenuState(player);
            return;
        }

        // Resolve the dungeon id from the entered MAP (not a keystone): pick the
        // catalog dungeon whose map_id matches. Menu activation is map-driven, so
        // any rostered dungeon on this map qualifies.
        uint32 dungeonId = 0;
        for (auto const& kv : g_dungeons)
            if (kv.second.mapId == player->GetMapId())
            {
                dungeonId = kv.first;
                break;
            }
        if (!dungeonId)
        {
            // Not a rostered Mythic dungeon/raid — leave intent armed (player may
            // be passing through) but inform them quietly via menu state.
            SendMenuState(player);
            return;
        }

        uint32 level = MenuRunLevel(player);
        // Consume the intent BEFORE arming so a failed ArmRun (e.g. race) doesn't
        // loop; ArmRun emits its own success/fail messages + state.
        {
            std::lock_guard<std::mutex> lock(g_intentMutex);
            g_mythicIntent[guid] = false;
        }
        ArmRun(player, level, dungeonId);
        SendMenuState(player);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomMythicPlusPlayerScript : public PlayerScript
{
public:
    LoomMythicPlusPlayerScript() : PlayerScript("LoomMythicPlusPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO character_loom_mplus_keystone (guid, dungeon, level) VALUES ({}, 0, 0)",
            player->GetGUID().GetCounter());
        // Acquisition: at max level, ensure the player owns a keystone + has a
        // dungeon/level assigned. (Below max level, M+ is unavailable.)
        if (player->GetLevel() >= sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL))
            GrantOrAssignKeystone(player);
    }

    void OnPlayerLevelChanged(Player* player, uint8 /*oldLevel*/) override
    {
        if (!g_enabled || !player)
            return;
        if (player->GetLevel() >= sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL))
            GrantOrAssignKeystone(player);   // grant the first keystone on hitting cap
    }

    // Count kills inside an active run (see CountKill above).
    void OnPlayerCreatureKill(Player* player, Creature* killed) override
    {
        CountKill(player, killed);
    }

    // Pet/totem killing blows never reach OnPlayerCreatureKill — the core
    // routes them here with the owning player, which can be nullptr for
    // creature-owned pets (CountKill guards).
    void OnPlayerCreatureKilledByPet(Player* petOwner, Creature* killed) override
    {
        CountKill(petOwner, killed);
    }
};

// Scale instance creatures while a run is active (HP/damage by keystone level).
class LoomMythicPlusCreatureScript : public AllCreatureScript
{
public:
    LoomMythicPlusCreatureScript() : AllCreatureScript("LoomMythicPlusCreatureScript") {}

    void OnCreatureAddWorld(Creature* c) override
    {
        if (!g_enabled || !c || !c->GetMap() || !c->IsInWorld())
            return;
        if (c->IsPet() || c->IsTotem() || c->IsSummon())   // don't scale player-side units
            return;
        ScaleParams params;
        {
            std::lock_guard<std::mutex> lock(g_runsMutex);
            auto it = g_runs.find(c->GetMap()->GetInstanceId());
            if (it == g_runs.end() || it->second.finished)
                return;
            if (!ClaimScaling(c, it->second, params))
                return;
        }
        ApplyScaling(c, params);
    }
};

// Drop the in-memory run when its instance map is unloaded (abandon/reset path),
// and arm a menu-armed Mythic run on instance ENTRY (Option B second surface).
class LoomMythicPlusMapScript : public AllMapScript
{
public:
    LoomMythicPlusMapScript()
        : AllMapScript("LoomMythicPlusMapScript",
                       { ALLMAPHOOK_ON_DESTROY_MAP, ALLMAPHOOK_ON_PLAYER_ENTER_ALL,
                         ALLMAPHOOK_ON_MAP_UPDATE }) {}

    // Menu activation: if this player armed Mythic intent, turn their dungeon/raid
    // entry into a Mythic run (keystone level if held, else Loom.Mplus.MenuBaseLevel).
    void OnPlayerEnterAll(Map* map, Player* player) override
    {
        if (!g_enabled || !map || !map->IsDungeon())
            return;
        OnInstanceEntryArm(player);
    }

    // Periodic affix driver: tick Sanguine pools and Necrotic periodic damage for
    // any active run in this instance carrying those affixes. Gated so normal
    // dungeons (and runs without these affixes) do zero work.
    void OnMapUpdate(Map* map, uint32 diff) override
    {
        if (!g_enabled || !map || !map->IsDungeon())
            return;
        RunAffixFlags f = ActiveRunAffixes(map->GetInstanceId());
        if (!f.active)
            return;
        if (f.sanguine)
            Sanguine_TickMap(map, diff);
        if (f.necrotic)
            Necrotic_TickMap(map, diff);
    }

    void OnDestroyMap(Map* map) override
    {
        if (!g_enabled || !map || !map->IsDungeon())
            return;
        ClearInstanceAffixState(map);
        std::lock_guard<std::mutex> lock(g_runsMutex);
        g_runs.erase(map->GetInstanceId());
    }
};

// Combat/death affix hooks for Sanguine / Raging / Necrotic. Each gates on
// ActiveRunAffixes so it fires ONLY inside an instance with an active Mythic run
// carrying that affix — never in normal content.
class LoomMythicPlusUnitScript : public UnitScript
{
public:
    LoomMythicPlusUnitScript() : UnitScript("LoomMythicPlusUnitScript") {}

    // Combat damage inside an active run:
    //   • Raging  — a non-boss creature DAMAGED below 30% HP enrages; an enraged
    //               creature's OUTGOING damage is boosted +50% until it dies.
    //   • Necrotic — a creature melee/spell hit on a PLAYER stacks the debuff.
    void OnDamage(Unit* attacker, Unit* victim, uint32& damage) override
    {
        if (!g_enabled || !attacker || !victim)
            return;

        // Victim-side: a creature being damaged low enrages (Raging) — checked
        // even when a player/pet is the attacker, so burst still trips it.
        if (Creature* vc = victim->ToCreature())
            if (vc->GetMap() && vc->GetMap()->IsDungeon())
            {
                RunAffixFlags vf = ActiveRunAffixes(vc->GetMap()->GetInstanceId());
                if (vf.active && vf.raging && IsAffixTargetCreature(vc))
                    Raging_CheckEnrage(vc);
            }

        // Attacker-side: only creatures carry the outgoing affix effects.
        Creature* c = attacker->ToCreature();
        if (!c || !c->GetMap() || !c->GetMap()->IsDungeon())
            return;
        RunAffixFlags f = ActiveRunAffixes(c->GetMap()->GetInstanceId());
        if (!f.active || !IsAffixTargetCreature(c))
            return;

        if (f.raging)
        {
            Raging_CheckEnrage(c);   // also enrage on the way out if already low
            if (Raging_IsEnraged(c))
                damage = damage + uint32((RAGING_DMG_MUL - 1.0f) * damage);
        }
        if (f.necrotic)
            if (Player* p = victim->ToPlayer())
                Necrotic_OnMelee(p);
    }

    // Necrotic heal absorb: a player carrying stacks has incoming healing reduced
    // (10% per stack, fully absorbed at 10 stacks).
    //
    // SIGNATURE NOTE: AzerothCore's UnitScript::ModifyHealReceived is declared
    // (Unit* target, Unit* healer, uint32& heal, SpellInfo const*) but Unit::HealBySpell
    // calls it as sScriptMgr->ModifyHealReceived(this /*= the HEALER*/, healInfo.GetTarget()
    // /*= the heal RECIPIENT*/, heal, ...). The header's parameter NAMES are inverted
    // relative to the actual call: the first arg ("target") is the healer and the second
    // ("healer") is the wounded unit receiving the heal. Necrotic stacks live on the
    // RECIPIENT, so we read/absorb against the SECOND parameter, not the first.
    void ModifyHealReceived(Unit* /*healer (named 'target' in AC header)*/, Unit* recipient, uint32& heal, SpellInfo const* /*spellInfo*/) override
    {
        if (!g_enabled || !recipient)
            return;
        Player* player = recipient->ToPlayer();
        if (!player || !player->GetMap() || !player->GetMap()->IsDungeon())
            return;
        RunAffixFlags f = ActiveRunAffixes(player->GetMap()->GetInstanceId());
        if (!f.active || !f.necrotic)
            return;
        uint32 stacks = Necrotic_Stacks(player);
        if (!stacks)
            return;
        float reduce = std::min(1.0f, 0.10f * float(stacks));   // -10% per stack, capped at 100%
        heal = uint32(heal * (1.0f - reduce));
    }

    // Death: Sanguine drops a pool where non-boss trash fell; Raging forgets the
    // dead creature so its GUID can't linger as "enraged".
    void OnUnitDeath(Unit* unit, Unit* /*killer*/) override
    {
        if (!g_enabled || !unit)
            return;
        Creature* c = unit->ToCreature();
        if (!c || !c->GetMap() || !c->GetMap()->IsDungeon())
            return;
        RunAffixFlags f = ActiveRunAffixes(c->GetMap()->GetInstanceId());
        if (f.active && f.sanguine)
            Sanguine_OnCreatureDeath(c);
        if (f.active && f.raging)
            Raging_Forget(c->GetGUID());
    }
};

class LoomMythicPlusWorldScript : public WorldScript
{
public:
    LoomMythicPlusWorldScript() : WorldScript("LoomMythicPlusWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Mplus.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_keystoneItem  = sConfigMgr->GetOption<uint32>("Loom.Mplus.KeystoneItem", 700000);
        g_baseTimeLimit = sConfigMgr->GetOption<uint32>("Loom.Mplus.BaseTimeLimit", 1800);
        g_startLevel    = sConfigMgr->GetOption<uint32>("Loom.Mplus.StartLevel", 2);
        g_menuBaseLevel = sConfigMgr->GetOption<uint32>("Loom.Mplus.MenuBaseLevel", 2);
        LOG_INFO("module", "mod-loom: Mythic+ {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        LoadCatalog();
        Loom::RegisterHandler(Loom::CS::REQUEST_MPLUS_STATE,    OnRequestState);
        Loom::RegisterHandler(Loom::CS::REQUEST_MPLUS_ACTIVATE, OnActivate);
        Loom::RegisterHandler(Loom::CS::REQUEST_KEYSTONE_INFO,  OnRequestKeystoneInfo);
        Loom::RegisterHandler(Loom::CS::REQUEST_MPLUS_MAPDATA,  OnRequestMapData);
        // Mythic menu (Option B — second activation surface)
        Loom::RegisterHandler(Loom::CS::REQUEST_MYTHIC_MENU_SET,   OnRequestMythicMenuSet);
        Loom::RegisterHandler(Loom::CS::REQUEST_MYTHIC_MENU_STATE, OnRequestMythicMenuState);
    }
};

void AddSC_loom_mythicplus()
{
    new LoomMythicPlusPlayerScript();
    new LoomMythicPlusCreatureScript();
    new LoomMythicPlusMapScript();
    new LoomMythicPlusUnitScript();
    new LoomMythicPlusWorldScript();
}
