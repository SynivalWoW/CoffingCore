/*
 * CoffingQuest — mod-tower-of-souls — LoomVigil.cpp
 *
 * An endless, Gears-of-War "Horde"-style cooperative wave-defense mode.
 *
 * A run is a per-group instance of the mode that lives in its own client
 * PHASE (Player::SetPhaseMask), so concurrent groups never see each other's
 * mobs even though everyone shares the open-world Northrend map (571).
 *
 * Flow
 *   • `.vigil enter`  — starts a run. The party leader (or a solo player) and
 *     every grouped member within range are teleported to the staging area
 *     just outside Icecrown Citadel and placed into a fresh phase. Wave 1 begins.
 *   • Each wave lasts WaveDurationSeconds (default 300 = 5 min). During a wave,
 *     PacksPerWave (default 3) packs of MobsPerPack (default 20) enemies spawn,
 *     one pack every PackIntervalSeconds (default 10s) — 60 mobs per wave.
 *   • Mobs are drawn from a rotating enemy *type* (Vrykul → Beasts → Scourge →
 *     Demons → …); each pack rolls one entry from that type's catalog. Spawned
 *     mobs immediately charge the nearest run member (AttackStart).
 *   • When the wave timer elapses the next wave starts automatically and the
 *     difficulty multiplier steps up (HP + damage), forever.
 *   • The Last Vigil is a FIXED last stand at the Black Temple gates (map 530) —
 *     there is no mid-run relocation (RelocateAfterWave is retired). Each wave
 *     clear instead fully restores the defended objective (the Lich Phylactery).
 *   • `.vigil leave` (or logout / death-without-release handling) ends the run,
 *     despawns its mobs, restores the player's phase and teleports out.
 *   • `.vigil status` prints the run's current wave / best wave / time left.
 *
 * Scaling/phasing/timer mechanism is driven by a single WorldScript::OnUpdate
 * tick (millisecond diff, see World.cpp:1096 World::Update(uint32 diff) ->
 * World.cpp:1313 sScriptMgr->OnWorldUpdate(diff)). Per-run bookkeeping is kept
 * in a process-local registry keyed by the leader's ObjectGuid.
 *
 * Catalog + tunables come from SQL (mod_tower_of_souls_world.sql -> table
 * `loom_vigil_enemies`) and the conf (LoomVigil.*). Per-character best
 * wave is persisted to the characters DB (`character_loom_vigil`).
 *
 * NB on phase tokens: a phase is a 32-bit bitmask. We hand each concurrent run
 * a distinct single bit in the high range (1<<10 .. 1<<31) so runs are mutually
 * invisible and invisible to the normal world (phase 1). Up to 22 simultaneous
 * runs are supported; beyond that, enter is refused with a clear message.
 */

#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "CreatureAI.h"
#include "DatabaseEnv.h"
#include "Group.h"
#include "Guild.h"
#include "GuildMgr.h"
#include "Log.h"
#include "Map.h"
#include "ObjectAccessor.h"
#include "ObjectGuid.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "TemporarySummon.h"
#include "World.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "LoomComm.h"   // AAM0x9 addon transport (definitions link from mod-loom)

// Cross-module ties (CoffingQuest static module build — all modules compile into
// one library with a shared include path, so these resolve + link).
#include "GuildLevelMgr.h"   // mod-guild-levels: Vigil clears feed guild XP
#include "gv_common.h"       // mod-guild-village: header-only LoomTreasury (Coins/Souls tithe)

// mod-loom exposes the shared openable-cache granter (defined in LoomManastorm.cpp).
// mod-loom-vigil's own LoomComm.h does NOT carry this decl, so forward-declare it
// here; the symbol links from mod-loom (all modules share one static library).
namespace Loom { namespace Manastorm { uint32 GrantCacheForLevel(Player* player, uint32 bonusCaches); } }

using namespace Acore::ChatCommands;

// ─────────────────────────────────────────────────────────────────────────────
//  PLACEHOLDER_TODO coordinates — REFINE IN-GAME.
//
//  These are sourced from acore_world.areatrigger_teleport "exit" rows (the
//  world-side landing spot when you leave the instance), which puts the player
//  right at the dungeon's outdoor entrance on map 571 (Northrend). They are the
//  best-known coordinates but should be flown to and nudged in-game so the
//  staging pad sits on flat, walkable ground with room for 60 mobs.
//
//    ICC entrance     : areatrigger_teleport.ID 5668 "IceCrown Citadel (Exit)"
//    Ulduar entrance  : areatrigger_teleport.ID 5381 "Ulduar Raid exit"
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    // The Last Vigil — Black Temple exterior, map 530 (Shadowmoon Valley).
    // Geometry locked from the lead's in-game .gps survey (see
    // CoffingQuest_TheLastVigil_Overhaul.md §3). Players insert at the back
    // (Start, Y~710); the defended objective sits forward (Y~456); three spawn
    // rings form an arc in front (Y~560-610) to the Center / East / West, so the
    // siege comes from three sides and collapses onto the objective.
    constexpr uint32 TLV_MAP = 530;

    // Player insertion pad (Start). Placed AT the defended objective (not ~250yd
    // back) so defenders immediately SEE the Phylactery + the incoming siege. The
    // old Y~710 back-pad sat beyond the ~90yd view distance from both the objective
    // (Y~456, 255yd) and the nearest spawn ring (Y~611, 99yd), so a player standing
    // on the pad saw an empty field while the siege happened off-screen.
    constexpr float TLV_START_X = -3563.99f, TLV_START_Y = 450.00f, TLV_START_Z = 24.96f, TLV_START_O = 1.57f;

    // The defended objective (Lich Phylactery, creature 9240200).
    constexpr uint32 TLV_OBJECTIVE_ENTRY = 9240200;
    constexpr float TLV_OBJ_X = -3563.99f, TLV_OBJ_Y = 455.89f, TLV_OBJ_Z = 24.96f, TLV_OBJ_O = 1.57f;

    // Three enemy spawn rings: Center, East, West. Mobs ring-jitter around the
    // picked center (g_spawnRadius). Cadence opens flanks with depth (see
    // PickRingCenter): Center only w1-4, +East w5-9, all three from w10.
    constexpr float TLV_SPAWN_C_X = -3561.04f, TLV_SPAWN_C_Y = 611.07f, TLV_SPAWN_C_Z = 7.65f;
    constexpr float TLV_SPAWN_E_X = -3436.47f, TLV_SPAWN_E_Y = 564.07f, TLV_SPAWN_E_Z = 38.45f;
    constexpr float TLV_SPAWN_W_X = -3701.81f, TLV_SPAWN_W_Y = 562.28f, TLV_SPAWN_W_Z = 39.83f;
}

