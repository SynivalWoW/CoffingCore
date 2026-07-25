/*
 * mod-loom — LoomWarbandReputation.cpp   (see LoomWarbandReputation.h)
 *
 * Warbands Phase 6 + 7: account-wide reputation mirror.
 *
 * Phase 6 (custom CQ factions, is_custom=1) is LIVE whenever this module is
 * enabled. Phase 7 (stock Blizzard factions, is_custom=0) shares the exact
 * same engine but is gated behind its OWN separate flag,
 * Loom.WarbandReputation.StockFactions.Enable, DEFAULT OFF — per the plan's
 * §3.4 risk writeup (stock factions gate vendor lists, quest-availability
 * chains, and threshold-crossing achievement/title grants in ways a sweeping
 * standing sync could disrupt), this code is written and compiles but must
 * NOT be flipped on for a live realm until: (1) is_custom=0 rows are
 * deliberately seeded for the specific stock factions wanted, and (2) an
 * in-game PTR-realm verification pass confirms no side effects. Do not bundle
 * that flip with any other change — verify it in isolation.
 *
 * Engineering spike result (2026-07-02, verified against source): this AC fork
 * ALREADY has PlayerScript::OnPlayerReputationChange(Player*, uint32 factionID,
 * int32& standing, bool incremental) firing on every standing change, called
 * BEFORE the change is applied (ReputationMgr.cpp:424) with the ABSOLUTE new
 * standing value. Zero new core hooks needed — the reagent-bank-precedent
 * "add a hook if none exists" branch of the plan's spike does not apply here.
 *
 * Which factions are "custom CQ factions" is a content-authored registry
 * (mod_loom_warband_tracked_factions, world DB), not an ID-range heuristic —
 * a 2026-07-02 grep of every module's SQL found ZERO custom faction rows
 * anywhere in the codebase today, so there is nothing to seed yet. Empty by
 * default, same pattern as the Warbound-items catalog and Warband Currency
 * defs. is_custom=1 rows are in scope for Phase 6; is_custom=0 (stock) rows
 * are reserved for Phase 7 and must not be added until that phase's PTR pass.
 *
 * Sync direction — "ratchet, never regress" (same pattern as LoomPerks' rank
 * persistence):
 *   - On a tracked+custom faction's standing CHANGE: upsert the account ledger
 *     to GREATEST(existing, new) — an account's best-known standing for a
 *     faction never regresses because one alt is behind.
 *   - On LOGIN: for every tracked+custom faction, if THIS character's current
 *     standing is below the account's ledger value, raise it to match. Never
 *     lowers a character that's already ahead (e.g. from pre-Warbands grinding).
 *
 * Wire:
 *   CS 2031 REQUEST_WARBAND_REPUTATION_STATE ""   -> SS 2038  (opcode already
 *     reserved in LoomComm.h's Phase-1 Warbands block; handler lives here since
 *     this file owns the reputation domain)
 *   SS 2038 SEND_WARBAND_REPUTATION_STATE "<factionId>,<standing>;..."
 */
#include "LoomWarbandReputation.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "DBCStores.h"
#include "Player.h"
#include "ReputationMgr.h"
#include "ScriptMgr.h"
#include "World.h"
#include <string>
#include <unordered_map>

namespace
{
    bool g_enabled = true;

    // Phase 7 gate — OFF by default. Per the plan, stock-faction sync is NOT
    // safe to enable just by adding is_custom=0 rows to the registry; it also
    // needs this explicit flag flipped, and per COFFINGQUEST_WARBANDS_PLAN.md
    // §3.4 that flip should only happen after: (1) is_custom=0 rows are seeded
    // for the specific stock factions wanted, and (2) an in-game PTR-realm
    // verification pass confirms no vendor-gating/quest-availability/threshold-
    // achievement side effects. This code exists and compiles (Phase 7 is
    // "built"), but ships inert — do not flip Loom.WarbandReputation.
    // StockFactions.Enable on a live realm without that verification pass.
    bool g_stockEnabled = false;

    // faction_id -> is_custom. Loaded from mod_loom_warband_tracked_factions at
    // startup; empty by default (no custom factions exist in this codebase yet
    // — seeding is a content task once CQ authors its first custom faction).
    std::unordered_map<uint32, bool> g_tracked;

    // Phase 6 (is_custom=1) is always live when the module is enabled. Phase 7
    // (is_custom=0, stock factions) additionally requires g_stockEnabled.
    bool IsTracked(uint32 factionId)
    {
        auto it = g_tracked.find(factionId);
        if (it == g_tracked.end())
            return false;
        return it->second ? true : g_stockEnabled;
    }

    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    // Warbands achievements (2026-07-03) — see LoomWarbands.cpp's GrantAchievement
    // for the full rationale (direct-grant, AC's own HasAchieved() dedupes).
    void GrantAchievement(Player* player, uint32 achievementId)
    {
        if (!player)
            return;
        if (AchievementEntry const* ach = sAchievementStore.LookupEntry(achievementId))
            player->CompletedAchievement(ach);
    }

