#include "LoomSecondaryProgressRules.h"

#include <gtest/gtest.h>

#include <limits>
#include <map>
#include <optional>

namespace
{
using namespace Loom::SecondaryProgress;

std::uint64_t NextXp(std::map<std::uint8_t, std::uint64_t> const& table, std::uint8_t level)
{
    auto const found = table.find(level);
    return found == table.end() ? 0 : found->second;
}
}

TEST(LoomSecondaryProgressTest, SnapshotOpcodeIs2968)
{
    EXPECT_EQ(SnapshotOpcode, 2968u);
}

TEST(LoomSecondaryProgressTest, SnapshotBodyCarriesTrack)
{
    Snapshot const snapshot{6, 63, 1234, 5678, 80};
    EXPECT_EQ(SnapshotBody(snapshot), "1\t6\t63\t1234\t5678\t80");
}

TEST(LoomSecondaryProgressTest, SnapshotBodyMissingTrackIsZero)
{
    EXPECT_EQ(SnapshotBody(std::nullopt), "0");
}

TEST(LoomSecondaryProgressTest, AwardRollsLevelsAndCarriesRemainder)
{
    std::map<std::uint8_t, std::uint64_t> const table{{1, 400}, {2, 900}, {3, 1500}};

    AdvanceResult const oneLevel = Advance(1, 0, 1000, 80,
        [&table](std::uint8_t level) { return NextXp(table, level); });
    EXPECT_EQ(oneLevel.level, 2);
    EXPECT_EQ(oneLevel.xp, 600u);
    EXPECT_TRUE(oneLevel.leveled);
    EXPECT_FALSE(oneLevel.atMax);

    AdvanceResult const severalLevels = Advance(1, 0, 3000, 80,
        [&table](std::uint8_t level) { return NextXp(table, level); });
    EXPECT_EQ(severalLevels.level, 4);
    EXPECT_EQ(severalLevels.xp, 200u);
    EXPECT_TRUE(severalLevels.leveled);
    EXPECT_FALSE(severalLevels.atMax);
}

TEST(LoomSecondaryProgressTest, AwardStopsAtMaxAndClearsXp)
{
    AdvanceResult const result = Advance(80, 123, 1000, 80,
        [](std::uint8_t) { return std::uint64_t(0); });
    EXPECT_EQ(result.level, 80);
    EXPECT_EQ(result.xp, 0u);
    EXPECT_FALSE(result.leveled);
    EXPECT_TRUE(result.atMax);
}

TEST(LoomSecondaryProgressTest, AwardReachingMaxClearsXp)
{
    AdvanceResult const result = Advance(79, 0, 1000, 80,
        [](std::uint8_t level) { return level == 79 ? std::uint64_t(500) : std::uint64_t(0); });
    EXPECT_EQ(result.level, 80);
    EXPECT_EQ(result.xp, 0u);
    EXPECT_TRUE(result.leveled);
    EXPECT_TRUE(result.atMax);
}

TEST(LoomSecondaryProgressTest, AwardSaturatesWithoutWrap)
{
    AdvanceResult const result = Advance(1, 0, std::numeric_limits<std::uint64_t>::max(), 80,
        [](std::uint8_t level) { return level == 1 ? std::uint64_t(1000) : std::uint64_t(0); });
    EXPECT_EQ(result.level, 2);
    EXPECT_EQ(result.xp, std::numeric_limits<std::uint64_t>::max() - 1000);
    EXPECT_TRUE(result.leveled);
    EXPECT_FALSE(result.atMax);
}

TEST(LoomSecondaryProgressTest, PersistThrottle)
{
    EXPECT_TRUE(PersistDue(true, 100, 100));
    EXPECT_TRUE(PersistDue(false, 100, 0));
    EXPECT_FALSE(PersistDue(false, 5000, 1));
    EXPECT_TRUE(PersistDue(false, 5001, 1));
}

TEST(LoomSecondaryProgressTest, SendThrottle)
{
    EXPECT_TRUE(SendDue(true, 100, 100));
    EXPECT_TRUE(SendDue(false, 100, 0));
    EXPECT_FALSE(SendDue(false, 500, 1));
    EXPECT_TRUE(SendDue(false, 501, 1));
}

TEST(LoomSecondaryProgressTest, AwardPathPersistsAndSendsOnLevel)
{
    std::map<std::uint8_t, std::uint64_t> const table{{1, 400}};
    AwardPlan const plan = PlanAward(1, 100, 500, 80, 1000, 900, 999,
        [&table](std::uint8_t level) { return NextXp(table, level); });

    EXPECT_TRUE(plan.leveled);
    EXPECT_FALSE(plan.atMax);
    EXPECT_TRUE(plan.persist);
    EXPECT_TRUE(plan.send);

    Snapshot const snapshot{6, plan.level, plan.xp, 0, 80};
    EXPECT_EQ(SnapshotBody(snapshot), "1\t6\t2\t200\t0\t80");
}

TEST(LoomSecondaryProgressTest, AwardPathThrottlesWithoutLevel)
{
    std::map<std::uint8_t, std::uint64_t> const table{{1, 400}};
    AwardPlan const plan = PlanAward(1, 0, 100, 80, 1000, 900, 900,
        [&table](std::uint8_t level) { return NextXp(table, level); });

    EXPECT_FALSE(plan.leveled);
    EXPECT_FALSE(plan.atMax);
    EXPECT_FALSE(plan.persist);
    EXPECT_FALSE(plan.send);
    EXPECT_TRUE(PersistDue(false, 6000, 900));
    EXPECT_TRUE(SendDue(false, 1400, 900));
}

TEST(LoomSecondaryProgressTest, AwardPathAtMaxDoesNothing)
{
    AwardPlan const plan = PlanAward(80, 123, 1000, 80, 1000, 900, 999,
        [](std::uint8_t) { return std::uint64_t(0); });

    EXPECT_EQ(plan.level, 80);
    EXPECT_EQ(plan.xp, 0u);
    EXPECT_FALSE(plan.leveled);
    EXPECT_TRUE(plan.atMax);
    EXPECT_FALSE(plan.persist);
    EXPECT_FALSE(plan.send);
}

TEST(LoomSecondaryProgressTest, AwardPathReachingMaxPersistsAndSends)
{
    AwardPlan const plan = PlanAward(79, 0, 1000, 80, 1000, 900, 999,
        [](std::uint8_t level) { return level == 79 ? std::uint64_t(500) : std::uint64_t(0); });

    EXPECT_EQ(plan.level, 80);
    EXPECT_EQ(plan.xp, 0u);
    EXPECT_TRUE(plan.leveled);
    EXPECT_TRUE(plan.atMax);
    EXPECT_TRUE(plan.persist);
    EXPECT_TRUE(plan.send);
}