// ─────────────────────────────────────────────────────────────────────────────
//  Enemy catalog
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    enum TosEnemyType : uint8
    {
        TOS_TYPE_VRYKUL = 0,
        TOS_TYPE_BEAST  = 1,
        TOS_TYPE_SCOURGE = 2,
        TOS_TYPE_DEMON  = 3,
        TOS_TYPE_MAX    = 4,
    };

    // The Last Vigil re-theme: 0 Illidari, 1 Fel Demons, 2 Shadowmoon, 3 reserve.
    char const* TypeName(uint8 t)
    {
        switch (t)
        {
            case TOS_TYPE_VRYKUL:  return "Illidari";
            case TOS_TYPE_BEAST:   return "Fel Demons";
            case TOS_TYPE_SCOURGE: return "Shadowmoon";
            case TOS_TYPE_DEMON:   return "Voidsworn";
            default:               return "Unknown";
        }
    }

    // entry lists per type. Seeded from the conf at load (with hardcoded,
    // DB-verified faction-14/16/974 level-80 defaults), then overlaid by the
    // SQL catalog table `loom_vigil_enemies` if present.
    std::array<std::vector<uint32>, TOS_TYPE_MAX> g_catalog;

    // Boss pool (is_boss=1 rows of loom_vigil_enemies). Each boss is gated by
    // a min_wave; the every-10th boss wave rolls one boss whose min_wave <= the
    // current wave (heavy hitters surface only at depth). Empty pool ⇒ the engine
    // falls back to a 3x-scaled regular champion (legacy behaviour).
    struct TosBoss { uint32 entry = 0; uint32 minWave = 0; };
    std::vector<TosBoss> g_bossPool;

    void SeedDefaultCatalog()
    {
        // Defaults verified against acore_world.creature_template (lvl ~80,
        // npcflag=0, hostile faction per factiontemplate_dbc EnemyGroup=Player).
        g_catalog[TOS_TYPE_VRYKUL]  = { 28349, 28350, 31635 };          // Risen Vrykul Berserker/Magus, Vrykul Skeleton (faction 14)
        g_catalog[TOS_TYPE_BEAST]   = { 26683, 26685, 26686, 27228 };   // Frenzied Worgen, Massive Jormungar, Ferocious Rhino (974), Jormungar Worm (14)
        g_catalog[TOS_TYPE_SCOURGE] = { 28242, 32178, 31468, 32499 };   // Risen Reaver(14), Rampaging Ghoul(14), Plundering Geist(16), Shambling Zombie(16)
        g_catalog[TOS_TYPE_DEMON]   = { 31518, 32230, 33806, 34815 };   // Void Sentry(16), Void Lord(16), Void Beast(14), Felflame Infernal(14)
    }

    void OverlayCatalogFromConf()
    {
        // Optional override: comma-separated entry lists per type in the conf.
        // Empty value leaves the (default or SQL) list untouched.
        static char const* keys[TOS_TYPE_MAX] = {
            "LoomVigil.Enemies.Vrykul",
            "LoomVigil.Enemies.Beasts",
            "LoomVigil.Enemies.Scourge",
            "LoomVigil.Enemies.Demons",
        };
        for (uint8 t = 0; t < TOS_TYPE_MAX; ++t)
        {
            std::string csv = sConfigMgr->GetOption<std::string>(keys[t], "");
            if (csv.empty())
                continue;
            std::vector<uint32> list;
            std::string token;
            for (char c : csv)
            {
                if (c == ',' || c == ' ')
                {
                    if (!token.empty()) { list.push_back(uint32(strtoul(token.c_str(), nullptr, 10))); token.clear(); }
                }
                else
                    token.push_back(c);
            }
            if (!token.empty())
                list.push_back(uint32(strtoul(token.c_str(), nullptr, 10)));
            if (!list.empty())
                g_catalog[t] = std::move(list);
        }
    }

    // Creature templates load AFTER the boot-time config pass, so the validating
    // SQL load must wait for OnStartup (which sets this). Without the gate the
    // boot pass "skips" every catalog row with a bogus has-no-template warning.
    bool g_worldReady = false;

    void LoadCatalogFromDB()
    {
        if (!g_worldReady)
            return;   // OnStartup re-runs this once ObjectMgr is populated

        // `loom_vigil_enemies` (acore_world): enemy_type 0..3, creature_entry,
        // is_boss, min_wave. The LastVigil_enemies.sql / _objective.sql add the
        // is_boss + min_wave columns (guarded ALTER). If they are missing the
        // SELECT errors and we keep the seeded/conf regular catalog (boss waves
        // then fall back to a scaled regular champion). is_boss=1 rows feed the
        // boss pool; is_boss=0 rows feed the per-type regular pools.
        QueryResult res = WorldDatabase.Query(
            "SELECT enemy_type, creature_entry, is_boss, min_wave FROM loom_vigil_enemies "
            "ORDER BY is_boss, enemy_type");
        if (!res)
        {
            LOG_WARN("module", "mod-tower-of-souls: loom_vigil_enemies not found or missing "
                     "is_boss/min_wave columns — keeping seeded catalog (no boss pool). Apply "
                     "LastVigil_enemies.sql + LastVigil_objective.sql.");
            return;
        }

        std::array<std::vector<uint32>, TOS_TYPE_MAX> loaded;
        std::vector<TosBoss> bosses;
        do
        {
            Field* f = res->Fetch();
            uint8  type    = f[0].Get<uint8>();
            uint32 entry   = f[1].Get<uint32>();
            bool   isBoss  = f[2].Get<uint8>() != 0;
            uint32 minWave = f[3].Get<uint32>();
            if (!entry)
                continue;
            if (!sObjectMgr->GetCreatureTemplate(entry))
            {
                LOG_WARN("module", "mod-tower-of-souls: catalog entry {} (type {}, boss {}) has no creature_template; skipped.",
                         entry, uint32(type), uint32(isBoss));
                continue;
            }
            if (isBoss)
                bosses.push_back(TosBoss{ entry, minWave });
            else if (type < TOS_TYPE_MAX)
                loaded[type].push_back(entry);
        } while (res->NextRow());

        for (uint8 t = 0; t < TOS_TYPE_MAX; ++t)
            if (!loaded[t].empty())
                g_catalog[t] = std::move(loaded[t]);
        if (!bosses.empty())
            g_bossPool = std::move(bosses);

        LOG_INFO("module", "mod-tower-of-souls: catalog loaded — {} boss entries, regular pools [{},{},{},{}].",
                 uint32(g_bossPool.size()),
                 uint32(g_catalog[0].size()), uint32(g_catalog[1].size()),
                 uint32(g_catalog[2].size()), uint32(g_catalog[3].size()));
    }

    // Pick a boss whose min_wave gate is satisfied at the current wave. Returns 0
    // if the boss pool is empty or none qualify (caller falls back to a champion).
    uint32 PickBoss(uint32 wave)
    {
        if (g_bossPool.empty())
            return 0;
        std::vector<uint32> eligible;
        eligible.reserve(g_bossPool.size());
        for (TosBoss const& b : g_bossPool)
            if (b.minWave <= wave)
                eligible.push_back(b.entry);
        if (eligible.empty())
            return 0;
        return eligible[urand(0, uint32(eligible.size() - 1))];
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Tunables (conf-driven)
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    bool   g_enabled            = true;
    uint32 g_mobsPerPack        = 20;
    uint32 g_packsPerWave       = 3;
    uint32 g_packIntervalSec    = 10;
    uint32 g_waveDurationSec    = 300;
    uint32 g_relocateAfterWave  = 25;
    uint32 g_requiredLevel      = 1;      // gate; 0 = no requirement. Lv1+ so leveling
                                          // chars can run Vigil — caches band by level.
    float  g_hpPerWavePct       = 5.0f;   // +% creature HP per wave beyond wave 1
    float  g_dmgPerWavePct      = 3.0f;   // +% creature damage per wave beyond wave 1
    float  g_spawnRadius        = 25.0f;  // ring radius mobs spawn around the staging pad
    uint32 g_mobDespawnGraceSec = 30;     // corpse linger after a run ends / mob dies
    // Reward economy (0 = use the per-wave formula default).
    uint32 g_shardPerWave       = 0;      // Soul-Shards per cleared wave (default wave/2)
    uint32 g_coinPerWave        = 0;      // Coins per cleared wave (default wave*10)
    uint32 g_bossBonusShards    = 0;      // extra Soul-Shards on a boss wave (default wave*0.75)
    uint32 g_bossBonusCoins     = 0;      // extra Coins on a boss wave (default wave*15)
    uint32 g_memberAutoRemoveMs = 120000; // auto-remove a downed member after this long (2 min)
    uint32 g_requiredLevelForTests = 0;   // 0 = use g_requiredLevel; >0 overrides the gate (testing)
    uint32 g_countdownSeconds   = 30;     // pre-wave countdown duration (seconds)
    bool   g_enableCountdown    = true;   // countdown before wave 1 (force-start with .vigil start)

    // The Last Vigil — defended objective (Lich Phylactery) tunables.
    uint32 g_objHpPerLevel      = 6250000;   // HP per avg group level (lvl-80 group => 500M cap)
    uint32 g_objHpCap           = 500000000; // hard HP cap
    float  g_objThreatBaseline  = 3000000.f; // seeded threat on each enemy so it sieges the objective
    float  g_objRegenPctPerSec  = 0.001f;    // % of max HP regenerated per second (in AND out of combat)

    // Phase-4 cross-ties: each cleared wave feeds the guild's level + stronghold.
    bool   g_guildXpEnable      = true;      // Vigil clears award guild XP (mod-guild-levels)
    uint32 g_guildXpPerWave     = 500;       // guild XP per cleared wave * wave number
    uint32 g_guildXpBossBonus   = 750;       // extra guild XP * wave on a boss-wave clear
    bool   g_titheEnable        = true;      // a cut of each wave's reward feeds the stronghold treasury
    float  g_titheCoinPct       = 0.10f;     // % of the wave's Coins added to treasury bulk (Coins)
    float  g_titheShardPct      = 0.10f;     // % of the wave's Soul-Shards added to treasury rare (Souls)
    float  g_objGuildLevelHpPct = 2.0f;      // +% objective HP per guild level (loop-closer; 0 = off)

    // B4/B5/B6 reward inheritance: every cleared wave grants the player direct XP
    // and an openable Manastorm Reliquary cache (chosen by class archetype + level
    // band). Boss waves (wave % 10 == 0) grant extra caches.
    float  g_vigilXpPctPerWave   = 0.02f;    // fraction of PLAYER_NEXT_LEVEL_XP per cleared wave * wave number
    bool   g_vigilCachesEnable   = true;     // grant Manastorm Reliquary caches per cleared wave
    uint32 g_vigilBossBonusCaches = 1;       // extra caches granted on a boss-wave clear
}

