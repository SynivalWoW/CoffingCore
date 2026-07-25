/*
 * mod-loom — LoomManastorm.cpp
 *
 * CoffingQuest reconstruction of Ascension's "The Manastorm" — a repeatable
 * solo/group scaled boss encounter that awards Coins of the Loom and Loom-infused Bolts.
 *
 * DESIGN (Realm redesign 2026-06-09):
 *   • Ser Coffington's Realm (MODE_REALM) — on enter the party is teleported
 *     to a RANDOM Classic/TBC/WotLK dungeon from the M+ roster
 *     (mod_loom_mplus_dungeons), landing at the dungeon's LFG ENTRANCE
 *     position (lfg_dungeon_template / entrance areatrigger — walkable by
 *     construction, which fixes the old underground-spawn falls).
 *     Optionally (Loom.Manastorm.RandomInteriorSpawns = 1) the spawn point is
 *     a random creature spawn position inside the map instead.
 *   • Objective — the dungeon boss (instance_encounters kill-credit creature)
 *     whose spawn is CLOSEST in 3D to the party's spawn point. Killing it
 *     completes the run and pays out. Each Realm level re-rolls a new random
 *     dungeon + objective.
 *   • Isolation — dungeons are instanced maps; TeleportTo gives the party its
 *     own instance. No phasing needed (the old phasemask path is Tower-only).
 *   • Level-based scaling — Manastorm level 1-20 scales the objective boss's
 *     HP/damage (+15%/level), applied when the boss spawns into the session's
 *     instance.
 *   • Currencies — Ser Coffington's Coins / Soul-Shards awarded on completion.
 *
 * CLIENT API (C_Manastorm.* — 18 methods) all answered from a server-pushed
 * state snapshot over LoomNet (opcodes 2400+). Events are fired via the shim's
 * LoomNet.on handler which calls SendEvent().
 *
 * OPCODES (CS = client→server, SS = server→client):
 *   CS 2400 REQUEST_MANASTORM_STATE   — push full state
 *   CS 2401 REQUEST_MANASTORM_ENTER   — "<level>" enter queue
 *   CS 2402 REQUEST_MANASTORM_LEAVE   — leave / forfeit
 *   CS 2403 REQUEST_MANASTORM_LOADOUT_GET  — push loadout
 *   CS 2404 REQUEST_MANASTORM_LOADOUT_SET  — "<index>,<spellId>"
 *   SS 2400 SEND_MANASTORM_STATE      — full state JSON-like payload
 *   SS 2401 SEND_MANASTORM_ENTER_RESULT — "OK" | "FAIL,<reason>"
 *   SS 2402 SEND_MANASTORM_LEAVE_RESULT — "OK" | "FAIL,<reason>"
 *   SS 2403 SEND_MANASTORM_LOADOUT    — "<numSlots>|<spellId>;<spellId>;..."
 *   SS 2404 SEND_MANASTORM_EVENT      — "<eventName>[,<args>]"
 *     events: ACTIVE_MANASTORM_UPDATED, ENTER_MANASTORM_RESULT,
 *             LEAVE_MANASTORM_RESULT, MANASTORM_CHAOTIC_LINK_UPDATED,
 *             MANASTORM_LEVEL_COMPLETED, MANASTORM_CACHE_INFO_UPDATED,
 *             MANASTORM_LOADOUT_UPDATE, MANASTORM_LOADOUT_RESULT,
 *             MAX_COMPLETED_MANASTORM_LEVEL_UPDATED
 */
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "GameTime.h"
#include "Group.h"
#include "GroupReference.h"
#include "Item.h"
#include "Log.h"
#include "Map.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "TemporarySummon.h"
#include "World.h"
#include "Duration.h"
#include <algorithm>
#include <sstream>
#include <atomic>
#include <cmath>
#include <cstdlib>
#include <ctime>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace Acore::ChatCommands;

namespace
{
    bool g_enabled = true;
    // Tower of Souls mode — OFF by default so the standalone mod-tower-of-souls
    // owns the tower entirely. Re-enable with Loom.Manastorm.Tower.Enable = 1.
    bool g_towerEnabled = false;

    // ── Realm cache grant (Stage-1) ──────────────────────────────────────────
    // On every Realm level clear each member earns a loot cache. The TIER is
    // keyed off the member's CHARACTER level (BandForLevel) — NOT the Manastorm
    // difficulty level — so a low-level char running difficulty-20 never taps the
    // ilvl-284 Band-5 clone pool. Band 5 (Lv80) is the only band that grants the
    // bespoke Shadowmourne-tier clones; bands 0-4 are reserved for stock loot.
    bool   g_cachesEnabled = true;   // Loom.Manastorm.Realm.Caches.Enable
    uint32 g_realmMaxGroup = 5;      // Loom.Manastorm.Realm.MaxGroup

    // B3 retirement gate. Ser Coffington's Realm (the MODE_REALM entry path) is
    // retired by default — its trials now live on in The Last Vigil. Re-enable
    // with Loom.Manastorm.Realm.Enable = 1.
    bool   g_realmEnable = false;    // Loom.Manastorm.Realm.Enable

    // ── Realm XP buff (Stage-2) ───────────────────────────────────────────────
    // Inside a MODE_REALM session, the player's incoming XP is scaled by
    //   1 + session.level * g_realmXpPerLevel
    // so a deeper Realm difficulty grants proportionally more XP. This is the
    // REAL server-side buff that replaces the Stage-1 client shim fabrication
    // (Stage 3 owns removing the shim). Config: Loom.Manastorm.Realm.XpPerLevel.
    float  g_realmXpPerLevel = 0.01f;  // +1% XP per Realm level by default

    // ── Realm entry potions (Stage-4) ─────────────────────────────────────────
    // On enter each member is granted 3 consumables (config gate below). The item
    // entries are authored in mod_loom_manastorm_spells_world.sql (1297324-1297326)
    // and each fires an existing stock 3.3.5 use-spell on right-click.
    bool g_grantEntryPotions = true;   // Loom.Manastorm.Realm.GrantEntryPotions
    constexpr uint32 ENTRY_POTIONS[] = { 1297324, 1297325, 1297326 };
    constexpr uint32 ENTRY_POTION_COUNT = sizeof(ENTRY_POTIONS) / sizeof(ENTRY_POTIONS[0]);

    // Mystic Enchant v2 crafting-currency drip (per Realm clear). Catalyst = tier-up,
    // Essence = target-craft (LoomEnchants.cpp). 0 disables. [TUNE]
    uint32 g_mysticCatalystPerClear = 1;   // Loom.Manastorm.MysticCatalystPerClear
    uint32 g_mysticEssencePerClear  = 1;   // Loom.Manastorm.MysticEssencePerClear
    uint32 g_vanityDropChance       = 5;   // Loom.Manastorm.VanityDropChance (% per clear)
    constexpr uint32 ITEM_MYSTIC_CATALYST = 97887;
    constexpr uint32 ITEM_MYSTIC_ESSENCE  = 97888;

    // ── Realm "Greedy Goblins" (Stage-5) ──────────────────────────────────────
    // On a NON-boss kill inside a Realm run there is a small (basis-point) chance
    // to summon a fast, fleeing treasure goblin near the killer. It is scaled to
    // the Realm difficulty level, despawns after GoblinDespawnSecs if not caught,
    // and on death drops scaled gold + a chance at bonus Coins/Soul-Shards + a
    // small chance to roll one cache item from the killer's loot band. The
    // creature_template (600420) + flee SmartAI live in
    // mod_loom_manastorm_goblins_world.sql. Cap: ONE live goblin per session.
    constexpr uint32 GOBLIN_ENTRY = 600420;
    uint32 g_goblinChanceBp        = 150;    // Loom.Manastorm.Realm.GoblinChanceBp (1.5%)
    uint32 g_goblinDespawnSecs     = 60;     // Loom.Manastorm.Realm.GoblinDespawnSecs
    uint32 g_goblinBonusCurrencyBp = 5000;   // Loom.Manastorm.Realm.GoblinBonusCurrencyBp (50%)
    uint32 g_goblinCacheRollBp     = 1000;   // Loom.Manastorm.Realm.GoblinCacheRollBp (10%)

    // Re-entrancy guard for the XP hook. Our own death-consolation GiveXP (in
    // GrantDeathRewards) is invoked while g_mutex is HELD; that synchronously
    // fires OnPlayerGiveXP, which would re-lock the non-recursive g_mutex and
    // self-deadlock. We set this flag around our internal GiveXP so the hook
    // skips it (the run is already over there — no buff wanted anyway). All of
    // this runs on the single world thread, so a plain bool is sufficient.
    bool g_inInternalXpGrant = false;

    // ── modes ────────────────────────────────────────────────────────────────
    // Ser Coffington's Realm  — original scaled outdoor boss run (Lv1+).
    // Ser Coffington's Tower of Souls — endless Lv80 wave mode in Icecrown Citadel.
    enum ManastormMode : uint32 { MODE_REALM = 0, MODE_TOWER = 1 };

    // ── opcodes ──────────────────────────────────────────────────────────────
    enum : uint32
    {
        CS_STATE        = 2400,
        CS_ENTER        = 2401,
        CS_LEAVE        = 2402,
        CS_LOADOUT_GET  = 2403,
        CS_LOADOUT_SET  = 2404,
        CS_SPELL_CATALOG = 2405,  // Stage-4 in-run spell vendor: request catalog
        CS_SPELL_BUY     = 2406,  // Stage-4 in-run spell vendor: buy "<catalogId>"

        SS_STATE        = 2400,
        SS_ENTER_RESULT = 2401,
        SS_LEAVE_RESULT = 2402,
        SS_LOADOUT      = 2403,
        SS_EVENT        = 2404,
        SS_SPELL_CATALOG    = 2405,  // catalog + balances + owned
        SS_SPELL_BUY_RESULT = 2406,  // "1,<catalogId>" | "0,<reason>"

        // Tower of Souls UI (Ascension_Tower addon)
        CS_TOWER_STATE  = 2410,
        CS_TOWER_ENTER  = 2411,
        CS_TOWER_LEAVE  = 2412,
        SS_TOWER_STATE  = 2410,
    };

    // ── currencies ──────────────────────────────────────────────────────────
    // Authoritative ledger lives in character_manastorm_currency (coins/bolts).
    // We ALSO mirror each balance as a stackable item so the client Manastorm
    // CurrencyBar — which reads GetItemCount(<itemId>) — shows real balances.
    // The items are soulbound (see manastorm_currency_bridge.sql) so the
    // login reconcile below can never be trade-duped.
    //   coins -> Ser Coffington's Coins (item 1297307)
    //   bolts -> Soul-Shards            (item 1297308)
    constexpr uint32 CURRENCY_COIN_ITEM  = 1297307;
    constexpr uint32 CURRENCY_SHARD_ITEM = 1297308;

    // ── trash mob pool (Tower of Souls waves) ────────────────────────────────
    // Using well-known trainable trash with simple AI (no special scripts needed).
    constexpr uint32 TRASH_POOL[] = {
        15931,  // Grobbulus (used as trash at low levels — simple slime AI)
        15264,  // Gluth's Zombie (shambling add)
        16427,  // Skeleton from Naxx
        15930,  // Construct Quarter trash
        16235,  // Patchwerk's add
        10184,  // Onyxian Whelp proxy
        15989,  // Sapphiron's Skeleton
        15991,  // Frozen Champion
    };
    constexpr uint32 TRASH_POOL_SIZE = sizeof(TRASH_POOL) / sizeof(TRASH_POOL[0]);

    // ── Tower boss pool (existing 3.3.5 creature IDs, all with scripted AI) ──
    constexpr uint32 BOSS_POOL[] = {
        10184,  // Onyxia
        16028,  // Patchwerk
        15956,  // Anub'Rekhan
        28859,  // Malygos (normal)
        15931,  // Grobbulus
        15932,  // Gluth
        15936,  // Thaddius
        16011,  // Sapphiron
        16060,  // Kel'Thuzad (normal)
        24882,  // Halion (normal)
    };
    constexpr uint32 BOSS_POOL_SIZE = sizeof(BOSS_POOL) / sizeof(BOSS_POOL[0]);

    // ── Ser Coffington's Realm — random dungeon roster ───────────────────────
    // Reuses the M+ dungeon roster (mod_loom_mplus_dungeons, 60 dungeons across
    // Classic/TBC/WotLK). Spawn point v1 = the dungeon's LFG entrance position
    // (walkable by construction — fixes the old underground-spawn deaths);
    // Loom.Manastorm.RandomInteriorSpawns = 1 switches to a random creature
    // spawn point inside the map (also a valid ground position by construction).
    struct RealmDungeon
    {
        uint32 dungeonId = 0;       // LFGDungeons.dbc id (difficulty-0 entry)
        uint32 mapId = 0;
        uint32 finalEncounter = 0;  // roster final boss (fallback objective)
    };
    std::vector<RealmDungeon> g_realmDungeons;
    bool g_realmInteriorSpawns = false;  // Loom.Manastorm.RandomInteriorSpawns

    // lfg_dungeon_template entrance positions (dungeonId -> pos). LFGMgr parses
    // the same table but keeps its store private, so we read it ourselves —
    // lazily at first enter, because at config-load time the DB-backed stores
    // (areatriggers fallback) aren't up yet.
    struct EntrancePos { float x = 0.f, y = 0.f, z = 0.f, o = 0.f; };
    std::unordered_map<uint32, EntrancePos> g_lfgEntrances;
    bool g_lfgEntrancesLoaded = false;

    // Boss spawn points per map: creature spawns of every instance_encounters
    // kill-credit creature (CREATURE_FLAG_EXTRA_DUNGEON_BOSS templates).
    // Lazily built per map (instance encounters load after module config).
    struct BossSpawn { uint32 entry = 0; uint32 spawnId = 0; float x = 0.f, y = 0.f, z = 0.f; };
    std::unordered_map<uint32, std::vector<BossSpawn>> g_mapBossSpawns;
    std::unordered_set<uint32> g_mapBossLoaded;

    // ── Tower of Souls (endless Lv80 wave mode, inside Icecrown Citadel) ──────
    // Spawn at the ICC entrance plaza (Light's Hammer, map 631). Config-loadable
    // so it can be moved to a phased exterior if instance quirks appear.
    struct TowerLoc { uint32 mapId; float x, y, z, o; };
    TowerLoc g_towerLoc = { 631, -48.04f, 2211.6f, 27.99f, 0.0f };

    uint32 g_towerBaseMobs     = 4;      // trash on wave 1, grows with wave
    float  g_towerScalePerWave = 0.08f;  // +8% HP/damage per wave
    float  g_towerBossScale    = 1.5f;   // boss waves hit this much harder again

    uint32 TowerMobCount(uint32 wave) { return g_towerBaseMobs + wave / 2; }
    float  TowerScale(uint32 wave)    { return 1.0f + float(wave > 0 ? wave - 1 : 0) * g_towerScalePerWave; }
    bool   IsTowerBossWave(uint32 wave) { return wave > 0 && (wave % 10) == 0; }

    // ── phase allocation ─────────────────────────────────────────────────────
    // We allocate a unique phasemask bit (2, 4, 8, …) per active session so
    // only session members see their boss. We cycle through 30 usable bits.
    std::atomic<uint32> g_phaseCounter{1};
    uint32 AllocPhase() { return 1u << (g_phaseCounter.fetch_add(1) % 30 + 1); }

