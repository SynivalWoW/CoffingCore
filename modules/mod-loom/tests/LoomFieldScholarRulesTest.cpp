#include "LoomFieldScholarRules.h"
#include "gtest/gtest.h"

TEST(LoomFieldScholarRules, BoostsNormalObjectiveExperienceByRankWithoutCreatingBaseExperience)
{
    EXPECT_EQ(Loom::FieldScholarObjectiveXP(1000, 0), 1000u);
    EXPECT_EQ(Loom::FieldScholarObjectiveXP(1000, 7), 1070u);
    EXPECT_EQ(Loom::FieldScholarObjectiveXP(1000, 20), 1200u);
    EXPECT_EQ(Loom::FieldScholarObjectiveXP(1000, 21), 1200u);
    EXPECT_EQ(Loom::FieldScholarObjectiveXP(0, 20), 0u);
    EXPECT_EQ(Loom::FieldScholarObjectiveXP(19, 20), 22u);
    EXPECT_EQ(Loom::FieldScholarObjectiveXP(std::numeric_limits<std::uint32_t>::max(), 20),
        std::numeric_limits<std::uint32_t>::max());
}

TEST(LoomFieldScholarRules, CapstoneUsesUnboostedEligibleExperienceOnlyAtMaxRank)
{
    EXPECT_EQ(Loom::FieldScholarCappedCredit(1000, 0), 0u);
    EXPECT_EQ(Loom::FieldScholarCappedCredit(1000, 19), 0u);
    EXPECT_EQ(Loom::FieldScholarCappedCredit(1000, 20), 1000u);
    EXPECT_EQ(Loom::FieldScholarCappedCredit(1000, 21), 0u);
    EXPECT_EQ(Loom::FieldScholarCappedCredit(0, 20), 0u);
}