// ─────────────────────────────────────────────────────────────────────────────
//  Run registry
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    // Phase tokens: hand each run one distinct high bit. Bit 0 (phase 1) is the
    // normal world; we use bits 10..31 so we never collide with the common
    // low-bit phasing other systems use.
    constexpr uint32 TOS_PHASE_FIRST_BIT = 10;
    constexpr uint32 TOS_PHASE_LAST_BIT  = 31;

    struct TosRun
    {
        ObjectGuid leaderGuid;                  // registry key (leader / solo player)
        std::unordered_set<ObjectGuid> members; // players currently in this run
        uint32 phaseMask        = 0;            // the unique phase bit for this run

        enum CountdownState : uint8 { COUNTDOWN_NONE = 0, COUNTDOWN_ACTIVE = 1, COUNTDOWN_EXPIRED = 2 };
        CountdownState countdownPhase = COUNTDOWN_NONE;  // pre-wave countdown tracking
        uint32 countdownTimeLeftMs    = 0;      // ms remaining in the pre-wave countdown

        uint32 wave             = 0;            // current wave number (1-based once started)
        uint32 waveTimeLeftMs   = 0;            // ms remaining in the current wave
        uint32 packsSpawned     = 0;            // packs spawned so far this wave
        uint32 nextPackInMs     = 0;            // ms until the next pack spawns
        uint8  typeCursor       = 0;            // rotates the enemy type each pack
        uint32 ringCursor       = 0;            // round-robins the 3 spawn rings (C/E/W)
        bool   spawningArmed    = false;        // packs may spawn only after a member
                                                // has actually arrived on the staging
                                                // map (far-teleport is deferred; see
                                                // OnPlayerMapChanged). Prevents the
                                                // silent no-spawn race.

        uint32 mapId            = TLV_MAP;
        float  padX = TLV_START_X, padY = TLV_START_Y, padZ = TLV_START_Z, padO = TLV_START_O;

        std::string runTitle;                   // "<Guild>'s Last Vigil" / "Nameless Vigil"
        uint32      guildId = 0;                 // leader's guild (0 = ungrouped/guildless); cross-ties target

        // The defended objective (Lich Phylactery). Spawned lazily once a member
        // lands on the map; death ends the run.
        ObjectGuid objectiveGuid;               // empty until spawned
        uint32     objectiveMaxHp = 0;          // for regen / wave-heal

        std::vector<ObjectGuid> liveMobs;       // summoned creatures for cleanup

        // Rewards accumulated this run; granted to each member on EndRun.
        uint32 totalShards  = 0;                // Soul-Shards (item 1297308)
        uint32 totalCoins   = 0;                // Ser Coffington's Coins (item 1297307)
        uint32 bossWaveFlag = 0;                // 1 if the current wave is a boss wave

        // Death handling: per-member alive flag + ms since death (auto-remove timer).
        std::unordered_map<ObjectGuid, bool>   memberStatus;
        std::unordered_map<ObjectGuid, uint32> memberDeathTimeMs;
    };

    std::unordered_map<ObjectGuid, TosRun> g_runs;       // leaderGuid -> run
    std::unordered_map<ObjectGuid, ObjectGuid> g_playerToRun; // anyMember -> leaderGuid

    uint32 g_phaseInUse = 0; // bitset of which run-phase bits are taken

    uint32 AllocPhaseBit()
    {
        for (uint32 bit = TOS_PHASE_FIRST_BIT; bit <= TOS_PHASE_LAST_BIT; ++bit)
        {
            uint32 mask = (1u << bit);
            if (!(g_phaseInUse & mask))
            {
                g_phaseInUse |= mask;
                return mask;
            }
        }
        return 0; // none free
    }

    void FreePhaseBit(uint32 mask)
    {
        g_phaseInUse &= ~mask;
    }

    TosRun* FindRunForPlayer(ObjectGuid playerGuid)
    {
        auto it = g_playerToRun.find(playerGuid);
        if (it == g_playerToRun.end())
            return nullptr;
        auto rit = g_runs.find(it->second);
        return rit == g_runs.end() ? nullptr : &rit->second;
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Persistence (characters DB: best wave per character)
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    void EnsureCharRow(uint32 guidLow)
    {
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO character_loom_vigil (guid, best_wave, runs) VALUES ({}, 0, 0)", guidLow);
    }

    uint32 GetBestWave(uint32 guidLow)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT best_wave FROM character_loom_vigil WHERE guid = {}", guidLow))
            return r->Fetch()[0].Get<uint32>();
        return 0;
    }

    void RecordBestWave(uint32 guidLow, uint32 wave)
    {
        EnsureCharRow(guidLow);
        CharacterDatabase.Execute(
            "UPDATE character_loom_vigil SET best_wave = GREATEST(best_wave, {}) WHERE guid = {}",
            wave, guidLow);
    }

    void IncrementRuns(uint32 guidLow)
    {
        EnsureCharRow(guidLow);
        CharacterDatabase.Execute(
            "UPDATE character_loom_vigil SET runs = runs + 1 WHERE guid = {}", guidLow);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Run mechanics
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    // Forward declarations (definitions appear later in this namespace; the
    // earlier functions reference them).
    Player* SelectNearestRunMember(TosRun const& run, Creature* from);
    // Defined in the addon-transport block further down; UpdateRun re-pushes the
    // panel state when a run first arms (bug-1/bug-2 fix).
    void SendTowerState(Player* player);

    void Announce(TosRun const& run, std::string const& msg)
    {
        for (ObjectGuid g : run.members)
            if (Player* p = ObjectAccessor::FindPlayer(g))
                ChatHandler(p->GetSession()).PSendSysMessage("{}", msg);
    }

    // Pick a live anchor player for this run (the leader if present, else any
    // member that is in world). Returns nullptr if the run has no one online.
    Player* RunAnchor(TosRun const& run)
    {
        if (Player* lead = ObjectAccessor::FindPlayer(run.leaderGuid))
            if (lead->IsInWorld())
                return lead;
        for (ObjectGuid g : run.members)
            if (Player* p = ObjectAccessor::FindPlayer(g))
                if (p->IsInWorld())
                    return p;
        return nullptr;
    }

    // ── The Last Vigil: the defended objective (Lich Phylactery) ─────────────
    // Resolve the live objective creature for a run. Must resolve via a member
    // actually on the run map (the objective lives there); a still-loading anchor
    // on another map would otherwise resolve to nullptr and falsely report the
    // objective gone. Sets onMap=true iff at least one member is on the run map
    // (so callers can distinguish "fallen" from "no one present to resolve it").
    Creature* GetObjectiveEx(TosRun const& run, bool& onMap)
    {
        onMap = false;
        if (run.objectiveGuid.IsEmpty())
            return nullptr;
        for (ObjectGuid g : run.members)
            if (Player* p = ObjectAccessor::FindPlayer(g))
                if (p->IsInWorld() && p->GetMapId() == run.mapId)
                {
                    onMap = true;
                    return p->GetMap()->GetCreature(run.objectiveGuid);
                }
        return nullptr;
    }

    Creature* GetObjective(TosRun const& run)
    {
        bool onMap = false;
        return GetObjectiveEx(run, onMap);
    }

    uint32 AverageGroupLevel(TosRun const& run)
    {
        uint32 sum = 0, n = 0;
        for (ObjectGuid g : run.members)
            if (Player* p = ObjectAccessor::FindPlayer(g))
            {
                sum += p->GetLevel();
                ++n;
            }
        return n ? (sum / n) : 80u;
    }

    // Spawn the phylactery once a member has actually landed on the run map. HP
    // scales with the group's average level (capped); armor fixed; permanent
    // shadow visuals; passive + immune-to-PC so only the besiegers attack it.
    void EnsureObjective(TosRun& run)
    {
        if (!run.objectiveGuid.IsEmpty())
            return;  // already spawned
        Player* anchor = RunAnchor(run);
        if (!anchor || !anchor->IsInWorld() || anchor->GetMapId() != run.mapId)
            return;

        TempSummon* obj = anchor->SummonCreature(
            TLV_OBJECTIVE_ENTRY, TLV_OBJ_X, TLV_OBJ_Y, TLV_OBJ_Z, TLV_OBJ_O,
            TEMPSUMMON_MANUAL_DESPAWN);
        if (!obj)
        {
            LOG_WARN("module", "mod-tower-of-souls: failed to summon objective {} for run {}.",
                     TLV_OBJECTIVE_ENTRY, run.leaderGuid.ToString());
            return;
        }
        obj->SetPhaseMask(run.phaseMask, true);

        // HP: PerLevel * avgLevel * groupFactor * guildBonus, hard-capped. A lvl-80
        // group hits the cap; lower-level groups scale down.
        double groupFactor = 1.0 + 0.25 * double(run.members.empty() ? 0 : run.members.size() - 1);

        // Phase-4 loop-closer: the guild's level fortifies the objective. This is
        // what makes Vigil-fed guild progression tangibly help the next Vigil —
        // Vigil → guild XP → guild level → sturdier objective → deeper Vigil.
        double guildBonus = 1.0;
        if (run.guildId && g_objGuildLevelHpPct > 0.0f)
        {
            GuildProgressState st{};
            if (sGuildLevelMgr->LoadProgress(run.guildId, st))
                guildBonus = 1.0 + (double(g_objGuildLevelHpPct) / 100.0) * double(st.level);
        }

        uint64 hp64 = uint64(g_objHpPerLevel) * uint64(AverageGroupLevel(run));
        hp64 = uint64(double(hp64) * groupFactor * guildBonus);
        if (hp64 > g_objHpCap) hp64 = g_objHpCap;
        if (hp64 < 1) hp64 = 1;
        uint32 hp = uint32(hp64);
        obj->SetCreateHealth(hp);
        obj->SetMaxHealth(hp);
        obj->SetHealth(hp);
        run.objectiveMaxHp = hp;

        // Armor (resistance school 0 = physical armor). UNIT_FIELD_RESISTANCES is
        // an INT field — write it as an int, not a float bit-pattern.
        obj->SetStatInt32Value(UNIT_FIELD_RESISTANCES, 500);

        // Stationary, passive, untargetable by players, attacked by the siege.
        obj->SetReactState(REACT_PASSIVE);
        obj->SetImmuneToPC(true);
        obj->SetImmuneToNPC(false);

        // Permanent shadow visuals.
        obj->AddAura(15473, obj);   // Shadowform silhouette
        obj->AddAura(72523, obj);   // Shadowmourne Visual High (dark shroud)

        run.objectiveGuid = obj->GetGUID();
        LOG_INFO("module", "mod-tower-of-souls: objective spawned for run {} (hp {}).",
                 run.leaderGuid.ToString(), hp);
    }

    // Resolve the true ground/water surface at (x,y) and write it back to z. Probes from
    // well ABOVE the given z, so a z that is BELOW the terrain (the fall-through case) still
    // resolves UPWARD to the surface (a probe from z itself would search downward and miss it).
    // Returns true when a valid surface was found. (user 2026-07-05: players fell through the
    // map on Vigil start because the pad's literal Z was below the real terrain.)
    bool SnapZToGround(Map* map, uint32 phaseMask, float x, float y, float& z)
    {
        if (!map) return false;
        float ground = z;
        float resolved = map->GetWaterOrGroundLevel(phaseMask, x, y, z + 50.0f, &ground);
        if (resolved > INVALID_HEIGHT) { z = resolved; return true; }
        return false;
    }

    // Remove a player from a run's bookkeeping and restore their phase.
    void DetachPlayer(TosRun& run, ObjectGuid guid, bool teleportOut)
    {
        run.members.erase(guid);
        g_playerToRun.erase(guid);

        if (Player* p = ObjectAccessor::FindPlayer(guid))
        {
            RecordBestWave(p->GetGUID().GetCounter(), run.wave);
            p->SetPhaseMask(PHASEMASK_NORMAL, true);
            if (teleportOut)
            {
                float tz = TLV_START_Z;
                if (p->IsInWorld() && p->GetMapId() == TLV_MAP)
                    SnapZToGround(p->GetMap(), PHASEMASK_NORMAL, TLV_START_X, TLV_START_Y, tz);
                p->TeleportTo(TLV_MAP, TLV_START_X, TLV_START_Y, tz, TLV_START_O);
            }
        }
    }

    // Tear a run down completely: despawn mobs, detach everyone, free the phase.
    void EndRun(ObjectGuid leaderGuid, bool teleportOut, char const* reason)
    {
        auto it = g_runs.find(leaderGuid);
        if (it == g_runs.end())
            return;
        TosRun& run = it->second;

        // Award accumulated Soul-Shards / Coins to each member before teardown.
        if (run.totalShards || run.totalCoins)
            for (ObjectGuid g : run.members)
                if (Player* p = ObjectAccessor::FindPlayer(g))
                {
                    if (run.totalShards) p->AddItem(1297308, run.totalShards);   // Soul-Shards
                    if (run.totalCoins)  p->AddItem(1297307, run.totalCoins);    // Ser Coffington's Coins
                }

        std::string endMsg = "|cffff4444[The Last Vigil]|r The run has ended";
        if (reason)
            endMsg += std::string(" — ") + reason;
        endMsg += ". Best wave |cffffd700" + std::to_string(run.wave) + "|r.";
        Announce(run, endMsg);

        // Reward summary. Coins/Soul-Shards are banked and handed above; experience
        // and Manastorm Reliquary caches were granted live on each wave clear (B4/B5/B6).
        std::string rewardMsg = "|cff33ff99[The Last Vigil]|r Spoils: |cffffffff"
                                + std::to_string(run.totalShards) + "|r Soul-Shards, |cffffffff"
                                + std::to_string(run.totalCoins) + "|r Coins";
        rewardMsg += ", plus experience";
        if (g_vigilCachesEnable)
            rewardMsg += " and Reliquary caches";
        rewardMsg += " earned each wave.";
        Announce(run, rewardMsg);

        // Despawn mobs + the objective via the map of an anchor (if any member is
        // still online).
        if (Player* anchor = RunAnchor(run))
        {
            Map* map = anchor->GetMap();
            for (ObjectGuid mg : run.liveMobs)
                if (Creature* c = map->GetCreature(mg))
                    c->DespawnOrUnsummon();
            if (!run.objectiveGuid.IsEmpty())
                if (Creature* obj = map->GetCreature(run.objectiveGuid))
                    obj->DespawnOrUnsummon();
        }
        run.liveMobs.clear();
        run.objectiveGuid.Clear();

        // Detach remaining members (copy first — DetachPlayer mutates the set).
        std::vector<ObjectGuid> snapshot(run.members.begin(), run.members.end());
        for (ObjectGuid g : snapshot)
            DetachPlayer(run, g, teleportOut);

        FreePhaseBit(run.phaseMask);
        g_runs.erase(it);

        LOG_INFO("module", "mod-tower-of-souls: run (leader {}) ended ({}).",
                 leaderGuid.ToString(), reason ? reason : "n/a");
    }

    // Compute the current HP/damage multiplier for a wave.
    float WaveHpMult(uint32 wave)  { return 1.0f + (g_hpPerWavePct  / 100.0f) * float(wave > 0 ? wave - 1 : 0); }
    float WaveDmgMult(uint32 wave) { return 1.0f + (g_dmgPerWavePct / 100.0f) * float(wave > 0 ? wave - 1 : 0); }

    // Gears-of-War Horde scaling: more mobs per pack + shorter pack interval each wave.
    uint32 ScaledMobsPerPack(uint32 wave)
    {
        if (wave < 1) return g_mobsPerPack;
        return uint32(float(g_mobsPerPack) * (1.0f + 0.10f * float(wave - 1)));  // +10%/wave
    }
    uint32 ScaledPackIntervalSec(uint32 wave)
    {
        if (wave < 1) return g_packIntervalSec;
        float reduce = float(std::min(wave - 1, 8u));                            // -5%/wave, caps at -40% (wave 9)
        return uint32(std::max(1.0f, float(g_packIntervalSec) * (1.0f - 0.05f * reduce)));
    }

    // Round-robin the active spawn rings. Cadence opens flanks with depth:
    // Center only (waves 1-4), +East (5-9), all three from wave 10.
    struct RingCenter { float x; float y; float z; char const* name; };
    RingCenter PickRingCenter(TosRun& run)
    {
        uint32 ringsAvailable = 1;
        if (run.wave >= 10)     ringsAvailable = 3;
        else if (run.wave >= 5) ringsAvailable = 2;
        uint32 pick = run.ringCursor % ringsAvailable;
        ++run.ringCursor;
        switch (pick)
        {
            case 1:  return { TLV_SPAWN_E_X, TLV_SPAWN_E_Y, TLV_SPAWN_E_Z, "East" };
            case 2:  return { TLV_SPAWN_W_X, TLV_SPAWN_W_Y, TLV_SPAWN_W_Z, "West" };
            default: return { TLV_SPAWN_C_X, TLV_SPAWN_C_Y, TLV_SPAWN_C_Z, "Center" };
        }
    }

    // Spawn one pack of besiegers from a rotating ring. They are seeded onto the
    // objective's threat at the baseline so they collapse onto it (players who
    // out-threat peel them). On a boss wave, spawns a single boss from the boss
    // pool (or, if the pool is empty/ungated, a 3x-scaled regular champion).
    void SpawnPack(TosRun& run, bool bossWave = false)
    {
        Player* anchor = RunAnchor(run);
        if (!anchor)
        {
            // No in-world member to summon against — almost always because the
            // run's players are still mid-far-teleport (the client has not yet
            // acked the worldport, so IsInWorld() is false). Surface it instead
            // of failing invisibly.
            LOG_WARN("module", "mod-tower-of-souls: SpawnPack skipped — no in-world anchor "
                     "(players still teleporting?) for run {}.", run.leaderGuid.ToString());
            return;
        }

        RingCenter ring = PickRingCenter(run);
        Creature*  objective = GetObjective(run);

        float hpMult  = WaveHpMult(run.wave);
        float dmgMult = WaveDmgMult(run.wave);

        // Boss wave: pull one boss from the boss pool (already beefy — no extra
        // multiplier). If none qualify, fall back to a 3x-scaled regular champion.
        uint32 bossEntry     = 0;
        bool   champFallback = false;
        if (bossWave)
        {
            bossEntry = PickBoss(run.wave);
            if (!bossEntry) { champFallback = true; hpMult *= 3.0f; dmgMult *= 3.0f; }
        }

        // Regular-pool type (also used for the champion fallback + announce).
        uint8 type = run.typeCursor % TOS_TYPE_MAX;
        run.typeCursor = (run.typeCursor + 1) % TOS_TYPE_MAX;
        std::vector<uint32> const& pool = g_catalog[type];

        bool needPool = !bossWave || champFallback;
        if (needPool && pool.empty())
        {
            LOG_WARN("module", "mod-tower-of-souls: empty catalog for type {} ({}); pack skipped.",
                     uint32(type), TypeName(type));
            return;
        }

        uint32 despawnMs = (g_waveDurationSec + g_mobDespawnGraceSec) * 1000u;
        Map* map = anchor->GetMap();
        uint32 spawned = 0;
        uint32 countToSpawn = bossWave ? 1u : g_mobsPerPack;

        for (uint32 i = 0; i < countToSpawn; ++i)
        {
            uint32 entry = (bossWave && !champFallback)
                         ? bossEntry
                         : pool[urand(0, uint32(pool.size() - 1))];
            if (!entry)
                continue;

            // Ring + jitter around the picked spawn ring so mobs don't stack.
            float angle  = frand(0.0f, 2.0f * float(M_PI));
            float radius = frand(g_spawnRadius * 0.4f, g_spawnRadius);
            float x = ring.x + radius * std::cos(angle);
            float y = ring.y + radius * std::sin(angle);
            float z = ring.z;
            // Snap Z to ground/water so mobs don't spawn floating or underground.
            float ground = z;
            float resolved = map->GetWaterOrGroundLevel(run.phaseMask, x, y, z + 5.0f, &ground);
            if (resolved > INVALID_HEIGHT)
                z = resolved;

            // Face the objective so the besieger marches on it.
            float facing = std::atan2(TLV_OBJ_Y - y, TLV_OBJ_X - x);

            // Summon ON the anchor so the creature inherits the run's phase mask
            // (Object.cpp Map::SummonCreature: summon->SetPhaseMask(summoner->GetPhaseMask())).
            TempSummon* summon = anchor->SummonCreature(entry, x, y, z, facing,
                                                        TEMPSUMMON_TIMED_DESPAWN, despawnMs);
            if (!summon)
                continue;

            // Belt-and-suspenders: force the run phase explicitly.
            summon->SetPhaseMask(run.phaseMask, true);

            // Scale this wave's difficulty.
            if (hpMult > 1.0f)
            {
                uint32 maxHp = uint32(float(summon->GetMaxHealth()) * hpMult);
                if (maxHp < 1) maxHp = 1;
                summon->SetMaxHealth(maxHp);
                summon->SetCreateHealth(maxHp);
                summon->SetHealth(maxHp);
            }
            if (dmgMult > 1.0f)
            {
                summon->SetBaseWeaponDamage(BASE_ATTACK, MINDAMAGE, summon->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) * dmgMult);
                summon->SetBaseWeaponDamage(BASE_ATTACK, MAXDAMAGE, summon->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE) * dmgMult);
            }

            // Anchor home here so it doesn't try to evade back to its DB spawn.
            summon->SetHomePosition(x, y, z, summon->GetOrientation());

            // Siege the objective: seed it on threat at the baseline so the enemy
            // paths to and attacks it; players who out-threat peel it. If the
            // objective isn't up yet, fall back to charging the nearest member.
            if (objective && summon->AI())
            {
                summon->AI()->AttackStart(objective);
                summon->AddThreat(objective, g_objThreatBaseline);
            }
            else if (Player* target = SelectNearestRunMember(run, summon))
            {
                if (summon->AI())
                    summon->AI()->AttackStart(target);
            }

            run.liveMobs.push_back(summon->GetGUID());
            ++spawned;
        }

        ++run.packsSpawned;
        if (bossWave)
        {
            std::string bossName = "Champion";
            if (!champFallback)
                if (CreatureTemplate const* ct = sObjectMgr->GetCreatureTemplate(bossEntry))
                    bossName = ct->Name;
            Announce(run, "|cffff4444[The Last Vigil]|r |cffff0000" + bossName +
                          "|r assaults the line from the |cffff8800" + ring.name + "|r!");
        }
        else
            Announce(run, "|cffff4444[The Last Vigil]|r A pack of |cffffd700" + std::to_string(spawned) +
                          "|r |cffff8800" + TypeName(type) + "|r surges in from the |cffffd700" +
                          ring.name + "|r!");
    }

    // Nearest member of the run to a creature (for initial aggro).
    Player* SelectNearestRunMember(TosRun const& run, Creature* from)
    {
        Player* best = nullptr;
        float   bestDist = 0.0f;
        for (ObjectGuid g : run.members)
        {
            Player* p = ObjectAccessor::FindPlayer(g);
            if (!p || !p->IsInWorld() || !p->IsAlive())
                continue;
            if (p->GetMapId() != from->GetMapId())
                continue;
            float d = from->GetDistance(p);
            if (!best || d < bestDist)
            {
                best = p;
                bestDist = d;
            }
        }
        return best;
    }

    // Start a brand-new wave (or the first one). Resets pack counters.
    void BeginWave(TosRun& run, uint32 waveNumber)
    {
        run.wave          = waveNumber;
        run.waveTimeLeftMs = g_waveDurationSec * 1000u;
        run.packsSpawned  = 0;
        run.nextPackInMs  = 0; // first pack spawns on the next tick

        // Wave 1 opens with a Horde-mode countdown; .vigil start force-begins it.
        if (waveNumber == 1 && g_enableCountdown)
        {
            run.countdownPhase = TosRun::COUNTDOWN_ACTIVE;
            run.countdownTimeLeftMs = g_countdownSeconds * 1000u;
            Announce(run, "|cff33ff99[The Last Vigil]|r The siege begins in |cffffd700"
                          + std::to_string(g_countdownSeconds) + "s|r. Use |cffffffff.vigil start|r to begin now.");
        }
        else
        {
            run.countdownPhase = TosRun::COUNTDOWN_NONE;
            run.countdownTimeLeftMs = 0;
        }

        // Bank rewards for the wave that just finished (waveNumber-1).
        if (waveNumber > 1)
        {
            uint32 prev    = waveNumber - 1;
            bool   wasBoss = (prev % 10 == 0);
            uint32 shards  = g_shardPerWave ? g_shardPerWave : (prev / 2);
            uint32 coins   = g_coinPerWave  ? g_coinPerWave  : (prev * 10);
            if (wasBoss)
            {
                shards += g_bossBonusShards ? g_bossBonusShards : uint32(float(prev) * 0.75f);
                coins  += g_bossBonusCoins  ? g_bossBonusCoins  : (prev * 15);
            }
            run.totalShards += shards;
            run.totalCoins  += coins;

            // ── B4/B5/B6 reward inheritance: per-member XP + Manastorm caches ──
            // Runs for EVERY member (guilded or not), only on an actual wave clear.
            {
                uint32 bonusCaches = wasBoss ? g_vigilBossBonusCaches : 0;
                uint32 maxLevel = sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL);
                for (ObjectGuid g : run.members)
                {
                    Player* p = ObjectAccessor::FindPlayer(g);
                    if (!p)
                        continue;

                    // (B4) Direct XP for clearing the wave — scales with the wave
                    // number just cleared. Skip players already at the cap.
                    if (p->GetLevel() < maxLevel)
                    {
                        uint32 xp = uint32(float(p->GetUInt32Value(PLAYER_NEXT_LEVEL_XP))
                                           * g_vigilXpPctPerWave * float(prev));
                        if (xp)
                            p->GiveXP(xp, nullptr);
                    }

                    // (B5/B6) Openable Manastorm Reliquary cache(s), class-archetype
                    // + level-band chosen by mod-loom's core. Boss waves grant extra.
                    if (g_vigilCachesEnable)
                        Loom::Manastorm::GrantCacheForLevel(p, bonusCaches);
                }
            }

            // ── Phase-4 cross-ties (only for a guilded run) ──────────────────
            if (run.guildId)
            {
                // (1) Vigil → guild XP (mod-guild-levels). Scales with the wave
                // just cleared; boss waves grant a bonus. AddGuildXP runs the
                // level-up + Luminant overflow processing internally.
                if (g_guildXpEnable)
                {
                    uint32 waveXp = g_guildXpPerWave * prev;
                    if (wasBoss)
                        waveXp += g_guildXpBossBonus * prev;
                    if (waveXp)
                        sGuildLevelMgr->AddGuildXP(run.guildId, waveXp, RunAnchor(run));
                }

                // (2) Reward tithe → stronghold treasury (mod-guild-village,
                // header-only LoomTreasury). ADDITIVE — does not reduce the
                // players' own payout. Coins→bulk, Soul-Shards→rare (Souls ledger).
                if (g_titheEnable)
                {
                    uint64 titheCoins  = uint64(float(coins)  * g_titheCoinPct);
                    uint64 titheShards = uint64(float(shards) * g_titheShardPct);
                    if (titheCoins || titheShards)
                    {
                        GuildVillage::LoomTreasury::EnsureRow(run.guildId);
                        if (titheCoins)  GuildVillage::LoomTreasury::AddBulk(run.guildId, titheCoins);
                        if (titheShards) GuildVillage::LoomTreasury::AddRare(run.guildId, titheShards);
                    }
                }
            }
        }

        // Mark this wave's boss state and reset per-wave member alive tracking.
        run.bossWaveFlag = (waveNumber % 10 == 0) ? 1u : 0u;
        run.memberStatus.clear();
        run.memberDeathTimeMs.clear();
        for (ObjectGuid g : run.members)
            run.memberStatus[g] = true;

        // Defense-in-depth for the run-speed bug: if a player re-mounted a flyer
        // between waves, strip the mount now so a wave never starts at flying speed.
        for (ObjectGuid g : run.members)
            if (Player* p = ObjectAccessor::FindPlayer(g))
                if (p->IsMounted())
                {
                    p->RemoveAurasByType(SPELL_AURA_MOUNTED);
                    p->Dismount();
                }

        // The Last Vigil is a fixed last stand at the Black Temple gates — there
        // is no mid-run relocation (RelocateAfterWave retired). On each wave clear
        // the defended objective is fully restored (see below).

        // Wave-clear heal: fully restore the objective's HP for the new wave.
        if (Creature* obj = GetObjective(run))
            obj->SetHealth(obj->GetMaxHealth());

        Announce(run, "|cff33ff99[The Last Vigil]|r |cffffd700Wave " + std::to_string(waveNumber) +
                      "|r begins! Difficulty x" +
                      std::to_string(int(WaveHpMult(waveNumber) * 100.0f) / 100) + "." +
                      std::to_string(int(WaveHpMult(waveNumber) * 100.0f) % 100));
        if (run.bossWaveFlag)
            Announce(run, "|cffff0000[The Last Vigil]|r A boss leads the assault this wave!");

        for (ObjectGuid g : run.members)
            if (Player* p = ObjectAccessor::FindPlayer(g))
                RecordBestWave(p->GetGUID().GetCounter(), waveNumber);
    }

    // Per-run tick.
    void UpdateRun(TosRun& run, uint32 diff)
    {
        // If everyone left/logged out, end the run.
        if (!RunAnchor(run))
        {
            EndRun(run.leaderGuid, /*teleportOut=*/false, "all members offline");
            return;
        }

        // Bug (2) fix: arming spawning relies on OnPlayerMapChanged firing when a
        // member lands on the run map. If that hook is ever missed (timing/edge
        // cases on far-teleport), spawning would stall forever and no wave/objective
        // ever appears. Belt-and-suspenders tick fallback: once ANY member is
        // genuinely in-world on the run map, arm spawning here too — and re-assert
        // the run phase + push the live panel state so the UI flips to "In Run".
        if (!run.spawningArmed)
        {
            for (ObjectGuid g : run.members)
                if (Player* p = ObjectAccessor::FindPlayer(g))
                    if (p->IsInWorld() && p->GetMapId() == run.mapId)
                    {
                        run.spawningArmed = true;
                        p->SetPhaseMask(run.phaseMask, true);
                        SendTowerState(p);
                        break;
                    }
        }

        // Auto-remove members who have been down longer than the timeout, and end
        // the run on a full wipe.
        {
            std::vector<ObjectGuid> toRemove;
            for (auto& kv : run.memberDeathTimeMs)
            {
                kv.second += diff;
                if (kv.second > g_memberAutoRemoveMs)
                    toRemove.push_back(kv.first);
            }
            for (ObjectGuid g : toRemove)
            {
                if (Player* p = ObjectAccessor::FindPlayer(g))
                    Announce(run, std::string("|cffff4444[The Last Vigil]|r ") + p->GetName() + " was removed (down too long).");
                DetachPlayer(run, g, /*teleportOut=*/true);
                run.memberDeathTimeMs.erase(g);
                run.memberStatus.erase(g);
            }
            bool anyAlive = false;
            for (auto const& kv : run.memberStatus)
                if (kv.second) { anyAlive = true; break; }
            if (!anyAlive && !run.memberStatus.empty())
            {
                EndRun(run.leaderGuid, /*teleportOut=*/true, "group wipe");
                return;
            }
        }

        // The Last Vigil objective: spawn it once the group has landed, regen it
        // slowly (in and out of combat), and end the run if it falls.
        if (run.spawningArmed)
        {
            EnsureObjective(run);

            bool onMap = false;
            Creature* obj = GetObjectiveEx(run, onMap);
            if (onMap && !run.objectiveGuid.IsEmpty())
            {
                if (!obj || !obj->IsAlive())
                {
                    EndRun(run.leaderGuid, /*teleportOut=*/true, "the objective has fallen");
                    return;
                }
                // Slow regen: g_objRegenPctPerSec % of max HP per second.
                if (run.objectiveMaxHp)
                {
                    uint64 perTick = uint64(double(run.objectiveMaxHp) *
                                            double(g_objRegenPctPerSec) / 100.0 *
                                            (double(diff) / 1000.0));
                    if (perTick)
                    {
                        uint64 cur = obj->GetHealth();
                        uint64 mx  = obj->GetMaxHealth();
                        uint64 nh  = std::min<uint64>(mx, cur + perTick);
                        if (nh != cur)
                            obj->SetHealth(uint32(nh));
                    }
                }
            }
        }

        // Countdown phase (wave 1 only): tick down, announce, then allow spawns.
        if (run.countdownPhase == TosRun::COUNTDOWN_ACTIVE)
        {
            if (run.countdownTimeLeftMs <= diff)
            {
                run.countdownPhase = TosRun::COUNTDOWN_EXPIRED;
                run.countdownTimeLeftMs = 0;
                run.nextPackInMs = 0;
                Announce(run, "|cff33ff99[The Last Vigil]|r The countdown ends \xE2\x80\x94 |cffff8800enemies surge in!|r");
            }
            else
                run.countdownTimeLeftMs -= diff;
        }

        // Pack scheduling within the wave (only after the countdown, and only once
        // a member has actually arrived on the staging map — far-teleports are
        // deferred until the client acks the worldport, so spawning before arrival
        // silently drops every pack in SpawnPack/RunAnchor). A boss wave spawns one
        // champion; a normal wave spawns g_packsPerWave packs that grow in size and
        // quicken each wave (Gears-of-War Horde mode).
        if (run.countdownPhase != TosRun::COUNTDOWN_ACTIVE && run.spawningArmed)
        {
            uint32 packCap = run.bossWaveFlag ? 1u : g_packsPerWave;
            if (run.packsSpawned < packCap)
            {
                if (run.nextPackInMs <= diff)
                {
                    uint32 savedMobs = g_mobsPerPack;
                    g_mobsPerPack = ScaledMobsPerPack(run.wave);  // temporary per-pack scaling
                    SpawnPack(run, run.bossWaveFlag != 0);
                    g_mobsPerPack = savedMobs;
                    run.nextPackInMs = ScaledPackIntervalSec(run.wave) * 1000u;
                }
                else
                    run.nextPackInMs -= diff;
            }
        }

        // Wave timer.
        if (run.waveTimeLeftMs <= diff)
            BeginWave(run, run.wave + 1);
        else
            run.waveTimeLeftMs -= diff;
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Enter / leave
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    // Collect the players who should join: the caller plus grouped members that
    // are online, alive and within 100y (so an out-of-zone alt isn't yanked).
    std::vector<Player*> GatherPartyForEnter(Player* leader)
    {
        std::vector<Player*> out;
        out.push_back(leader);

        if (Group* grp = leader->GetGroup())
        {
            for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
            {
                Player* m = ref->GetSource();
                if (!m || m == leader || !m->IsInWorld())
                    continue;
                if (m->GetMapId() != leader->GetMapId())
                    continue;
                if (m->GetDistance(leader) > 100.0f)
                    continue;
                if (out.size() >= 5)
                    break;
                out.push_back(m);
            }
        }
        return out;
    }

    bool StartRun(Player* leader, ChatHandler* handler)
    {
        if (FindRunForPlayer(leader->GetGUID()))
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r You are already in a run. Use |cffffffff.vigil status|r or |cffffffff.vigil leave|r.");
            return true;
        }
        if (leader->IsInCombat())
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r You cannot enter while in combat.");
            return true;
        }
        uint32 requiredLevel = (g_requiredLevelForTests > 0) ? g_requiredLevelForTests : g_requiredLevel;
        if (requiredLevel && leader->GetLevel() < requiredLevel)
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r |cffffd700LEVEL GATE:|r you must be level {} to enter (you are {}). "
                                     "Admins can set LoomVigil.RequiredLevelForTests to test.", requiredLevel, leader->GetLevel());
            LOG_WARN("module", "mod-tower-of-souls: {} (level {}) rejected by level gate (required {}).",
                     leader->GetName(), leader->GetLevel(), requiredLevel);
            return true;
        }

        uint32 phase = AllocPhaseBit();
        if (!phase)
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r All tower instances are busy right now. Try again shortly.");
            return true;
        }

        std::vector<Player*> party = GatherPartyForEnter(leader);

        TosRun run;
        run.leaderGuid = leader->GetGUID();
        run.phaseMask  = phase;
        run.mapId = TLV_MAP;
        run.padX = TLV_START_X; run.padY = TLV_START_Y; run.padZ = TLV_START_Z; run.padO = TLV_START_O;
        // Ground-snap the pad Z so players don't drop through the terrain. TLV_START_Z (24.96) was
        // lifted from the objective's raw constant, not the true ground at (padX,padY); the objective
        // self-snaps on summon but the pad literal did not, so players fell through the map on start
        // (user 2026-07-05). Same-map re-entry is a NEAR-teleport that fires NO OnPlayerMapChanged
        // event, so it must be corrected HERE when the leader's map is available; the far-teleport
        // case (leader arriving from a hub) is caught again on arrival in OnPlayerMapChanged.
        if (leader && leader->IsInWorld() && leader->GetMapId() == TLV_MAP)
            SnapZToGround(leader->GetMap(), run.phaseMask, run.padX, run.padY, run.padZ);

        // Run title: "<Guild>'s Last Vigil" if the leader is guilded, else "Nameless Vigil".
        run.guildId = leader->GetGuildId();
        if (Guild* g = sGuildMgr->GetGuildById(run.guildId))
            run.runTitle = g->GetName() + "'s Last Vigil";
        else
            run.runTitle = "Nameless Vigil";

        for (Player* p : party)
        {
            // If a member is somehow already in another run, skip them.
            if (FindRunForPlayer(p->GetGUID()))
                continue;
            run.members.insert(p->GetGUID());
            run.memberStatus[p->GetGUID()] = true;
            g_playerToRun[p->GetGUID()] = leader->GetGUID();
            IncrementRuns(p->GetGUID().GetCounter());

            // Strip any flying-mount aura before teleporting. Both pads are on map
            // 571 (Northrend exterior), so entering while already on 571 is a
            // same-map NEAR-teleport which does NOT dismount — leaving a mount aura
            // up makes Unit::UpdateSpeed(MOVE_RUN) read the +mounted-speed modifier
            // and the grounded player runs at flying-mount speed.
            if (p->IsMounted())
            {
                p->RemoveAurasByType(SPELL_AURA_MOUNTED);
                p->Dismount();
            }

            p->TeleportTo(run.mapId, run.padX, run.padY, run.padZ, run.padO);
            // Player sits in ONLY the run's phase bit (no PHASEMASK_NORMAL) so the
            // open-world NPCs vanish; terrain is unphased and still renders. Mobs +
            // objective share this bit; DetachPlayer/EndRun restore PHASEMASK_NORMAL.
            p->SetPhaseMask(run.phaseMask, true);
        }

        auto& stored = (g_runs[leader->GetGUID()] = std::move(run));

        // If the leader was ALREADY on the staging map, TeleportTo above was a
        // near-teleport and OnPlayerMapChanged will NOT fire — arm spawning now so
        // the first pack isn't stuck waiting for an arrival event that never comes.
        if (Player* lead = ObjectAccessor::FindPlayer(leader->GetGUID()))
            if (lead->IsInWorld() && lead->GetMapId() == stored.mapId)
                stored.spawningArmed = true;

        handler->PSendSysMessage("|cff33ff99[The Last Vigil]|r |cffffd700{}|r begins with |cffffd700{}|r defender(s) — hold the line against the siege!",
                                 stored.runTitle, uint32(stored.members.size()));
        BeginWave(stored, 1);
        return true;
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Addon transport (AAM0x9 / LoomComm) — Tower UI opcodes 2410/2411/2412
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    // "<inTower>;<curWave>;<bestWave>;<shards>;<coins>;<bossWave>;<minLevel>;<playerLevel>"
    void SendTowerState(Player* player)
    {
        if (!player)
            return;
        uint32 inTower = 0, curWave = 0, bossWave = 0, shards = 0, coins = 0;
        uint32 best = GetBestWave(player->GetGUID().GetCounter());
        if (TosRun* run = FindRunForPlayer(player->GetGUID()))
        {
            inTower  = 1;
            curWave  = run->wave;
            bossWave = run->bossWaveFlag;
            shards   = run->totalShards;
            coins    = run->totalCoins;
        }
        std::string body = std::to_string(inTower) + ";" + std::to_string(curWave) + ";" +
                           std::to_string(best)    + ";" + std::to_string(shards)  + ";" +
                           std::to_string(coins)   + ";" + std::to_string(bossWave) + ";" +
                           std::to_string(g_requiredLevel) + ";" + std::to_string(player->GetLevel());
        Loom::Send(player, Loom::SS::TOWER_STATE, body);
    }

    void OnReqTowerState(Player* player, std::string const& /*body*/)
    {
        SendTowerState(player);
    }

    void OnReqTowerEnter(Player* player, std::string const& /*body*/)
    {
        if (player)
        {
            ChatHandler handler(player->GetSession());
            if (!g_enabled)
                handler.PSendSysMessage("|cffff4444[The Last Vigil]|r The tower is currently closed.");
            else if (!FindRunForPlayer(player->GetGUID()))
                StartRun(player, &handler);
            else
                handler.PSendSysMessage("|cffff4444[The Last Vigil]|r You are already in a run.");
        }
        SendTowerState(player);
    }

    void OnReqTowerLeave(Player* player, std::string const& /*body*/)
    {
        if (player)
            if (TosRun* run = FindRunForPlayer(player->GetGUID()))
            {
                if (run->leaderGuid == player->GetGUID() || run->members.size() <= 1)
                    EndRun(run->leaderGuid, /*teleportOut=*/true, "left via UI");
                else
                    DetachPlayer(*run, player->GetGUID(), /*teleportOut=*/true);
            }
        SendTowerState(player);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Command handlers
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    bool HandleTowerEnter(ChatHandler* handler, char const* /*args*/)
    {
        if (!g_enabled)
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r The tower is currently closed.");
            return true;
        }
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        return StartRun(p, handler);
    }

    bool HandleTowerLeave(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;

        TosRun* run = FindRunForPlayer(p->GetGUID());
        if (!run)
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r You are not in a run.");
            return true;
        }

        // Solo run, or the leader leaves -> end the whole run. A non-leader
        // member just detaches and is sent home.
        if (run->leaderGuid == p->GetGUID() || run->members.size() <= 1)
            EndRun(run->leaderGuid, /*teleportOut=*/true, "left by player");
        else
        {
            DetachPlayer(*run, p->GetGUID(), /*teleportOut=*/true);
            handler->PSendSysMessage("|cff33ff99[The Last Vigil]|r You left the run.");
        }
        return true;
    }

    bool HandleTowerStart(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        TosRun* run = FindRunForPlayer(p->GetGUID());
        if (!run)
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r You are not in a run.");
            return true;
        }
        if (run->countdownPhase != TosRun::COUNTDOWN_ACTIVE)
        {
            handler->PSendSysMessage("|cffff4444[The Last Vigil]|r The countdown is not active.");
            return true;
        }
        run->countdownPhase = TosRun::COUNTDOWN_EXPIRED;
        run->countdownTimeLeftMs = 0;
        run->nextPackInMs = 0;
        Announce(*run, std::string("|cffff4444[The Last Vigil]|r ") + p->GetName() + " forces the wave to begin!");
        return true;
    }

    bool HandleTowerStatus(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;

        uint32 best = GetBestWave(p->GetGUID().GetCounter());
        TosRun* run = FindRunForPlayer(p->GetGUID());
        if (!run)
        {
            handler->PSendSysMessage("|cff33ff99[The Last Vigil]|r You are not in a run. Best wave reached: |cffffd700{}|r. Use |cffffffff.vigil enter|r to begin.", best);
            return true;
        }

        if (run->countdownPhase == TosRun::COUNTDOWN_ACTIVE)
        {
            handler->PSendSysMessage(
                "|cff33ff99[The Last Vigil]|r |cffffd700COUNTDOWN|r: |cffffd700{}s|r until wave 1. Use |cffffffff.vigil start|r to begin now. Best ever: |cffffd700{}|r.",
                run->countdownTimeLeftMs / 1000u, best);
            return true;
        }

        uint32 secsLeft = run->waveTimeLeftMs / 1000u;
        handler->PSendSysMessage(
            "|cff33ff99[The Last Vigil]|r Wave |cffffd700{}|r — |cffffd700{}|r player(s), |cffffd700{}|r live enemies. "
            "Wave time left: |cffffd700{}m{:02}s|r. Difficulty: HP x{}.{:02}, DMG x{}.{:02}. Best ever: |cffffd700{}|r.",
            run->wave, uint32(run->members.size()), uint32(run->liveMobs.size()),
            secsLeft / 60, secsLeft % 60,
            int(WaveHpMult(run->wave) * 100) / 100, int(WaveHpMult(run->wave) * 100) % 100,
            int(WaveDmgMult(run->wave) * 100) / 100, int(WaveDmgMult(run->wave) * 100) % 100,
            best);
        return true;
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Scripts
// ─────────────────────────────────────────────────────────────────────────────
class TowerOfSoulsWorldScript : public WorldScript
{
public:
    TowerOfSoulsWorldScript() : WorldScript("TowerOfSoulsWorldScript") {}

    void OnAfterConfigLoad(bool /*reload*/) override
    {
        g_enabled           = sConfigMgr->GetOption<bool>("LoomVigil.Enable", true);
        g_mobsPerPack       = sConfigMgr->GetOption<uint32>("LoomVigil.MobsPerPack", 20);
        g_packsPerWave      = sConfigMgr->GetOption<uint32>("LoomVigil.PacksPerWave", 3);
        g_packIntervalSec   = sConfigMgr->GetOption<uint32>("LoomVigil.PackIntervalSeconds", 10);
        g_waveDurationSec   = sConfigMgr->GetOption<uint32>("LoomVigil.WaveDurationSeconds", 300);
        g_relocateAfterWave = sConfigMgr->GetOption<uint32>("LoomVigil.RelocateAfterWave", 25);
        g_requiredLevel     = sConfigMgr->GetOption<uint32>("LoomVigil.RequiredLevel", 1);
        g_hpPerWavePct      = sConfigMgr->GetOption<float>("LoomVigil.HpPerWavePct", 5.0f);
        g_dmgPerWavePct     = sConfigMgr->GetOption<float>("LoomVigil.DamagePerWavePct", 3.0f);
        g_spawnRadius       = sConfigMgr->GetOption<float>("LoomVigil.SpawnRadius", 25.0f);
        g_mobDespawnGraceSec = sConfigMgr->GetOption<uint32>("LoomVigil.MobDespawnGraceSeconds", 30);
        g_shardPerWave       = sConfigMgr->GetOption<uint32>("LoomVigil.RewardShardPerWave", 0);
        g_coinPerWave        = sConfigMgr->GetOption<uint32>("LoomVigil.RewardCoinPerWave", 0);
        g_bossBonusShards    = sConfigMgr->GetOption<uint32>("LoomVigil.RewardBossBonusShards", 0);
        g_bossBonusCoins     = sConfigMgr->GetOption<uint32>("LoomVigil.RewardBossBonusCoins", 0);
        g_memberAutoRemoveMs = sConfigMgr->GetOption<uint32>("LoomVigil.MemberAutoRemoveMs", 120000);
        g_requiredLevelForTests = sConfigMgr->GetOption<uint32>("LoomVigil.RequiredLevelForTests", 0);
        g_countdownSeconds   = sConfigMgr->GetOption<uint32>("LoomVigil.CountdownSeconds", 30);
        g_enableCountdown    = sConfigMgr->GetOption<bool>("LoomVigil.EnableCountdown", true);

        // The Last Vigil objective tunables.
        g_objHpPerLevel      = sConfigMgr->GetOption<uint32>("LoomVigil.ObjectiveHpPerLevel", 6250000);
        g_objHpCap           = sConfigMgr->GetOption<uint32>("LoomVigil.ObjectiveHpCap", 500000000);
        g_objThreatBaseline  = sConfigMgr->GetOption<float>("LoomVigil.ObjectiveThreat", 3000000.0f);
        g_objRegenPctPerSec  = sConfigMgr->GetOption<float>("LoomVigil.ObjectiveRegenPctPerSec", 0.001f);
        if (g_objHpPerLevel == 0) g_objHpPerLevel = 1;
        if (g_objHpCap == 0)      g_objHpCap = 500000000;

        // Phase-4 cross-ties (guild XP + stronghold tithe).
        g_guildXpEnable    = sConfigMgr->GetOption<bool>("LoomVigil.GuildXpEnable", true);
        g_guildXpPerWave   = sConfigMgr->GetOption<uint32>("LoomVigil.GuildXpPerWave", 500);
        g_guildXpBossBonus = sConfigMgr->GetOption<uint32>("LoomVigil.GuildXpBossBonus", 750);
        g_titheEnable      = sConfigMgr->GetOption<bool>("LoomVigil.TitheEnable", true);
        g_titheCoinPct     = sConfigMgr->GetOption<float>("LoomVigil.TitheCoinPct", 0.10f);
        g_titheShardPct    = sConfigMgr->GetOption<float>("LoomVigil.TitheShardPct", 0.10f);
        g_objGuildLevelHpPct = sConfigMgr->GetOption<float>("LoomVigil.ObjectiveGuildLevelHpPct", 2.0f);

        // B4/B5/B6 reward inheritance (per-member XP + Manastorm caches).
        g_vigilXpPctPerWave   = sConfigMgr->GetOption<float>("LoomVigil.XpPctPerWave", 0.02f);
        g_vigilCachesEnable   = sConfigMgr->GetOption<bool>("LoomVigil.Caches.Enable", true);
        g_vigilBossBonusCaches = sConfigMgr->GetOption<uint32>("LoomVigil.BossBonusCaches", 1);

        if (g_mobsPerPack == 0)  g_mobsPerPack = 1;
        if (g_packsPerWave == 0) g_packsPerWave = 1;
        if (g_packIntervalSec == 0) g_packIntervalSec = 1;
        if (g_waveDurationSec < 10) g_waveDurationSec = 10;
        if (g_memberAutoRemoveMs < 5000) g_memberAutoRemoveMs = 5000;

        // Seed safe defaults + conf overrides now. The SQL catalog is (re)loaded
        // here too for `.reload config`; OnStartup loads it once at boot in case
        // the first config load predates the world DB being ready.
        SeedDefaultCatalog();
        OverlayCatalogFromConf();
        LoadCatalogFromDB();

        LOG_INFO("module",
                 "mod-tower-of-souls (The Last Vigil): {} — {} mobs x {} packs / wave, pack every {}s, wave {}s "
                 "| map 530, 3 spawn rings, objective-defense, boss every 10th, rewards Soul-Shards+Coins, "
                 "auto-remove downed @ {}ms.",
                 g_enabled ? "ENABLED" : "DISABLED",
                 g_mobsPerPack, g_packsPerWave, g_packIntervalSec, g_waveDurationSec,
                 g_memberAutoRemoveMs);
    }

    void OnStartup() override
    {
        // World DB + creature templates are guaranteed loaded here; do the real
        // (validating) catalog load now. `.reload config` reloads also work from
        // here on since g_worldReady stays true.
        g_worldReady = true;
        LoadCatalogFromDB();

        // Register the AAM0x9 Tower UI handlers (Loom::* definitions link from mod-loom).
        Loom::RegisterHandler(Loom::CS::TOWER_REQUEST_STATE, OnReqTowerState);
        Loom::RegisterHandler(Loom::CS::TOWER_ENTER,         OnReqTowerEnter);
        Loom::RegisterHandler(Loom::CS::TOWER_LEAVE,         OnReqTowerLeave);
        LOG_INFO("module", "mod-tower-of-souls: AAM0x9 Tower UI handlers registered (2410/2411/2412).");
    }

    void OnUpdate(uint32 diff) override
    {
        if (!g_enabled || g_runs.empty())
            return;

        // Iterate over a snapshot of keys because UpdateRun/EndRun may erase.
        std::vector<ObjectGuid> keys;
        keys.reserve(g_runs.size());
        for (auto const& kv : g_runs)
            keys.push_back(kv.first);

        for (ObjectGuid key : keys)
        {
            auto it = g_runs.find(key);
            if (it == g_runs.end())
                continue;
            UpdateRun(it->second, diff);
        }
    }
};

class TowerOfSoulsPlayerScript : public PlayerScript
{
public:
    TowerOfSoulsPlayerScript() : PlayerScript("TowerOfSoulsPlayerScript") {}

    // A run member finished a (far-)teleport and is now actually on a map. The
    // initial `.vigil enter` teleport is almost always a far-teleport from a
    // city/hub: the player is removed from the old map immediately but only added
    // to the staging map later, when the client acks the worldport. Until that
    // happens IsInWorld() is false and SpawnPack silently no-ops. So we gate the
    // first pack here: once a member has truly landed on the run's staging map,
    // arm spawning and re-assert the run phase (OR'd with the normal world).
    void OnPlayerMapChanged(Player* player) override
    {
        if (!player)
            return;
        TosRun* run = FindRunForPlayer(player->GetGUID());
        if (!run)
            return;
        if (player->GetMapId() == run->mapId && player->IsInWorld())
        {
            run->spawningArmed = true;
            player->SetPhaseMask(run->phaseMask, true);

            // Ground-snap on arrival (the reliable catch): the far-teleport into the run may drop the
            // player at the pad's literal Z before the destination tile was loaded, so StartRun's
            // best-effort snap couldn't run. Now that the player has LANDED and the tile around them is
            // loaded, resolve the true surface and lift them if they arrived below it — otherwise they
            // fall through the map (user 2026-07-05).
            {
                float gx = player->GetPositionX(), gy = player->GetPositionY(), gz = player->GetPositionZ();
                if (SnapZToGround(player->GetMap(), run->phaseMask, gx, gy, gz)
                    && gz > player->GetPositionZ() + 0.5f)
                    player->NearTeleportTo(gx, gy, gz + 0.5f, player->GetOrientation());
            }

            // Bug (1) fix: the enter-time SendTowerState in OnReqTowerEnter is
            // fired while the player is still mid-far-teleport (loading screen),
            // so the 3.3.5 client routinely drops that CHAT_MSG_ADDON whisper and
            // the panel stays on its stale "Not currently in a run" state. Re-push
            // the live state now that the player has actually landed on the run map
            // (run is registered + inTower resolves true), so the panel flips to
            // "In Run — Wave 1".
            SendTowerState(player);
        }
    }

    // A run member died: mark them down, announce, and start the auto-remove
    // timer. The world tick handles timeout removal + full-wipe end.
    void OnPlayerJustDied(Player* player) override
    {
        if (!player)
            return;
        TosRun* run = FindRunForPlayer(player->GetGUID());
        if (!run)
            return;
        run->memberStatus[player->GetGUID()]      = false;
        run->memberDeathTimeMs[player->GetGUID()] = 0;
        Announce(*run, std::string("|cffff4444[The Last Vigil]|r ") + player->GetName() +
                       " has fallen — recover them or they leave in " +
                       std::to_string(g_memberAutoRemoveMs / 1000u) + "s.");
    }

    // If a player in a run logs out, pull them out cleanly (restore phase so
    // they don't log back into an empty phase). If they were the leader / sole
    // member the run is torn down on the world tick (RunAnchor == nullptr).
    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        TosRun* run = FindRunForPlayer(player->GetGUID());
        if (!run)
            return;

        RecordBestWave(player->GetGUID().GetCounter(), run->wave);

        if (run->leaderGuid == player->GetGUID() || run->members.size() <= 1)
        {
            // Leader (or solo) logging out ends the run for everyone.
            EndRun(run->leaderGuid, /*teleportOut=*/true, "leader logged out");
        }
        else
        {
            // Restore phase but DON'T teleport (they're mid-logout).
            player->SetPhaseMask(PHASEMASK_NORMAL, false);
            run->members.erase(player->GetGUID());
            g_playerToRun.erase(player->GetGUID());
        }
    }
};