    constexpr int32 EXALTED_STANDING = 42000;

    void SendState(Player* player)
    {
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        std::string body;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT faction_id, standing FROM account_loom_warband_reputation WHERE account_id = {}", accountId))
        {
            do
            {
                Field* f = r->Fetch();
                if (!body.empty())
                    body += ";";
                body += std::to_string(f[0].Get<uint32>()) + "," + std::to_string(f[1].Get<int32>());
            } while (r->NextRow());
        }
        Loom::Send(player, Loom::SS::SEND_WARBAND_REPUTATION_STATE, body);
    }

    void OnReputationState(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendState(player);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomWarbandReputationPlayerScript : public PlayerScript
{
public:
    LoomWarbandReputationPlayerScript() : PlayerScript("LoomWarbandReputationPlayerScript") {}

    // Fires BEFORE the standing change is applied (ReputationMgr.cpp), with the
    // ABSOLUTE new standing. Never blocks the change (always returns true) —
    // this hook only OBSERVES and mirrors, it doesn't gate reputation gain.
    [[nodiscard]] bool OnPlayerReputationChange(Player* player, uint32 factionID, int32& standing, bool /*incremental*/) override
    {
        if (!g_enabled || !player || !IsTracked(factionID))
            return true;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return true;

        // "Standing Together" (10006): grant on the TRANSITION into Exalted, not
        // on every subsequent gain — read the prior ledger value first (a no-op
        // extra SELECT once already Exalted; CompletedAchievement() would no-op
        // anyway via HasAchieved(), but this avoids the redundant call).
        int32 priorBest = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT standing FROM account_loom_warband_reputation WHERE account_id = {} AND faction_id = {}",
                accountId, factionID))
            priorBest = r->Fetch()[0].Get<int32>();

        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_warband_reputation (account_id, faction_id, standing) VALUES ({}, {}, {}) "
            "ON DUPLICATE KEY UPDATE standing = GREATEST(standing, VALUES(standing))",
            accountId, factionID, standing);

        if (priorBest < EXALTED_STANDING && standing >= EXALTED_STANDING)
            GrantAchievement(player, 10006);
        return true;
    }

    // Ratchet this character UP to the account's best-known standing for every
    // tracked faction (custom always; stock only if Phase 7 is enabled) — never
    // down (a character already ahead, e.g. from pre-Warbands grinding, is left
    // alone).
    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player || g_tracked.empty())
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        QueryResult r = CharacterDatabase.Query(
            "SELECT faction_id, standing FROM account_loom_warband_reputation WHERE account_id = {}", accountId);
        if (!r)
            return;
        do
        {
            Field* f = r->Fetch();
            uint32 factionId = f[0].Get<uint32>();
            int32  best      = f[1].Get<int32>();
            if (!IsTracked(factionId))
                continue;   // registry changed since the row was written, or Phase 7 disabled — skip

            FactionEntry const* fe = sFactionStore.LookupEntry(factionId);
            if (!fe)
                continue;
            int32 current = player->GetReputationMgr().GetReputation(fe);
            if (current < best)
                player->GetReputationMgr().SetReputation(fe, float(best));
        } while (r->NextRow());
    }
};

class LoomWarbandReputationWorldScript : public WorldScript
{
public:
    LoomWarbandReputationWorldScript() : WorldScript("LoomWarbandReputationWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.WarbandReputation.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_stockEnabled = sConfigMgr->GetOption<bool>("Loom.WarbandReputation.StockFactions.Enable", false);
        LOG_INFO("module", "mod-loom: warband reputation {} (stock-faction sync {}).",
                 g_enabled ? "ENABLED" : "DISABLED", g_stockEnabled ? "ENABLED" : "disabled");
        if (!g_enabled)
            return;

        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_warband_tracked_factions` ("
            "`faction_id` INT UNSIGNED NOT NULL,"
            "`is_custom` TINYINT(1) NOT NULL DEFAULT 1,"
            "PRIMARY KEY (`faction_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_warband_reputation` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`faction_id` INT UNSIGNED NOT NULL,"
            "`standing` INT NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`account_id`,`faction_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        g_tracked.clear();
        if (QueryResult r = WorldDatabase.Query("SELECT faction_id, is_custom FROM mod_loom_warband_tracked_factions"))
            do
            {
                Field* f = r->Fetch();
                g_tracked[f[0].Get<uint32>()] = f[1].Get<bool>();
            } while (r->NextRow());
        LOG_INFO("module", "mod-loom: warband reputation tracking {} faction(s).", uint32(g_tracked.size()));

        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_REPUTATION_STATE, OnReputationState);
    }
};

void AddSC_loom_warband_reputation()
{
    new LoomWarbandReputationPlayerScript();
    new LoomWarbandReputationWorldScript();
}