    // ── session state ─────────────────────────────────────────────────────────
    struct ManastormSession
    {
        uint64 sessionId = 0;           // unique id (timestamp + counter)
        uint32 mode         = MODE_REALM; // MODE_REALM or MODE_TOWER
        bool   towerStarted = false;    // Tower: first wave spawned once initiator arrives in ICC
        std::vector<uint32> members;    // player GUIDs
        uint32 level        = 1;        // chosen Manastorm level (1-20); Tower uses max level
        uint32 phaseMask    = 0;        // Tower-only (Realm uses real instances)
        uint32 bossEntry    = 0;        // Realm: objective boss creature entry
        ObjectGuid bossGuid;            // Tower-only (summoned champion)
        uint32 chaoticStacks = 0;       // chaotic link counter
        bool   bossAlive    = false;
        bool   levelDone    = false;
        float  bossHpPct    = 100.f;
        float  bossDmgPct   = 100.f;
        uint32 encounterID  = 0;

        // ── Realm state (random dungeon + closest-boss objective) ────────────
        uint32 dungeonId       = 0;     // LFGDungeons.dbc id of the rolled dungeon
        uint32 realmMapId      = 0;     // instance map of the rolled dungeon
        uint32 realmInstanceId = 0;     // our instance (0 until first arrival)
        float  spawnX = 0.f, spawnY = 0.f, spawnZ = 0.f, spawnO = 0.f;
        float  bossX = 0.f, bossY = 0.f, bossZ = 0.f, bossO = 0.f; // objective spawn point
        bool   bossEnsured = false;     // we've already guaranteed the boss is present
        std::vector<uint32>     realmBossSpawnIds; // creature.guid rows of the objective
        std::vector<ObjectGuid> realmScaled;       // objective copies already scaled

        // ── Realm run stats (for the run-stats panel + death rewards) ────────
        uint32 runStartTime = 0;        // GameTime seconds at run start
        uint32 enemyKills   = 0;        // non-boss creatures slain this run
        uint32 bossKills    = 0;        // objective bosses slain this run (chained levels)

        // ── Realm "Greedy Goblin" (Stage-5) ─────────────────────────────────
        // GUID of the session's single live treasure goblin (empty = none). Capped
        // at one at a time: a new goblin only spawns when this is empty / dead.
        ObjectGuid goblinGuid;

        // ── Realm cache tracking (BonusChest tracker / MANASTORM_CACHE_INFO) ──
        // cachesGranted counts caches earned THIS active run (resets on a fresh
        // enter, accumulates across chained levels). lastCacheItem is the most
        // recent archetype container handed to the initiator — the tooltip
        // preview the client resolves. cacheChance is the live % for the NEXT
        // bonus (epic) roll on the deepest band.
        uint32 cachesGranted = 0;
        uint32 lastCacheItem = 0;
        float  cacheChance   = 0.f;

        // ── Tower wave state ──────────────────────────────────────────────────
        uint32 currentWave  = 0;        // 0 = not started
        uint32 waveKills    = 0;        // kills in current wave
        uint32 waveSize     = 0;        // mobs in current wave
        std::vector<ObjectGuid> trashGuids; // live trash mob GUIDs in current wave
    };

    std::unordered_map<uint32, uint64> g_playerSession;  // guid -> sessionId
    std::unordered_map<uint64, ManastormSession> g_sessions;
    std::mutex g_mutex;
    std::atomic<uint64> g_sessionIdGen{1};

    // ── pre-entry positions ───────────────────────────────────────────────────
    // Where each player was standing the moment they entered a Realm/Tower run,
    // captured BEFORE the teleport-in. On a Realm death (or any clean exit) we
    // send the player back HERE instead of their hearthstone bind. Keyed by guid
    // because group members enter from different spots. Kept in a standalone map
    // (not the session) so it survives the session dissolve in OnPlayerJustDied.
    struct EntryPos { uint32 mapId = 0; float x = 0.f, y = 0.f, z = 0.f, o = 0.f; uint32 phaseMask = 1; };
    std::unordered_map<uint32, EntryPos> g_entryPos;  // guid -> pre-entry position

    // Loadout: per-character, up to 4 spell slots
    constexpr uint32 LOADOUT_SLOTS = 4;

    struct Loadout { uint32 spells[LOADOUT_SLOTS] = {}; };

    std::unordered_map<uint32, Loadout> g_loadouts; // guid -> loadout (in-memory only)

    // Spells WE learned for the current run, per player guid. On dissolve we
    // unlearn exactly these — never a spell the player already knew from their
    // class (we only record a spell here if HasSpell() was false at learn time),
    // so a Mage's real Blink is never stripped. Cleared as it is consumed.
    std::unordered_map<uint32, std::vector<uint32>> g_runLearnedSpells;

    // ── In-run spell vendor catalog (Stage-4, lazy-loaded) ─────────────────────
    // mod_loom_manastorm_spells: each row is an EXISTING stock 3.3.5 spell the
    // player BUYS (account-wide) and may slot into a Manastorm loadout. A buy
    // debits Coins (1297307) + Soul-Shards (1297308) from bags AND decrements the
    // authoritative character_manastorm_currency ledger (refund-safe pattern,
    // mirrors LoomEmporium), then records ownership into the account-wide
    // account_manastorm_spells table. CS 2404 (loadout-set) then requires the
    // spell be PURCHASED here (not merely known); OnEnter learns the slotted
    // purchased spells for the run and unlearns them on every dissolve.
    struct SpellVendorEntry
    {
        uint32      id        = 0;   // mod_loom_manastorm_spells.id (catalog key)
        uint32      spellId   = 0;   // stock 3.3.5 Spell.dbc id
        std::string name;            // label (server fills from DBC if blank)
        uint32      costCoins = 0;
        uint32      costShards = 0;
        std::string icon;
        uint32      sortOrder = 0;
    };
    std::vector<SpellVendorEntry> g_spellCatalog;
    bool                          g_spellCatalogLoaded = false;

    // Lazy-load the spell vendor catalog (call with NO assumption about g_mutex —
    // it only touches g_spellCatalog, which is read on the world thread). One
    // attempt; an empty/absent table simply yields an empty vendor.
    void EnsureSpellCatalog()
    {
        if (g_spellCatalogLoaded)
            return;
        g_spellCatalogLoaded = true;
        g_spellCatalog.clear();

        if (QueryResult r = WorldDatabase.Query(
                "SELECT id, spell_id, name, cost_coins, cost_shards, icon, sort_order "
                "FROM mod_loom_manastorm_spells WHERE enabled = 1 ORDER BY sort_order, id"))
        {
            do
            {
                Field* f = r->Fetch();
                SpellVendorEntry e;
                e.id         = f[0].Get<uint32>();
                e.spellId    = f[1].Get<uint32>();
                e.name       = f[2].Get<std::string>();
                e.costCoins  = f[3].Get<uint32>();
                e.costShards = f[4].Get<uint32>();
                e.icon       = f[5].Get<std::string>();
                e.sortOrder  = f[6].Get<uint32>();
                // Skip rows whose spell does not resolve on this server's Spell.dbc
                // (a learnSpell of an unknown id is a no-op / log spam).
                if (!e.id || !e.spellId || !sSpellMgr->GetSpellInfo(e.spellId))
                    continue;
                // Fall back to the DBC name when the row's label is blank.
                if (e.name.empty())
                    if (SpellInfo const* si = sSpellMgr->GetSpellInfo(e.spellId))
                        e.name = si->SpellName[0] ? si->SpellName[0] : "";
                // The catalog body is '#'-delimited fields, so strip any delimiter
                // chars from the free-text name so the client record splits cleanly.
                for (char& c : e.name)
                    if (c == '#' || c == '|' || c == ',' || c == ';' || c == '-') c = ' ';
                g_spellCatalog.push_back(e);
            } while (r->NextRow());
        }

        LOG_INFO("module", "mod-loom: manastorm spell vendor catalog loaded ({} entries).",
                 uint32(g_spellCatalog.size()));
    }

    SpellVendorEntry const* FindSpellEntryById(uint32 catalogId)
    {
        for (SpellVendorEntry const& e : g_spellCatalog)
            if (e.id == catalogId)
                return &e;
        return nullptr;
    }

    SpellVendorEntry const* FindSpellEntryBySpellId(uint32 spellId)
    {
        for (SpellVendorEntry const& e : g_spellCatalog)
            if (e.spellId == spellId)
                return &e;
        return nullptr;
    }

