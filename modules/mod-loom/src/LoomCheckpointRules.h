#ifndef MOD_LOOM_CHECKPOINT_RULES_H
#define MOD_LOOM_CHECKPOINT_RULES_H

#include "Define.h"

namespace Loom
{
enum class CheckpointKind : uint8
{
    MeetingStone,
    FlightPath
};

enum class CheckpointBlock : uint8
{
    None,
    InvalidDestination,
    Dead,
    InCombat,
    InInstance,
    NotLearned,
    RankRequired,
    WrongFaction,
    BelowLevel,
    InFlight
};

struct CheckpointUse
{
    CheckpointKind kind;
    uint8 wayfinderRank;
    bool learned;
    bool inCombat;
    bool alive;
    bool inInstance;
    bool destinationVerified;
    bool factionAllowed = true;
    bool levelAllowed = true;
    bool terrainVerified = true;
    bool onTaxi = false;
    bool inBattleground = false;
};

// The runtime adapter must derive every field from CoAC server state; client
// requests may contain only a checkpoint ID.
constexpr CheckpointBlock CheckCheckpointUse(CheckpointUse const& request)
{
    if (!request.destinationVerified || !request.terrainVerified ||
        request.kind != CheckpointKind::MeetingStone)
        return CheckpointBlock::InvalidDestination;
    if (!request.alive)
        return CheckpointBlock::Dead;
    if (request.inCombat)
        return CheckpointBlock::InCombat;
    if (request.inInstance || request.inBattleground)
        return CheckpointBlock::InInstance;
    if (request.onTaxi)
        return CheckpointBlock::InFlight;
    if (!request.factionAllowed)
        return CheckpointBlock::WrongFaction;
    if (!request.levelAllowed)
        return CheckpointBlock::BelowLevel;
    if (!request.learned)
        return CheckpointBlock::NotLearned;

    return CheckpointBlock::None;
}
}

#endif
