#include "LoomCheckpointCatalog.h"
#include "LoomCheckpointRequest.h"
#include "LoomComm.h"
#include "PlayerScript.h"

#include "Chat.h"
#include "DBCStores.h"
#include "DatabaseEnv.h"
#include "GameObject.h"
#include "Log.h"
#include "Map.h"
#include "MapMgr.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "QueryResult.h"
#include "ScriptMgr.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <unordered_set>
#include <vector>

namespace
{
constexpr uint32 SnapshotOpcode = 2956;
constexpr uint32 TravelOpcode = 2957;
constexpr uint32 ResultOpcode = 2958;
std::vector<Loom::CheckpointDefinition> checkpoints;

Loom::CheckpointDefinition const* FindCheckpoint(uint32 id)
{
    auto const it = std::find_if(checkpoints.begin(), checkpoints.end(),
        [id](Loom::CheckpointDefinition const& checkpoint) { return checkpoint.id == id; });
    return it == checkpoints.end() ? nullptr : &*it;
}

bool FactionAllowed(Player const* player, Loom::CheckpointDefinition const& checkpoint)
{
    if (player->GetTeamId() != TEAM_ALLIANCE && player->GetTeamId() != TEAM_HORDE)
        return false;
    uint8 const faction = player->GetTeamId() == TEAM_ALLIANCE ? 1 : 2;
    if (checkpoint.faction && checkpoint.faction != faction)
        return false;
    return true;
}

uint32 RequiredLevel(Loom::CheckpointDefinition const& checkpoint)
{
    uint32 level = checkpoint.minLevel;
    if (checkpoint.kind == Loom::CheckpointKind::MeetingStone)
    {
        GameObjectTemplate const* stone = sObjectMgr->GetGameObjectTemplate(checkpoint.gameobjectEntry);
        if (!stone || stone->type != GAMEOBJECT_TYPE_MEETINGSTONE)
            return 255;
        level = std::max(level, stone->meetingstone.minLevel);
    }
    return level;
}

bool IsLearned(Player const* player, Loom::CheckpointDefinition const& checkpoint,
    std::unordered_set<uint32> const& stones)
{
    return stones.contains(checkpoint.id);
}

std::unordered_set<uint32> ReadStones(Player const* player)
{
    std::unordered_set<uint32> learned;
    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_SEL_LOOM_CHECKPOINT_DISCOVERY);
    stmt->SetData(0, player->GetGUID().GetCounter());
    if (PreparedQueryResult result = CharacterDatabase.Query(stmt))
    {
        do
        {
            learned.insert(result->Fetch()[0].Get<uint32>());
        } while (result->NextRow());
    }
    return learned;
}

void SendSnapshot(Player* player)
{
    std::unordered_set<uint32> const stones = ReadStones(player);
    std::string body = "1\t2";
    uint32 routeCount = 0;
    uint32 learnedCount = 0;
    for (Loom::CheckpointDefinition const& checkpoint : checkpoints)
    {
        if (!checkpoint.enabled)
            continue;
        ++routeCount;
        bool const learned = IsLearned(player, checkpoint, stones);
        if (learned && FactionAllowed(player, checkpoint))
            ++learnedCount;
        body += "\n" + std::to_string(checkpoint.id) + "\t" +
            std::string("1") + "\t" +
            checkpoint.name + "\t" + std::to_string(RequiredLevel(checkpoint)) + "\t" +
            (FactionAllowed(player, checkpoint) ? "1" : "0") + "\t" +
            (learned ? "1" : "0");
    }
    LOG_INFO("module.loom", "Checkpoint snapshot for {}: {} routes, {} discovered, {} bytes",
        player->GetGUID().GetCounter(), routeCount, learnedCount, body.size());
    Loom::Send(player, SnapshotOpcode, body);
}

bool TerrainAllowed(Loom::CheckpointDefinition const& checkpoint)
{
    if (!checkpoint.destination)
        return false;
    Map* map = sMapMgr->CreateBaseMap(checkpoint.worldMapId);
    if (!map || map->Instanceable())
        return false;
    Loom::CheckpointDestination const& pos = *checkpoint.destination;
    float const ground = map->GetHeight(pos.x, pos.y, pos.z + 5.0f, true);
    return std::isfinite(ground) && ground > INVALID_HEIGHT &&
        std::fabs(pos.z - ground) <= 5.0f;
}

char const* BlockCode(Loom::CheckpointBlock block)
{
    switch (block)
    {
        case Loom::CheckpointBlock::None: return "ok";
        case Loom::CheckpointBlock::InvalidDestination: return "destination";
        case Loom::CheckpointBlock::Dead: return "dead";
        case Loom::CheckpointBlock::InCombat: return "combat";
        case Loom::CheckpointBlock::InInstance: return "instance";
        case Loom::CheckpointBlock::NotLearned: return "unlearned";
        case Loom::CheckpointBlock::RankRequired: return "rank";
        case Loom::CheckpointBlock::WrongFaction: return "faction";
        case Loom::CheckpointBlock::BelowLevel: return "level";
        case Loom::CheckpointBlock::InFlight: return "flight";
    }
    return "error";
}

void SendResult(Player* player, char const* code)
{
    Loom::Send(player, ResultOpcode, code);
}

