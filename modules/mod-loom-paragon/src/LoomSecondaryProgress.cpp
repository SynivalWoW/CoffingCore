#include "LoomSecondaryProgress.h"
#include "LoomParagonLink.h"

#include "Chat.h"
#include "CommandScript.h"
#include "DatabaseEnv.h"
#include "LoomComm.h"
#include "LoomDualClass.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "PlayerScript.h"
#include "QueryResult.h"
#include "Timer.h"
#include "World.h"

#include <algorithm>
#include <mutex>
#include <string>
#include <unordered_map>

namespace
{
using namespace Loom::SecondaryProgress;

constexpr uint32 SnapshotRequestOpcode = 2969;

struct State
{
    uint8 classId;
    uint8 level;
    uint64 xp;
    uint8 maxLevel;
    uint32 lastSent = 0;
    uint32 lastPersist = 0;
};

std::mutex progressMutex;
std::unordered_map<uint64, State> active;

uint8 MaxLevel()
{
    return uint8(std::min<uint32>(sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL), 255));
}

uint64 NextLevelXp(uint8 level, uint8 maxLevel)
{
    if (level >= maxLevel)
        return 0;
    return uint64(sObjectMgr->GetXPForLevel(level));
}

std::optional<State> Load(Player const* player, uint8 classId)
{
    if (!player || !classId || classId > 32)
        return std::nullopt;
    uint8 const maxLevel = MaxLevel();
    if (!maxLevel)
        return std::nullopt;

    // COALESCE gives exactly one row whether or not the track exists yet. The
    // INSERT IGNORE below is the only write on read, so concurrent first reads
    // cannot create duplicate rows.
    QueryResult result = CharacterDatabase.Query(
        "SELECT COALESCE((SELECT level FROM loom_secondary_progress WHERE guid={} AND class_id={}),1),"
        "COALESCE((SELECT xp FROM loom_secondary_progress WHERE guid={} AND class_id={}),0)",
        player->GetGUID().GetCounter(), classId, player->GetGUID().GetCounter(), classId);
    if (!result)
        return std::nullopt;

    Field* fields = result->Fetch();
    uint8 level = fields[0].Get<uint8>();
    uint64 xp = fields[1].Get<uint64>();
    if (!level || level > maxLevel)
        level = 1;
    if (level >= maxLevel)
        xp = 0;

    CharacterDatabase.Execute(
        "INSERT IGNORE INTO loom_secondary_progress (guid,class_id,level,xp) VALUES ({},{},{},{})",
        player->GetGUID().GetCounter(), classId, level, xp);
    return State{classId, level, xp, maxLevel, 0};
}

bool Refresh(Player* player, uint8 classId)
{
    std::optional<State> state = Load(player, classId);
    if (!state)
        return false;
    std::lock_guard lock(progressMutex);
    active.insert_or_assign(player->GetGUID().GetRawValue(), *state);
    return true;
}

void Persist(Player const* player, State const& state)
{
    CharacterDatabase.Execute(
        "UPDATE loom_secondary_progress SET level={},xp={} WHERE guid={} AND class_id={}",
        state.level, state.xp, player->GetGUID().GetCounter(), state.classId);
}
}

