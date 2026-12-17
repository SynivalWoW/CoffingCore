#include "LoomDualClassRules.h"
#include "gtest/gtest.h"

using namespace Loom::DualClass;

TEST(LoomDualClassRules, ParsesCanonicalRevisionAndSelection)
{
    auto const highestClass = ParseSelectionRequest("42\t32");
    ASSERT_TRUE(highestClass);
    EXPECT_EQ(highestClass->expectedRevision, 42u);
    EXPECT_EQ(highestClass->secondaryClass, 32u);

    auto const clear = ParseSelectionRequest("43\t0");
    ASSERT_TRUE(clear);
    EXPECT_EQ(clear->secondaryClass, 0u);

    auto const initial = ParseSelectionRequest("0\t10");
    ASSERT_TRUE(initial);
    EXPECT_EQ(initial->secondaryClass, 10u);
}

TEST(LoomDualClassRules, RejectsOverflowAndNoncanonicalRequests)
{
    for (std::string_view request : {"", "1", "1\t", "\t1", "1\t33", "1\t256", "1\t-1", "1\t+1",
             "1\t1\t1", "01\t1", "1\t01", "1\t 1", "1\t1\n", "4294967296\t1"})
        EXPECT_FALSE(ParseSelectionRequest(request)) << request;
}

TEST(LoomDualClassRules, SelectionNeverReplacesOrDuplicatesTheNativeClass)
{
    EXPECT_TRUE(IsValidPair(8, 0));
    EXPECT_TRUE(IsValidPair(8, 10));
    EXPECT_TRUE(IsValidPair(32, 8));
    EXPECT_FALSE(IsValidPair(8, 8));
    EXPECT_FALSE(IsValidPair(0, 8));
    EXPECT_FALSE(IsValidPair(33, 8));
    EXPECT_FALSE(IsValidPair(8, 33));
    EXPECT_EQ(ActiveSecondaryClass(8, {8, 10, 1}), 10u);
    EXPECT_EQ(ActiveSecondaryClass(8, {10, 32, 1}), 0u);
    EXPECT_EQ(ActiveSecondaryClass(8, {8, 8, 1}), 0u);
}

TEST(LoomDualClassRules, SwitchPolicyRejectsStaleBlockedAndUnsupportedRequests)
{
    Selection const stored{8, 10, 7};
    EXPECT_EQ(CheckSelectionChange(stored, {6, 32}, 8, true, true), ChangeResult::Stale);
    EXPECT_EQ(CheckSelectionChange(stored, {7, 32}, 8, false, true), ChangeResult::Blocked);
    EXPECT_EQ(CheckSelectionChange(stored, {7, 32}, 8, true, false), ChangeResult::Class);
    EXPECT_EQ(CheckSelectionChange(stored, {7, 8}, 8, true, true), ChangeResult::Class);
    EXPECT_EQ(CheckSelectionChange(stored, {7, 10}, 8, true, true), ChangeResult::Unchanged);
    EXPECT_EQ(CheckSelectionChange(stored, {7, 32}, 8, true, true), ChangeResult::Ok);
    EXPECT_EQ(CheckSelectionChange(stored, {7, 0}, 8, true, true), ChangeResult::Ok);
    EXPECT_EQ(CheckSelectionChange(stored, {7, 10}, 6, true, true), ChangeResult::Ok);
    constexpr auto maxRevision = std::numeric_limits<std::uint32_t>::max();
    EXPECT_EQ(CheckSelectionChange({8, 0, maxRevision}, {maxRevision, 32}, 8, true, true),
        ChangeResult::Unavailable);
}

TEST(LoomDualClassRules, SecondaryEligibilityFollowsActiveClassAndSpec)
{
    EXPECT_TRUE(SecondaryGrantEligible(17, 17, 0, 0));
    EXPECT_TRUE(SecondaryGrantEligible(17, 17, 120, 120));
    EXPECT_FALSE(SecondaryGrantEligible(17, 17, 121, 120));
    EXPECT_FALSE(SecondaryGrantEligible(1, 17, 120, 120));
    EXPECT_FALSE(SecondaryGrantEligible(0, 0, 0, 0));
}