void HandleTravel(Player* player, std::string const& body)
{
    std::optional<uint32> const id = Loom::ParseCheckpointRequest(body);
    if (!id)
    {
        SendResult(player, "request");
        return;
    }
    Loom::CheckpointDefinition const* checkpoint = FindCheckpoint(*id);
    if (!checkpoint || !checkpoint->enabled || !checkpoint->destination)
    {
        SendResult(player, "destination");
        return;
    }

    std::unordered_set<uint32> const stones = ReadStones(player);
    uint32 const minLevel = RequiredLevel(*checkpoint);
    if (minLevel == 255 || !player->IsInWorld())
    {
        SendResult(player, "destination");
        return;
    }
    Loom::CheckpointBlock const block = Loom::CheckCheckpointUse({
        checkpoint->kind, 2, IsLearned(player, *checkpoint, stones),
        player->IsInCombat(), player->IsAlive(), player->GetMap()->Instanceable(),
        true, FactionAllowed(player, *checkpoint), player->GetLevel() >= minLevel,
        TerrainAllowed(*checkpoint), player->IsInFlight() || player->IsBeingTeleported(),
        player->InBattleground()});
    if (block != Loom::CheckpointBlock::None)
    {
        SendResult(player, BlockCode(block));
        return;
    }

    Loom::CheckpointDestination const& pos = *checkpoint->destination;
    SendResult(player, player->TeleportTo(checkpoint->worldMapId,
        pos.x, pos.y, pos.z, pos.orientation) ? "ok" : "destination");
}

class LoomCheckpointWorld final : public WorldScript
{
public:
    LoomCheckpointWorld() : WorldScript("loom_checkpoint_world", {WORLDHOOK_ON_STARTUP}) { }

    void OnStartup() override
    {
        checkpoints = Loom::LoadCheckpointCatalog();
        LOG_INFO("module.loom", "Loaded {} CoAC checkpoint routes ({} enabled)",
            checkpoints.size(), std::count_if(checkpoints.begin(), checkpoints.end(),
                [](Loom::CheckpointDefinition const& checkpoint) { return checkpoint.enabled; }));
    }
};

class LoomDiscovery final : public PlayerScript
{
public:
    LoomDiscovery() : PlayerScript("loom_checkpoint_proximity", {PLAYERHOOK_ON_UPDATE}) { }
    void OnPlayerUpdate(Player* player, uint32 diff) override
    {
        if (player->loomDiscoveryTimer > diff) { player->loomDiscoveryTimer -= diff; return; }
        player->loomDiscoveryTimer = 1500;
        if (!player->IsInWorld() || !player->IsAlive() || player->IsInFlight() || player->IsBeingTeleported() || player->GetMap()->Instanceable())
            return;
        GameObject* stone = player->FindNearestGameObjectOfType(GAMEOBJECT_TYPE_MEETINGSTONE, 20.0f);
        uint32 const spawn = stone ? stone->GetSpawnId() : 0;
        bool changed = false;
        for (auto const& route : checkpoints)
        {
            if (!route.enabled || player->GetMapId() != route.worldMapId || !FactionAllowed(player, route))
                continue;
            if (!spawn || spawn == player->loomLastStone || route.gameobjectGuid != spawn || route.gameobjectEntry != stone->GetEntry())
                continue;
            if (ReadStones(player).contains(route.id))
                continue;
            auto* stmt = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_CHECKPOINT_DISCOVERY);
            stmt->SetData(0, player->GetGUID().GetCounter());
            stmt->SetData(1, route.id);
            CharacterDatabase.DirectExecute(stmt);
            changed = true;
            ChatHandler(player->GetSession()).PSendSysMessage("Checkpoint discovered: {}.", route.name);
        }
        player->loomLastStone = spawn;
        if (changed)
            SendSnapshot(player);
    }
};

class LoomMeetingStone final : public GameObjectScript
{
public:
    LoomMeetingStone() : GameObjectScript("loom_meeting_stone") { }

    bool OnGossipHello(Player* player, GameObject* stone) override
    {
        if (!player || !stone || stone->GetGoType() != GAMEOBJECT_TYPE_MEETINGSTONE ||
            !stone->IsAtInteractDistance(player, nullptr) || !stone->GetSpawnId())
            return false;

        auto const found = std::find_if(checkpoints.begin(), checkpoints.end(),
            [stone](Loom::CheckpointDefinition const& checkpoint)
            {
                return checkpoint.enabled && checkpoint.kind == Loom::CheckpointKind::MeetingStone &&
                    checkpoint.gameobjectGuid == stone->GetSpawnId() &&
                    checkpoint.gameobjectEntry == stone->GetEntry();
            });
        if (found == checkpoints.end())
            return false;

        CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_CHECKPOINT_DISCOVERY);
        stmt->SetData(0, player->GetGUID().GetCounter());
        stmt->SetData(1, found->id);
        CharacterDatabase.DirectExecute(stmt);
        ChatHandler(player->GetSession()).PSendSysMessage("Checkpoint discovered: {}.", found->name);
        SendSnapshot(player);
        return false; // Do not consume or replace native meeting-stone behavior.
    }
};
}

void AddSC_loom_checkpoints()
{
    Loom::RegisterHandler(SnapshotOpcode, [](Player* player, std::string const& body)
    {
        if (body.empty())
            SendSnapshot(player);
    });
    Loom::RegisterHandler(TravelOpcode, HandleTravel);
    new LoomCheckpointWorld();
    new LoomMeetingStone();
    new LoomDiscovery();
}
