#include "LoomCheckpointRules.h"

#include <gtest/gtest.h>

namespace
{
Loom::CheckpointUse Stone(uint8 rank = 1)
{
    return {Loom::CheckpointKind::MeetingStone, rank, true, false, true, false, true};
}
}

TEST(LoomCheckpointRules, LearnedStoneIsUniversal)
{
    EXPECT_EQ(Loom::CheckCheckpointUse(Stone(0)), Loom::CheckpointBlock::None);
    EXPECT_EQ(Loom::CheckCheckpointUse(Stone(1)), Loom::CheckpointBlock::None);
}

TEST(LoomCheckpointRules, FlightPathsAreNotLoomDestinations)
{
    Loom::CheckpointUse request = Stone(0);
    request.kind = Loom::CheckpointKind::FlightPath;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InvalidDestination);
    request.wayfinderRank = 2;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InvalidDestination);
}

TEST(LoomCheckpointRules, UnknownDestinationNeverBecomesTravelable)
{
    Loom::CheckpointUse request = Stone();
    request.learned = false;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::NotLearned);
    request.wayfinderRank = 2;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::NotLearned);
}

TEST(LoomCheckpointRules, UnsafeTravelStatesAreDenied)
{
    Loom::CheckpointUse request = Stone();
    request.inCombat = true;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InCombat);
    request.inCombat = false;
    request.alive = false;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::Dead);
    request.alive = true;
    request.inInstance = true;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InInstance);
    request.inInstance = false;
    request.destinationVerified = false;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InvalidDestination);
}

TEST(LoomCheckpointRules, UnknownCheckpointKindIsDenied)
{
    Loom::CheckpointUse request = Stone(2);
    request.kind = static_cast<Loom::CheckpointKind>(255);
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InvalidDestination);
}

TEST(LoomCheckpointRules, ServerSideFactionLevelAndTerrainMustPass)
{
    Loom::CheckpointUse request = Stone(2);
    request.factionAllowed = false;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::WrongFaction);
    request.factionAllowed = true;
    request.levelAllowed = false;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::BelowLevel);
    request.levelAllowed = true;
    request.terrainVerified = false;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InvalidDestination);
    request.terrainVerified = true;
    request.onTaxi = true;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InFlight);
    request.onTaxi = false;
    request.inBattleground = true;
    EXPECT_EQ(Loom::CheckCheckpointUse(request), Loom::CheckpointBlock::InInstance);
}
