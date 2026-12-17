#include "../src/LoomConstellationPolicy.h"
#include "../src/LoomConstellationWire.h"

#include <gtest/gtest.h>

#include <array>
#include <cstdint>
#include <set>

using namespace Loom::Constellation;
namespace ConstellationWire = Loom::ConstellationWire;

namespace
{
Ledger With(Node const& node)
{
    return {{0, node.Source, node.Entry, node.Rank, node.Spell, 0, 0, {}}};
}
}

TEST(LoomConstellation, ManifestShape)
{
    EXPECT_EQ(NodeCount, 330u);
    std::set<U32> ids;
    std::set<U64> tuples;
    std::array<unsigned, 3> central{};
    for (Node const& node : Nodes)
    {
        EXPECT_TRUE(ids.insert(node.Id).second);
        EXPECT_TRUE(tuples.insert((U64(node.Source) << 32) ^ (U64(node.Entry) << 8) ^ node.Rank).second);
        EXPECT_TRUE(node.Source != 10 && node.Rank == 1 && node.Spell && node.Cost);
        if (node.Hub == 0)
        {
            ++central[node.Lane];
            EXPECT_EQ(node.RequiredLevel, 21u + node.Tier);
        }
        else
            EXPECT_EQ(node.RequiredLevel, node.Tier + 1);
        if (node.Parent)
        {
            Node const* parent = Find(node.Parent);
            ASSERT_TRUE(parent);
            EXPECT_EQ(parent->Hub, node.Hub);
            EXPECT_EQ(parent->Lane, node.Lane);
            EXPECT_EQ(parent->Tier + 1, node.Tier);
        }
        else
            EXPECT_EQ(node.Tier, 0u);
    }
    EXPECT_EQ(central, (std::array<unsigned, 3>{10, 10, 10}));
    Node const& first = *Find(40001);
    EXPECT_EQ(FindByTuple(first.Source, first.Entry, first.Rank), &first);
    EXPECT_EQ(Find(40001), &first);
    EXPECT_FALSE(Find(999999));
}

TEST(LoomConstellation, LevelCurveAndState)
{
    EXPECT_EQ(HeroLevel(0), 1u);
    EXPECT_EQ(HeroLevel(999), 1u);
    EXPECT_EQ(HeroLevel(1000), 2u);
    EXPECT_EQ(HeroLevel(232000), 30u);
    EXPECT_EQ(HeroLevel(~std::uint64_t{}), 30u);

    Node const& root = *Find(40001);
    EXPECT_EQ(NodeState(root, {}, 20, 10000, true, true), "level");
    EXPECT_EQ(NodeState(root, {}, 21, 0, true, true), "funds");
    EXPECT_EQ(NodeState(root, {}, 21, root.Cost, true, false), "blocked");
    EXPECT_EQ(NodeState(root, {}, 21, root.Cost, false, true), "locked");
    EXPECT_EQ(NodeState(root, {}, 21, root.Cost, true, true), "ready");
    EXPECT_EQ(NodeState(root, With(root), 21, 0, true, true), "owned");

    Node const& child = *Find(40002);
    EXPECT_EQ(NodeState(child, {}, 22, 10000, true, true), "requirements");
    EXPECT_EQ(NodeState(child, With(root), 22, 10000, true, true), "ready");
    EXPECT_TRUE(IsManifestRank(root.Source, root.Entry, root.Rank, root.Spell));
    EXPECT_FALSE(IsManifestRank(root.Source, root.Entry, root.Rank, root.Spell + 1));
}

TEST(LoomConstellation, RankKeyConflictIsLocked)
{
    Node const& root = *Find(40001);
    Ledger conflict{{0, root.Source, root.Entry, root.Rank, root.Spell + 1, 0, 0, {}}};
    EXPECT_TRUE(HasRankConflict(conflict, root.Source, root.Entry, root.Rank, root.Spell));
    EXPECT_FALSE(HasRankConflict(conflict, root.Source, root.Entry, root.Rank, root.Spell + 1));
    EXPECT_EQ(NodeState(root, conflict, 30, 100000, true, true), "locked");
    EXPECT_EQ(NodeState(root, With(root), 30, 100000, true, true), "owned");
}

TEST(LoomConstellation, SnapshotFitsOneMessage)
{
    ConstellationWire::State state;
    state.CatalogHash = CatalogHash;
    state.Revision = 7;
    state.HeroLevel = 30;
    state.Xp = 232000;
    state.Threads = 23200;
    for (Node const& node : Nodes)
        state.Rows.push_back({node.Id, 0, "ready", node.Cost});
    std::string const body = ConstellationWire::Encode(state, 99);
    EXPECT_TRUE(ConstellationWire::Fits(state, 99));
    EXPECT_LT(body.size(), ConstellationWire::MaximumBody);
    EXPECT_EQ(body.substr(0, body.find('\n')),
        "1\t" + std::to_string(CatalogHash) + "\t7\t30\t232000\t23200\t330\t99");
}
