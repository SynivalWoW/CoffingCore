#include "LoomParagonGraph.h"

#include <gtest/gtest.h>

#include <limits>
#include <unordered_set>

namespace
{
using namespace Loom::Paragon;

TEST(LoomParagonGraph, EveryPlayableClassHasTheExactBoardCount)
{
    for (unsigned classId = 1; classId <= 32; ++classId)
    {
        ASSERT_TRUE(SupportedClass(classId));
        unsigned roots = 0;
        unsigned oaths = 0;
        std::unordered_set<std::string> labels;
        for (Node const& node : Nodes)
        {
            if (!AvailableForClass(node, classId))
                continue;
            if (node.tree == Tree::Paragon && !node.parent)
            {
                ++roots;
                EXPECT_TRUE(labels.insert(Name(classId, node)).second);
            }
            if (IsOath(node))
                ++oaths;
        }
        EXPECT_EQ(roots, classId == 11 ? 4 : 3);
        EXPECT_EQ(oaths, 3u);
    }
    EXPECT_FALSE(SupportedClass(0));
    EXPECT_FALSE(SupportedClass(33));
}

TEST(LoomParagonGraph, RequiresFullParentRanksAndValidLevelAndFunds)
{
    Ranks ranks{};
    Node const& root = *FindNode(1);
    Node const& capstone = *FindNode(4);
    EXPECT_EQ(Availability(root, ranks, 0, 9, 50), "level");
    EXPECT_EQ(Availability(root, ranks, 0, 10, 49), "funds");
    EXPECT_EQ(Availability(root, ranks, 0, 10, 50), "ready");
    ranks[1] = 1;
    ranks[3] = 2;
    EXPECT_EQ(Availability(root, ranks, 0, 10, 50), "capped");
    EXPECT_EQ(Availability(capstone, ranks, 0, 15, 240), "prerequisite");
    ranks[3] = 3;
    EXPECT_EQ(Availability(capstone, ranks, 0, 15, 240), "ready");
    EXPECT_TRUE(ValidRanks(1, ranks));
    ranks[25] = 1;
    EXPECT_FALSE(ValidRanks(1, ranks));
    EXPECT_TRUE(ValidRanks(11, ranks));
}

TEST(LoomParagonGraph, AscendanceIsExclusiveWithoutLockingOtherBoards)
{
    Ranks ranks{};
    ranks[1] = 1;
    ranks[5] = 1;
    ranks[11] = 1;
    EXPECT_EQ(ActiveBranch(ranks), 1u);
    EXPECT_EQ(Availability(*FindNode(15), ranks, ActiveBranch(ranks), 25, 500), "branch");
    EXPECT_EQ(Availability(*FindNode(7), ranks, ActiveBranch(ranks), 25, 500), "ready");
    EXPECT_TRUE(ValidRanks(1, ranks));
    ranks[15] = 1;
    EXPECT_FALSE(ValidRanks(1, ranks));
}

TEST(LoomParagonGraph, ReceiptsUseStableAlphabeticClassAndRankSlots)
{
    EXPECT_EQ(Purpose(1, *FindNode(3), 1), "loomtree.aa.ac.a");
    EXPECT_EQ(Purpose(32, *FindNode(3), 2), "loomtree.bf.ac.b");
    EXPECT_EQ(Purpose(11, *FindNode(28), 1), "loomtree.ak.bb.a");
    EXPECT_EQ(Purpose(1, *FindNode(11), 1), "loomtree.aa.root.a");
    EXPECT_EQ(Purpose(1, *FindNode(15), 1), "loomtree.aa.root.b");
}

TEST(LoomParagonGraph, PurchaseRequestRejectsInvalidWireFields)
{
    auto const request = ParseBuy("buy\t3204\t0\t0123456789abcdef0123456789abcdef");
    ASSERT_TRUE(request);
    EXPECT_EQ(request->id, 3204u);
    EXPECT_EQ(request->expectedRank, 0u);
    EXPECT_FALSE(ParseBuy("buy\t03204\t0\t0123456789abcdef0123456789abcdef"));
    EXPECT_FALSE(ParseBuy("buy\t3204\t-1\t0123456789abcdef0123456789abcdef"));
    EXPECT_FALSE(ParseBuy("buy\t3204\t0\t0123456789ABCDEF0123456789abcdef"));
    EXPECT_FALSE(ParseBuy("buy\t3204\t0\t0123456789abcdef0123456789abcdef\tnil"));
}

TEST(LoomParagonGraph, BasisPointScalingDoesNotEraseOnePointHitsOrOverflow)
{
    constexpr auto limit = std::numeric_limits<std::uint32_t>::max();
    EXPECT_EQ(Scale(1, 100, limit, true), 1u);
    EXPECT_EQ(Scale(400, 250, limit), 410u);
    EXPECT_EQ(Scale(400, 250, limit, true), 390u);
    EXPECT_EQ(Scale(limit - 1, 250, limit), limit);
}
}
