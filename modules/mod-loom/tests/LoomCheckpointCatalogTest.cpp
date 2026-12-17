#include "LoomCheckpointCatalog.h"

#include <gtest/gtest.h>

#include <array>
#include <limits>

namespace
{
Loom::CheckpointDefinition Stone(uint32 id, uint32 spawn)
{
    return {id, "Stone", Loom::CheckpointKind::MeetingStone, 0, 1, 0,
        Loom::CheckpointDestination{10, 20, 30, 0}, 179595, spawn, 0, false};
}
}

TEST(LoomCheckpointCatalog, EnabledCheckpointRequiresFiniteDestination)
{
    Loom::CheckpointDefinition candidate = Stone(10006, 2);
    candidate.enabled = true;
    candidate.destination.reset();
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::MissingDestination);
    candidate.destination = Loom::CheckpointDestination{-8840.56f, 489.70f,
        std::numeric_limits<float>::quiet_NaN(), 0.0f};
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::InvalidDestination);
}

TEST(LoomCheckpointCatalog, SourceIdentityMustMatchKind)
{
    Loom::CheckpointDefinition candidate = Stone(10006, 2);
    candidate.gameobjectEntry = 0;
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::InvalidSource);
    candidate = Stone(10006, 0);
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::InvalidSource);
    candidate.kind = Loom::CheckpointKind::MeetingStone;
    candidate.gameobjectEntry = 179595;
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::InvalidSource);
    candidate.gameobjectGuid = 26635;
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::None);
}

TEST(LoomCheckpointCatalog, DuplicateIdsAndSourcesAreRejected)
{
    std::array<Loom::CheckpointDefinition, 2> candidates = {Stone(10006, 2), Stone(10006, 4)};
    EXPECT_EQ(Loom::ValidateCheckpointCatalog(candidates), Loom::CheckpointCatalogError::DuplicateId);
    candidates[1] = Stone(10007, 2);
    EXPECT_EQ(Loom::ValidateCheckpointCatalog(candidates), Loom::CheckpointCatalogError::DuplicateSource);
    candidates[1] = Stone(10007, 4);
    EXPECT_EQ(Loom::ValidateCheckpointCatalog(candidates), Loom::CheckpointCatalogError::None);
}

TEST(LoomCheckpointCatalog, RejectsInvalidLevelAndFaction)
{
    Loom::CheckpointDefinition candidate = Stone(10006, 2);
    candidate.minLevel = 0;
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::InvalidLevel);
    candidate.minLevel = 1;
    candidate.faction = 3;
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::InvalidFaction);
}

TEST(LoomCheckpointCatalog, ExcludesNonStoneDestinations)
{
    auto candidate = Stone(10006, 2);
    candidate.kind = Loom::CheckpointKind::FlightPath;
    EXPECT_EQ(Loom::ValidateCheckpointDefinition(candidate), Loom::CheckpointCatalogError::InvalidKind);
    EXPECT_FALSE(Loom::IsEbonholdStoneId(10045));
    EXPECT_FALSE(Loom::IsEbonholdStoneId(10100));
}

TEST(LoomCheckpointCatalog, StoneMustMatchExactSpawnAndArriveNearby)
{
    Loom::CheckpointDefinition candidate = Stone(10008, 0);
    candidate.kind = Loom::CheckpointKind::MeetingStone;
    candidate.gameobjectEntry = 179595;
    candidate.gameobjectGuid = 26635;
    candidate.destination = Loom::CheckpointDestination{-8812.5f, 798.038f, 98.267f, 0.0f};
    Loom::CheckpointSource reference{Loom::CheckpointKind::MeetingStone, 26635, 179595, 0,
        -8810.5f, 798.038f, 98.267f};
    EXPECT_TRUE(Loom::MatchesCheckpointSource(candidate, reference));
    reference.id = 26636;
    EXPECT_FALSE(Loom::MatchesCheckpointSource(candidate, reference));
    reference.id = 26635;
    candidate.destination->x += 30.0f;
    EXPECT_FALSE(Loom::MatchesCheckpointSource(candidate, reference));
}
