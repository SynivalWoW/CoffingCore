// Standalone harness: compiles without gtest or the game libraries.
// g++ -std=c++20 -I src/server/game/Spells tests/standalone_board_power.cpp \
//     src/LoomSecondaryBoardGraph.cpp -o /tmp/loom_board_power
#include "../src/LoomSecondaryBoardGraph.h"
#include "SecondaryPowerRules.h"

#include <cassert>
#include <cstdio>
#include <set>

using namespace Loom::SecondaryBoard;
using namespace Loom::SecondaryPower;
using Loom::SecondaryCatalog::Entry;

static Entry MakeEntry(unsigned id, std::array<unsigned, 3> parents = {})
{
    Entry e{};
    e.ClassId = 8;
    e.EntryId = id;
    e.TabId = 87;
    e.RankSpells = {10000 + id};
    e.RequiredEntryIds = parents;
    return e;
}

int main()
{
    EntryMap entries;
    for (auto e : {MakeEntry(1), MakeEntry(2, {1}), MakeEntry(3, {2}), MakeEntry(4, {1, 3}), MakeEntry(7, {8}), MakeEntry(8, {7})})
        entries[{e.ClassId, e.EntryId}] = e;
    auto layout = BuildLayout(entries, 8);
    assert(layout.at({8, 1}).Depth == 0);
    assert(layout.at({8, 2}).Depth == 1);
    assert(layout.at({8, 3}).Depth == 2);
    assert(layout.at({8, 4}).Depth == 3);
    assert(layout.at({8, 8}).Depth == 0); // cycle terminates; 7 is visited first
    assert(layout.at({8, 7}).Depth == 1);
    std::set<unsigned> rows;
    for (auto const& [key, placed] : layout) assert(rows.insert(placed.Row).second);

    Snapshot snapshot;
    snapshot.Revision = 5;
    snapshot.Secondary = 8;
    snapshot.Source = 8;
    snapshot.Spec = 86;
    snapshot.SpecRevision = 9;
    snapshot.Balance = 1200;
    Node row;
    row.Entry = 2;
    row.Lane = 1;
    row.Branch = 86;
    row.Parents = {1, 0, 0};
    row.X = 1;
    row.Y = 3;
    row.Rank = 1;
    row.MaxRank = 3;
    row.Cost = 150;
    row.State = "ready";
    row.Name = "Fire\tBall";
    row.Description = "A line\nbreak";
    row.Icon = "Spell_Fire_FlameBolt";
    snapshot.Rows.push_back(row);
    std::string body = Encode(snapshot, 77);
    assert(body.substr(0, body.find('\n')) == "1\t5\t8\t8\t86\t9\t1200\t1\t77");
    assert(body.substr(body.find('\n') + 1) ==
        "2\t1\t86\t1\t0\t0\t1\t3\t1\t3\t150\tready\tFire Ball\tA line break\tSpell_Fire_FlameBolt");
    assert(Fits(snapshot, 77));
    assert(ClampText(std::string("ab\xC3\xA9" "cd"), 3) == "ab");

    Pools pools{10000, 10000, 1000, 1000, 1000, 1000, 1000};
    // One rune: 8% base mana, 166 rage tenths (1000/6), 15 energy.
    assert(FromRunes(POWER_MANA, 1, pools) == 800);
    assert(FromRunes(POWER_RAGE, 1, pools) == 166);
    assert(FromRunes(POWER_ENERGY, 2, pools) == 30);
    assert(FromRunes(POWER_HEALTH, 1, pools) == -1);
    // Native rage is stored in tenths: 166 is one rune, so 200 rage tenths
    // converts to (200 * 800 + 83) / 166 = 964 mana.
    assert(Convert(POWER_RAGE, 200, POWER_MANA, pools) == 964);
    assert(Convert(POWER_ENERGY, 15, POWER_MANA, pools) == 800);
    // Flat mana 500 is 5% of base mana = 0.625 rune = 104 rage tenths.
    assert(Convert(POWER_MANA, 500, POWER_MANA, pools) == 500);
    assert(Convert(POWER_MANA, 500, POWER_RAGE, pools) == 104);
    // A single point never rounds to zero and health never converts.
    assert(Convert(POWER_ENERGY, 1, POWER_MANA, pools) == 53);
    assert(Convert(POWER_HEALTH, 10, POWER_MANA, pools) == 10);
    assert(Convert(POWER_MANA, 100, POWER_HEALTH, pools) == -1);
    std::printf("standalone board/power assertions passed\n");
    return 0;
}
