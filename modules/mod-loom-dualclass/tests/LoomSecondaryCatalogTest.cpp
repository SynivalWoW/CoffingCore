#ifdef LOOM_SECONDARY_CATALOG_STANDALONE
#include <cstdio>
#include <cstdlib>
#define ASSERT_TRUE(condition) do { if (!(condition)) { std::fprintf(stderr, "Failed: %s\n", #condition); std::abort(); } } while (false)
#else
#include "gtest/gtest.h"
#endif
#include "../src/LoomSecondaryCatalog.h"

using namespace Loom::SecondaryCatalog;

namespace
{
Entry MakeEntry(U32 owner, U32 id, U32 tab = 87)
{
    Entry entry{};
    entry.ClassId = owner;
    entry.EntryId = id;
    entry.TabId = tab;
    entry.RankSpells[0] = 300 + id;
    return entry;
}

void OwnersAndTreeSelection()
{
    std::vector<Entry> rows;
    std::vector<TabBinding> tabs;
    unsigned count = 0;
    for (U32 owner = 1; owner <= 32; ++owner)
        if (owner != 10)
        {
            rows.push_back(MakeEntry(owner, owner, 50));
            tabs.push_back({owner, 50, 100 + owner, 0});
            ++count;
        }
    rows.push_back(MakeEntry(10, 10));
    rows.push_back(MakeEntry(6, 41, 27));
    rows.push_back(MakeEntry(31, 42));
    auto fireBlast = MakeEntry(8, 18394, 50);
    fireBlast.RankSpells[0] = 1102136;
    rows.push_back(fireBlast);
    rows.push_back(MakeEntry(6, 43, 400));
    tabs.push_back({6, 27, 81, 400});
    Catalog const catalog(rows, tabs, [](U32) { return true; });
    ASSERT_TRUE(count == 31);
    auto sharedMage = catalog.FindRank(8, 18394, 1);
    ASSERT_TRUE(sharedMage && sharedMage.Node->TabId == 50 && sharedMage.Node->SpecId == 0);
    ASSERT_TRUE(CanUseEntry(8, 0, *sharedMage.Node) && CanUseEntry(8, 999, *sharedMage.Node));
    ASSERT_TRUE(!CanUseEntry(6, 0, *sharedMage.Node));
    for (U32 owner = 1; owner <= 32; ++owner)
        if (owner != 10)
        {
            auto result = catalog.FindRank(owner, owner, 1);
            ASSERT_TRUE(result && result.SpellId == 300 + owner);
            ASSERT_TRUE(CanUseEntry(10, 0, *result.Node));
            ASSERT_TRUE(CanUseEntry(owner, 100 + owner, *result.Node));
            ASSERT_TRUE(!CanUseEntry(owner, 0, *result.Node));
        }
    ASSERT_TRUE(catalog.FindRank(10, 10, 1).Reason == LockReason::InvalidSource);
    auto unholy = catalog.FindRank(6, 41, 1);
    ASSERT_TRUE(unholy && unholy.Node->SpecId == 81 && unholy.Node->NativeTalentTabId == 400);
    ASSERT_TRUE(CanUseEntry(6, 81, *unholy.Node));
    ASSERT_TRUE(!CanUseEntry(6, 400, *unholy.Node));
    ASSERT_TRUE(!CanUseEntry(31, 81, *unholy.Node));
    ASSERT_TRUE(catalog.FindRank(6, 43, 1).Reason == LockReason::UnmappedTab);
    auto baseline = catalog.FindRank(31, 42, 1);
    ASSERT_TRUE(baseline && baseline.Node->SpecId == 0);
    ASSERT_TRUE(CanUseEntry(31, 0, *baseline.Node) && CanUseEntry(31, 59, *baseline.Node));
}

void RanksAndStructuralLocks()
{
    auto five = MakeEntry(31, 1);
    five.RankSpells = {301, 302, 303, 304, 305};
    auto hole = MakeEntry(31, 2);
    hole.RankSpells = {301, 0, 303, 0, 0};
    auto missingSpell = MakeEntry(31, 3);
    missingSpell.RankSpells = {501, 502};
    auto duplicateSpell = MakeEntry(31, 4);
    duplicateSpell.RankSpells = {301, 301};
    auto duplicateEntry = MakeEntry(31, 5);
    Catalog const catalog({five, hole, missingSpell, duplicateSpell, duplicateEntry, duplicateEntry}, {},
        [](U32 id) { return id != 501; });
    ASSERT_TRUE(catalog.FindRank(31, 1, 5).SpellId == 305);
    ASSERT_TRUE(catalog.FindRank(31, 1, 0).Reason == LockReason::InvalidRank);
    ASSERT_TRUE(catalog.FindRank(31, 1, 6).Reason == LockReason::InvalidRank);
    ASSERT_TRUE(catalog.FindRank(31, 2, 1).Reason == LockReason::MalformedRanks);
    ASSERT_TRUE(catalog.FindRank(31, 3, 1).Reason == LockReason::MissingSpell);
    ASSERT_TRUE(catalog.FindRank(31, 3, 2).Reason == LockReason::MissingSpell);
    ASSERT_TRUE(catalog.FindRank(31, 4, 2).Reason == LockReason::MalformedRanks);
    ASSERT_TRUE(catalog.FindRank(31, 5, 1).Reason == LockReason::DuplicateEntry);
}

void Dependencies()
{
    auto missing = MakeEntry(31, 2);
    missing.RequiredEntryIds[0] = 99;
    auto cycleA = MakeEntry(31, 3);
    cycleA.RequiredEntryIds[0] = 4;
    auto cycleB = MakeEntry(31, 4);
    cycleB.RequiredEntryIds[0] = 3;
    auto dependent = MakeEntry(31, 5);
    dependent.RequiredEntryIds[0] = 3;
    auto mixed = MakeEntry(31, 6);
    mixed.RequiredEntryIds[0] = 1;
    auto one = MakeEntry(6, 1, 27);
    Catalog const catalog({one, missing, cycleA, cycleB, dependent, mixed}, {{6, 27, 81, 400}},
        [](U32) { return true; });
    ASSERT_TRUE(catalog.FindRank(31, 2, 1).Reason == LockReason::MissingPrerequisite);
    ASSERT_TRUE(catalog.FindRank(31, 3, 1).Reason == LockReason::CyclicPrerequisite);
    ASSERT_TRUE(catalog.FindRank(31, 4, 1).Reason == LockReason::CyclicPrerequisite);
    ASSERT_TRUE(catalog.FindRank(31, 5, 1).Reason == LockReason::LockedPrerequisite);
    ASSERT_TRUE(catalog.FindRank(31, 6, 1));
    ASSERT_TRUE(catalog.FindEntryById(1)->ClassId == 6);
    ASSERT_TRUE(!catalog.FindEntryById(99));
}
}

#ifdef LOOM_SECONDARY_CATALOG_STANDALONE
int main()
{
    OwnersAndTreeSelection();
    RanksAndStructuralLocks();
    Dependencies();
}
#else
TEST(LoomSecondaryCatalog, OwnersAndTreeSelection) { OwnersAndTreeSelection(); }
TEST(LoomSecondaryCatalog, RanksAndStructuralLocks) { RanksAndStructuralLocks(); }
TEST(LoomSecondaryCatalog, Dependencies) { Dependencies(); }
#endif
