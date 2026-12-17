#ifdef LOOM_SECONDARY_POLICY_STANDALONE
#include <cstdlib>
#define ASSERT_TRUE(condition) do { if (!(condition)) std::abort(); } while (false)
#else
#include "gtest/gtest.h"
#endif
#include "../src/LoomSecondaryTalentPolicy.h"
using namespace Loom::SecondaryTalents;
#ifdef LOOM_SECONDARY_POLICY_STANDALONE
int main()
#else
TEST(LoomSecondaryTalentPolicy, ValidatesBudgetAndSelection)
#endif
{
    ASSERT_TRUE(NativePoints(1, 9, false, 1) == 0);
    ASSERT_TRUE(NativePoints(1, 10, false, 1) == 1);
    ASSERT_TRUE(NativePoints(6, 55, true, 1) == 0);
    ASSERT_TRUE(NativePoints(6, 56, true, 2) == 2);
    ASSERT_TRUE(NativePoints(6, 55, false, 1) == 46);
    ASSERT_TRUE(NativePoints(1, 55, true, 1) == 46);
    ASSERT_TRUE(NativePoints(10, 80, false, 1) == 0);
    HeroBudgetTable hero;
    ASSERT_TRUE(IsSecondaryEssenceRow(8,0,0,0,0) && !IsSecondaryEssenceRow(8,0,1,0,0));
    ASSERT_TRUE(IsSecondaryEssenceRow(10,0,1,0,0) && !IsSecondaryEssenceRow(10,0,0,0,0));
    ASSERT_TRUE(!IsSecondaryEssenceRow(8,1,0,0,0) && !IsSecondaryEssenceRow(12,0,0,0,0));
    ASSERT_TRUE(!hero.At(10));
    ASSERT_TRUE(hero.Add(1, 8, 0) && hero.Add(10, 10, 0) && hero.Add(11, 10, 1));
    ASSERT_TRUE(hero.At(10)->ability == 10 && hero.At(10)->talent == 0);
    ASSERT_TRUE(hero.At(11)->ability == 10 && hero.At(11)->talent == 1);
    ASSERT_TRUE(hero.At(15)->ability == 10 && !hero.At(0));
    ASSERT_TRUE(!hero.Add(11, 11, 1) && !hero.At(11));
    ASSERT_TRUE(NativePoints(12, 80, false, 1) == 0);
    ASSERT_TRUE(NativePoints(1, 80, false, std::numeric_limits<float>::infinity()) == 0);
    ASSERT_TRUE(NativePoints(1, 80, false, -1) == 0);
    auto r = Parse("8\t2\t6\t81");
    ASSERT_TRUE(r && r->dual == 8 && r->revision == 2 && r->secondary == 6 && r->spec == 81);
    ASSERT_TRUE(!Parse("8\t2\t6\t81\t2") && !Parse("8\t2\t6\t-1") && !Parse("8\t2\t6"));
    ASSERT_TRUE(!Parse("8\t4294967296\t6\t81") && !Parse("8\t2\t33\t81"));
    State s{6, 8, 2, 80};
    ASSERT_TRUE(Check(s, *r, true, true) == "ok");
    ASSERT_TRUE(Check(s, *r, false, true) == "blocked");
    ASSERT_TRUE(Check(s, *r, true, false) == "invalid");
    ASSERT_TRUE(Check({6, 9, 2, 80}, *r, true, true) == "stale");
    ASSERT_TRUE(Check({6, 8, 3, 80}, *r, true, true) == "stale");
    ASSERT_TRUE(Check({1, 8, 2, 80}, *r, true, true) == "stale");
    ASSERT_TRUE(Check({6, 8, 2, 81}, *r, true, true) == "unchanged");
    constexpr U32 max = std::numeric_limits<U32>::max();
    ASSERT_TRUE(Check({6, 8, max, 80}, {8, max, 6, 81}, true, true) == "unavailable");
}
