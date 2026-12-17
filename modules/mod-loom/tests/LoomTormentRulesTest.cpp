#include "LoomTormentRules.h"

#include <initializer_list>
#include <string_view>

namespace
{
using namespace Loom::Torment;
constexpr Conditions rested{true, false, false, true, true};
constexpr Conditions blocked{false, true, true, false, false};

constexpr bool CheckWireContract()
{
    for (auto id : {"", "0", "00", "01", "02", "011", "12", "30", "+1", "-1", " 1", "1 ", "1\t2", "99999999999"})
        if (Decide(id, Tier::Normal, rested) != Decision::Invalid)
            return false;
    for (auto id : {"3", "4", "5", "6", "7", "8", "9", "10", "11"})
        if (Decide(id, Tier::Normal, rested) != Decision::Eligible)
            return false;
    for (Decision decision : {Decision::Invalid, Decision::AlreadyActive, Decision::Dead, Decision::Combat,
        Decision::Transit, Decision::UnsupportedMap, Decision::NotResting, Decision::Eligible})
        if (DecisionMessage(decision).find("preview") != std::string_view::npos)
            return false;
    return Decide(std::string_view{"1\0", 2}, Tier::Normal, rested) == Decision::Invalid &&
        Decide("11", Tier::X, rested) == Decision::AlreadyActive &&
        Decide("2", Tier::Normal, rested) == Decision::Eligible &&
        Decide("1", Tier::I, rested) == Decision::Eligible &&
        Decide("1", Tier::Normal, blocked) == Decision::AlreadyActive &&
        Decide("2", Tier::I, blocked) == Decision::AlreadyActive;
}

static_assert(CheckWireContract());
static_assert(Decide("2", Tier::Normal, {false, false, false, true, true}) == Decision::Dead);
static_assert(Decide("2", Tier::Normal, {true, true, false, true, true}) == Decision::Combat);
static_assert(Decide("2", Tier::Normal, {true, false, true, true, true}) == Decision::Transit);
static_assert(Decide("2", Tier::Normal, {true, false, false, false, true}) == Decision::UnsupportedMap);
static_assert(Decide("2", Tier::Normal, {true, false, false, true, false}) == Decision::NotResting);
static_assert(DecisionMessage(Decision::Eligible).find("preview") == std::string_view::npos);
static_assert(DecisionMessage(Decision::Invalid).find("Torment I through X") != std::string_view::npos);
}

#ifdef LOOM_TORMENT_STANDALONE
int main() { return 0; }
#else
#include <gtest/gtest.h>

TEST(LoomTormentRules, ClassifiesCanonicalWireRequests)
{
    EXPECT_TRUE(CheckWireContract());
}
#endif