    // Account-wide ownership ledger: which catalog spells this account has bought.
    // Self-healed at OnStartup (CREATE TABLE IF NOT EXISTS), mirroring Emporium.
    std::unordered_set<uint32> LoadOwnedSpells(uint32 account)
    {
        std::unordered_set<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT spell_catalog_id FROM account_manastorm_spells WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    bool IsSpellPurchased(uint32 account, uint32 catalogId)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT 1 FROM account_manastorm_spells "
                "WHERE account = {} AND spell_catalog_id = {}", account, catalogId))
            return true;
        return false;
    }

    // Learn the player's 4 slotted Manastorm spells for the duration of the run.
    // Only spells the player did NOT already know are learned (and recorded in
    // g_runLearnedSpells), so the dissolve-time unlearn never strips a spell the
    // player legitimately owns from their class. Idempotent: if called twice for
    // the same run (defensive), a spell already in the learned list is skipped.
    // g_mutex is held by the caller (reads g_loadouts, writes g_runLearnedSpells).
    void LearnLoadoutForRun(Player* player)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        Loadout const& lo = g_loadouts[guid];
        std::vector<uint32>& learned = g_runLearnedSpells[guid];
        for (uint32 i = 0; i < LOADOUT_SLOTS; ++i)
        {
            uint32 spellId = lo.spells[i];
            if (!spellId)
                continue;
            // Already known from the player's class/spec? Never touch it.
            if (player->HasSpell(spellId))
                continue;
            // Already learned for this run (duplicate slot or re-entry)? Skip.
            if (std::find(learned.begin(), learned.end(), spellId) != learned.end())
                continue;
            player->learnSpell(spellId);
            learned.push_back(spellId);
        }
    }

    // Unlearn exactly the spells WE granted for this run (see LearnLoadoutForRun),
    // then drop the per-guid record. A spell the player already knew was never
    // recorded, so it is never removed. removeSpell(id, SPEC_MASK_ALL, false):
    // remove across ALL specs (the 2nd arg is a spec MASK, not a bool — passing 0
    // would no-op), not only-temporary. g_mutex is held by the caller.
    void UnlearnRunSpells(Player* player, uint32 guid)
    {
        auto it = g_runLearnedSpells.find(guid);
        if (it == g_runLearnedSpells.end())
            return;
        if (player)
            for (uint32 spellId : it->second)
                if (player->HasSpell(spellId))
                    player->removeSpell(spellId, SPEC_MASK_ALL, false);
        g_runLearnedSpells.erase(it);
    }

    // ── Realm cache catalog (lazy-loaded driver tables) ───────────────────────
    // Mirrors LoomEmporium::EnsureCatalog: a single attempt, populated on first
    // use, an empty table simply means "no caches". Loaded from:
    //   mod_loom_manastorm_cache_band  -> per-band cache item, epic chance, rolls
    //   mod_loom_manastorm_cache_loot  -> the weighted clone pool, tagged with
    //                                     the recipient archetype ("A1".."A11")
    struct CacheBand
    {
        uint8  band       = 0;
        uint8  minLevel   = 0;
        uint8  maxLevel   = 0;
        uint32 cacheItem  = 0;   // tooltip-preview container for this band
        float  epicChance = 0.f; // 0..100 — % chance of one bonus roll
        uint8  rolls      = 1;   // guaranteed item rolls per clear
    };
    struct CacheLoot
    {
        uint8       band     = 0;
        uint32      item     = 0;
        uint32      weight   = 100;
        std::string archetype;   // "A1".."A11"
        uint8       minCount = 1;
        uint8       maxCount = 1;
    };

    std::vector<CacheBand>  g_cacheBands;
    std::vector<CacheLoot>  g_cacheLoot;
    bool                    g_cacheLoaded = false;

    // Lazy-load the cache driver tables (call with g_mutex held). One attempt —
    // an empty/absent table just yields an empty pool (no grant, no error).
    void EnsureCacheCatalog()
    {
        if (g_cacheLoaded)
            return;
        g_cacheLoaded = true;
        g_cacheBands.clear();
        g_cacheLoot.clear();

        if (QueryResult r = WorldDatabase.Query(
                "SELECT band, min_level, max_level, cache_item, epic_chance, rolls "
                "FROM mod_loom_manastorm_cache_band ORDER BY band"))
        {
            do
            {
                Field* f = r->Fetch();
                CacheBand b;
                b.band       = f[0].Get<uint8>();
                b.minLevel   = f[1].Get<uint8>();
                b.maxLevel   = f[2].Get<uint8>();
                b.cacheItem  = f[3].Get<uint32>();
                b.epicChance = f[4].Get<float>();
                b.rolls      = f[5].Get<uint8>();
                if (!b.rolls) b.rolls = 1;
                g_cacheBands.push_back(b);
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT band, item, weight, archetype, min_count, max_count "
                "FROM mod_loom_manastorm_cache_loot"))
        {
            do
            {
                Field* f = r->Fetch();
                CacheLoot l;
                l.band      = f[0].Get<uint8>();
                l.item      = f[1].Get<uint32>();
                l.weight    = f[2].Get<uint32>();
                l.archetype = f[3].Get<std::string>();
                l.minCount  = f[4].Get<uint8>();
                l.maxCount  = f[5].Get<uint8>();
                if (l.item && l.weight)
                    g_cacheLoot.push_back(l);
            } while (r->NextRow());
        }

        LOG_INFO("module", "mod-loom: manastorm cache catalog loaded ({} bands, {} loot rows).",
                 uint32(g_cacheBands.size()), uint32(g_cacheLoot.size()));
    }

    // Map a CHARACTER level to its loot band row (NOT the Manastorm difficulty).
    // Returns nullptr if no band table is loaded / no band covers the level.
    CacheBand const* BandForLevel(uint32 level)
    {
        for (CacheBand const& b : g_cacheBands)
            if (level >= b.minLevel && level <= b.maxLevel)
                return &b;
        return nullptr;
    }

    // Resolve a player's CLASS (+ spec where it splits the archetype) to one of
    // the design archetypes A1..A11. Spec is read from GetSpec() (the talent tab
    // with the most points); ambiguous/untalented players fall to the broadly
    // useful DPS archetype. DK is always Str-melee. These tab IDs are the fixed
    // WotLK TalentTab.dbc constants.
    std::string ClassToArchetype(Player* p)
    {
        if (!p)
            return "A1";
        uint8  cls  = p->getClass();
        uint32 spec = p->GetSpec();   // 0 if untalented
        switch (cls)
        {
            case CLASS_WARRIOR:                 // 1
                return spec == 163 ? "A2" : "A1";              // Prot -> tank, else melee
            case CLASS_PALADIN:                 // 2
                if (spec == 382) return "A11";                 // Holy  -> Int-plate
                if (spec == 383) return "A2";                  // Prot  -> Str-plate-tank
                return "A1";                                   // Ret/none -> Str-plate-melee
            case CLASS_HUNTER:                  // 3
                return "A4";                                   // Agi-mail-ranged
            case CLASS_ROGUE:                   // 4
                return "A5";                                   // Agi-leather-melee
            case CLASS_PRIEST:                  // 5
                return (spec == 201 || spec == 202) ? "A8"     // Disc/Holy -> Int-cloth-heal
                                                    : "A7";    // Shadow/none -> Int-cloth-dps
            case CLASS_DEATH_KNIGHT:            // 6 — always Str-melee
                return spec == 398 ? "A2" : "A1";              // Blood -> tank, else DPS
            case CLASS_SHAMAN:                  // 7
                return spec == 263 ? "A3" : "A9";              // Enh -> Agi-mail, else Int-mail
            case CLASS_MAGE:                    // 8
            case CLASS_WARLOCK:                 // 9
                return "A7";                                   // Int-cloth-dps
            case CLASS_DRUID:                   // 11
                if (spec == 283 || spec == 282) return "A10";  // Balance/Resto -> Int-leather
                return "A5";                                   // Feral/none -> Agi-leather (cat)
            default:
                return "A1";
        }
    }

    // The tooltip-preview container for an archetype family. The 4 Reliquaries
    // (4000990..4000993) map the broad recipient families per the cache design.
    // Falls back to the band's own cache_item if the family table is empty.
    uint32 CacheContainerForArchetype(std::string const& a, uint32 bandDefault)
    {
        // Hunt = mail/leather Agi (A3,A4,A5,A6); Mysteries = cloth/Int casters
        // + heal (A7,A8,A9); Wilds = leather hybrid/feral (A10); Vanguard =
        // plate/Str + Int-plate Pala (A1,A2,A11).
        if (a == "A3" || a == "A4" || a == "A5" || a == "A6") return 4000991; // Hunt
        if (a == "A7" || a == "A8" || a == "A9")              return 4000992; // Mysteries
        if (a == "A10")                                       return 4000993; // Wilds
        if (a == "A1" || a == "A2" || a == "A11")             return 4000990; // Vanguard
        return bandDefault;
    }

    // ── helpers ───────────────────────────────────────────────────────────────

    void SendEvent(Player* player, std::string const& eventName, std::string const& args = "")
    {
        std::string body = eventName;
        if (!args.empty()) body += "," + args;
        Loom::Send(player, SS_EVENT, body);
    }

    // Scale factor for boss at the given Manastorm level (1.0 at level 1, +15% per level).
    float LevelScale(uint32 level) { return 1.0f + (float(level) - 1.f) * 0.15f; }

    // HP/damage scaling shared by Realm objective bosses and Tower waves.
    void ScaleHostile(Creature* c, float scale)
    {
        c->SetMaxHealth(uint32(c->GetMaxHealth() * scale));
        c->SetHealth(c->GetMaxHealth());
        c->SetFloatValue(UNIT_FIELD_MINDAMAGE, c->GetFloatValue(UNIT_FIELD_MINDAMAGE) * scale);
        c->SetFloatValue(UNIT_FIELD_MAXDAMAGE, c->GetFloatValue(UNIT_FIELD_MAXDAMAGE) * scale);
    }

    // Reward amounts: base × level × 2 (bonus at higher levels).
    uint32 CoinReward(uint32 level) { return level * 100; }
    uint32 BoltReward(uint32 level)    { return level * 50;  }

    ManastormSession* SessionFor(uint32 guid)
    {
        auto it = g_playerSession.find(guid);
        if (it == g_playerSession.end()) return nullptr;
        auto sit = g_sessions.find(it->second);
        return sit != g_sessions.end() ? &sit->second : nullptr;
    }

    std::string BossDisplayName(uint32 entry);   // defined below; used by the payload
    uint32 GetCheckpoint(uint32 guid, std::string const& groupType);  // defined below

    // The four per-group-type best-completed levels for a player, read straight
    // from character_manastorm_progress. These are the AUTHORITATIVE maxima the
    // client's Solo/Duo/Trio/Group progression grid renders — the client used to
    // only know the highs it had witnessed live. Missing row → all zero.
    struct RealmMaxima { uint32 solo = 0, duo = 0, trio = 0, group = 0; };
    RealmMaxima ReadMaxima(uint32 guid)
    {
        RealmMaxima m;
        if (!guid)
            return m;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT max_solo, max_duo, max_trio, max_group "
                "FROM character_manastorm_progress WHERE guid = {}", guid))
        {
            Field* f = r->Fetch();
            m.solo  = f[0].Get<uint32>();
            m.duo   = f[1].Get<uint32>();
            m.trio  = f[2].Get<uint32>();
            m.group = f[3].Get<uint32>();
        }
        return m;
    }

    // Build the SS_STATE payload the client reads for all C_Manastorm queries.
    // Format (21 fields):
    //   "<inManastorm>,<level>,<sessionId>,<type>,<bossEntry>,<chaoticStacks>,"
    //   "<bossHpPct>,<bossDmgPct>,<levelDone>,<runStart>,<enemyKills>,<bossKills>,"
    //   "<numCaches>,<cacheChance>,<cacheItem>,<bossName>,<checkpointLevel>,"
    //   "<maxSolo>,<maxDuo>,<maxTrio>,<maxGroup>"
    // The three NUMERIC cache fields (12-14, 0-based) sit BEFORE the free-text
    // bossName field (which may contain spaces) so the cache info parses cleanly.
    // checkpointLevel (field 17) is a trailing numeric — bossName never holds
    // a comma (they are stripped to spaces), so the trailing numbers parse
    // unambiguously and the client SplitState tolerates the extra trailing fields.
    // checkpointLevel is the player's BANKED Realm checkpoint for the current
    // group type; the minimum enterable level is checkpointLevel + 1.
    // maxSolo/Duo/Trio/Group (fields 18-21) are the AUTHORITATIVE per-type best
    // levels from character_manastorm_progress — they drive the progression grid
    // (the client no longer has to rely on its witnessed-high fallback).
    // viewerGuid identifies whose checkpoint + maxima to surface (0 = none).
    std::string BuildStatePayload(ManastormSession const* s, uint32 viewerGuid = 0)
    {
        RealmMaxima mx = ReadMaxima(viewerGuid);
        std::string maxTail = "," + std::to_string(mx.solo) + "," +
                              std::to_string(mx.duo) + "," +
                              std::to_string(mx.trio) + "," +
                              std::to_string(mx.group);
        if (!s)
        {
            // Not in a run: still surface the SOLO checkpoint so the panel can
            // gate its level picker (min enterable = checkpoint + 1) before entry.
            uint32 cp = viewerGuid ? GetCheckpoint(viewerGuid, "solo") : 0;
            return "0,0,0,SOLO,0,0,100,100,0,0,0,0,0,0,0,," + std::to_string(cp) + maxTail;
        }
        std::string type = s->members.size() > 3 ? "GROUP" :
                           s->members.size() > 2 ? "TRIO"  :
                           s->members.size() > 1 ? "DUO"   : "SOLO";
        std::string bossName = BossDisplayName(s->bossEntry);
        for (char& c : bossName)
            if (c == ',' || c == ';' || c == '|') c = ' ';
        // Banked checkpoint for this viewer + group type (lowercased to match the
        // group_type key in character_manastorm_checkpoint).
        uint32 checkpoint = 0;
        if (viewerGuid)
        {
            std::string lower = type;
            std::transform(lower.begin(), lower.end(), lower.begin(), ::tolower);
            checkpoint = GetCheckpoint(viewerGuid, lower);
        }
        return "1," + std::to_string(s->level) + "," +
               std::to_string(s->sessionId) + "," + type + "," +
               std::to_string(s->bossEntry) + "," +
               std::to_string(s->chaoticStacks) + "," +
               std::to_string(uint32(s->bossHpPct)) + "," +
               std::to_string(uint32(s->bossDmgPct)) + "," +
               (s->levelDone ? "1" : "0") + "," +
               std::to_string(s->runStartTime) + "," +
               std::to_string(s->enemyKills) + "," +
               std::to_string(s->bossKills) + "," +
               std::to_string(s->cachesGranted) + "," +
               std::to_string(uint32(s->cacheChance)) + "," +
               std::to_string(s->lastCacheItem) + "," +
               bossName + "," +
               std::to_string(checkpoint) + maxTail;
    }

    // Push state — lock-free version (call when g_mutex is already held).
    void PushStateUnlocked(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        ManastormSession* s = SessionFor(guid);
        Loom::Send(player, SS_STATE, BuildStatePayload(s, guid));
    }

    // Push state — acquires lock (call from outside the namespace lock).
    void PushState(Player* player)
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        PushStateUnlocked(player);
    }

    // Grant Ser Coffington's Coins + Soul-Shards (ledger + item mirror).
    // 3.3.5a has no ModifyCurrency — we keep our own table and also hand out the
    // matching items so the client CurrencyBar (GetItemCount) reflects balances.
    void GrantCurrencies(Player* player, uint32 level)
    {
        uint32 guid    = player->GetGUID().GetCounter();
        uint32 coins   = CoinReward(level);
        uint32 bolts   = BoltReward(level);
        CharacterDatabase.Execute(
            "INSERT INTO character_manastorm_currency (guid, coins, bolts) "
            "VALUES ({}, {}, {}) ON DUPLICATE KEY UPDATE "
            "coins = coins + {}, bolts = bolts + {}",
            guid, coins, bolts, coins, bolts);
        if (coins) player->AddItem(CURRENCY_COIN_ITEM, coins);
        if (bolts) player->AddItem(CURRENCY_SHARD_ITEM, bolts);
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff9966ff[Ser Coffington's Realm]|r Earned |cffffd700{}|r Ser Coffington's Coins and "
            "|cff00ccff{}|r Soul-Shards!", coins, bolts);

        // Mystic Enchant crafting currency drip — Catalyst (tier-up) + Essence (target-craft).
        // The inventory IS the ledger (no side table); a full bag simply forfeits the drip.
        if (g_mysticCatalystPerClear) player->AddItem(ITEM_MYSTIC_CATALYST, g_mysticCatalystPerClear);
        if (g_mysticEssencePerClear)  player->AddItem(ITEM_MYSTIC_ESSENCE,  g_mysticEssencePerClear);
        if (g_mysticCatalystPerClear || g_mysticEssencePerClear)
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffc94aFF[Mystic]|r Earned |cffff8a3c{}|r Mystic Catalyst and |cff5ad0ff{}|r Mystic Essence.",
                g_mysticCatalystPerClear, g_mysticEssencePerClear);

        // AD-22 vanity: a small chance to drop a curated companion/toy item from a
        // clear. AddItem fires the LoomVanity store hook, which records it account-wide
        // (so it lights up in the Vanity grid). Independent of the gear cache pool —
        // no band/archetype skew. A full bag simply forfeits the drop.
        if (g_vanityDropChance && roll_chance_i(int32(g_vanityDropChance)))
            if (QueryResult r = WorldDatabase.Query(
                    "SELECT cosmetic_id FROM mod_loom_emporium_catalog WHERE category IN (6, 7) "
                    "ORDER BY RAND() LIMIT 1"))
                player->AddItem(r->Fetch()[0].Get<uint32>(), 1);
    }

    // Weighted-roll one clone item for the given band + archetype. Returns 0 if
    // no eligible row exists (caller skips the AddItem). Count rolled per row is
    // urand(min,max). g_mutex is held by the caller (read-only over g_cacheLoot).
    uint32 RollCacheItem(uint8 band, std::string const& archetype, uint32& outCount)
    {
        outCount = 1;
        uint64 totalWeight = 0;
        for (CacheLoot const& l : g_cacheLoot)
            if (l.band == band && l.archetype == archetype)
                totalWeight += l.weight;
        if (!totalWeight)
            return 0;
        uint64 pick = urand(0, uint32(totalWeight - 1));
        for (CacheLoot const& l : g_cacheLoot)
        {
            if (l.band != band || l.archetype != archetype)
                continue;
            if (pick < l.weight)
            {
                outCount = (l.maxCount > l.minCount)
                               ? urand(l.minCount, l.maxCount)
                               : (l.minCount ? l.minCount : 1);
                return l.item;
            }
            pick -= l.weight;
        }
        return 0;
    }

    // Grant a Realm loot cache to ONE member on a level clear. The TIER is keyed
    // off the member's CHARACTER level (BandForLevel), never the difficulty
    // level. Bands 0-4 are reserved for stock loot (no clone pool wired yet) —
    // they grant nothing here. Band 5 (Lv80) rolls the member's archetype
    // variant `rolls` times, plus one bonus (epic) roll at epic_chance, hands the
    // archetype cache container token as the tooltip preview, and bumps the
    // per-session cache counter. Returns the container item granted (0 if none).
    // g_mutex held.
    // The roll core: weighted-roll a band's worth of clone items (guaranteed
    // `rolls` + one bonus at epic_chance%) for the player's level band + class
    // archetype, AddItem'ing each into the player's bags. Returns the count of
    // items actually granted (0 if the band has no clone pool wired). The
    // `outBonus` out-param reports whether the bonus epic roll landed. g_mutex
    // is held by the caller. Shared by the Realm clear path (GrantRealmCache)
    // and the openable-cache OPEN path (loom_manastorm_cache / RollCacheContents).
    uint32 RollBandLoot(Player* mp, bool& outBonus)
    {
        outBonus = false;
        if (!mp)
            return 0;
        EnsureCacheCatalog();
        CacheBand const* band = BandForLevel(mp->GetLevel());
        if (!band)
            return 0;

        std::string arche = ClassToArchetype(mp);

        // Guaranteed rolls for this band.
        uint32 granted = 0;
        for (uint8 i = 0; i < band->rolls; ++i)
        {
            uint32 count = 1;
            if (uint32 item = RollCacheItem(band->band, arche, count))
            {
                mp->AddItem(item, count ? count : 1);
                ++granted;
            }
        }

        // Bonus (epic) roll on the deepest band — urand(0,99) < epic_chance%.
        if (band->epicChance > 0.f && urand(0, 99) < uint32(band->epicChance))
        {
            uint32 count = 1;
            if (uint32 item = RollCacheItem(band->band, arche, count))
            {
                mp->AddItem(item, count ? count : 1);
                ++granted;
                outBonus = true;
            }
        }

        return granted;
    }

    // Roll + grant the contents of an OPENED archetype Reliquary cache to the
    // player (no container token handed; that WAS the consumed cache). Returns
    // the number of items granted (0 if no band/pool). g_mutex held by caller.
    uint32 RollCacheContents(Player* mp)
    {
        bool gotBonus = false;
        uint32 granted = RollBandLoot(mp, gotBonus);
        if (!granted)
            return 0;
        ChatHandler(mp->GetSession()).PSendSysMessage(
            "|cff9966ff[Reliquary]|r The Reliquary breaks open, yielding |cffffd700{}|r "
            "piece(s) of Realm-forged gear!{}",
            granted, gotBonus ? " |cffff8000(bonus epic roll!)|r" : "");
        return granted;
    }

    uint32 GrantRealmCache(Player* mp, ManastormSession& s)
    {
        if (!g_cachesEnabled || !mp)
            return 0;
        EnsureCacheCatalog();
        CacheBand const* band = BandForLevel(mp->GetLevel());
        if (!band)
            return 0;

        std::string arche = ClassToArchetype(mp);

        bool gotBonus = false;
        uint32 granted = RollBandLoot(mp, gotBonus);

        if (!granted)
            return 0;   // band has no clone pool wired (bands 0-4) — nothing given

        // The archetype container is the tooltip preview the client resolves; we
        // also hand it as a physical token so the player has the "cache" item.
        uint32 container = CacheContainerForArchetype(arche, band->cacheItem);
        if (container)
            mp->AddItem(container, 1);

        // Per-session cache accounting (BonusChest tracker).
        ++s.cachesGranted;
        s.lastCacheItem = container;
        s.cacheChance   = band->epicChance;

        ChatHandler(mp->GetSession()).PSendSysMessage(
            "|cff9966ff[Ser Coffington's Realm]|r A |cffa335eeReliquary|r materialises "
            "with |cffffd700{}|r piece(s) of Realm-forged gear!{}",
            granted, gotBonus ? " |cffff8000(bonus epic roll!)|r" : "");
        return container;
    }

    // Partial reward when a player DIES mid-run: scale the full clear reward by
    // how far they got (a floor for showing up, plus credit per enemy slain and
    // a big chunk per objective boss already downed this chain). Also a small XP
    // consolation. Returns the fraction granted (for the chat line).
    float GrantDeathRewards(Player* player, ManastormSession const& s)
    {
        float frac = 0.20f + 0.04f * float(s.enemyKills) + 0.50f * float(s.bossKills);
        if (frac > 1.0f) frac = 1.0f;

        uint32 coins = uint32(CoinReward(s.level) * frac);
        uint32 bolts = uint32(BoltReward(s.level) * frac);
        uint32 guid  = player->GetGUID().GetCounter();
        if (coins || bolts)
            CharacterDatabase.Execute(
                "INSERT INTO character_manastorm_currency (guid, coins, bolts) "
                "VALUES ({}, {}, {}) ON DUPLICATE KEY UPDATE "
                "coins = coins + {}, bolts = bolts + {}",
                guid, coins, bolts, coins, bolts);
        if (coins) player->AddItem(CURRENCY_COIN_ITEM, coins);
        if (bolts) player->AddItem(CURRENCY_SHARD_ITEM, bolts);

        // XP consolation (skipped at max level). Base = a fraction of a level's worth.
        // g_mutex is held by the death-path caller and GiveXP fires OnPlayerGiveXP
        // synchronously, so guard against the re-entrant self-deadlock (and skip
        // the Realm buff on this consolation — the run is already over).
        if (player->GetLevel() < sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL))
        {
            uint32 xp = uint32(player->GetUInt32Value(PLAYER_NEXT_LEVEL_XP) * 0.10f * frac);
            if (xp)
            {
                g_inInternalXpGrant = true;
                player->GiveXP(xp, nullptr);
                g_inInternalXpGrant = false;
            }
        }

        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff9966ff[Ser Coffington's Realm]|r You fell after slaying |cffff5555{}|r "
            "enemies. Salvaged |cffffd700{}|r Coins and |cff00ccff{}|r Soul-Shards "
            "({}%% of the clear reward).",
            s.enemyKills, coins, bolts, uint32(frac * 100));
        return frac;
    }

    // Backfill the currency items from the ledger so the client CurrencyBar
    // matches after this update (or after a manual item destroy). Items are
    // soulbound, so this can never be trade-duped.
    // NOTE: there is currently NO currency sink. If a Manastorm currency SINK is
    // ever added (vendor ExtendedCost / spend opcode), it MUST also decrement
    // character_manastorm_currency, or this reconcile will refund the spend.
    void ReconcileCurrencyItems(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        uint32 coins = 0, bolts = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT coins, bolts FROM character_manastorm_currency WHERE guid = {}", guid))
        {
            Field* f = r->Fetch();
            coins = f[0].Get<uint32>();
            bolts = f[1].Get<uint32>();
        }
        uint32 haveCoins = player->GetItemCount(CURRENCY_COIN_ITEM, false);
        uint32 haveBolts = player->GetItemCount(CURRENCY_SHARD_ITEM, false);
        if (coins > haveCoins) player->AddItem(CURRENCY_COIN_ITEM, coins - haveCoins);
        if (bolts > haveBolts) player->AddItem(CURRENCY_SHARD_ITEM, bolts - haveBolts);
    }

    // ── Realm checkpoints (Stage-2) ───────────────────────────────────────────
    // Every 5th Realm level cleared banks a CHECKPOINT for that group_type. A
    // death still ends the run (the session dissolves), but the banked checkpoint
    // persists in CharacterDatabase so the next entry's MINIMUM enterable level is
    // checkpoint + 1 — the player resumes near where they fell instead of from 1.
    //
    // group_type matches the SS_STATE "type" tag lowercased: solo/duo/trio/group.
    // The table is self-healed (CREATE TABLE IF NOT EXISTS) at startup — the
    // project convention, in LoomManastormWorldScript::OnStartup below — so a rig
    // that has not yet imported the SQL never hits a missing-table error.

    // Read the banked checkpoint level for (guid, group_type). 0 = none banked.
    uint32 GetCheckpoint(uint32 guid, std::string const& groupType)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT checkpoint_level FROM character_manastorm_checkpoint "
                "WHERE guid = {} AND group_type = '{}'", guid, groupType))
            return r->Fetch()[0].Get<uint32>();
        return 0;
    }

    // The minimum level the player may ENTER for this group type: banked
    // checkpoint + 1 (1 when nothing is banked). Surfaced via the enterable-levels
    // path and clamped in OnEnter so a forged low level can't skip the gate.
    uint32 MinEnterLevel(uint32 guid, std::string const& groupType)
    {
        return GetCheckpoint(guid, groupType) + 1;
    }

    // Bank checkpoint = GREATEST(existing, level) for (guid, group_type). Called
    // from OnBossDeath when the cleared level is a multiple of 5.
    void UpsertCheckpoint(uint32 guid, std::string const& groupType, uint32 level)
    {
        CharacterDatabase.Execute(
            "INSERT INTO character_manastorm_checkpoint (guid, group_type, checkpoint_level) "
            "VALUES ({}, '{}', {}) ON DUPLICATE KEY UPDATE "
            "checkpoint_level = GREATEST(checkpoint_level, {})",
            guid, groupType, level, level);
    }

    // Persist max-completed level for a player.
    void UpdateMaxCompleted(uint32 guid, uint32 level, std::string const& type)
    {
        std::string col = "max_" + type; // max_solo / max_duo / max_trio / max_group
        std::transform(col.begin(), col.end(), col.begin(), ::tolower);
        CharacterDatabase.Execute(
            "INSERT INTO character_manastorm_progress (guid, max_solo, max_duo, max_trio, max_group) "
            "VALUES ({}, 0, 0, 0, 0) ON DUPLICATE KEY UPDATE {} = GREATEST({}, {})",
            guid, col, col, level);
    }

    // Capture a player's current position as their pre-entry spot, BEFORE the
    // teleport-in. Call for every member while they are still at the origin.
    // GMs included — they return to where they were like anyone else.
    //
    // The FIRST capture (the true world origin) wins and persists across chained
    // re-enters: a finished Realm run dissolves and re-enters from INSIDE the old
    // dungeon, so re-capturing there would store a dungeon spot. We keep the
    // original until a real exit (death / leave / logout) consumes it.
    void CaptureEntryPos(Player* player)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        if (g_entryPos.count(guid))
            return;                      // keep the original world origin
        EntryPos p;
        p.mapId     = player->GetMapId();
        p.x         = player->GetPositionX();
        p.y         = player->GetPositionY();
        p.z         = player->GetPositionZ();
        p.o         = player->GetOrientation();
        p.phaseMask = player->GetPhaseMask();
        g_entryPos[guid] = p;
    }

    // Return player to normal phase and teleport to their hearthstone bind point.
    void TeleportOut(Player* player)
    {
        player->SetPhaseMask(PHASEMASK_NORMAL, true);
        player->TeleportTo(player->m_homebindMapId,
                           player->m_homebindX,
                           player->m_homebindY,
                           player->m_homebindZ, 0.f);
    }

    // Return player to the spot they entered the run from (the pre-entry
    // position captured on enter). Falls back to the hearthstone bind if we have
    // no stored origin. If the player is dead/ghost, resurrect them first (full
    // health) and clean up the corpse so they arrive alive at their origin —
    // mirroring the GM-resurrect pattern (ResurrectPlayer + SpawnCorpseBones).
    // Consumes the stored entry so it is not reused.
    void ReturnToEntryPos(Player* player)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        auto it = g_entryPos.find(guid);

        // Bring a ghost back to life before the teleport so they land alive.
        if (player->isDead())
        {
            player->ResurrectPlayer(1.0f);
            player->SpawnCorpseBones();
        }

        if (it == g_entryPos.end())
        {
            // No captured origin (legacy session / capture missed) — fall back
            // to the hearthstone bind rather than stranding them in the instance.
            TeleportOut(player);
            return;
        }

        EntryPos const p = it->second;
        g_entryPos.erase(it);
        player->SetPhaseMask(p.phaseMask ? p.phaseMask : PHASEMASK_NORMAL, true);
        player->TeleportTo(p.mapId, p.x, p.y, p.z, p.o);
    }

    // Deferred return for the DEATH path. OnPlayerJustDied fires from inside
    // Player::KillPlayer right after setDeathState(Corpse) — the core itself
    // warns it won't spawn corpse bones there because the player "might be
    // falling". So we don't resurrect/teleport synchronously; instead we pop the
    // stored origin now (under g_mutex) and schedule the resurrect + teleport on
    // the player's OWN event processor for the next tick, once the death state
    // has settled. The event runs on the world thread inside the player's update,
    // and m_Events is killed if the player is removed, so the captured pointer is
    // safe for this one-shot. g_mutex is held by the caller.
    void ScheduleReturnToEntry(Player* player)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        auto it = g_entryPos.find(guid);
        bool haveOrigin = it != g_entryPos.end();
        EntryPos p;
        if (haveOrigin)
        {
            p = it->second;
            g_entryPos.erase(it);
        }
        player->m_Events.AddEventAtOffset([player, haveOrigin, p]()
        {
            if (player->isDead())
            {
                player->ResurrectPlayer(1.0f);
                player->SpawnCorpseBones();
            }
            if (haveOrigin)
            {
                player->SetPhaseMask(p.phaseMask ? p.phaseMask : PHASEMASK_NORMAL, true);
                player->TeleportTo(p.mapId, p.x, p.y, p.z, p.o);
            }
            else
            {
                player->SetPhaseMask(PHASEMASK_NORMAL, true);
                player->TeleportTo(player->m_homebindMapId, player->m_homebindX,
                                   player->m_homebindY, player->m_homebindZ, 0.f);
            }
        }, Milliseconds(1));
    }

    // ── Realm: random dungeon + closest-boss objective ────────────────────────

    // Lazy-load lfg_dungeon_template entrance positions (g_mutex held).
    void EnsureLfgEntrancesLoaded()
    {
        if (g_lfgEntrancesLoaded)
            return;
        g_lfgEntrancesLoaded = true;
        if (QueryResult r = WorldDatabase.Query(
                "SELECT dungeonId, position_x, position_y, position_z, orientation "
                "FROM lfg_dungeon_template"))
        {
            do
            {
                Field* f = r->Fetch();
                EntrancePos p;
                p.x = f[1].Get<float>();
                p.y = f[2].Get<float>();
                p.z = f[3].Get<float>();
                p.o = f[4].Get<float>();
                g_lfgEntrances[f[0].Get<uint32>()] = p;
            } while (r->NextRow());
        }
    }

    // Lazy-build the boss spawn list for a map: every instance_encounters
    // kill-credit creature's spawns in the `creature` table (g_mutex held).
    void EnsureMapBossesLoaded(uint32 mapId)
    {
        if (g_mapBossLoaded.count(mapId))
            return;
        g_mapBossLoaded.insert(mapId);

        std::vector<uint32> entries;
        for (uint8 diff = 0; diff <= 1; ++diff)  // normal + heroic encounter lists
            if (DungeonEncounterList const* encounters =
                    sObjectMgr->GetDungeonEncounterList(mapId, Difficulty(diff)))
                for (DungeonEncounter const* enc : *encounters)
                    if (enc->creditType == ENCOUNTER_CREDIT_KILL_CREATURE &&
                        std::find(entries.begin(), entries.end(), enc->creditEntry) == entries.end())
                        entries.push_back(enc->creditEntry);
        if (entries.empty())
            return;  // event-only line-ups (VH/ToC) fall back to final_encounter

        std::string in;
        for (uint32 e : entries)
            in += (in.empty() ? "" : ",") + std::to_string(e);

        if (QueryResult r = WorldDatabase.Query(
                "SELECT guid, id, position_x, position_y, position_z "
                "FROM creature WHERE map = {} AND id IN ({})", mapId, in))
        {
            do
            {
                Field* f = r->Fetch();
                g_mapBossSpawns[mapId].push_back(
                    { f[1].Get<uint32>(), f[0].Get<uint32>(),
                      f[2].Get<float>(), f[3].Get<float>(), f[4].Get<float>() });
            } while (r->NextRow());
        }
    }

    // Resolve a SAFE spawn point for the dungeon. v1 = the LFG entrance
    // (lfg_dungeon_template, with the same entrance-areatrigger fallback LFGMgr
    // uses) — walkable by construction, which is the underground-spawn fix.
    // With Loom.Manastorm.RandomInteriorSpawns = 1: a random creature spawn
    // point inside the map (a creature stands there, so it is valid ground).
    bool ResolveRealmSpawn(RealmDungeon const& d, float& x, float& y, float& z, float& o)
    {
        if (g_realmInteriorSpawns)
        {
            if (QueryResult r = WorldDatabase.Query(
                    "SELECT position_x, position_y, position_z, orientation FROM creature "
                    "WHERE map = {} AND (spawnMask & 1) AND (phaseMask & 1) "
                    "ORDER BY RAND() LIMIT 1", d.mapId))
            {
                Field* f = r->Fetch();
                x = f[0].Get<float>();
                y = f[1].Get<float>();
                z = f[2].Get<float>();
                o = f[3].Get<float>();
                return true;
            }
        }
        auto it = g_lfgEntrances.find(d.dungeonId);
        if (it != g_lfgEntrances.end() &&
            (it->second.x != 0.f || it->second.y != 0.f || it->second.z != 0.f))
        {
            x = it->second.x; y = it->second.y; z = it->second.z; o = it->second.o;
            return true;
        }
        if (AreaTriggerTeleport const* at = sObjectMgr->GetMapEntranceTrigger(d.mapId))
            if (at->target_mapId == d.mapId)
            {
                x = at->target_X; y = at->target_Y; z = at->target_Z;
                o = at->target_Orientation;
                return true;
            }
        return false;
    }

    // Boss spawn nearest (3D) to the party's spawn point.
    BossSpawn const* ClosestBoss(uint32 mapId, float x, float y, float z)
    {
        auto it = g_mapBossSpawns.find(mapId);
        if (it == g_mapBossSpawns.end())
            return nullptr;
        BossSpawn const* best = nullptr;
        float bestD2 = 0.f;
        for (BossSpawn const& b : it->second)
        {
            float dx = b.x - x, dy = b.y - y, dz = b.z - z;
            float d2 = dx * dx + dy * dy + dz * dz;
            if (!best || d2 < bestD2)
            {
                best   = &b;
                bestD2 = d2;
            }
        }
        return best;
    }

    std::string DungeonDisplayName(uint32 dungeonId)
    {
        if (LFGDungeonEntry const* e = sLFGDungeonStore.LookupEntry(dungeonId))
            if (e->Name[0] && *e->Name[0])
                return e->Name[0];
        return "a forgotten dungeon";
    }

    std::string BossDisplayName(uint32 entry)
    {
        if (CreatureTemplate const* ct = sObjectMgr->GetCreatureTemplate(entry))
            return ct->Name;
        return "the final boss";
    }

    // Scale one copy of the objective boss exactly once per session (g_mutex held).
    void ScaleRealmCreature(Creature* c, ManastormSession& s)
    {
        if (!c || !c->IsAlive() || c->GetEntry() != s.bossEntry)
            return;
        if (std::find(s.realmScaled.begin(), s.realmScaled.end(), c->GetGUID()) != s.realmScaled.end())
            return;
        ScaleHostile(c, LevelScale(s.level));
        s.realmScaled.push_back(c->GetGUID());
    }

    // Scale already-spawned copies of the objective boss on the session's map
    // (used on arrival; later spawns are caught by OnCreatureAddWorld).
    void ScaleRealmBossOnMap(Map* map, ManastormSession& s)
    {
        if (!map || map->GetId() != s.realmMapId)
            return;
        if (s.realmInstanceId && map->GetInstanceId() != s.realmInstanceId)
            return;
        for (uint32 spawnId : s.realmBossSpawnIds)
        {
            auto bounds = map->GetCreatureBySpawnIdStore().equal_range(spawnId);
            for (auto it = bounds.first; it != bounds.second; ++it)
                ScaleRealmCreature(it->second, s);
        }
    }

    // Guarantee the objective boss actually exists in the run's instance. Some
    // dungeon bosses (Magistrate Barthilas in Stratholme, event line-ups, bosses
    // gated behind scripted gauntlets) are not statically present, so a run could
    // be uncompletable. If, after the player has loaded in, no live creature of
    // the objective entry is on the map, summon one at its DB spawn point (or the
    // player's spawn as a last resort). Runs once per session (g_mutex held).
    void EnsureObjectiveBoss(Player* summoner, ManastormSession& s)
    {
        if (s.bossEnsured || !summoner || !s.bossEntry)
            return;
        Map* map = summoner->GetMap();
        if (!map || map->GetId() != s.realmMapId)
            return;
        if (s.realmInstanceId && map->GetInstanceId() != s.realmInstanceId)
            return;

        // Already present (statically spawned or script-summoned)? Then nothing
        // to do — OnCreatureAddWorld/ScaleRealmBossOnMap handle scaling.
        for (auto const& pair : map->GetCreatureBySpawnIdStore())
            if (pair.second && pair.second->GetEntry() == s.bossEntry && pair.second->IsAlive())
            {
                s.bossEnsured = true;
                return;
            }

        float bx = s.bossX, by = s.bossY, bz = s.bossZ, bo = s.bossO;
        if (bx == 0.f && by == 0.f && bz == 0.f)
        { bx = s.spawnX; by = s.spawnY; bz = s.spawnZ; bo = s.spawnO; }

        // Summon through a player (WorldObject overload takes TempSummonType).
        // TEMPSUMMON_DEAD_DESPAWN keeps the corpse so the kill credit lands.
        if (Creature* boss = summoner->SummonCreature(s.bossEntry, bx, by, bz, bo,
                TEMPSUMMON_DEAD_DESPAWN, 0))
        {
            s.bossEnsured = true;
            ScaleRealmCreature(boss, s);   // apply level scaling to the summon
        }
    }

    // ── handlers ──────────────────────────────────────────────────────────────

    void OnRequestState(Player* player, std::string const& /*b*/)
    {
        PushState(player);
    }

    // Prospective group type for THIS entry, used to gate by the matching
    // checkpoint. Mirrors the session's roster build (initiator + eligible group
    // members not already in a session, capped at g_realmMaxGroup) so the type we
    // gate on matches the type the session will report. Returns "solo/duo/trio/group".
    std::string ProspectiveGroupType(Player* player)
    {
        uint32 count = 1;   // the initiator
        if (Group* grp = player->GetGroup())
        {
            for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
            {
                if (g_realmMaxGroup && count >= g_realmMaxGroup)
                    break;
                Player* member = ref->GetSource();
                if (!member || member == player) continue;
                if (!g_playerSession.count(member->GetGUID().GetCounter()))
                    ++count;
            }
        }
        return count > 3 ? "group" : count > 2 ? "trio" : count > 1 ? "duo" : "solo";
    }

    void OnEnter(Player* player, std::string const& body)
    {
        // B3 gate: Ser Coffington's Realm is retired unless explicitly re-enabled.
        if (!g_realmEnable)
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff9966ff[Realm]|r Ser Coffington's Realm has been retired — its trials now live on in The Last Vigil.");
            return;
        }

        uint32 level = uint32(strtoul(body.c_str(), nullptr, 10));
        if (level < 1)  level = 1;
        if (level > 20) level = 20;

        uint32 guid = player->GetGUID().GetCounter();
        {
            std::lock_guard<std::mutex> lock(g_mutex);

            // A finished Realm run dissolves on re-enter, so the next level
            // chains straight into a fresh random dungeon. Carry the cache
            // counter forward so numCaches accumulates ACROSS chained levels
            // (the BonusChest tracker shows the running total for the run).
            uint32 carriedCaches = 0;
            auto pit = g_playerSession.find(guid);
            if (pit != g_playerSession.end())
            {
                ManastormSession& cur = g_sessions[pit->second];
                if (cur.mode == MODE_REALM && cur.levelDone)
                {
                    carriedCaches = cur.cachesGranted;
                    uint64 osid = pit->second;
                    for (uint32 m : cur.members)
                    {
                        // Stage-4 (complete / chained-clear dissolve): unlearn the
                        // completed level's run spells. The new level's loadout is
                        // re-learned in the member loop below, so a player may
                        // re-slot a freshly-bought spell between chained levels.
                        Player* omp = m == guid ? player :
                            ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
                        UnlearnRunSpells(omp, m);
                        g_playerSession.erase(m);
                    }
                    g_sessions.erase(osid);
                }
                else
                {
                    Loom::Send(player, SS_ENTER_RESULT, "FAIL,ALREADY_IN_MANASTORM");
                    return;
                }
            }

            // Checkpoint gate (Stage-2): the minimum enterable level for this
            // group type is the banked checkpoint + 1. A requested level below
            // that floor is raised to it, so a death that dissolved the run still
            // lets the player resume near where they fell (never below the floor).
            // Runs under g_mutex — ProspectiveGroupType reads g_playerSession.
            {
                std::string ptype = ProspectiveGroupType(player);
                uint32 minLevel = MinEnterLevel(guid, ptype);
                if (minLevel > 20) minLevel = 20;
                if (level < minLevel) level = minLevel;
            }

            if (g_realmDungeons.empty())
            {
                Loom::Send(player, SS_ENTER_RESULT, "FAIL,NO_DUNGEONS");
                return;
            }

            EnsureLfgEntrancesLoaded();

            // Random candidate order; the first dungeon that resolves a safe
            // spawn point AND accepts the teleport (map access checks can
            // refuse low-level players) wins.
            std::vector<uint32> order(g_realmDungeons.size());
            for (uint32 i = 0; i < uint32(order.size()); ++i)
                order[i] = i;
            for (uint32 i = uint32(order.size()) - 1; i > 0; --i)
                std::swap(order[i], order[urand(0, i)]);

            ManastormSession s;
            s.sessionId     = g_sessionIdGen.fetch_add(1);
            s.level         = level;
            s.cachesGranted = carriedCaches;   // accumulate across chained levels
            s.members.push_back(guid);

            // Capture the initiator's pre-entry position BEFORE any teleport so
            // a death/exit can return them exactly here (not their hearthstone).
            CaptureEntryPos(player);

            bool placed = false;
            for (uint32 idx : order)
            {
                RealmDungeon const& d = g_realmDungeons[idx];
                float x, y, z, o;
                if (!ResolveRealmSpawn(d, x, y, z, o))
                    continue;
                EnsureMapBossesLoaded(d.mapId);
                uint32 objective = 0;
                float bx = x, by = y, bz = z, bo = o;
                if (BossSpawn const* b = ClosestBoss(d.mapId, x, y, z))
                {
                    objective = b->entry;             // closest boss to the spawn
                    bx = b->x; by = b->y; bz = b->z;  // its spawn point (for guarantee)
                }
                else
                    objective = d.finalEncounter;     // event-spawned line-ups
                if (!objective)
                    continue;
                if (!player->TeleportTo(d.mapId, x, y, z, o))
                    continue;                          // access denied — reroll
                s.dungeonId  = d.dungeonId;
                s.realmMapId = d.mapId;
                s.spawnX = x; s.spawnY = y; s.spawnZ = z; s.spawnO = o;
                s.bossEntry  = objective;
                s.bossX = bx; s.bossY = by; s.bossZ = bz; s.bossO = bo;
                s.runStartTime = uint32(GameTime::GetGameTime().count());
                placed = true;
                break;
            }

            if (!placed)
            {
                Loom::Send(player, SS_ENTER_RESULT, "FAIL,NO_VALID_DUNGEON");
                return;
            }

            // Objective spawn rows — used to scale already-spawned copies.
            for (BossSpawn const& b : g_mapBossSpawns[s.realmMapId])
                if (b.entry == s.bossEntry)
                    s.realmBossSpawnIds.push_back(b.spawnId);
            s.bossAlive   = true;
            s.encounterID = s.bossEntry;

            // Include group members if present, capped at Loom.Manastorm.Realm.MaxGroup
            // (default 5). The initiator is already counted, so we stop adding
            // once the roster reaches the cap.
            if (Group* grp = player->GetGroup())
            {
                for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
                {
                    if (g_realmMaxGroup && s.members.size() >= g_realmMaxGroup)
                        break;
                    Player* member = ref->GetSource();
                    if (!member || member == player) continue;
                    uint32 mguid = member->GetGUID().GetCounter();
                    if (!g_playerSession.count(mguid))
                        s.members.push_back(mguid);
                }
            }

            uint64 sid = s.sessionId;
            g_sessions[sid] = std::move(s);
            ManastormSession& stored = g_sessions[sid];
            for (uint32 m : stored.members)
                g_playerSession[m] = sid;

            // Same-map edge: no map-change event fires, so record the instance
            // id now and scale any boss copies already in the world.
            if (player->GetMapId() == stored.realmMapId && player->GetMap())
            {
                stored.realmInstanceId = player->GetMap()->GetInstanceId();
                ScaleRealmBossOnMap(player->GetMap(), stored);
                EnsureObjectiveBoss(player, stored);
            }

            for (uint32 m : stored.members)
            {
                Player* mp = m == guid ? player :
                    ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
                if (!mp) continue;
                if (m != guid)
                {
                    // Capture each member's origin BEFORE teleporting them in,
                    // so they too can be returned home on death/exit.
                    CaptureEntryPos(mp);
                    mp->TeleportTo(stored.realmMapId, stored.spawnX, stored.spawnY,
                                   stored.spawnZ, stored.spawnO);
                }

                // Stage-4: LEARN each member's 4 slotted (purchased) Manastorm
                // spells for the duration of the run. Only spells they did not
                // already know are learned + recorded, so the dissolve-time
                // unlearn never strips a class spell (see LearnLoadoutForRun /
                // UnlearnRunSpells). On a chained re-enter the same set is simply
                // re-affirmed (HasSpell short-circuits already-granted ones).
                LearnLoadoutForRun(mp);

                // Stage-4: grant the 3 entry consumables (config-gated). Bag-room
                // probe before AddItem so we never half-deliver into a full bag.
                if (g_grantEntryPotions)
                    for (uint32 i = 0; i < ENTRY_POTION_COUNT; ++i)
                    {
                        ItemPosCountVec dest;
                        if (mp->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, ENTRY_POTIONS[i], 3)
                                == EQUIP_ERR_OK)
                            mp->AddItem(ENTRY_POTIONS[i], 3);
                    }

                ChatHandler(mp->GetSession()).PSendSysMessage(
                    "|cff9966ff[Ser Coffington's Realm]|r Level {} — {}. "
                    "Objective: slay |cffff5555{}|r!",
                    stored.level, DungeonDisplayName(stored.dungeonId),
                    BossDisplayName(stored.bossEntry));
            }
        }

        Loom::Send(player, SS_ENTER_RESULT, "ENTER_MANASTORM_OK");
        PushState(player);
        SendEvent(player, "ACTIVE_MANASTORM_UPDATED");
        SendEvent(player, "ENTER_MANASTORM_RESULT", "ENTER_MANASTORM_OK");
    }

    void OnLeave(Player* player, std::string const& /*b*/)
    {
        uint32 guid = player->GetGUID().GetCounter();
        std::lock_guard<std::mutex> lock(g_mutex);
        auto pit = g_playerSession.find(guid);
        if (pit == g_playerSession.end())
        {
            Loom::Send(player, SS_LEAVE_RESULT, "FAIL,NOT_IN_MANASTORM");
            return;
        }
        uint64 sid = pit->second;
        ManastormSession& s = g_sessions[sid];

        // Despawn boss if still alive.
        if (s.bossAlive && !s.bossGuid.IsEmpty())
        {
            Creature* boss = ObjectAccessor::GetCreature(*player, s.bossGuid);
            if (boss) boss->DespawnOrUnsummon(0ms);
            s.bossAlive = false;
        }
        // Stage-5: despawn the session's Greedy Goblin if it is still loose (it
        // would self-despawn on its timer anyway, but tidy up on an explicit exit).
        if (!s.goblinGuid.IsEmpty())
        {
            if (Creature* gob = ObjectAccessor::GetCreature(*player, s.goblinGuid))
                gob->DespawnOrUnsummon(0ms);
            s.goblinGuid.Clear();
        }
        // Despawn any live trash mobs from the current wave.
        for (ObjectGuid const& tguid : s.trashGuids)
        {
            Creature* trash = ObjectAccessor::GetCreature(*player, tguid);
            if (trash) trash->DespawnOrUnsummon(0ms);
        }
        s.trashGuids.clear();

        // Teleport all members out. Realm runs return each member to their
        // captured pre-entry spot (consuming the stored origin); other modes
        // (Tower) use the hearthstone bind as before. ReturnToEntryPos falls
        // back to the bind anyway when no origin was captured.
        bool realm = s.mode == MODE_REALM;
        for (uint32 m : s.members)
        {
            g_playerSession.erase(m);
            Player* mp = m == guid ? player :
                ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            // Stage-4: unlearn the run spells WE granted (never a class spell).
            // Online members are unlearned in place; for an offline member we just
            // drop the record (it cannot be unlearned now — covered on logout).
            UnlearnRunSpells(mp, m);
            if (mp)
            {
                if (realm) ReturnToEntryPos(mp);
                else       TeleportOut(mp);
            }
            else
                g_entryPos.erase(m);   // offline member: drop any stored origin
        }
        g_sessions.erase(sid);

        Loom::Send(player, SS_LEAVE_RESULT, "LEAVE_MANASTORM_OK");
        SendEvent(player, "LEAVE_MANASTORM_RESULT", "LEAVE_MANASTORM_OK");
    }

    void OnLoadoutGet(Player* player, std::string const& /*b*/)
    {
        uint32 guid = player->GetGUID().GetCounter();
        Loadout const& lo = g_loadouts[guid];
        std::string body = std::to_string(LOADOUT_SLOTS) + "|";
        for (uint32 i = 0; i < LOADOUT_SLOTS; ++i)
            body += (i ? ";" : "") + std::to_string(lo.spells[i]);
        Loom::Send(player, SS_LOADOUT, body);
    }

    void OnLoadoutSet(Player* player, std::string const& body)
    {
        // "<index>,<spellId>"  (index 1-based)
        size_t comma = body.find(',');
        if (comma == std::string::npos) return;
        uint32 idx     = uint32(strtoul(body.substr(0, comma).c_str(), nullptr, 10));
        uint32 spellId = uint32(strtoul(body.substr(comma + 1).c_str(), nullptr, 10));
        if (idx < 1 || idx > LOADOUT_SLOTS) return;
        // Stage-4: a slotted spell must be PURCHASED from the in-run vendor (in
        // account_manastorm_spells), NOT merely known. This is what makes the
        // active bar an EARNED effect — slotting a class spell you happen to know
        // is no longer allowed; you buy the catalog entry first. (spellId 0 clears
        // the slot and is always allowed.)
        if (spellId)
        {
            EnsureSpellCatalog();
            SpellVendorEntry const* e = FindSpellEntryBySpellId(spellId);
            uint32 account = player->GetSession() ? player->GetSession()->GetAccountId() : 0;
            if (!e || !account || !IsSpellPurchased(account, e->id))
            {
                // Re-push the unchanged loadout so the client reverts the slot.
                OnLoadoutGet(player, "");
                SendEvent(player, "MANASTORM_LOADOUT_RESULT", "0,not_purchased");
                return;
            }
        }

        uint32 guid = player->GetGUID().GetCounter();
        g_loadouts[guid].spells[idx - 1] = spellId;
        OnLoadoutGet(player, ""); // push updated loadout
        SendEvent(player, "MANASTORM_LOADOUT_UPDATE");
    }

    // ── In-run spell vendor handlers (Stage-4) ────────────────────────────────
    // Catalog body (matches SS 2405 in LoomComm.h / net.lua):
    //   "<coinItem>,<shardItem>,<coins>,<shards>"                 -- header
    //   "|<id>#<spellId>#<coins>#<shards>#<owned0|1>#<name>---..."-- '---' records
    // All header/first-5 record fields are unsigned ints; the trailing <name> is
    // the only free text and its delimiters were stripped at load time.
    std::string BuildSpellCatalogBody(Player* player)
    {
        EnsureSpellCatalog();
        uint32 account = player->GetSession() ? player->GetSession()->GetAccountId() : 0;
        std::unordered_set<uint32> owned = account ? LoadOwnedSpells(account)
                                                   : std::unordered_set<uint32>();
        uint32 coins  = player->GetItemCount(CURRENCY_COIN_ITEM,  false);
        uint32 shards = player->GetItemCount(CURRENCY_SHARD_ITEM, false);

        std::ostringstream ss;
        ss << CURRENCY_COIN_ITEM << ',' << CURRENCY_SHARD_ITEM << ','
           << coins << ',' << shards << '|';
        bool first = true;
        for (SpellVendorEntry const& e : g_spellCatalog)
        {
            if (!first)
                ss << "---";
            first = false;
            ss << e.id << '#' << e.spellId << '#' << e.costCoins << '#' << e.costShards
               << '#' << (owned.count(e.id) ? '1' : '0') << '#' << e.name;
        }
        return ss.str();
    }

    void PushSpellCatalog(Player* player)
    {
        if (player && player->GetSession())
            Loom::Send(player, SS_SPELL_CATALOG, BuildSpellCatalogBody(player));
    }

    void OnSpellCatalog(Player* player, std::string const& /*b*/)
    {
        if (player)
            PushSpellCatalog(player);
    }

    void OnSpellBuy(Player* player, std::string const& body)
    {
        if (!player || !player->GetSession())
            return;
        EnsureSpellCatalog();
        ChatHandler ch(player->GetSession());

        auto reject = [&](char const* reason)
        {
            Loom::Send(player, SS_SPELL_BUY_RESULT, std::string("0,") + reason);
            PushSpellCatalog(player);   // refresh owned/balance state
        };

        uint32 catalogId = uint32(strtoul(body.c_str(), nullptr, 10));
        SpellVendorEntry const* e = FindSpellEntryById(catalogId);
        if (!e)
        {
            reject("bad");
            return;
        }
        uint32 account = player->GetSession()->GetAccountId();

        // Already owned? Refuse so currency is never spent on a no-op.
        if (IsSpellPurchased(account, e->id))
        {
            reject("owned");
            return;
        }

        uint32 haveCoins  = player->GetItemCount(CURRENCY_COIN_ITEM,  false);
        uint32 haveShards = player->GetItemCount(CURRENCY_SHARD_ITEM, false);
        if (haveCoins < e->costCoins)
        {
            reject("coins");
            return;
        }
        if (haveShards < e->costShards)
        {
            reject("shards");
            return;
        }

        // Record ownership BEFORE debiting (INSERT IGNORE can't fail meaningfully;
        // a duplicate is harmless). Then debit both bag currencies and decrement
        // the authoritative ledger so the login ReconcileCurrencyItems never
        // refunds the spend (the refund-safe pattern from LoomEmporium).
        CharacterDatabase.DirectExecute(
            "INSERT IGNORE INTO account_manastorm_spells (account, spell_catalog_id) VALUES ({}, {})",
            account, e->id);

        if (e->costCoins)
            player->DestroyItemCount(CURRENCY_COIN_ITEM,  e->costCoins,  true);
        if (e->costShards)
            player->DestroyItemCount(CURRENCY_SHARD_ITEM, e->costShards, true);
        if (e->costCoins || e->costShards)
            CharacterDatabase.Execute(
                "UPDATE character_manastorm_currency "
                "SET coins = GREATEST(0, CAST(coins AS SIGNED) - {}), "
                "    bolts = GREATEST(0, CAST(bolts AS SIGNED) - {}) "
                "WHERE guid = {}",
                e->costCoins, e->costShards, player->GetGUID().GetCounter());

        ch.PSendSysMessage(
            "|cff9966ff[Manastorm Vendor]|r Learned the recipe for |cff66ccff{}|r "
            "for {} Coins and {} Soul-Shards. Slot it into a Manastorm loadout.",
            e->name, e->costCoins, e->costShards);

        Loom::Send(player, SS_SPELL_BUY_RESULT, "1," + std::to_string(catalogId));
        PushSpellCatalog(player);   // repaint owned flags + updated balances
    }

    // ── Realm "Greedy Goblins" (Stage-5) ──────────────────────────────────────

    // Reward amounts scale with the Realm difficulty level, same family as the
    // clear rewards but smaller (the goblin is a bonus, not the objective).
    uint32 GoblinGoldCopper(uint32 level)  { return (50u + level * 25u) * 100u; } // 50s + 25s/level
    uint32 GoblinBonusCoins(uint32 level)  { return 10u + level * 5u; }
    uint32 GoblinBonusShards(uint32 level) { return 5u  + level * 3u; }

    // Roll the spawn of a fleeing treasure goblin on a NON-boss kill. Called from
    // OnPlayerCreatureKill (g_mutex held). Gated by GoblinChanceBp basis points,
    // capped at ONE live goblin per session. Summoned via the killer's MAP
    // (map->SummonCreature) near the killer, scaled to the Realm level, set to
    // despawn after GoblinDespawnSecs if it is not caught. A flavor chat line
    // alerts the party so they give chase.
    void MaybeSpawnGoblin(Player* killer, ManastormSession& s)
    {
        if (!g_goblinChanceBp || !killer)
            return;
        // Cap: only one live goblin per session at a time.
        if (!s.goblinGuid.IsEmpty())
        {
            if (Creature* live = ObjectAccessor::GetCreature(*killer, s.goblinGuid))
                if (live->IsAlive())
                    return;
            s.goblinGuid.Clear();   // stale GUID (dead / despawned) — clear it
        }
        if (urand(1, 10000) > g_goblinChanceBp)
            return;
        Map* map = killer->GetMap();
        if (!map)
            return;
        // Spawn a few yards in front of the killer at the killer's footing,
        // facing back toward the party. Map::SummonCreature(entry, pos, properties,
        // duration, summoner) — with properties=nullptr and a NON-ZERO duration the
        // core's TempSummon::InitStats promotes the type to TEMPSUMMON_TIMED_DESPAWN,
        // so the goblin self-despawns after GoblinDespawnSecs if it is not caught.
        // Passing the killer as summoner inherits its phasemask (matters in a
        // phased run) and parents the summon to the player.
        float ang = killer->GetOrientation();
        Position pos(killer->GetPositionX() + 3.0f * std::cos(ang),
                     killer->GetPositionY() + 3.0f * std::sin(ang),
                     killer->GetPositionZ(),
                     ang + 3.14159f);
        Creature* gob = map->SummonCreature(
            GOBLIN_ENTRY, pos, nullptr, g_goblinDespawnSecs * IN_MILLISECONDS, killer);
        if (!gob)
            return;
        ScaleHostile(gob, LevelScale(s.level));   // scale to the Realm difficulty
        s.goblinGuid = gob->GetGUID();
        for (uint32 m : s.members)
            if (Player* mp = ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m)))
                ChatHandler(mp->GetSession()).PSendSysMessage(
                    "|cff9966ff[Ser Coffington's Realm]|r A |cff00ff00Greedy Goblin|r darts from "
                    "the shadows clutching its hoard - catch it before it escapes!");
    }

    // Pay out a Greedy Goblin kill (g_mutex held; called from OnPlayerCreatureKill
    // when the slain creature is the session's tracked goblin). Scaled gold to the
    // killer, a chance at bonus Coins/Soul-Shards (ledger + item mirror, like the
    // clear reward), and a small chance to roll ONE cache item from the killer's
    // loot band via the Stage-1 GrantRealmCache helper. A flavor chat line.
    void GrantGoblinDrops(Player* killer, ManastormSession& s)
    {
        if (!killer)
            return;
        s.goblinGuid.Clear();

        uint32 gold = GoblinGoldCopper(s.level);
        killer->ModifyMoney(int32(gold));

        bool gotCurrency = g_goblinBonusCurrencyBp &&
                           urand(1, 10000) <= g_goblinBonusCurrencyBp;
        uint32 coins = 0, shards = 0;
        if (gotCurrency)
        {
            coins  = GoblinBonusCoins(s.level);
            shards = GoblinBonusShards(s.level);
            uint32 kguid = killer->GetGUID().GetCounter();
            CharacterDatabase.Execute(
                "INSERT INTO character_manastorm_currency (guid, coins, bolts) "
                "VALUES ({}, {}, {}) ON DUPLICATE KEY UPDATE "
                "coins = coins + {}, bolts = bolts + {}",
                kguid, coins, shards, coins, shards);
            if (coins)  killer->AddItem(CURRENCY_COIN_ITEM,  coins);
            if (shards) killer->AddItem(CURRENCY_SHARD_ITEM, shards);
        }

        // Small chance to roll one cache item from the killer's band. Reuses the
        // Stage-1 cache helpers (BandForLevel + ClassToArchetype + RollCacheItem) —
        // the same primitives GrantRealmCache uses — but rolls ONE item directly
        // rather than calling GrantRealmCache, so the goblin does NOT bump the
        // per-clear cache counter / BonusChest tracker or hand a container token.
        // Like the level-clear cache this only pays out when the killer's level
        // maps to a band with a wired clone pool (currently Band 5 / Lv80).
        bool gotCache = false;
        if (g_goblinCacheRollBp && urand(1, 10000) <= g_goblinCacheRollBp && g_cachesEnabled)
        {
            EnsureCacheCatalog();
            if (CacheBand const* band = BandForLevel(killer->GetLevel()))
            {
                std::string arche = ClassToArchetype(killer);
                uint32 count = 1;
                if (uint32 item = RollCacheItem(band->band, arche, count))
                {
                    killer->AddItem(item, count ? count : 1);
                    gotCache = true;
                }
            }
        }

        // Assemble the line as a plain string (no nested fmt braces) and send it
        // through the "{}" passthrough, so the optional segments are appended
        // unambiguously regardless of color-code content.
        std::string msg = "|cff9966ff[Ser Coffington's Realm]|r The |cff00ff00Greedy Goblin|r "
                          "spills its hoard! +|cffffd700" + std::to_string(gold / 10000) + "|r gold";
        if (gotCurrency)
            msg += " |cffffd700" + std::to_string(coins) + "|r Coins, |cff00ccff" +
                   std::to_string(shards) + "|r Soul-Shards";
        if (gotCache)
            msg += " |cffa335ee(and a Realm relic!)|r";
        ChatHandler(killer->GetSession()).PSendSysMessage("{}", msg);
    }

    // Called from OnPlayerCreatureKill — g_mutex already held by caller.
    // Realm: the objective is matched by ENTRY (native instance spawns get a
    // fresh GUID per instance, and event-spawned bosses are summons).
    void OnBossDeath(Player* killer, Creature* boss)
    {
        if (!killer || !boss) return;
        uint32 guid = killer->GetGUID().GetCounter();
        auto pit = g_playerSession.find(guid);
        if (pit == g_playerSession.end()) return;
        ManastormSession& s = g_sessions[pit->second];
        if (s.levelDone || boss->GetEntry() != s.bossEntry) return;

        s.bossAlive  = false;
        s.levelDone  = true;
        s.bossHpPct  = 0.f;

        std::string type = s.members.size() > 3 ? "group" :
                           s.members.size() > 2 ? "trio"  :
                           s.members.size() > 1 ? "duo"   : "solo";

        // Checkpoint banking (Stage-2): every 5th level cleared banks a resume
        // point for this group type. A later death still ends the run, but the
        // next entry's minimum level = banked checkpoint + 1, so the player
        // resumes near where they fell instead of starting over at level 1.
        bool checkpointLevel = (s.level % 5) == 0;

        // Reward + persist all members.
        for (uint32 m : s.members)
        {
            UpdateMaxCompleted(m, s.level, type);
            if (checkpointLevel)
                UpsertCheckpoint(m, type, s.level);
            Player* mp = m == guid ? killer :
                ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            if (!mp) continue;
            GrantCurrencies(mp, s.level);

            // Realm loot cache — granted on EVERY clear. Tier keys off the
            // member's CHARACTER level (BandForLevel), not the difficulty level,
            // so only Lv80 chars tap the ilvl-284 clone pool. The roll is
            // filtered to the member's class archetype, so a warrior gets the
            // Str-plate variant, a mage the Int-cloth, etc.
            uint32 cacheItem = GrantRealmCache(mp, s);

            PushStateUnlocked(mp);
            SendEvent(mp, "MANASTORM_LEVEL_COMPLETED");
            SendEvent(mp, "MAX_COMPLETED_MANASTORM_LEVEL_UPDATED");
            // Live BonusChest tracker update: the client handler reads exactly
            // (numCaches, chanceForAdditionalCache, itemEntry).
            if (cacheItem)
                SendEvent(mp, "MANASTORM_CACHE_INFO_UPDATED",
                          std::to_string(s.cachesGranted) + "," +
                          std::to_string(uint32(s.cacheChance)) + "," +
                          std::to_string(cacheItem));
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    //  SER COFFINGTON'S TOWER OF SOULS — endless Lv80 waves in Icecrown Citadel
    // ═══════════════════════════════════════════════════════════════════════

    // SS_TOWER_STATE body for the Ascension_Tower addon:
    //  "<inTower>;<curWave>;<bestWave>;<soulShards>;<coins>;<bossWave>;<minLevel>;<playerLevel>"
    std::string BuildTowerPayload(Player* player, ManastormSession const* s)
    {
        uint32 guid    = player->GetGUID().GetCounter();
        uint32 inTower = (s && s->mode == MODE_TOWER) ? 1u : 0u;
        uint32 curWave = inTower ? s->currentWave : 0u;
        uint32 boss    = (inTower && IsTowerBossWave(curWave)) ? 1u : 0u;
        uint32 shards = 0, coins = 0, best = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT coins, bolts FROM character_manastorm_currency WHERE guid = {}", guid))
        { Field* f = r->Fetch(); coins = f[0].Get<uint32>(); shards = f[1].Get<uint32>(); }
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT max_tower_wave FROM character_manastorm_progress WHERE guid = {}", guid))
            best = r->Fetch()[0].Get<uint32>();
        uint32 maxLvl = sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL);
        return std::to_string(inTower) + ";" + std::to_string(curWave) + ";" +
               std::to_string(best)    + ";" + std::to_string(shards)  + ";" +
               std::to_string(coins)   + ";" + std::to_string(boss)    + ";" +
               std::to_string(maxLvl)  + ";" + std::to_string(player->GetLevel());
    }

    // Push when g_mutex is already held (pass the session, may be null).
    void PushTowerStateUnlocked(Player* player, ManastormSession const* s)
    {
        Loom::Send(player, SS_TOWER_STATE, BuildTowerPayload(player, s));
    }
    // Push from an unlocked context (acquires g_mutex to read the session).
    void PushTowerState(Player* player)
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        PushTowerStateUnlocked(player, SessionFor(player->GetGUID().GetCounter()));
    }

    void TowerAnnounce(ManastormSession const& s, std::string const& msg)
    {
        for (uint32 m : s.members)
        {
            Player* mp = ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            if (mp)
                ChatHandler(mp->GetSession()).PSendSysMessage("{}", msg);
        }
    }

    void TeleportInTower(Player* player, ManastormSession const& s)
    {
        player->SetPhaseMask(s.phaseMask | PHASEMASK_NORMAL, true);
        player->TeleportTo(g_towerLoc.mapId, g_towerLoc.x, g_towerLoc.y, g_towerLoc.z, g_towerLoc.o);
    }

    // Spawn the wave indicated by s.currentWave (already advanced). Boss every 10th.
    void SpawnTowerWave(ManastormSession& s, Player* initiator)
    {
        s.trashGuids.clear();
        s.bossAlive = false;
        s.bossGuid.Clear();
        float scale = TowerScale(s.currentWave);

        if (IsTowerBossWave(s.currentWave))
        {
            uint32 entry = BOSS_POOL[(s.currentWave / 10 + uint32(s.sessionId)) % BOSS_POOL_SIZE];
            TempSummon* boss = initiator->SummonCreature(
                entry, g_towerLoc.x + 8.f, g_towerLoc.y, g_towerLoc.z, g_towerLoc.o,
                TEMPSUMMON_MANUAL_DESPAWN, 0);
            if (boss)
            {
                boss->SetPhaseMask(s.phaseMask, true);
                ScaleHostile(boss, scale * g_towerBossScale);
                s.bossGuid  = boss->GetGUID();
                s.bossAlive = true;
                s.bossEntry = entry;
            }
            TowerAnnounce(s, "|cff9966ff[Tower of Souls]|r Wave " + std::to_string(s.currentWave) +
                             " - a Champion of the Citadel rises!");
            return;
        }

        s.waveSize  = TowerMobCount(s.currentWave);
        s.waveKills = 0;
        uint32 seed = uint32(s.sessionId) + s.currentWave;
        for (uint32 i = 0; i < s.waveSize; ++i)
        {
            uint32 entry = TRASH_POOL[(seed + i) % TRASH_POOL_SIZE];
            float angle  = float(i) * (2.f * 3.14159f / float(s.waveSize));
            float radius = 10.f + float(i % 4) * 4.f;
            float mx = g_towerLoc.x + radius * std::cos(angle);
            float my = g_towerLoc.y + radius * std::sin(angle);
            TempSummon* mob = initiator->SummonCreature(
                entry, mx, my, g_towerLoc.z, g_towerLoc.o, TEMPSUMMON_MANUAL_DESPAWN, 0);
            if (!mob) continue;
            mob->SetPhaseMask(s.phaseMask, true);
            ScaleHostile(mob, scale);
            s.trashGuids.push_back(mob->GetGUID());
        }
        TowerAnnounce(s, "|cff9966ff[Tower of Souls]|r Wave " + std::to_string(s.currentWave) +
                         " - " + std::to_string(s.waveSize) + " foes close in.");
    }

    void StartNextTowerWave(ManastormSession& s, Player* initiator)
    {
        s.currentWave++;
        SpawnTowerWave(s, initiator);
    }

    // Tower currency: Soul-Shards (bolts column); boss waves also drop a few
    // Ser Coffington's Coins (coins column).
    void GrantTowerReward(Player* player, uint32 wave, bool isBoss)
    {
        uint32 guid   = player->GetGUID().GetCounter();
        uint32 shards = wave * (isBoss ? 30u : 10u);
        uint32 coins  = isBoss ? wave * 5u : 0u;
        CharacterDatabase.Execute(
            "INSERT INTO character_manastorm_currency (guid, coins, bolts) VALUES ({}, {}, {}) "
            "ON DUPLICATE KEY UPDATE coins = coins + {}, bolts = bolts + {}",
            guid, coins, shards, coins, shards);
        if (coins)  player->AddItem(CURRENCY_COIN_ITEM, coins);
        if (shards) player->AddItem(CURRENCY_SHARD_ITEM, shards);
        if (isBoss)
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff9966ff[Tower of Souls]|r Champion felled! +|cff00ccff{}|r Soul-Shards, "
                "+|cffffd700{}|r Ser Coffington's Coins.", shards, coins);
        else
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff9966ff[Tower of Souls]|r Wave {} cleared! +|cff00ccff{}|r Soul-Shards.", wave, shards);
    }

    void UpdateMaxTowerWave(uint32 guid, uint32 wave)
    {
        CharacterDatabase.Execute(
            "INSERT INTO character_manastorm_progress "
            "(guid, max_solo, max_duo, max_trio, max_group, max_tower_wave) "
            "VALUES ({}, 0, 0, 0, 0, {}) "
            "ON DUPLICATE KEY UPDATE max_tower_wave = GREATEST(max_tower_wave, {})",
            guid, wave, wave);
    }

    // Routed from OnPlayerCreatureKill for MODE_TOWER sessions (g_mutex held).
    void OnTowerKill(Player* killer, Creature* killed)
    {
        uint32 guid = killer->GetGUID().GetCounter();
        auto pit = g_playerSession.find(guid);
        if (pit == g_playerSession.end()) return;
        ManastormSession& s = g_sessions[pit->second];
        ObjectGuid kg = killed->GetGUID();

        bool cleared = false;
        bool wasBoss = false;
        if (s.bossAlive && kg == s.bossGuid)
        {
            s.bossAlive = false;
            cleared = true;
            wasBoss = true;
        }
        else
        {
            auto tit = std::find(s.trashGuids.begin(), s.trashGuids.end(), kg);
            if (tit == s.trashGuids.end()) return;
            s.trashGuids.erase(tit);
            s.waveKills++;
            if (s.waveKills >= s.waveSize)
                cleared = true;
        }
        if (!cleared) return;

        uint32 wave = s.currentWave;
        for (uint32 m : s.members)
        {
            Player* mp = m == guid ? killer :
                ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            if (!mp) continue;
            GrantTowerReward(mp, wave, wasBoss);
            UpdateMaxTowerWave(mp->GetGUID().GetCounter(), wave);
        }
        StartNextTowerWave(s, killer);
        // Push the freshly-advanced state to every member's Tower UI.
        for (uint32 m : s.members)
        {
            Player* mp = m == guid ? killer :
                ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            if (mp) PushTowerStateUnlocked(mp, &s);
        }
    }

    // Despawn the session's creatures, teleport members out, erase the session.
    void EndTowerSession(Player* anyMember, ManastormSession& s, uint64 sid)
    {
        if (s.bossAlive && !s.bossGuid.IsEmpty())
        {
            if (Creature* boss = ObjectAccessor::GetCreature(*anyMember, s.bossGuid))
                boss->DespawnOrUnsummon(0ms);
        }
        for (ObjectGuid const& tg : s.trashGuids)
            if (Creature* trash = ObjectAccessor::GetCreature(*anyMember, tg))
                trash->DespawnOrUnsummon(0ms);
        for (uint32 m : s.members)
        {
            g_playerSession.erase(m);
            Player* mp = ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            if (mp) TeleportOut(mp);
        }
        g_sessions.erase(sid);
    }

    void OnTowerEnter(Player* player)
    {
        uint32 guid   = player->GetGUID().GetCounter();
        uint32 maxLvl = sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL);
        if (player->GetLevel() < maxLvl)
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Tower of Souls]|r You must be level {} to enter.", maxLvl);
            return;
        }

        std::lock_guard<std::mutex> lock(g_mutex);
        if (g_playerSession.count(guid))
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Tower of Souls]|r You are already in a Manastorm session.");
            return;
        }

        ManastormSession s;
        s.sessionId   = g_sessionIdGen.fetch_add(1);
        s.mode        = MODE_TOWER;
        s.level       = maxLvl;
        s.phaseMask   = AllocPhase();
        s.currentWave = 0;
        s.members.push_back(guid);
        if (Group* grp = player->GetGroup())
        {
            for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
            {
                Player* member = ref->GetSource();
                if (!member || member == player) continue;
                uint32 mg = member->GetGUID().GetCounter();
                if (!g_playerSession.count(mg) && member->GetLevel() >= maxLvl)
                    s.members.push_back(mg);
            }
        }

        uint64 sid = s.sessionId;
        g_sessions[sid] = std::move(s);
        ManastormSession& st = g_sessions[sid];
        for (uint32 m : st.members)
            g_playerSession[m] = sid;
        for (uint32 m : st.members)
        {
            Player* mp = m == guid ? player :
                ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            if (mp) TeleportInTower(mp, st);
        }

        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff9966ff[Tower of Souls]|r You enter Icecrown Citadel. Survive endless waves - a "
            "Champion every 10th. Use |cffffd700.tower leave|r to flee, |cffffd700.tower status|r for progress.");

        // First wave spawns when the initiator physically arrives in ICC
        // (cross-map teleports are deferred). If already on the map, start now.
        if (player->GetMapId() == g_towerLoc.mapId)
        {
            st.towerStarted = true;
            StartNextTowerWave(st, player);
        }
    }

    void OnTowerLeave(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        std::lock_guard<std::mutex> lock(g_mutex);
        auto pit = g_playerSession.find(guid);
        if (pit == g_playerSession.end() || g_sessions[pit->second].mode != MODE_TOWER)
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Tower of Souls]|r You are not in the Tower.");
            return;
        }
        uint64 sid = pit->second;
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff9966ff[Tower of Souls]|r You flee the Citadel.");
        EndTowerSession(player, g_sessions[sid], sid);
    }

    void OnTowerStatus(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        uint32 maxWave = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT max_tower_wave FROM character_manastorm_progress WHERE guid = {}", guid))
            maxWave = r->Fetch()[0].Get<uint32>();
        uint32 shards = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT bolts FROM character_manastorm_currency WHERE guid = {}", guid))
            shards = r->Fetch()[0].Get<uint32>();

        std::lock_guard<std::mutex> lock(g_mutex);
        ManastormSession* s = SessionFor(guid);
        if (s && s->mode == MODE_TOWER)
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff9966ff[Tower of Souls]|r Current wave: |cffffd700{}|r  |  Best: |cffffd700{}|r  |  "
                "Soul-Shards: |cff00ccff{}|r", s->currentWave, maxWave, shards);
        else
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff9966ff[Tower of Souls]|r Not inside. Best wave: |cffffd700{}|r  |  "
                "Soul-Shards: |cff00ccff{}|r. Use |cffffd700.tower enter|r (Lv{} only).",
                maxWave, shards, sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL));
    }

    // ── Tower UI opcode handlers (Ascension_Tower addon) ─────────────────────
    void OnReqTowerState(Player* player, std::string const& /*b*/) { PushTowerState(player); }
    void OnReqTowerEnter(Player* player, std::string const& /*b*/) { OnTowerEnter(player); PushTowerState(player); }
    void OnReqTowerLeave(Player* player, std::string const& /*b*/) { OnTowerLeave(player); PushTowerState(player); }
}

