#include "../src/LoomSecondaryPurchasePolicy.h"

#include <gtest/gtest.h>

#include <string>

using namespace Loom::SecondaryPurchases;
using Loom::SecondaryCatalog::Catalog;
using Loom::SecondaryCatalog::Entry;

#define CHECK(x) ASSERT_TRUE(x)

TEST(LoomSecondaryPurchases, ParseAndPolicy)
{
    Entry baseline{};
    baseline.ClassId = 6;
    baseline.EntryId = 1;
    baseline.TabId = 87;
    baseline.RequiredLevel = 10;
    baseline.RankSpells = {100, 101};
    baseline.AECost = 1;
    Entry custom = baseline;
    custom.ClassId = 31;
    custom.EntryId = 2;
    custom.TabId = 11;
    custom.RequiredEntryIds = {1};
    custom.RankSpells = {200};
    Catalog const catalog({baseline, custom}, {{31, 11, 91, 0}}, [](U32) { return true; });
    auto approved = [](U32, U32, U32, U32) { return true; };
    Context hero{10, 3, 0, 0, 60, {0, 2, 0}};
    char const* op = "0123456789abcdef0123456789abcdef";
    auto wire = [&](char const* head) { return std::string(head) + "\t" + op; };
    auto request = Parse(wire("3\t0\t10\t6\t1\t1"));
    CHECK(request && request->Operation == op);
    CHECK(!Parse("3\t0\t10\t6\t1\t0\t" + std::string(op)));
    CHECK(!Parse(wire("3\t0\t10\t6\t1\t1\t1")));
    CHECK(!Parse(wire("3\t0\t10\t06\t1\t1")));
    CHECK(!Parse("3\t0\t10\t6\t1\t1"));
    CHECK(!Parse(wire("3\t0\t10\t6\t1\t1") + "0"));
    CHECK(!Parse("3\t0\t10\t6\t1\t1\t0123456789ABCDEF0123456789ABCDEF"));
    Ledger empty;
    auto purchase = Check(catalog, hero, *request, empty, approved);
    CHECK(purchase.Status == "ok" && purchase.Build == 0 && purchase.Cost.AE == 1);
    CHECK(ThreadCost(baseline) == 150);
    auto denied = [](U32, U32, U32, U32) { return false; };
    CHECK(Check(catalog, hero, *request, empty, denied).Status == "locked");
    auto stale = hero;
    stale.DualRevision++;
    CHECK(Check(catalog, stale, *request, empty, approved).Status == "stale");
    auto low = hero;
    low.Level = 9;
    CHECK(Check(catalog, low, *request, empty, approved).Status == "level");
    auto mixed = *Parse(wire("3\t0\t10\t31\t2\t1"));
    CHECK(Check(catalog, hero, mixed, empty, approved).Status == "requirements");
    Ledger bought{{0, 6, 1, 1, 100, 87, 0, {0, 1, 0}}};
    CHECK(Check(catalog, hero, *request, bought, approved).Status == "owned");
    CHECK(Check(catalog, hero, mixed, bought, approved).Status == "ok");
    bought.push_back({0, 31, 2, 1, 200, 11, 0, {0, 1, 0}});
    auto rank2 = *Parse(wire("3\t0\t10\t6\t1\t2"));
    CHECK(Check(catalog, hero, rank2, bought, approved).Status == "points");

    Context normal{6, 3, 7, 81, 60, {0, 2, 0}};
    auto normalRequest = *Parse(wire("3\t7\t6\t6\t1\t1"));
    CHECK(Check(catalog, normal, normalRequest, empty, approved).Status == "ok");
    normal.SpecRevision++;
    CHECK(Check(catalog, normal, normalRequest, empty, approved).Status == "stale");
    normal.SpecRevision--;
    Ledger otherBuild{{80, 6, 9, 1, 400, 12, 0, {0, 2, 0}}};
    CHECK(Check(catalog, normal, normalRequest, otherBuild, approved).Status == "points");
}