class TowerOfSoulsCommandScript : public CommandScript
{
public:
    TowerOfSoulsCommandScript() : CommandScript("TowerOfSoulsCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable vigilTable =
        {
            { "enter",  HandleTowerEnter,  SEC_PLAYER, Console::No },
            { "leave",  HandleTowerLeave,  SEC_PLAYER, Console::No },
            { "status", HandleTowerStatus, SEC_PLAYER, Console::No },
            { "start",  HandleTowerStart,  SEC_PLAYER, Console::No },
        };
        // Same handler set under both verbs: `.vigil` is canonical (The Last
        // Vigil), `.tower` is kept as a back-compat alias.
        static ChatCommandTable towerTable =
        {
            { "enter",  HandleTowerEnter,  SEC_PLAYER, Console::No },
            { "leave",  HandleTowerLeave,  SEC_PLAYER, Console::No },
            { "status", HandleTowerStatus, SEC_PLAYER, Console::No },
            { "start",  HandleTowerStart,  SEC_PLAYER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "vigil", vigilTable },
            { "tower", towerTable },
        };
        return commandTable;
    }
};

void AddSC_tower_of_souls()
{
    new TowerOfSoulsWorldScript();
    new TowerOfSoulsPlayerScript();
    new TowerOfSoulsCommandScript();
}