// ─── Public cross-module hook (LoomComm.h: Loom::Manastorm::GrantCacheForLevel) ─
// Grants the player OPENABLE archetype Reliquary cache token(s) keyed off their
// character level band + class archetype. count = 1 + bonusCaches. Locks g_mutex
// internally (callers must NOT hold it). Returns the container item id (0 if none).
namespace Loom { namespace Manastorm {
    uint32 GrantCacheForLevel(Player* player, uint32 bonusCaches)
    {
        if (!player)
            return 0;
        std::lock_guard<std::mutex> lock(g_mutex);
        EnsureCacheCatalog();
        CacheBand const* band = BandForLevel(player->GetLevel());
        if (!band)
            return 0;
        std::string arche = ClassToArchetype(player);
        uint32 container = CacheContainerForArchetype(arche, band->cacheItem);
        if (!container)
            return 0;
        player->AddItem(container, 1 + bonusCaches);
        return container;
    }
}}

// ─── Openable Reliquary cache ItemScript (entries 4000990..4000993) ────────────
// On right-click: roll + grant the band/archetype loot, consume one token, and
// return true to suppress the item's own (placeholder) spell cast.
class loom_manastorm_cache : public ItemScript
{
public:
    loom_manastorm_cache() : ItemScript("loom_manastorm_cache") {}

