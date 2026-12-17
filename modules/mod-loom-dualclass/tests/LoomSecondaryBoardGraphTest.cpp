#include "../src/LoomSecondaryBoardGraph.h"

#include <gtest/gtest.h>

using namespace Loom::SecondaryBoard;
using Loom::SecondaryCatalog::Entry;

namespace
{
Entry MakeEntry(U32 id, std::array<U32, 3> parents = {}, U32 spec = 0)
{
    Entry entry{};
    entry.ClassId = 8;
    entry.EntryId = id;
    entry.TabId = 87;
    entry.SpecId = spec;
    entry.RequiredLevel = 10;
    entry.RequiredEntryIds = parents;
    entry.RankSpells = {10000 + id};
    entry.AECost = 1;
    return entry;
}

EntryMap Catalog()
{
    EntryMap entries;
    auto add = [&](Entry entry) { entries[{entry.ClassId, entry.EntryId}] = entry; };
    add(MakeEntry(1));
    add(MakeEntry(2, {1}));
    add(MakeEntry(3, {2}));
    add(MakeEntry(4, {1, 3}));
    add(MakeEntry(5, {}, 86));
    add(MakeEntry(6, {5}, 86));
    add(MakeEntry(7, {8})); // cycle: 7 -> 8 -> 7
    add(MakeEntry(8, {7}));
    return entries;
}
}

TEST(LoomSecondaryBoardGraph, DepthRowAndLane)
{
    auto const layout = BuildLayout(Catalog(), 8);
    EXPECT_EQ(layout.at({8, 1}).Depth, 0u);
    EXPECT_EQ(layout.at({8, 2}).Depth, 1u);
    EXPECT_EQ(layout.at({8, 3}).Depth, 2u);
    EXPECT_EQ(layout.at({8, 4}).Depth, 3u);
    EXPECT_EQ(layout.at({8, 6}).Depth, 1u);
    // A cycle must terminate; the lower id is visited first, so 8 gets depth 0
    // and 7 gets one step. No node may recurse forever.
    EXPECT_EQ(layout.at({8, 8}).Depth, 0u);
    EXPECT_EQ(layout.at({8, 7}).Depth, 1u);
    // Rows are unique and shallow rows sort first.
    std::set<U32> rows;
    for (auto const& [key, placed] : layout)
        EXPECT_TRUE(rows.insert(placed.Row).second);
    EXPECT_LT(layout.at({8, 1}).Row, layout.at({8, 4}).Row);
}

TEST(LoomSecondaryBoardGraph, EncodeShapeAndClamp)
{
    Snapshot snapshot;
    snapshot.Revision = 5;
    snapshot.Secondary = 8;
    snapshot.Source = 8;
    snapshot.Spec = 86;
    snapshot.SpecRevision = 9;
    snapshot.Balance = 1200;
    Node node;
    node.Entry = 2;
    node.Lane = 1;
    node.Branch = 86;
    node.Parents = {1, 0, 0};
    node.X = 1;
    node.Y = 3;
    node.Rank = 1;
    node.MaxRank = 3;
    node.Cost = 150;
    node.State = "ready";
    node.Name = "Fire\tBall";
    node.Description = "A line\nbreak";
    node.Icon = "Spell_Fire_FlameBolt";
    snapshot.Rows.push_back(node);
    std::string const body = Encode(snapshot, 77);
    auto const head = body.substr(0, body.find('\n'));
    EXPECT_EQ(head, "1\t5\t8\t8\t86\t9\t1200\t1\t77");
    auto const row = body.substr(body.find('\n') + 1);
    EXPECT_EQ(row, "2\t1\t86\t1\t0\t0\t1\t3\t1\t3\t150\tready\tFire Ball\tA line break\tSpell_Fire_FlameBolt");
    EXPECT_TRUE(Fits(snapshot, 77));

    snapshot.Balance = 4294967296ull;
    EXPECT_EQ(Encode(snapshot, 77).substr(0, Encode(snapshot, 77).find('\n')),
        "1\t5\t8\t8\t86\t9\t4294967296\t1\t77");
}

TEST(LoomSecondaryBoardGraph, ClampKeepsUtf8)
{
    // 0xC3 0xA9 is e-acute; cutting at three bytes must drop the whole letter.
    EXPECT_EQ(ClampText(std::string("ab\xC3\xA9" "cd"), 3), "ab");
    EXPECT_EQ(ClampText("abcd", 3), "abc");
}
