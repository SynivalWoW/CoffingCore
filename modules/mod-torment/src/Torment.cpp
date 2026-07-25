/*
 * mod-torment — Torment.cpp
 *
 * Standalone "hardmode/torment" module, carved out of mod-loom for the Next
 * Journey relaunch: difficulty tiers 1-5 with reward multipliers, persisted per
 * character. Hardcore tiers (2+) gate on account prestige; the top tier (HC4)
 * unlocks by clearing every Classic->Northrend 5-man dungeon on HC3.
 *
 * Transport: shares the loom AAM0x9 protocol (LoomComm.h here is a copy of the
 * declarations; the definitions link from mod-loom, which must be present).
 * Prestige state is read directly from mod-loom's tables, so there is NO
 * compile-time dependency on the prestige code.
 *
 * Wire formats (from hardmode_service.lua):
 *   SS SEND_HARDMODE_DATA (500):  "<tier>;<prestigeRank>;<grantedTier>"
 *   SS SEND_HARDMODE_SET_RESULT (501): "OK,<tier>" | "FAIL,<reason>"
 *   CS REQUEST_HARDMODE_DATA (300): "" (push current tier)
 *   CS REQUEST_HARDMODE_SET_DIFFICULTY (301): "<tier>" (1-5)
 *
 * Tables (characters DB):
 *   character_loom_torment        (guid, tier)             -- owned here
 *   account_loom_prestige         (account, prestige_rank) -- read  (mod-loom owns)
 *   account_loom_hardcore_grant   (account, max_tier)      -- read  (mod-loom owns)
 *   account_loom_hardcore_dungeon (account, map_id)        -- r/w   (mod-loom owns)
 */