    bool OnUse(Player* player, Item* item, SpellCastTargets const& /*targets*/) override
    {
        if (!player || !item)
            return true;
        std::lock_guard<std::mutex> lock(g_mutex);
        uint32 n = RollCacheContents(player);
        if (n)
            player->DestroyItemCount(item->GetEntry(), 1, true);
        else
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff9966ff[Reliquary]|r The Reliquary is dormant — no Realm-forged loot is keyed to your level.");
        return true;
    }
};

// ─────────────────────────────────────────────────────────────────────────────
class LoomManastormPlayerScript : public PlayerScript
{
public:
    LoomManastormPlayerScript() : PlayerScript("LoomManastormPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        PushState(player);
        OnLoadoutGet(player, "");
        ReconcileCurrencyItems(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player) return;
        // Remove from session; don't despawn boss (others may still be inside).
        uint32 guid = player->GetGUID().GetCounter();
        std::lock_guard<std::mutex> lock(g_mutex);
        auto pit = g_playerSession.find(guid);
        if (pit == g_playerSession.end()) return;
        uint64 sid = pit->second;
        ManastormSession& s = g_sessions[sid];
        s.members.erase(std::remove(s.members.begin(), s.members.end(), guid),
                        s.members.end());
        g_playerSession.erase(pit);
        g_entryPos.erase(guid);   // not re-entering this session; drop stored origin
        // Stage-4: unlearn the run spells WE granted BEFORE the character saves on
        // logout, so a temporary Manastorm spell never persists past the run for a
        // player who logged out mid-run. A class spell was never recorded, so this
        // never strips one. (The player is still online here.)
        UnlearnRunSpells(player, guid);
        player->SetPhaseMask(PHASEMASK_NORMAL, true);
        if (s.members.empty())
        {
            // Last member gone — despawn boss and all remaining trash.
            Creature* boss = ObjectAccessor::GetCreature(*player, s.bossGuid);
            if (boss) boss->DespawnOrUnsummon(0ms);
            for (ObjectGuid const& tguid : s.trashGuids)
            {
                Creature* trash = ObjectAccessor::GetCreature(*player, tguid);
                if (trash) trash->DespawnOrUnsummon(0ms);
            }
            g_sessions.erase(sid);
        }
    }

