/*
 * mod-loom — LoomInstanceReset.cpp
 *
 * D4 GLOBAL NO-LOCKOUT / RESET-ON-LEAVE (Synastria concept).
 *
 * ╔══════════════════════════════════════════════════════════════════════════╗
 * ║  GLOBAL CHANGE — AFFECTS ALL INSTANCES (every dungeon AND raid, EVERY      ║
 * ║  difficulty: Normal / Heroic / 10/25 / 10H/25H). When ENABLED, NO instance ║
 * ║  ever persists a player lockout: leaving any instance clears that player's  ║
 * ║  bind, and when the LAST player leaves, all binds on the instance are       ║
 * ║  dropped so the map unloads and the next entry generates a FRESH instance.  ║
 * ║  Reversible via Loom.Instance.ResetOnLeave (default 1 = on).                ║
 * ╚══════════════════════════════════════════════════════════════════════════╝
 *
 * WHY a script hook (no core edit): AzerothCore already deletes an InstanceSave
 * once it has zero player binds AND its map is gone (InstanceSaveMgr::
 * DeleteInstanceSaveIfNeeded — playerList empty + !FindMap). So we don't need to
 * touch core or the private InstanceMap reset flags: we just remove the binds.
 *   • On leave  -> PlayerUnbindInstance(..., deleteFromDB = true): the leaver is
 *                  never locked; re-entry is fresh for them.
 *   • Last leave -> UnbindAllFor(save): drop EVERY remaining bind (covers offline
 *                  group members still bound). With zero binds, the instance map
 *                  unloads on its normal empty timer and the save data is purged,
 *                  so the next entry allocates a brand-new instance id with a
 *                  clean creature / encounter / loot state.
 *
 * GROUP SEMANTICS (documented, deliberate):
 *   We use a per-player unbind on leave, NOT a group-wide eject. A player who
 *   steps out is immediately freed; group members still inside keep their active
 *   instance until they too leave. The instance only becomes "fresh" once it is
 *   fully empty (last player out). This matches the Synastria intent — "leaving
 *   resets the instance" is realised as "the instance you leave no longer holds
 *   you, and an empty instance is never reused" — without yanking a still-raiding
 *   group out from under itself.
 *
 * GMs: a GM stepping out unbinds like anyone else (binds are per-character).
 */

#include "Config.h"
#include "InstanceSaveMgr.h"
#include "Log.h"
#include "Map.h"
#include "Player.h"
#include "ScriptMgr.h"

namespace
{
    bool g_resetOnLeave = true;   // Loom.Instance.ResetOnLeave (default 1)

    // Count players in the map OTHER than the one currently leaving. At
    // OnPlayerLeaveAll time the leaver has been removed from world/grid but is
    // still present in the map ref list (the ref is unlinked slightly later in
    // AfterPlayerUnlinkFromMap), so HavePlayers() still counts them — hence the
    // explicit exclude.
    bool IsLastPlayerLeaving(Map* map, Player* leaving)
    {
        for (auto const& ref : map->GetPlayers())
        {
            Player* p = ref.GetSource();
            if (p && p != leaving)
                return false;
        }
        return true;
    }
}

class LoomInstanceResetMapScript : public AllMapScript
{
public:
    LoomInstanceResetMapScript()
        : AllMapScript("LoomInstanceResetMapScript", { ALLMAPHOOK_ON_PLAYER_LEAVE_ALL }) {}

    void OnPlayerLeaveAll(Map* map, Player* player) override
    {
        if (!g_resetOnLeave || !map || !player)
            return;
        // ALL instances: any dungeon (IsDungeon covers 5-mans AND raids), any difficulty.
        if (!map->IsDungeon())
            return;

        ObjectGuid  guid       = player->GetGUID();
        uint32      mapId      = map->GetId();
        Difficulty  difficulty = map->GetDifficulty();

        // (1) Never lock the leaver: drop their bind to THIS instance (+ DB row).
        sInstanceSaveMgr->PlayerUnbindInstance(guid, mapId, difficulty, /*deleteFromDB*/ true, player);

        // (2) Last one out -> drop ALL remaining binds so the now-empty instance
        //     map unloads and its save is purged (fresh on next entry). Done via
        //     the instance's own save so offline-but-bound members are released
        //     too. Guarded to the empty case so members still inside are untouched.
        if (IsLastPlayerLeaving(map, player))
        {
            if (InstanceSave* save = sInstanceSaveMgr->GetInstanceSave(map->GetInstanceId()))
                sInstanceSaveMgr->UnbindAllFor(save);
        }
    }
};

class LoomInstanceResetWorldScript : public WorldScript
{
public:
    LoomInstanceResetWorldScript() : WorldScript("LoomInstanceResetWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        // GLOBAL: gated only by Loom.Enable + its own toggle (NOT Mplus-specific).
        g_resetOnLeave = sConfigMgr->GetOption<bool>("Loom.Instance.ResetOnLeave", true) &&
                         sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: Instance reset-on-leave (GLOBAL no-lockout) {}.",
                 g_resetOnLeave ? "ENABLED" : "DISABLED");
    }
};

void AddSC_loom_instance_reset()
{
    new LoomInstanceResetMapScript();
    new LoomInstanceResetWorldScript();
}