#include "LoomComm.h"
#include "LoomEconomy.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "GameObject.h"
#include "DatabaseEnv.h"
#include "DBCStores.h"
#include "DBCStructure.h"
#include "Group.h"
#include "Log.h"
#include "LootMgr.h"
#include "Map.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
// Cross-module: mod-loom-loot owns autosell (config + predicate) and the forged-tier
// stat-scaling helper. Declared here rather than including its header to keep
// mod-torment build-independent; the symbols resolve at link time (both modules ship
// together in the worldserver).
void LoomLoot_AutoSellBags(Player* player);
void LoomLoot_ApplyForgedTierScaled(Player* owner, Item* item, uint32 tier, uint32 targetItemLevel);
#include <algorithm>
#include <cstdlib>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace
{
    bool g_enabled = true;
    uint32 g_maxTier = 5;
    uint32 g_req[6] = {0, 0, 2, 5, 7, 10}; // prestige needed per hardcore tier [2..5]

    // ── gameplay toggles (set in OnBeforeConfigLoad) ──────────────────────────
    bool g_rewardScaling = true;   // XP multipliers per tier
    bool g_goldRewards   = false;  // gold multiplier — OFF by default: it scales ALL
                                   // positive money (incl. vendor buyback), so it is
                                   // opt-in until a loot-only money hook exists.
    bool g_damageScaling = true;   // enemies hit the player harder per tier
    bool g_emberScaling   = true;  // Rune Embers earned scale per tier
    bool g_creatureScaling = true; // enemies are effectively tankier per tier
    bool g_lootScaling    = true;  // bonus loot rolls per tier
    bool g_phasePerTier   = true;  // each tier is its own world phase (Ebonhold-style)
    bool g_gmPhaseExempt  = false; // when true, GMs (.gm on) keep see-all phase and do
                                   // NOT phase by tier; when false (default) GMs phase
                                   // by tier just like players. The historical bug was
                                   // GMs NEVER phasing, so a dev testing tier changes on
                                   // a GM character saw the phase never change (AD-19).

    // ── DYNAMIC PRIVATE PER-GROUP PHASING (2026-07-17) ─────────────────────────
    // Replaces the old fixed per-TIER phasing (all same-tier players shared one bit)
    // with a per-GROUP private phase: a solo Torment (tier>=2) player gets their own
    // phase bit; a GROUP (incl. their playerbots) SHARES one bit, separate from every
    // other player/group. This isolates player VISIBILITY (you never see another
    // group's players) — continent CREATURES are still shared (widened into the whole
    // pool, see below), raised to the highest engager's level (area L) and fought by
    // everyone via per-attacker contribution scaling (area S).
    //
    // Bit allocation (phaseMask = 32-bit OR of phase bits; bit 0 = mask 1 = normal):
    //   bit 0            : Normal world (tier 1 stays here).
    //   bits 1-4         : guild-village (map 37 only — never collides on continents).
    //   bits 5..N (pool) : Torment group phases, allocated dynamically (default 5-9).
    //   bits 10-31       : mod-tower-of-souls runs (map 530). The default pool STOPS at
    //                      bit 9 so it never overlaps tower — widening PhasePoolLastBit
    //                      above 9 REQUIRES editing TowerOfSouls.cpp TOS_PHASE_FIRST_BIT
    //                      up to (LastBit+1). Left at 9 = bits 5-8 for private runs +
    //                      bit 9 held as the shared overflow lane = 4 concurrent private
    //                      group phases, zero cross-module change.
    //
    // CEILING: this is bounded by free bits (~5 with the default pool), NOT players —
    // a human + 4 bots = one group = one bit. On pool exhaustion, overflow groups share
    // one reserved bit (degraded but functional) unless PhaseOverflowShared=0.
    uint32 g_poolFirstBit = 5;                        // Loom.Torment.PhasePoolFirstBit
    uint32 g_poolLastBit  = 9;                        // Loom.Torment.PhasePoolLastBit (< 10 to avoid tower)
    uint32 g_phaseInUse   = 0;                        // bitset of taken pool bits
    bool   g_privatePhasing   = true;                 // Loom.Torment.PrivatePhasing
    bool   g_phaseNormalTier  = false;                // Loom.Torment.PhaseNormalTier (tier-1 also private)
    bool   g_phaseOverflowShared = true;              // Loom.Torment.PhaseOverflowShared

    // Union of every bit a continent spawn must carry so ANY group phase (or normal)
    // can see it: bit0 | bits[first..last]. Recomputed in OnBeforeConfigLoad.
    uint32 PoolMask()
    {
        uint32 m = 0;
        for (uint32 b = g_poolFirstBit; b <= g_poolLastBit && b < 31; ++b)
            m |= (1u << b);
        return m;
    }
    uint32 SpawnWidenMask() { return PHASEMASK_NORMAL | PoolMask(); }

    // The four continents Torment operates on (private phasing + level raise + drops).
    inline bool IsTormentContinent(uint32 mapId)
    { return mapId == 0 || mapId == 1 || mapId == 530 || mapId == 571; }

    // Reserve the top pool bit as the shared overflow lane.
    uint32 OverflowBit() { return g_poolLastBit < 31 ? (1u << g_poolLastBit) : 0; }

    uint32 AllocPhaseBit()
    {
        // last bit is held back for overflow; allocate from [first .. last-1].
        for (uint32 b = g_poolFirstBit; b < g_poolLastBit && b < 31; ++b)
        {
            uint32 m = 1u << b;
            if (!(g_phaseInUse & m)) { g_phaseInUse |= m; return m; }
        }
        return 0;   // exhausted -> caller applies overflow policy
    }
    void FreePhaseBit(uint32 m) { g_phaseInUse &= ~m; }

    // A "run" = one solo player or one group, holding a single pool bit.
    struct TormentRun
    {
        uint32 phaseMask = 0;
        std::unordered_set<ObjectGuid> members;
    };
    std::unordered_map<ObjectGuid, TormentRun> g_runs;        // runKey -> run
    std::unordered_map<ObjectGuid, ObjectGuid> g_playerToRun; // player -> runKey

    // Per-tier multipliers (index 1..5). gold/xpKill/xpQuest/dmgTaken mirror
    // hardmode_service.lua HARDMODE_REWARDS. ember = soul_ash multiplier (TIER_DATA);
    // hp = effective creature-health multiplier (applied per-player by scaling the
    // player's outgoing damage DOWN, so it is shared-world-safe and works at any
    // spawn time); dmgTaken doubles as the "enemies hit harder" knob; extraLoot =
    // bonus loot rolls. Values from Loom/modules/torment/hardmode.lua TIER_DATA.
    struct TierMods { float gold; float xpKill; float xpQuest; float dmgTaken;
                      float ember; float hp; uint32 extraLoot; };
    TierMods const g_mods[6] = {
        //  gold   xpKill xpQuest dmgTkn  ember  hp     loot
        { 1.00f, 1.00f, 1.00f, 1.00f,  1.00f, 1.00f, 0 },   // 0 unused
        { 1.00f, 1.00f, 1.00f, 1.00f,  1.00f, 1.00f, 0 },   // 1 Normal
        { 1.25f, 1.15f, 1.25f, 1.25f,  1.25f, 2.70f, 1 },   // 2 Torment I
        { 1.50f, 1.30f, 1.50f, 1.50f,  1.50f, 4.10f, 2 },   // 3 Torment II
        { 2.00f, 1.75f, 2.00f, 2.00f,  2.00f, 6.70f, 3 },   // 4 Torment III
        { 2.50f, 2.00f, 2.50f, 2.75f,  2.50f, 7.00f, 4 },   // 5 Torment IV
    };
    TierMods const& Mods(uint32 tier) { return g_mods[(tier >= 1 && tier <= 5) ? tier : 1]; }

    // Hot-path tier cache — the damage hooks fire constantly and must never hit the
    // DB. Keyed by GUID low-part; populated on login / tier-set, evicted on logout.
    std::unordered_map<uint32, uint32> g_tierCache;
    uint32 CachedTier(uint32 guid)
    {
        auto it = g_tierCache.find(guid);
        return it != g_tierCache.end() ? it->second : 1;
    }
    uint32 CachedTier(Player* p) { return p ? CachedTier(p->GetGUID().GetCounter()) : 1; }

    // ── run-management (private per-group phase) ──────────────────────────────
    // Is this player "torment-active" for phasing (gets a private bit)?  Default:
    // tier>=2. PhaseNormalTier=1 makes tier 1 private too (fully instanced world).
    bool TormentPhaseActive(Player* p)
    {
        if (!p) return false;
        return g_phaseNormalTier ? true : (CachedTier(p) >= 2);
    }

    // runKey = the group's GUID when grouped, else the solo player's GUID. Group and
    // player GUIDs never collide (distinct HighGuid types).
    ObjectGuid RunKeyFor(Player* p)
    {
        if (Group* g = p->GetGroup())
            return g->GetGUID();
        return p->GetGUID();
    }

    // get-or-allocate a run bit for a key; applies the overflow policy on exhaustion.
    TormentRun& EnsureRun(ObjectGuid key)
    {
        TormentRun& run = g_runs[key];
        if (run.phaseMask == 0)
        {
            uint32 m = AllocPhaseBit();
            if (m == 0)
            {
                m = g_phaseOverflowShared ? OverflowBit() : PHASEMASK_NORMAL;
                LOG_WARN("module", "mod-torment: phase pool exhausted — run falls back to {}.",
                         g_phaseOverflowShared ? "shared overflow bit" : "normal phase");
            }
            run.phaseMask = m;
        }
        return run;
    }

    // free a run's bit + erase it. Never frees the shared overflow bit or normal.
    void ReleaseRun(ObjectGuid key)
    {
        auto it = g_runs.find(key);
        if (it == g_runs.end()) return;
        uint32 m = it->second.phaseMask;
        if (m && m != OverflowBit() && m != PHASEMASK_NORMAL)
            FreePhaseBit(m);
        g_runs.erase(it);
    }

    // The guarded SetPhaseMask. Preserves every original safety guard: not-in-world,
    // GM exempt / see-all, SPELL_AURA_PHASE, continent-only, instance-strip, and the
    // foreign-bit guard (a player carrying only bit0 + a pool bit is "ours to
    // overwrite"; a village bit on map 37, a tower bit, or scripted phasing is foreign
    // and left alone). `want` is the run's private bit (or PHASEMASK_NORMAL).
    void ApplyPhaseToPlayer(Player* player, uint32 want)
    {
        if (!g_enabled || !g_privatePhasing || !player || !player->IsInWorld())
            return;
        bool const isGM = player->IsGameMaster();
        if (isGM && g_gmPhaseExempt)
            return;
        Map* map = player->GetMap();
        if (!map)
            return;
        if (player->HasAuraType(SPELL_AURA_PHASE))       // scripted phasing owns the mask
            return;
        uint32 cur = player->GetPhaseMask();
        bool const gmSeeAll = isGM && cur == PHASEMASK_ANYWHERE;
        uint32 const ours = PHASEMASK_NORMAL | PoolMask();
        if (!gmSeeAll && (cur & ~ours))                  // foreign phase bits — leave alone
            return;

        bool continent = false;
        switch (map->GetId())
        {
            case 0: case 1: case 530: case 571: continent = true; break;
            default: break;
        }

        if (!continent)
        {
            if (gmSeeAll)
                return;
            // Inside dungeons/raids/BGs spawn data stays phaseMask 1, so a carried
            // group phase would blank the instance — strip it. Village/custom maps
            // are left alone (their own enforcers own phasing there).
            if (map->Instanceable() && (cur & PoolMask()))
                player->SetPhaseMask(PHASEMASK_NORMAL, true);
            return;
        }

        if (cur != want)
            player->SetPhaseMask(want, true);
    }

    // Route a player onto a specific run key (their own for solo, the group's for a
    // party). Migrates them off any prior run and frees an emptied run's bit.
    void PhasePlayerToKey(Player* player, ObjectGuid key)
    {
        if (!player) return;
        ObjectGuid pg = player->GetGUID();

        // detach from a prior, different run
        auto pit = g_playerToRun.find(pg);
        if (pit != g_playerToRun.end() && pit->second != key)
        {
            auto rit = g_runs.find(pit->second);
            if (rit != g_runs.end())
            {
                rit->second.members.erase(pg);
                if (rit->second.members.empty())
                    ReleaseRun(pit->second);
            }
        }

        // Only HOLD a pool bit while torment-active AND standing on a continent. A
        // Torment player who steps into a BG/dungeon/raid (non-continent) releases the
        // scarce bit and re-acquires it on return (OnPlayerMapChanged re-derives). This
        // keeps the small pool for players who actually need a private open-world phase.
        Map* pmap = player->GetMap();
        bool holdBit = TormentPhaseActive(player) && pmap && IsTormentContinent(pmap->GetId());
        if (!holdBit)
        {
            // not active / off-continent -> normal (or instance-strip) + drop membership
            auto pit2 = g_playerToRun.find(pg);
            if (pit2 != g_playerToRun.end())
            {
                auto rit = g_runs.find(pit2->second);
                if (rit != g_runs.end())
                {
                    rit->second.members.erase(pg);
                    if (rit->second.members.empty())
                        ReleaseRun(pit2->second);
                }
                g_playerToRun.erase(pit2);
            }
            ApplyPhaseToPlayer(player, PHASEMASK_NORMAL);
            return;
        }

        TormentRun& run = EnsureRun(key);
        run.members.insert(pg);
        g_playerToRun[pg] = key;
        ApplyPhaseToPlayer(player, run.phaseMask);
    }

    // solo or group, derived from the player's current group state.
    void AssignAndApplyPhase(Player* player)
    {
        if (!player) return;
        PhasePlayerToKey(player, RunKeyFor(player));
    }

    // re-assert an existing phase without allocating (zone / map change).
    void ReapplyPhase(Player* player)
    {
        if (!player) return;
        auto pit = g_playerToRun.find(player->GetGUID());
        if (pit != g_playerToRun.end())
        {
            auto rit = g_runs.find(pit->second);
            if (rit != g_runs.end())
            {
                ApplyPhaseToPlayer(player, rit->second.phaseMask);
                return;
            }
        }
        AssignAndApplyPhase(player);
    }

    // converge every connected group member onto ONE group run bit (membership event).
    void DisbandGroupRun(Group* g);
    void RephaseGroup(Group* g)
    {
        if (!g) return;
        bool active = false;
        for (GroupReference* r = g->GetFirstMember(); r; r = r->next())
            if (Player* m = r->GetSource())
                if (TormentPhaseActive(m)) { active = true; break; }

        if (!active)
        {
            DisbandGroupRun(g);   // no torment-active member -> dissolve group run
            return;
        }

        ObjectGuid key = g->GetGUID();
        EnsureRun(key);           // ensure the group's bit exists before the loop
        for (GroupReference* r = g->GetFirstMember(); r; r = r->next())
            if (Player* m = r->GetSource())
                PhasePlayerToKey(m, key);
    }

    // free the group's bit + re-solo every still-connected member.
    void DisbandGroupRun(Group* g)
    {
        if (!g) return;
        for (GroupReference* r = g->GetFirstMember(); r; r = r->next())
            if (Player* m = r->GetSource())
                PhasePlayerToKey(m, m->GetGUID());   // force a solo run
        ReleaseRun(g->GetGUID());
    }

    // logout: drop the player from their run; free the bit if the run is now empty.
    void ReleasePlayerPhase(Player* player)
    {
        if (!player) return;
        ObjectGuid pg = player->GetGUID();
        auto pit = g_playerToRun.find(pg);
        if (pit == g_playerToRun.end()) return;
        auto rit = g_runs.find(pit->second);
        if (rit != g_runs.end())
        {
            rit->second.members.erase(pg);
            if (rit->second.members.empty())
                ReleaseRun(pit->second);
        }
        g_playerToRun.erase(pit);
    }

    // Bonus loot: roll the killed creature's own loot template once more and store
    // the result straight into the killer's bags (each call = one extra drop chance).
    void RollBonusLoot(Player* killer, Creature* killed)
    {
        if (!killer || !killed)
            return;
        CreatureTemplate const* tmpl = killed->GetCreatureTemplate();
        if (!tmpl || !tmpl->lootid)
            return;
        killer->AutoStoreLoot(tmpl->lootid, LootTemplates_Creature, false);
    }

    // ── prestige state (read straight from mod-loom's tables; no code dependency)
    uint32 PrestigeRank(uint32 account)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT prestige_rank FROM account_loom_prestige WHERE account = {}", account))
            return r->Fetch()[0].Get<uint32>();
        return 0;
    }
    uint32 GrantedTier(uint32 account)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT max_tier FROM account_loom_hardcore_grant WHERE account = {}", account))
            return r->Fetch()[0].Get<uint32>();
        return 0;
    }
    uint32 RequiredForTier(uint32 tier)
    {
        return (tier >= 2 && tier <= 5) ? g_req[tier] : 0;
    }

    // ── Hardcore-4 dungeon gate ───────────────────────────────────────────────
    // HC4 (tier 5) unlocks by clearing every Classic->Northrend 5-man on HC3. The
    // required set is auto-derived from the server's own LFG data.
    constexpr uint32 HC3_TIER = 4;        // torment tier 4 == "Hardcore 3"
    bool g_hcLoaded = false;
    std::set<uint32> g_requiredMaps;
    std::set<uint32> g_finalBosses;

    uint32 LoadTier(uint32 guid)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT tier FROM character_loom_torment WHERE guid = {}", guid))
            return r->Fetch()[0].Get<uint32>();
        return 1;
    }

    void EnsureHardcoreLoaded()
    {
        if (g_hcLoaded)
            return;
        g_hcLoaded = true;
        g_requiredMaps.clear();
        g_finalBosses.clear();
        if (QueryResult r = WorldDatabase.Query(
                "SELECT DISTINCT c.map, ie.creditEntry "
                "FROM instance_encounters ie "
                "JOIN creature c ON c.id = ie.creditEntry "   // live acore_world `creature` uses `id` (old schema), NOT id1
                "WHERE ie.lastEncounterDungeon <> 0 AND ie.creditType = 0"))
            do {
                Field* f = r->Fetch();
                uint32 mapId = f[0].Get<uint16>();
                uint32 boss  = f[1].Get<uint32>();
                MapEntry const* me = sMapStore.LookupEntry(mapId);
                if (me && me->IsDungeon() && !me->IsRaid()) // 5-man only (exclude raids)
                {
                    g_requiredMaps.insert(mapId);
                    g_finalBosses.insert(boss);
                }
            } while (r->NextRow());
        LOG_INFO("module", "mod-torment: hardcore-4 gate — {} dungeons required ({} final bosses).",
                 uint32(g_requiredMaps.size()), uint32(g_finalBosses.size()));
    }

    uint32 HCCompleted(uint32 account)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COUNT(*) FROM account_loom_hardcore_dungeon WHERE account = {}", account))
            return r->Fetch()[0].Get<uint32>();
        return 0;
    }

    bool HCAlreadyDone(uint32 account, uint32 mapId)
    {
        return CharacterDatabase.Query(
            "SELECT 1 FROM account_loom_hardcore_dungeon WHERE account = {} AND map_id = {}",
            account, mapId) != nullptr;
    }

    bool QualifiesForHC4(uint32 account)
    {
        EnsureHardcoreLoaded();
        return !g_requiredMaps.empty() && HCCompleted(account) >= g_requiredMaps.size();
    }

    // Credit one player for clearing a dungeon — only if they are on HC3.
    void CreditDungeon(Player* p, uint32 mapId)
    {
        if (!p)
            return;
        if (LoadTier(p->GetGUID().GetCounter()) != HC3_TIER)
            return;
        uint32 acct = p->GetSession()->GetAccountId();
        if (HCAlreadyDone(acct, mapId))
            return;
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO account_loom_hardcore_dungeon (account, map_id) VALUES ({}, {})",
            acct, mapId);
        EnsureHardcoreLoaded();
        ChatHandler(p->GetSession()).PSendSysMessage(
            "|cffff8000[Hardcore]|r Dungeon cleared on Hardcore 3 - |cffffd700{}/{}|r toward Hardcore 4.",
            HCCompleted(acct), uint32(g_requiredMaps.size()));
    }

    void EnsureTier(uint32 guid)
    {
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO character_loom_torment (guid, tier) VALUES ({}, 1)", guid);
    }

    void SendTier(Player* player)
    {
        // Use the authoritative in-memory cache, NOT LoadTier(): OnSetDifficulty writes the new
        // tier with an ASYNC CharacterDatabase.Execute and primes g_tierCache, then calls SendTier.
        // A synchronous LoadTier here races that async write and reads the OLD tier, so the SS_DATA
        // push reverts the panel right after the correct SS_RESULT — the "takes two clicks" bug.
        uint32 tier = CachedTier(player);
        uint32 acct = player->GetSession()->GetAccountId();
        TierMods const& m = Mods(tier);
        // payload "<tier>;<prestige>;<granted>;<gold%>;<killXP%>;<questXP%>;<dmgTaken%>;<ember%>;<hp%>;<extraLoot>"
        // — old clients read just the first 3; the panel renders the reward % from the rest
        // (field-wise parser client-side, so appended fields are backward compatible).
        Loom::Send(player, Loom::SS::SEND_HARDMODE_DATA,
                   std::to_string(tier) + ";" +
                   std::to_string(PrestigeRank(acct)) + ";" +
                   std::to_string(GrantedTier(acct)) + ";" +
                   std::to_string(uint32(m.gold * 100)) + ";" +
                   std::to_string(uint32(m.xpKill * 100)) + ";" +
                   std::to_string(uint32(m.xpQuest * 100)) + ";" +
                   std::to_string(uint32(m.dmgTaken * 100)) + ";" +
                   std::to_string(uint32(m.ember * 100)) + ";" +
                   std::to_string(uint32(m.hp * 100)) + ";" +
                   std::to_string(m.extraLoot));
    }

    void OnRequestData(Player* player, std::string const& /*b*/)
    {
        SendTier(player);
    }

    void OnSetDifficulty(Player* player, std::string const& body)
    {
        uint32 tier = uint32(strtoul(body.c_str(), nullptr, 10));
        if (tier < 1) tier = 1;
        if (tier > g_maxTier) tier = g_maxTier;

        // Hardcore tiers (2+) are gated. Tier 1 (Normal) is always allowed.
        if (tier >= 2)
        {
            uint32 acct    = player->GetSession()->GetAccountId();
            uint32 granted = GrantedTier(acct);
            ChatHandler ch(player->GetSession());

            if (granted >= tier)
            {
                // GM-granted — allowed.
            }
            else // HC1-4: prestige-gated (HC4/tier 5 was dungeon-clear gated; now prestige)
            {
                uint32 need = RequiredForTier(tier);
                uint32 have = PrestigeRank(acct);
                if (have < need)
                {
                    ch.PSendSysMessage(
                        "|cffff4444[Hardcore]|r Hardcore {} requires |cffffd700{}|r prestiges "
                        "(you have {}). Prestige more, or ask a GM for access.",
                        tier - 1, need, have);
                    Loom::Send(player, Loom::SS::SEND_HARDMODE_SET_RESULT,
                               "FAIL,Requires " + std::to_string(need) + " prestiges");
                    return;
                }
            }
        }

        uint32 guid = player->GetGUID().GetCounter();
        CharacterDatabase.Execute(
            "INSERT INTO character_loom_torment (guid, tier) VALUES ({}, {}) "
            "ON DUPLICATE KEY UPDATE tier = {}", guid, tier, tier);
        g_tierCache[guid] = tier;   // keep the hot-path cache in sync

        // Acquire/join or release the private per-group phase for the new tier.
        AssignAndApplyPhase(player);
        if (Group* grp = player->GetGroup())
            RephaseGroup(grp);      // a tier change may make the whole group active/inactive

        Loom::Send(player, Loom::SS::SEND_HARDMODE_SET_RESULT,
                   "OK," + std::to_string(tier));
        SendTier(player);           // also push fresh SEND_HARDMODE_DATA (op 500) so
                                    // every client consumer repaints from one source
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  AREA S — per-attacker level-gap CONTRIBUTION scaling
    //  Lets a low-level group member fight a level-raised creature effectively:
    //  their outgoing damage scales UP and incoming DOWN by the gap between their
    //  level and the creature's (raised) level. Reads live unit levels only, so it
    //  is per-attacker/per-victim and shared-world-safe. Composes with the tier's
    //  dmgTaken. Identity at gap 0 (solo / at-level / high member untouched).
    // ══════════════════════════════════════════════════════════════════════════
    bool  g_contribScaling     = true;    // Loom.Torment.ContributionScaling
    bool  g_contribHealScaling = false;   // Loom.Torment.ContributionHealScaling
    float g_contribOutCap      = 4.0f;    // Loom.Torment.ContribOutCap
    float g_contribInFloor     = 0.20f;   // Loom.Torment.ContribInFloor

    inline float ContribOut(uint32 cl, uint32 pl)   // player -> creature, >= 1
    {
        if (pl < 1) pl = 1;
        if (cl <= pl) return 1.0f;
        float m = float(cl) / float(pl);
        return m > g_contribOutCap ? g_contribOutCap : m;
    }
    inline float ContribIn(uint32 cl, uint32 pl)    // creature -> player, <= 1
    {
        if (pl < 1) pl = 1;
        if (cl <= pl) return 1.0f;
        float m = float(pl) / float(cl);
        return m < g_contribInFloor ? g_contribInFloor : m;
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  AREA L — TRUE creature level-raise (SetLevel + recomputed stats)
    //  Raises an engaged open-world creature to the engaging player's group-max
    //  level with REAL stats (pins SelectLevel to the target so the engine's own
    //  math — incl. the private _GetHealthMod — runs, then mirrors UpdateEntry's
    //  armor + UpdateAllStats tail). Idempotent (upward only); the raise does NOT
    //  persist across respawn (the pin is armed only around the explicit call).
    // ══════════════════════════════════════════════════════════════════════════
    bool g_levelRaise = true;                        // Loom.Torment.LevelRaise
    std::unordered_map<uint32, uint8> g_pinLevel;    // creatures pinned during SelectLevel

    uint8 GroupMaxLevel(Player* p)
    {
        uint8 best = p->GetLevel();
        if (Group* g = p->GetGroup())
            for (GroupReference* r = g->GetFirstMember(); r; r = r->next())
                if (Player* m = r->GetSource())
                    if (m->IsInWorld() && m->GetMap() == p->GetMap()
                        && m->GetPhaseMask() == p->GetPhaseMask())
                        best = std::max<uint8>(best, m->GetLevel());
        return best;
    }

    bool CreatureRaiseAllowed(Creature* c)
    {
        if (!c) return false;
        if (c->IsPet() || c->IsGuardian() || c->IsTotem() || c->IsSummon()
            || c->IsControlledByPlayer() || c->IsVehicle() || c->IsCritter())
            return false;
        if (c->isWorldBoss() || c->IsDungeonBoss())      // hand-tuned encounters
            return false;
        return true;
    }

    void RaiseCreatureToLevel(Creature* c, uint8 target)
    {
        if (!c) return;
        target = std::min<uint8>(std::max<uint8>(target, 1), 80);   // base-stat rows exist 1..80
        if (c->GetLevel() >= target) return;                        // idempotent upward-only guard

        CreatureTemplate const* cInfo = c->GetCreatureTemplate();
        if (!cInfo) return;
        uint32 low = c->GetGUID().GetCounter();
        float pct = c->GetHealthPct();          // preserve damage dealt (no re-raise heal exploit)

        g_pinLevel[low] = target;               // arm the OnBeforeCreatureSelectLevel pin
        c->SelectLevel();                       // engine sets level + HP/mana/dmg/AP via _GetHealthMod
        g_pinLevel.erase(low);                  // disarm — natural respawn is NOT pinned

        if (CreatureBaseStats const* st = sObjectMgr->GetCreatureBaseStats(c->GetLevel(), cInfo->unit_class))
            c->SetStatFlatModifier(UNIT_MOD_ARMOR, BASE_VALUE, float(st->GenerateArmor(cInfo)));
        c->SetCanModifyStats(true);
        c->UpdateAllStats();                    // push max HP / AP->dmg / power / resistances

        if (pct < 100.0f && c->GetMaxHealth() > 0)
            c->SetHealth(std::max<uint32>(1, uint32(c->GetMaxHealth() * pct / 100.0f)));
    }

    void TormentTryRaise(Player* p, Creature* c)
    {
        if (!g_enabled || !g_levelRaise || !p || !c) return;
        if (!IsTormentContinent(c->GetMapId())) return;
        if (!CreatureRaiseAllowed(c)) return;
        RaiseCreatureToLevel(c, GroupMaxLevel(p));
    }

    // ══════════════════════════════════════════════════════════════════════════
    //  AREA D — mixed open-world drops + item-level upscaling
    // ══════════════════════════════════════════════════════════════════════════
    bool   g_openWorldDrops      = true;   // Loom.Torment.OpenWorldDrops.Enable
    float  g_owBaseChance        = 1.0f;   // percent, * tier
    float  g_owMaxChance         = 8.0f;   // percent cap
    uint32 g_owEpicChance        = 6;      // percent * tier -> epic vs rare
    bool   g_owInclBoss          = true;
    bool   g_owInclVendor        = true;
    bool   g_owInclCrafted       = true;
    uint32 g_owForgedTier        = 0;      // 0 = derive from torment tier
    uint32 g_owEndgameReqLevel   = 80;     // items RequiredLevel >= this are never upscaled
    uint32 g_owMaxScaleItemLevel = 284;    // RandPropPoints ceiling clamp
    constexpr uint32 g_owTierIlvlCap[6] = { 0, 100, 150, 200, 245, 284 };

    struct DropPoolEntry { uint32 entry; uint16 itemLevel; uint8 quality; uint8 reqLevel; };
    std::vector<DropPoolEntry> g_dropPoolRare;   // quality 3
    std::vector<DropPoolEntry> g_dropPoolEpic;   // quality 4

    void AddToDropPool(std::unordered_set<uint32>& seen, ItemTemplate const* p)
    {
        if (!p) return;
        if (p->Quality != ITEM_QUALITY_RARE && p->Quality != ITEM_QUALITY_EPIC) return;
        if (p->Class != ITEM_CLASS_WEAPON && p->Class != ITEM_CLASS_ARMOR) return;
        if (p->InventoryType == INVTYPE_NON_EQUIP) return;
        if (!seen.insert(p->ItemId).second) return;
        DropPoolEntry e{ p->ItemId, uint16(p->ItemLevel), uint8(p->Quality), uint8(p->RequiredLevel) };
        if (p->Quality == ITEM_QUALITY_EPIC) g_dropPoolEpic.push_back(e);
        else                                 g_dropPoolRare.push_back(e);
    }

    void LoadOpenWorldDropPool()
    {
        g_dropPoolRare.clear();
        g_dropPoolEpic.clear();
        if (!g_enabled || !g_openWorldDrops) return;
        std::unordered_set<uint32> seen;

        // Source 1 — dungeon/raid boss loot (walk creature + reference loot on instance maps).
        if (g_owInclBoss)
            if (QueryResult r = WorldDatabase.Query(
                "WITH RECURSIVE inst_loot AS ("
                "  SELECT DISTINCT ct.lootid AS entry FROM creature_template ct "
                "  JOIN creature c ON c.id = ct.entry "   // live `creature` uses `id` (old schema), NOT id1
                "  JOIN instance_template it ON it.map = c.map WHERE ct.lootid > 0), "
                "loot_tree AS ("
                "  SELECT clt.Item AS item, clt.Reference AS ref FROM creature_loot_template clt "
                "  JOIN inst_loot il ON il.entry = clt.Entry "
                "  UNION ALL "
                "  SELECT rlt.Item AS item, rlt.Reference AS ref FROM loot_tree lt "
                "  JOIN reference_loot_template rlt ON rlt.Entry = lt.ref WHERE lt.ref > 0) "
                "SELECT DISTINCT lt.item FROM loot_tree lt WHERE lt.ref = 0 AND lt.item > 0"))
                do { AddToDropPool(seen, sObjectMgr->GetItemTemplate(r->Fetch()[0].Get<uint32>())); }
                while (r->NextRow());

        // Source 2 — vendor rare+epics.
        if (g_owInclVendor)
            if (QueryResult r = WorldDatabase.Query("SELECT DISTINCT nv.item FROM npc_vendor nv"))
                do { AddToDropPool(seen, sObjectMgr->GetItemTemplate(r->Fetch()[0].Get<uint32>())); }
                while (r->NextRow());

        // Source 3 — crafted rare+epics (runtime spell store; spell_dbc is a sparse override table).
        if (g_owInclCrafted)
            for (uint32 s = 0; s < sSpellMgr->GetSpellInfoStoreSize(); ++s)
                if (SpellInfo const* si = sSpellMgr->GetSpellInfo(s))
                    for (SpellEffectInfo const& eff : si->GetEffects())
                        if (eff.Effect == SPELL_EFFECT_CREATE_ITEM && eff.ItemType)
                            AddToDropPool(seen, sObjectMgr->GetItemTemplate(eff.ItemType));

        LOG_INFO("module", "mod-torment: open-world drop pool — {} rare, {} epic.",
                 uint32(g_dropPoolRare.size()), uint32(g_dropPoolEpic.size()));
    }

    uint32 AverageEquippedItemLevel(Player* p)
    {
        uint32 sum = 0, n = 0;
        for (uint8 slot = EQUIPMENT_SLOT_START; slot < EQUIPMENT_SLOT_END; ++slot)
        {
            if (slot == EQUIPMENT_SLOT_BODY || slot == EQUIPMENT_SLOT_TABARD) continue; // shirt/tabard skew
            if (Item* it = p->GetItemByPos(INVENTORY_SLOT_BAG_0, slot))
                if (ItemTemplate const* pr = it->GetTemplate())
                { sum += pr->ItemLevel; ++n; }
        }
        return n ? sum / n : 0;
    }

    void TryOpenWorldDrop(Player* killer, Creature* /*killed*/)
    {
        if (!killer) return;
        uint32 tier = CachedTier(killer);

        float chance = g_owBaseChance * float(tier);
        if (chance > g_owMaxChance) chance = g_owMaxChance;
        if (!roll_chance_f(chance)) return;

        bool epic = roll_chance_i(int(g_owEpicChance) * int(tier));
        std::vector<DropPoolEntry> const& pool = epic ? g_dropPoolEpic : g_dropPoolRare;
        if (pool.empty()) return;

        uint32 bandMax = g_owTierIlvlCap[tier > 5 ? 5 : tier];
        std::vector<DropPoolEntry const*> band;
        band.reserve(64);
        for (auto const& e : pool)
            if (e.itemLevel <= bandMax)
                band.push_back(&e);
        if (band.empty()) return;
        DropPoolEntry const* chosen = band[urand(0, uint32(band.size()) - 1)];

        ItemPosCountVec dest;
        if (killer->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, chosen->entry, 1) != EQUIP_ERR_OK)
            return;                                     // bags full: skip
        Item* item = killer->StoreNewItem(dest, chosen->entry, true, 0);
        if (!item) return;

        // forged tier is the scaling vehicle (tier stat package sized to targetIlvl).
        uint32 forged = g_owForgedTier ? g_owForgedTier
                                       : std::min<uint32>(tier > 1 ? tier - 1 : 1, 8);   // 1..8
        ItemTemplate const* proto = item->GetTemplate();
        uint32 avg = AverageEquippedItemLevel(killer);
        uint32 targetIlvl = 0;
        if (proto && proto->RequiredLevel < g_owEndgameReqLevel && avg > 0 && proto->ItemLevel < avg)
            targetIlvl = std::min<uint32>(avg, g_owMaxScaleItemLevel);

        LoomLoot_ApplyForgedTierScaled(killer, item, forged, targetIlvl);

        killer->SendNewItem(item, 1, true, false, /*broadcast*/ true);
        if (proto)
            ChatHandler(killer->GetSession()).PSendSysMessage(
                "|cffff8000[Torment]|r A |cff{}{}|r drops from the fallen!",
                epic ? "a335ee" : "0070dd", proto->Name1.c_str());
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class TormentPlayerScript : public PlayerScript
{
public:
    TormentPlayerScript() : PlayerScript("TormentPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        EnsureTier(guid);
        g_tierCache[guid] = LoadTier(guid);   // prime the hot-path cache
        SendTier(player);
        AssignAndApplyPhase(player);           // acquire/join the private group-or-solo phase
    }

    // Re-assert the private phase when crossing zones: the cheap catch-all that
    // restores it after quest phase-auras drop (they reset the mask to 1), after
    // leaving instances/villages/tower runs, and after teleports. All safety guards
    // live in ApplyPhaseToPlayer, so this never fights other systems.
    void OnPlayerUpdateZone(Player* player, uint32 /*newZone*/, uint32 /*newArea*/) override
    {
        ReapplyPhase(player);
    }

    // Map switches (dungeon portals!) don't always change zone. Re-DERIVE (not just
    // re-assert) so entering a BG/instance RELEASES the scarce pool bit and returning
    // to a continent re-acquires it.
    void OnPlayerMapChanged(Player* player) override
    {
        AssignAndApplyPhase(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
        {
            ReleasePlayerPhase(player);   // recycle the phase bit if the run is now empty
            g_tierCache.erase(player->GetGUID().GetCounter());
        }
    }

    // Reward scaling: kill XP uses creature_xp; quest XP uses quest_xp (per tier).
    void OnPlayerGiveXP(Player* player, uint32& amount, Unit* /*victim*/, uint8 xpSource) override
    {
        if (!g_enabled || !g_rewardScaling || !player)
            return;
        uint32 tier = CachedTier(player);
        if (tier <= 1)
            return;
        TierMods const& m = Mods(tier);
        float mult = 1.0f;
        if (xpSource == XPSOURCE_KILL)
            mult = m.xpKill;
        else if (xpSource == XPSOURCE_QUEST || xpSource == XPSOURCE_QUEST_DF)
            mult = m.xpQuest;
        if (mult > 1.0f)
            amount = uint32(amount * mult);
    }

    // Gold scaling (opt-in): multiply positive money gains by the tier's gold mult.
    void OnPlayerMoneyChanged(Player* player, int32& amount) override
    {
        if (!g_enabled || !g_goldRewards || !player || amount <= 0)
            return;
        uint32 tier = CachedTier(player);
        if (tier <= 1)
            return;
        float mult = Mods(tier).gold;
        if (mult > 1.0f)
            amount = int32(amount * mult);
    }

    // Death is a normal corpse run at every tier — Torment does NOT reset you to
    // level 1 or strip self-resurrection. (Rune Embers bank on Prestige.)

    // Bonus loot per tier + track Classic->Northrend dungeon clears on Torment III.
    void OnPlayerCreatureKill(Player* killer, Creature* killed) override
    {
        if (!g_enabled || !killer || !killed)
            return;

        // Bonus loot: extra rolls against the creature's own loot table per tier.
        if (g_lootScaling && !killed->IsPet() && !killed->IsTotem() && !killed->IsCritter())
        {
            uint32 tier = CachedTier(killer);
            uint32 extra = (tier > 1) ? Mods(tier).extraLoot : 0;
            for (uint32 i = 0; i < extra; ++i)
                RollBonusLoot(killer, killed);
            // Bonus loot lands straight in bags (AutoStoreLoot), bypassing the
            // loot window — so mod-loom-loot's window-driven autosell never sees
            // it. Run its bag scan so grays/whites from the extra rolls are sold
            // just like normal loot. (Weak link: no-op if the loot module's
            // autosell is disabled.)
            if (extra)
                LoomLoot_AutoSellBags(killer);
        }

        // Area D — tier-scaled chance to drop a mixed-pool rare/epic, ilvl-upscaled.
        // Open-world only (continents), matching the feature: dungeon/raid loot dropping
        // out in the world. Skips pets/totems/critters.
        if (g_openWorldDrops && IsTormentContinent(killed->GetMapId())
            && !killed->IsPet() && !killed->IsTotem() && !killed->IsCritter())
            TryOpenWorldDrop(killer, killed);

        EnsureHardcoreLoaded();
        if (g_finalBosses.empty() || !g_finalBosses.count(killed->GetEntry()))
            return;
        uint32 mapId = killed->GetMapId();
        if (!g_requiredMaps.count(mapId))
            return;
        if (Group* grp = killer->GetGroup())
        {
            for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
            {
                Player* m = ref->GetSource();
                if (m && m->IsInWorld() && m->GetMapId() == mapId)
                    CreditDungeon(m, mapId);
            }
        }
        else
            CreditDungeon(killer, mapId);
    }
};

class TormentWorldScript : public WorldScript
{
public:
    TormentWorldScript() : WorldScript("TormentWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Torment.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_maxTier = sConfigMgr->GetOption<uint32>("Loom.Torment.MaxTier", 5);
        g_req[2]  = sConfigMgr->GetOption<uint32>("Loom.Hardcore.Tier2Prestige", 2);
        g_req[3]  = sConfigMgr->GetOption<uint32>("Loom.Hardcore.Tier3Prestige", 5);
        g_req[4]  = sConfigMgr->GetOption<uint32>("Loom.Hardcore.Tier4Prestige", 7);
        g_req[5]  = sConfigMgr->GetOption<uint32>("Loom.Hardcore.Tier5Prestige", 10);
        g_rewardScaling = sConfigMgr->GetOption<bool>("Loom.Torment.RewardScaling", true);
        g_goldRewards   = sConfigMgr->GetOption<bool>("Loom.Torment.GoldRewards", false);
        g_damageScaling = sConfigMgr->GetOption<bool>("Loom.Torment.DamageScaling", true);
        g_emberScaling    = sConfigMgr->GetOption<bool>("Loom.Torment.EmberScaling", true);
        g_creatureScaling = sConfigMgr->GetOption<bool>("Loom.Torment.CreatureScaling", true);
        g_lootScaling     = sConfigMgr->GetOption<bool>("Loom.Torment.LootScaling", true);
        g_gmPhaseExempt   = sConfigMgr->GetOption<bool>("Loom.Torment.GMPhaseExempt", false);

        // ── private per-group phasing (area P) ──
        // PhasePerTier is kept as a back-compat alias: it now toggles the whole private
        // phasing system (was: per-tier phasing).
        g_privatePhasing     = sConfigMgr->GetOption<bool>("Loom.Torment.PrivatePhasing",
                               sConfigMgr->GetOption<bool>("Loom.Torment.PhasePerTier", true));
        g_phasePerTier       = g_privatePhasing;
        g_poolFirstBit       = sConfigMgr->GetOption<uint32>("Loom.Torment.PhasePoolFirstBit", 5);
        g_poolLastBit        = sConfigMgr->GetOption<uint32>("Loom.Torment.PhasePoolLastBit", 9);
        g_phaseNormalTier    = sConfigMgr->GetOption<bool>("Loom.Torment.PhaseNormalTier", false);
        g_phaseOverflowShared = sConfigMgr->GetOption<bool>("Loom.Torment.PhaseOverflowShared", true);
        // clamp: pool must stay within 1..30 and below tower's bit 10 unless the user also
        // moved TowerOfSouls TOS_PHASE_FIRST_BIT (see the header comment). Guard defensively.
        if (g_poolFirstBit < 5)  g_poolFirstBit = 5;
        if (g_poolLastBit  > 30) g_poolLastBit  = 30;
        if (g_poolLastBit  <= g_poolFirstBit) g_poolLastBit = g_poolFirstBit + 1;

        // ── level raise (area L) ──
        g_levelRaise = sConfigMgr->GetOption<bool>("Loom.Torment.LevelRaise", true);

        // ── contribution scaling (area S) ──
        g_contribScaling     = sConfigMgr->GetOption<bool >("Loom.Torment.ContributionScaling",     true);
        g_contribHealScaling = sConfigMgr->GetOption<bool >("Loom.Torment.ContributionHealScaling", false);
        g_contribOutCap      = sConfigMgr->GetOption<float>("Loom.Torment.ContribOutCap",           4.0f);
        g_contribInFloor     = sConfigMgr->GetOption<float>("Loom.Torment.ContribInFloor",          0.20f);

        // ── open-world drops (area D) ──
        g_openWorldDrops     = sConfigMgr->GetOption<bool >("Loom.Torment.OpenWorldDrops.Enable",        true);
        g_owBaseChance       = sConfigMgr->GetOption<float>("Loom.Torment.OpenWorldDrops.BaseChance",    1.0f);
        g_owMaxChance        = sConfigMgr->GetOption<float>("Loom.Torment.OpenWorldDrops.MaxChance",     8.0f);
        g_owEpicChance       = sConfigMgr->GetOption<uint32>("Loom.Torment.OpenWorldDrops.EpicChance",   6);
        g_owInclBoss         = sConfigMgr->GetOption<bool >("Loom.Torment.OpenWorldDrops.IncludeBossLoot", true);
        g_owInclVendor       = sConfigMgr->GetOption<bool >("Loom.Torment.OpenWorldDrops.IncludeVendor",   true);
        g_owInclCrafted      = sConfigMgr->GetOption<bool >("Loom.Torment.OpenWorldDrops.IncludeCrafted",  true);
        g_owForgedTier       = sConfigMgr->GetOption<uint32>("Loom.Torment.OpenWorldDrops.ForgedTier",     0);
        g_owEndgameReqLevel  = sConfigMgr->GetOption<uint32>("Loom.Torment.OpenWorldDrops.EndgameReqLevel", 80);
        g_owMaxScaleItemLevel = sConfigMgr->GetOption<uint32>("Loom.Torment.OpenWorldDrops.MaxScaleItemLevel", 284);

        if (!g_enabled)
        {
            LOG_INFO("module", "mod-torment: DISABLED.");
            return;
        }
        Loom::RegisterHandler(Loom::CS::REQUEST_HARDMODE_DATA,           OnRequestData);
        Loom::RegisterHandler(Loom::CS::REQUEST_HARDMODE_SET_DIFFICULTY, OnSetDifficulty);
        // Scale Rune-Ember earnings by the killer's Torment tier (mod-loom economy hook).
        if (g_emberScaling)
            Loom::Economy::SetGrantMultiplierHook([](Player* p) -> float {
                uint32 t = CachedTier(p);
                return t > 1 ? Mods(t).ember : 1.0f;
            });
        LOG_INFO("module", "mod-torment: ENABLED (max tier {}).", g_maxTier);
    }

    // Self-heal the world phasing. The base SQL only auto-applies to FRESH DBs; on an
    // existing realm continent spawns sit at phaseMask 1 (fresh) or 481 (the OLD fixed
    // per-tier union, bits 5-8), so a group on a new pool bit would see an empty world.
    // Widen every continent world-spawn (mask 1 or the legacy 481) to the CURRENT pool
    // union so any group phase sees them. Idempotent: rows already at the union no
    // longer match. Load the open-world drop pool here too (DBs are up).
    void OnStartup() override
    {
        if (g_enabled && g_privatePhasing)
        {
            uint32 const widen = SpawnWidenMask();
            std::string const w = std::to_string(widen);
            // 481 = the legacy fixed-tier union (bit0|bits5-8); re-widen it to the pool union.
            WorldDatabase.DirectExecute(
                "UPDATE `creature` SET `phaseMask` = " + w +
                " WHERE `phaseMask` IN (1, 481) AND `map` IN (0, 1, 530, 571)");
            WorldDatabase.DirectExecute(
                "UPDATE `gameobject` SET `phaseMask` = " + w +
                " WHERE `phaseMask` IN (1, 481) AND `map` IN (0, 1, 530, 571)");
            LOG_INFO("module", "mod-torment: continent spawns widened to phase {} "
                     "(private per-group phasing active).", widen);
        }

        LoadOpenWorldDropPool();   // area D — one-time pool build
    }
};

// Per-player PvE difficulty: scale the damage a player TAKES by their torment tier.
// Shared-world-safe (the hooks are per-target); skips PvP and tier 1.
class TormentUnitScript : public UnitScript
{
public:
    TormentUnitScript() : UnitScript("TormentUnitScript") {}

    // Per-player PvE damage multiplier (areas L+S). Creature durability now comes from
    // the REAL level raise (area L), so the old 1/hp outgoing shrink is retired — it
    // would double-count durability AND cancel the low-member contribution boost.
    //  • creature -> player : Mods(tier).dmgTaken  ×  ContribIn(creatureLvl, playerLvl)
    //  • player  -> creature: ContribOut(creatureLvl, ownerLvl)   (pet resolves to owner)
    // Reads live unit levels only ⇒ per-attacker/per-victim, shared-world-safe.
    float DamageMult(Unit* target, Unit* attacker)
    {
        if (!g_enabled || !target)
            return 1.0f;

        // ── incoming: something is hitting a PLAYER ──────────────────────────────
        if (target->IsPlayer())
        {
            if (!g_damageScaling)
                return 1.0f;
            // PvE only: a hostile player OR a player's pet both resolve to a Player* here.
            if (attacker && attacker->GetCharmerOrOwnerPlayerOrPlayerItself())
                return 1.0f;

            Player* victim = target->ToPlayer();
            uint32  tier   = CachedTier(victim);
            float tierTaken = tier > 1 ? Mods(tier).dmgTaken : 1.0f;

            float gapIn = 1.0f;
            if (g_contribScaling && attacker && attacker->IsCreature()
                && IsTormentContinent(attacker->GetMapId()))
                gapIn = ContribIn(attacker->GetLevel(), victim->GetLevel());

            return tierTaken * gapIn;
        }

        // ── outgoing: a player (or their pet) is hitting a CREATURE ──────────────
        if (target->IsCreature() && attacker)
        {
            Player* owner = attacker->GetCharmerOrOwnerPlayerOrPlayerItself();   // pet -> owner
            if (!owner)
                return 1.0f;                                 // creature vs creature — not ours

            Creature* c = target->ToCreature();
            if (c->IsPet() || c->IsTotem() || c->IsCritter())
                return 1.0f;
            if (c->GetCharmerOrOwnerPlayerOrPlayerItself())
                return 1.0f;                                 // target is a player's creature -> PvP

            // Safety-net lazy raise for a creature that was already in combat when the
            // group arrived (missed OnUnitEnterCombat). Cheap gate (own-level compare)
            // avoids a per-hit group scan on already-raised mobs.
            if (g_levelRaise && c->GetLevel() < owner->GetLevel())
                TormentTryRaise(owner, c);

            if (g_contribScaling && IsTormentContinent(c->GetMapId()))
                return ContribOut(c->GetLevel(), owner->GetLevel());
            return 1.0f;
        }

        return 1.0f;
    }

    // Area L trigger — raise the creature to the engaging player's group-max level at
    // combat start (unit == the creature; victim is what it engaged). Resolve to the
    // owning player (pet/bot -> owner) so a bot pull still raises to the party's top.
    void OnUnitEnterCombat(Unit* unit, Unit* victim) override
    {
        if (!unit || !victim || !unit->IsCreature())
            return;
        if (Player* p = victim->GetCharmerOrOwnerPlayerOrPlayerItself())
            TormentTryRaise(p, unit->ToCreature());
    }

    static void Apply(uint32& damage, float m)
    {
        if (m == 1.0f)
            return;
        uint32 nd = uint32(damage * m);
        if (nd == 0 && damage > 0)   // never zero out a hit (creature stays killable)
            nd = 1;
        damage = nd;
    }

    void ModifyMeleeDamage(Unit* target, Unit* attacker, uint32& damage) override
    {
        Apply(damage, DamageMult(target, attacker));
    }

    void ModifyPeriodicDamageAurasTick(Unit* target, Unit* attacker, uint32& damage, SpellInfo const* /*s*/) override
    {
        Apply(damage, DamageMult(target, attacker));
    }

    void ModifySpellDamageTaken(Unit* target, Unit* attacker, int32& damage, SpellInfo const* /*s*/) override
    {
        float m = DamageMult(target, attacker);
        if (m != 1.0f && damage > 0)
        {
            int32 nd = int32(damage * m);
            damage = (nd == 0 && m < 1.0f) ? 1 : nd;
        }
    }

    // Area S (opt-in, default off) — let a low-level healer keep a high group member up.
    // AC passes (healer,recipient) in the direct path but (recipient,healer) in the
    // periodic path, so we deliberately DON'T trust arg order: scale by the gap between
    // the two levels. Same-group + continent gate ⇒ never PvP; over-heal is clamped.
    void ModifyHealReceived(Unit* a, Unit* b, uint32& heal, SpellInfo const* /*s*/) override
    {
        if (!g_enabled || !g_contribScaling || !g_contribHealScaling || heal == 0)
            return;
        Player* pa = a ? a->GetCharmerOrOwnerPlayerOrPlayerItself() : nullptr;
        Player* pb = b ? b->GetCharmerOrOwnerPlayerOrPlayerItself() : nullptr;
        if (!pa || !pb)
            return;
        if (!IsTormentContinent(pa->GetMapId()))
            return;
        Group* g = pa->GetGroup();
        if (!g || g != pb->GetGroup())          // real party/raid only — excludes PvP & strangers
            return;
        uint32 hi = std::max<uint32>(pa->GetLevel(), pb->GetLevel());
        uint32 lo = std::min<uint32>(pa->GetLevel(), pb->GetLevel());
        float m = ContribOut(hi, lo);
        if (m > 1.0f)
        {
            uint32 nh = uint32(heal * m);
            if (nh) heal = nh;
        }
    }
};

// In-memory phase widening — bulletproof companion to the DB/startup self-heal.
// The OnStartup UPDATE only takes effect a boot later (creatures are already
// loaded when it runs) and is undone whenever the world/creature table is
// re-imported. This hook widens every continent creature that enters the world
// at the default phase (bit0) or the legacy 481 to the CURRENT pool union AT SPAWN,
// so any private group phase shares phase with the world's NPCs and can interact
// with vendors, innkeepers and quest givers. Cheap: a map-id + mask compare per
// spawn; only bit0/481 continent rows are touched (quest/DK/village phased spawns,
// and tower's summoned run-mobs, are preserved). See ApplyPhaseToPlayer.
class TormentCreaturePhaseScript : public AllCreatureScript
{
public:
    TormentCreaturePhaseScript() : AllCreatureScript("TormentCreaturePhaseScript") {}

    void OnCreatureAddWorld(Creature* creature) override
    {
        if (!g_enabled || !g_privatePhasing || !creature)
            return;
        uint32 mapId = creature->GetMapId();
        if (mapId != 0 && mapId != 1 && mapId != 530 && mapId != 571)
            return;
        // Widen a normal (bit0) or legacy-481 world spawn to the current pool union so
        // every group phase sees it. Specially-phased spawns (quest/DK/village) are
        // left alone. Tower's summoned run-mobs never enter at bit0/481, so isolation
        // on map 530 survives.
        uint32 pm = creature->GetPhaseMask();
        if (pm == PHASEMASK_NORMAL || pm == 481)
            creature->SetPhaseMask(SpawnWidenMask(), true);
    }
};

class TormentGameObjectPhaseScript : public AllGameObjectScript
{
public:
    TormentGameObjectPhaseScript() : AllGameObjectScript("TormentGameObjectPhaseScript") {}

    void OnGameObjectAddWorld(GameObject* go) override
    {
        if (!g_enabled || !g_privatePhasing || !go)
            return;
        uint32 mapId = go->GetMapId();
        if (mapId != 0 && mapId != 1 && mapId != 530 && mapId != 571)
            return;
        uint32 pm = go->GetPhaseMask();
        if (pm == PHASEMASK_NORMAL || pm == 481)
            go->SetPhaseMask(SpawnWidenMask(), true);
    }
};

// GroupScript — converge a party (incl. playerbots) onto ONE private phase bit.
class TormentGroupScript : public GroupScript
{
public:
    TormentGroupScript() : GroupScript("TormentGroupScript") {}

    void OnCreate(Group* g, Player* /*leader*/) override      { RephaseGroup(g); }
    void OnAddMember(Group* g, ObjectGuid /*guid*/) override  { RephaseGroup(g); }
    void OnRemoveMember(Group* g, ObjectGuid guid, RemoveMethod /*method*/,
                        ObjectGuid /*kicker*/, char const* /*reason*/) override
    {
        // The leaver already has GetGroup()==null here — give them a solo phase.
        if (Player* leaver = ObjectAccessor::FindConnectedPlayer(guid))
            PhasePlayerToKey(leaver, leaver->GetGUID());
        RephaseGroup(g);   // remaining members rebuild/keep the group run
    }
    void OnDisband(Group* g) override                         { DisbandGroupRun(g); }
};

// AllCreatureScript — pin a creature's SelectLevel to our target (area L).
class TormentSelectLevelScript : public AllCreatureScript
{
public:
    TormentSelectLevelScript() : AllCreatureScript("TormentSelectLevelScript") {}
    void OnBeforeCreatureSelectLevel(CreatureTemplate const* /*t*/, Creature* c, uint8& level) override
    {
        auto it = g_pinLevel.find(c->GetGUID().GetCounter());
        if (it != g_pinLevel.end())
            level = it->second;
    }
};

void AddSC_torment()
{
    new TormentPlayerScript();
    new TormentWorldScript();
    new TormentUnitScript();
    new TormentCreaturePhaseScript();
    new TormentGameObjectPhaseScript();
    new TormentGroupScript();
    new TormentSelectLevelScript();
}