    // Stage-2 Realm XP buff. Inside a MODE_REALM session the incoming XP is
    // scaled by (1 + session.level * g_realmXpPerLevel) so deeper difficulty pays
    // proportionally more XP. This is the REAL server-side buff (the Stage-1
    // client shim only faked the displayed multiplier; Stage 3 removes that shim).
    // MAIN-branch signature: OnPlayerGiveXP(Player*, uint32& amount, Unit* victim,
    // uint8 xpSource) — confirmed against ScriptDefines/PlayerScript.h.
    void OnPlayerGiveXP(Player* player, uint32& amount, Unit* /*victim*/, uint8 /*xpSource*/) override
    {
        if (!g_enabled || !player || !amount || g_realmXpPerLevel <= 0.f)
            return;
        // Skip if this XP came from our OWN death-consolation grant — that path
        // already holds g_mutex, so re-locking here would self-deadlock (see
        // g_inInternalXpGrant). The run is over there; no buff is wanted.
        if (g_inInternalXpGrant)
            return;
        std::lock_guard<std::mutex> lock(g_mutex);
        ManastormSession* s = SessionFor(player->GetGUID().GetCounter());
        if (!s || s->mode != MODE_REALM)
            return;
        float mult = 1.0f + float(s->level) * g_realmXpPerLevel;
        amount = uint32(float(amount) * mult);
    }