namespace Loom::SecondaryProgress
{
std::optional<Snapshot> Read(Player const* player, uint8 classId)
{
    if (!player || !classId)
        return std::nullopt;
    {
        std::lock_guard lock(progressMutex);
        auto const found = active.find(player->GetGUID().GetRawValue());
        if (found != active.end() && found->second.classId == classId)
        {
            State const& state = found->second;
            return Snapshot{state.classId, state.level, state.xp, NextLevelXp(state.level, state.maxLevel),
                state.maxLevel};
        }
    }
    if (!Refresh(const_cast<Player*>(player), classId))
        return std::nullopt;
    std::lock_guard lock(progressMutex);
    auto const found = active.find(player->GetGUID().GetRawValue());
    if (found == active.end() || found->second.classId != classId)
        return std::nullopt;
    State const& state = found->second;
    return Snapshot{state.classId, state.level, state.xp, NextLevelXp(state.level, state.maxLevel), state.maxLevel};
}

bool Ensure(Player* player, uint8 classId)
{
    if (!player || !classId)
        return false;
    {
        std::lock_guard lock(progressMutex);
        auto const found = active.find(player->GetGUID().GetRawValue());
        if (found != active.end() && found->second.classId == classId)
            return true;
    }
    return Refresh(player, classId);
}

bool IsMaxLevel(Player const* player, uint8 classId)
{
    std::optional<Snapshot> const snapshot = Read(player, classId);
    return snapshot && snapshot->level >= snapshot->maxLevel;
}

bool Award(Player* player, uint64 amount)
{
    if (!player || !amount)
        return false;
    std::optional<uint8> const secondary = Loom::DualClass::GetSecondaryClass(player);
    if (!secondary || !Ensure(player, *secondary))
        return false;

    bool leveled = false;
    bool send = false;
    uint8 classId = 0;
    uint32 const now = getMSTime();
    {
        std::lock_guard lock(progressMutex);
        auto found = active.find(player->GetGUID().GetRawValue());
        if (found == active.end() || found->second.classId != *secondary)
            return false;
        State& state = found->second;
        if (state.level >= state.maxLevel)
        {
            state.xp = 0;
            return false;
        }

        AwardPlan const plan = PlanAward(state.level, state.xp, amount, state.maxLevel, now,
            state.lastPersist, state.lastSent,
            [maxLevel = state.maxLevel](uint8 level) { return NextLevelXp(level, maxLevel); });
        state.level = plan.level;
        state.xp = plan.xp;
        leveled = plan.leveled;
        classId = state.classId;
        if (plan.persist)
        {
            Persist(player, state);
            state.lastPersist = now;
        }

        send = plan.send;
        if (send)
            state.lastSent = now;
    }
    if (send)
        Send(player, classId);
    if (leveled)
        Loom::Paragon::RefreshSnapshot(player);
    return send;
}

void Send(Player* player, uint8 classId)
{
    if (!player)
        return;
    Loom::Send(player, SnapshotOpcode, SnapshotBody(Read(player, classId)));
}

void Forget(Player const* player)
{
    if (!player)
        return;
    std::lock_guard lock(progressMutex);
    active.erase(player->GetGUID().GetRawValue());
}

void Flush(Player const* player)
{
    if (!player)
        return;
    std::lock_guard lock(progressMutex);
    auto const found = active.find(player->GetGUID().GetRawValue());
    if (found == active.end())
        return;
    Persist(player, found->second);
    active.erase(found);
}
}

namespace
{
class LoomSecondaryProgressPlayer final : public PlayerScript
{
public:
    LoomSecondaryProgressPlayer() : PlayerScript("loom_secondary_progress_player",
        {PLAYERHOOK_ON_LOGIN, PLAYERHOOK_ON_LOGOUT, PLAYERHOOK_ON_AFTER_GIVE_EXP,
            PLAYERHOOK_ON_AFTER_GIVE_EXP_AT_CAP}) { }

    void OnPlayerLogin(Player* player) override
    {
        Forget(player);
        std::optional<uint8> const secondary = Loom::DualClass::GetSecondaryClass(player);
        if (secondary && Ensure(player, *secondary))
            Send(player, *secondary);
    }

    void OnPlayerLogout(Player* player) override
    {
        Loom::SecondaryProgress::Flush(player);
    }

    void OnPlayerAfterGiveXP(Player* player, uint64 awarded, uint8) override
    {
        Award(player, awarded);
    }

    void OnPlayerAfterGiveXPAtCap(Player* player, uint64 awarded, uint8) override
    {
        Award(player, awarded);
    }
};

void HandleSnapshotRequest(Player* player, std::string const&)
{
    if (!player)
        return;
    std::optional<uint8> const secondary = Loom::DualClass::GetSecondaryClass(player);
    if (!secondary || !Loom::SecondaryProgress::Ensure(player, *secondary))
    {
        Loom::Send(player, SnapshotOpcode, "0");
        return;
    }
    Loom::SecondaryProgress::Send(player, *secondary);
}

class LoomSecondaryProgressCommands final : public CommandScript
{
public:
    LoomSecondaryProgressCommands() : CommandScript("loom_secondary_progress_commands") { }

    Acore::ChatCommands::ChatCommandTable GetCommands() const override
    {
        static Acore::ChatCommands::ChatCommandTable const commands =
        {
            {"loomsecondaryxp", HandleAddXP, SEC_GAMEMASTER, Acore::ChatCommands::Console::No},
        };
        return commands;
    }

    static bool HandleAddXP(ChatHandler* handler, uint32 amount)
    {
        Player* player = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        std::optional<uint8> const secondary = Loom::DualClass::GetSecondaryClass(player);
        if (!player || !secondary)
        {
            handler->SendSysMessage("No active secondary class.");
            return true;
        }
        if (!amount || !Ensure(player, *secondary))
        {
            handler->SendSysMessage("Secondary progression is unavailable.");
            return true;
        }
        if (!Award(player, amount))
            Send(player, *secondary);
        return true;
    }
};
}

void AddSC_loom_secondary_progress()
{
    Loom::RegisterHandler(SnapshotRequestOpcode, HandleSnapshotRequest);
    new LoomSecondaryProgressPlayer();
    new LoomSecondaryProgressCommands();
}
