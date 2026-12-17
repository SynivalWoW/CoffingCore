#include "../../../src/server/game/Entities/Player/DualityProjection.h"

#include <gtest/gtest.h>

using namespace DualityProjection;

TEST(DualityProjection, ContainsOnlyInheritedPassives)
{
    for (unsigned id : {129243u, 129245u, 129246u})
        EXPECT_TRUE(Contains(id));
    for (unsigned id : {0u, 129244u, 820056u, 820057u})
        EXPECT_FALSE(Contains(id));
}

TEST(DualityProjection, AppliesAndRemovesByWeapon)
{
    EXPECT_EQ(Decide(true, true, false, false, false), Action::Apply);
    EXPECT_EQ(Decide(true, false, false, false, false), Action::None);
    EXPECT_EQ(Decide(false, true, false, true, true), Action::Remove);
    EXPECT_EQ(Decide(true, false, false, true, true), Action::Remove);
    EXPECT_EQ(Decide(false, true, true, true, true), Action::None);
    EXPECT_EQ(Decide(false, true, false, true, false), Action::None);
    EXPECT_EQ(Decide(true, true, false, true, true), Action::None);
}