    void OnPlayerCreatureKill(Player* player, Creature* killed) override
    {
        if (!g_enabled || !player || !killed) return;
        uint32 guid = player->GetGUID().GetCounter();
        std::lock_guard<std::mutex> lock(g_mutex);
        ManastormSession* s = SessionFor(guid);
        if (!s) return;
        if (g_towerEnabled && s->mode == MODE_TOWER)
        {
            OnTowerKill(player, killed);
            return;
        }
        if (s->mode != MODE_REALM)
            return;
        // Only count kills that happen inside the run's own instance.
        if (killed->GetMapId() != s->realmMapId)
            return;
        if (s->realmInstanceId && killed->GetMap() &&
            killed->GetMap()->GetInstanceId() != s->realmInstanceId)
            return;
        // Realm: the run completes when the OBJECTIVE boss dies in our instance.
        if (!s->levelDone && killed->GetEntry() == s->bossEntry)
        {
            s->bossKills++;
            OnBossDeath(player, killed);
            return;
        }
        // Stage-5: caught the session's fleeing Greedy Goblin — pay its hoard.
        // Handled BEFORE the spawn roll below so killing the goblin never chains
        // into another goblin. It still counts as an enemy kill (run stats), but
        // we do NOT roll a fresh goblin off a goblin kill.
        if (killed->GetEntry() == GOBLIN_ENTRY &&
            !s->goblinGuid.IsEmpty() && killed->GetGUID() == s->goblinGuid)
        {
            GrantGoblinDrops(player, *s);
            s->enemyKills++;
            for (uint32 m : s->members)
                if (Player* mp = (m == guid) ? player :
                        ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m)))
                    PushStateUnlocked(mp);
            return;
        }

        // Tally trash kills for the run-stats panel + death rewards.
        if (!killed->IsPet() && !killed->IsTotem() && !killed->IsCritter())
        {
            s->enemyKills++;
            // Stage-5: a regular non-boss kill may flush out a Greedy Goblin.
            MaybeSpawnGoblin(player, *s);
            for (uint32 m : s->members)
                if (Player* mp = (m == guid) ? player :
                        ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m)))
                    PushStateUnlocked(mp);
        }
    }

    // Death in a Realm run ends it: grant progress-scaled rewards, dissolve the
    // session so the next /realm entry rolls a fresh dungeon, then return the
    // player to the exact spot they entered from (resurrected at full health) —
    // rather than leaving them a ghost stranded in the now-ownerless instance.
    void OnPlayerJustDied(Player* player) override
    {
        if (!g_enabled || !player) return;
        uint32 guid = player->GetGUID().GetCounter();
        std::lock_guard<std::mutex> lock(g_mutex);
        ManastormSession* s = SessionFor(guid);
        if (!s || s->mode != MODE_REALM || s->levelDone) return;

        ManastormSession snapshot = *s;          // copy members + stats before erase
        uint64 sid = g_playerSession[guid];
        for (uint32 m : snapshot.members)
            g_playerSession.erase(m);
        g_sessions.erase(sid);

        GrantDeathRewards(player, snapshot);
        ReconcileCurrencyItems(player);

        // A death ends the whole run (this handler dissolves the session for
        // every member). Return ALL members to their captured pre-entry spot —
        // the spot each was standing when they entered the Realm — rather than
        // leaving the dying player a ghost stranded in the now-ownerless
        // instance and the survivors with no session.
        //   • The DYING player is resurrected + teleported on the next tick via
        //     ScheduleReturnToEntry (we are mid-KillPlayer here; see that helper).
        //   • Surviving members are alive, so ReturnToEntryPos can move them
        //     immediately. Both paths consume the stored origin (no g_entryPos
        //     leak); offline members just have their origin dropped.
        for (uint32 m : snapshot.members)
        {
            Player* mp = (m == guid) ? player :
                ObjectAccessor::FindPlayer(ObjectGuid::Create<HighGuid::Player>(m));
            // Stage-4: unlearn the run spells WE granted (never a class spell).
            // Both the dying player and survivors are unlearned in place; the
            // dying player is still resurrected + teleported on the next tick.
            UnlearnRunSpells(mp, m);
            if (!mp) { g_entryPos.erase(m); continue; }   // offline: drop stored origin
            if (m == guid)
                ScheduleReturnToEntry(mp);                // deferred (mid-death)
            else
            {
                ReturnToEntryPos(mp);                     // alive: immediate
                PushStateUnlocked(mp);                    // clear their run-stats panel
                SendEvent(mp, "ACTIVE_MANASTORM_UPDATED");
                SendEvent(mp, "MANASTORM_RUN_FAILED");
            }
        }

        PushStateUnlocked(player);               // clears the run-stats panel
        SendEvent(player, "ACTIVE_MANASTORM_UPDATED");
        SendEvent(player, "MANASTORM_RUN_FAILED");
    }

    // Realm: record the run's instance id on first arrival (cross-map teleports
    // are deferred a tick) and scale any already-spawned objective copies.
    // Tower: the first wave spawns only once the initiator has actually arrived
    // in Icecrown Citadel.
    void OnPlayerMapChanged(Player* player) override
    {
        if (!g_enabled || !player) return;
        std::lock_guard<std::mutex> lock(g_mutex);
        ManastormSession* s = SessionFor(player->GetGUID().GetCounter());
        if (!s) return;

        if (s->mode == MODE_REALM)
        {
            if (player->GetMapId() != s->realmMapId || !player->GetMap())
                return;
            if (!s->realmInstanceId)
                s->realmInstanceId = player->GetMap()->GetInstanceId();
            if (player->GetMap()->GetInstanceId() == s->realmInstanceId)
            {
                ScaleRealmBossOnMap(player->GetMap(), *s);
                EnsureObjectiveBoss(player, *s);
            }
            return;
        }

        if (!g_towerEnabled || s->mode != MODE_TOWER || s->towerStarted) return;
        if (player->GetMapId() != g_towerLoc.mapId) return;
        s->towerStarted = true;
        StartNextTowerWave(*s, player);
        PushTowerStateUnlocked(player, s);
    }
};

// Scales the Realm objective boss the moment it spawns into the session's own
// instance — covers both grid-load spawns and event/script-summoned bosses
// (Violet Hold, Trial of the Champion, Black Morass, ...).
class LoomManastormCreatureScript : public AllCreatureScript
{
public:
    LoomManastormCreatureScript() : AllCreatureScript("LoomManastormCreatureScript") {}

    void OnCreatureAddWorld(Creature* creature) override
    {
        if (!g_enabled || !creature)
            return;
        Map* map = creature->GetMap();
        if (!map || !map->IsDungeon())
            return;
        std::lock_guard<std::mutex> lock(g_mutex);
        for (auto& kv : g_sessions)
        {
            ManastormSession& s = kv.second;
            if (s.mode != MODE_REALM || s.levelDone)
                continue;
            if (s.realmMapId != map->GetId())
                continue;
            // Only touch OUR instance — never scale another group's boss.
            if (!s.realmInstanceId || map->GetInstanceId() != s.realmInstanceId)
                continue;
            if (creature->GetEntry() != s.bossEntry)
                continue;
            ScaleRealmCreature(creature, s);
        }
    }
};

class LoomManastormWorldScript : public WorldScript
{
public:
    LoomManastormWorldScript() : WorldScript("LoomManastormWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Manastorm.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        if (!g_enabled)
        {
            LOG_INFO("module", "mod-loom: Manastorm DISABLED.");
            return;
        }
        // Tower of Souls / The Last Vigil is now owned canonically by the
        // mod-tower-of-souls module (opcodes 2410-2412, map 530 objective-defense).
        // The legacy Manastorm tower sub-mode (ICC map 631) is RETIRED to avoid a
        // handler collision on 2410-2412 (overhaul Option A): force the gate off
        // regardless of config so none of the Manastorm tower registration / spawn
        // / kill-routing runs. Realm mode is unaffected. The config key is read
        // (so it isn't flagged as unknown) but the result is discarded.
        (void)sConfigMgr->GetOption<bool>("Loom.Manastorm.Tower.Enable", false);
        g_towerEnabled = false;

        // Realm: spawn-point mode + dungeon roster (M+ roster reuse). Entrance
        // positions and boss spawn lists are resolved lazily at first enter —
        // areatriggers / instance encounters are not loaded yet at this point.
        g_realmInteriorSpawns =
            sConfigMgr->GetOption<bool>("Loom.Manastorm.RandomInteriorSpawns", false);

        // Realm loot caches (Stage-1) + group cap. The cache driver tables are
        // re-read lazily, so drop the loaded flag here to pick up edits on a
        // config reload.
        g_cachesEnabled = sConfigMgr->GetOption<bool>("Loom.Manastorm.Realm.Caches.Enable", true);
        g_realmMaxGroup = sConfigMgr->GetOption<uint32>("Loom.Manastorm.Realm.MaxGroup", 5);
        // B3 gate: the Realm (MODE_REALM) entry path is retired by default.
        g_realmEnable   = sConfigMgr->GetOption<bool>("Loom.Manastorm.Realm.Enable", false);
        // Mystic Enchant crafting-currency drip per Realm clear (LoomEnchants.cpp Phase 3).
        g_mysticCatalystPerClear = sConfigMgr->GetOption<uint32>("Loom.Manastorm.MysticCatalystPerClear", 1);
        g_mysticEssencePerClear  = sConfigMgr->GetOption<uint32>("Loom.Manastorm.MysticEssencePerClear", 1);
        g_vanityDropChance       = sConfigMgr->GetOption<uint32>("Loom.Manastorm.VanityDropChance", 5);
        // Stage-2 Realm XP buff: +XpPerLevel of incoming XP per Realm level while
        // inside a MODE_REALM session (0.01 = +1% per level).
        g_realmXpPerLevel = sConfigMgr->GetOption<float>("Loom.Manastorm.Realm.XpPerLevel", 0.01f);
        // Stage-4: grant 3 entry consumables to each member on enter (default on).
        g_grantEntryPotions = sConfigMgr->GetOption<bool>("Loom.Manastorm.Realm.GrantEntryPotions", true);
        // Stage-5: Greedy Goblin spawn/drop tuning (basis points out of 10000).
        g_goblinChanceBp        = sConfigMgr->GetOption<uint32>("Loom.Manastorm.Realm.GoblinChanceBp", 150);
        g_goblinDespawnSecs     = sConfigMgr->GetOption<uint32>("Loom.Manastorm.Realm.GoblinDespawnSecs", 60);
        g_goblinBonusCurrencyBp = sConfigMgr->GetOption<uint32>("Loom.Manastorm.Realm.GoblinBonusCurrencyBp", 5000);
        g_goblinCacheRollBp     = sConfigMgr->GetOption<uint32>("Loom.Manastorm.Realm.GoblinCacheRollBp", 1000);
        if (g_goblinDespawnSecs == 0) g_goblinDespawnSecs = 60;   // never a 0-duration (= dead-despawn)
        g_cacheLoaded   = false;
        g_cacheBands.clear();
        g_cacheLoot.clear();
        // Stage-4: re-read the in-run spell vendor catalog lazily, so an operator
        // can edit mod_loom_manastorm_spells and pick it up on a config reload.
        g_spellCatalogLoaded = false;
        g_spellCatalog.clear();

        g_realmDungeons.clear();
        g_lfgEntrances.clear();
        g_lfgEntrancesLoaded = false;
        g_mapBossSpawns.clear();
        g_mapBossLoaded.clear();
        if (QueryResult r = WorldDatabase.Query(
                "SELECT dungeon_id, map_id, final_encounter FROM mod_loom_mplus_dungeons"))
        {
            do
            {
                Field* f = r->Fetch();
                g_realmDungeons.push_back(
                    { f[0].Get<uint32>(), f[1].Get<uint32>(), f[2].Get<uint32>() });
            } while (r->NextRow());
        }

        Loom::RegisterHandler(CS_STATE,       OnRequestState);
        Loom::RegisterHandler(CS_ENTER,       OnEnter);
        Loom::RegisterHandler(CS_LEAVE,       OnLeave);
        Loom::RegisterHandler(CS_LOADOUT_GET, OnLoadoutGet);
        Loom::RegisterHandler(CS_LOADOUT_SET, OnLoadoutSet);
        Loom::RegisterHandler(CS_SPELL_CATALOG, OnSpellCatalog);  // Stage-4 vendor
        Loom::RegisterHandler(CS_SPELL_BUY,     OnSpellBuy);      // Stage-4 vendor
        if (g_towerEnabled)
        {
            Loom::RegisterHandler(CS_TOWER_STATE, OnReqTowerState);
            Loom::RegisterHandler(CS_TOWER_ENTER, OnReqTowerEnter);
            Loom::RegisterHandler(CS_TOWER_LEAVE, OnReqTowerLeave);
        }

        if (g_towerEnabled)
        {
            // Tower of Souls tuning / spawn (defaults: ICC Light's Hammer, map 631).
            g_towerLoc.mapId    = sConfigMgr->GetOption<uint32>("Loom.Tower.MapId", 631);
            g_towerLoc.x        = sConfigMgr->GetOption<float>("Loom.Tower.X", -48.04f);
            g_towerLoc.y        = sConfigMgr->GetOption<float>("Loom.Tower.Y", 2211.6f);
            g_towerLoc.z        = sConfigMgr->GetOption<float>("Loom.Tower.Z", 27.99f);
            g_towerLoc.o        = sConfigMgr->GetOption<float>("Loom.Tower.O", 0.0f);
            g_towerBaseMobs     = sConfigMgr->GetOption<uint32>("Loom.Tower.BaseMobs", 4);
            g_towerScalePerWave = sConfigMgr->GetOption<float>("Loom.Tower.ScalePerWave", 0.08f);
            g_towerBossScale    = sConfigMgr->GetOption<float>("Loom.Tower.BossScale", 1.5f);
        }

        if (g_towerEnabled)
            LOG_INFO("module", "mod-loom: Manastorm ENABLED - Ser Coffington's Realm ({} random "
                     "dungeons, {} spawns) + Tower of Souls (map {}).",
                     uint32(g_realmDungeons.size()),
                     g_realmInteriorSpawns ? "interior" : "entrance", g_towerLoc.mapId);
        else
            LOG_INFO("module", "mod-loom: Manastorm ENABLED - Ser Coffington's Realm ({} random "
                     "dungeons, {} spawns). Tower of Souls handled by standalone mod-tower-of-souls.",
                     uint32(g_realmDungeons.size()),
                     g_realmInteriorSpawns ? "interior" : "entrance");
    }

    // Self-heal the Stage-2 checkpoint table + Stage-4 account spell ledger
    // (project convention) so a rig that has not yet imported
    // mod_loom_manastorm_characters.sql never hits a missing-table error.
    // Idempotent, MySQL 8.4-safe. Also pre-warm the world-side spell vendor
    // catalog (OnStartup runs after the DBs connect; OnBeforeConfigLoad is too
    // early to read mod_loom_manastorm_spells safely on a fresh boot).
    void OnStartup() override
    {
        if (!g_enabled)
            return;
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_manastorm_checkpoint` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`group_type` VARCHAR(8) NOT NULL,"   // solo / duo / trio / group
            "`checkpoint_level` INT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`guid`, `group_type`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_manastorm_spells` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`spell_catalog_id` INT UNSIGNED NOT NULL,"   // mod_loom_manastorm_spells.id
            "`purchased_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "PRIMARY KEY (`account`, `spell_catalog_id`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        EnsureSpellCatalog();
    }
};

// ── player command: .tower  (Ser Coffington's Tower of Souls) ────────────────
namespace
{
    bool HandleTowerEnter(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        if (!g_enabled)
        {
            handler->PSendSysMessage("|cffff4444[Tower of Souls]|r Manastorm is disabled on this realm.");
            return true;
        }
        OnTowerEnter(p);
        return true;
    }

    bool HandleTowerLeave(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        OnTowerLeave(p);
        return true;
    }

    bool HandleTowerStatus(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        OnTowerStatus(p);
        return true;
    }
}

class LoomManastormCommandScript : public CommandScript
{
public:
    LoomManastormCommandScript() : CommandScript("LoomManastormCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        // Tower disabled by default — the standalone mod-tower-of-souls owns the
        // .tower command. Register nothing here so there is no duplicate.
        if (!g_towerEnabled)
        {
            static ChatCommandTable empty = {};
            return empty;
        }
        static ChatCommandTable towerTable =
        {
            { "",       HandleTowerStatus, SEC_PLAYER, Console::No },
            { "enter",  HandleTowerEnter,  SEC_PLAYER, Console::No },
            { "leave",  HandleTowerLeave,  SEC_PLAYER, Console::No },
            { "status", HandleTowerStatus, SEC_PLAYER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "tower", towerTable },
        };
        return commandTable;
    }
};

void AddSC_loom_manastorm()
{
    new LoomManastormPlayerScript();
    new LoomManastormCreatureScript();
    new LoomManastormWorldScript();
    new LoomManastormCommandScript();
    new loom_manastorm_cache();
}
