#include "SecondaryPowerRules.h"

#include <gtest/gtest.h>

using namespace Loom::SecondaryPower;

namespace
{
// 10,000 base mana makes one rune exactly 800 mana; rage is in tenths and a
// full bar is 1000, which must cover the six-rune bar.
Pools Pools10000()
{
    return Pools{10000, 10000, 1000, 1000, 1000, 1000, 1000};
}
}

TEST(LoomSecondaryPowerRules, OneRunePerResource)
{
    auto const pools = Pools10000();
    EXPECT_EQ(FromRunes(POWER_MANA, 1, pools), 800);
    EXPECT_EQ(FromRunes(POWER_RAGE, 1, pools), 166);
    EXPECT_LE(FromRunes(POWER_RAGE, 6, pools), 1000);
    EXPECT_GT(FromRunes(POWER_RAGE, 7, pools), 1000);
    EXPECT_EQ(FromRunes(POWER_ENERGY, 1, pools), 15);
    EXPECT_EQ(FromRunes(POWER_FOCUS, 1, pools), 12);
    EXPECT_EQ(FromRunes(POWER_RUNIC_POWER, 1, pools), 150);
    EXPECT_EQ(FromRunes(POWER_HEALTH, 1, pools), -1);
    EXPECT_EQ(FromRunes(POWER_RAGE, 0, pools), 0);
    EXPECT_EQ(FromRunes(POWER_RAGE, 2, pools), 332);
}

TEST(LoomSecondaryPowerRules, ManaFractionAndRuneBridge)
{
    auto const pools = Pools10000();
    EXPECT_EQ(Convert(POWER_MANA, 500, POWER_MANA, pools), 500);
    // 500 mana is 0.625 rune; one rune is 1000/6 rage tenths.
    EXPECT_EQ(Convert(POWER_MANA, 500, POWER_RAGE, pools), 104);
    EXPECT_EQ(Convert(POWER_RAGE, 200, POWER_MANA, pools), 964);
    EXPECT_EQ(Convert(POWER_ENERGY, 15, POWER_MANA, pools), 800);
    EXPECT_EQ(Convert(POWER_FOCUS, 12, POWER_MANA, pools), 800);
    EXPECT_EQ(Convert(POWER_RUNIC_POWER, 150, POWER_MANA, pools), 800);
}

TEST(LoomSecondaryPowerRules, RoundingNeverFree)
{
    auto const pools = Pools10000();
    // One energy point is 1/15 rune; one rune is 800 mana, so 53 after rounding.
    EXPECT_EQ(Convert(POWER_ENERGY, 1, POWER_MANA, pools), 53);
    EXPECT_EQ(Convert(POWER_MANA, 1, POWER_RAGE, pools), 1);
    EXPECT_EQ(Convert(POWER_MANA, 0, POWER_RAGE, pools), 0);
    EXPECT_EQ(Convert(POWER_RAGE, 100, POWER_MANA, pools), 482);
}

TEST(LoomSecondaryPowerRules, HealthStaysHealth)
{
    auto const pools = Pools10000();
    EXPECT_EQ(Convert(POWER_HEALTH, 10, POWER_MANA, pools), 10);
    EXPECT_EQ(Convert(POWER_MANA, 100, POWER_HEALTH, pools), -1);
}

TEST(LoomSecondaryPowerRules, MissingBaseManaIsUnsupported)
{
    Pools pools{0, 0, 1000, 1000, 1000, 1000, 1000};
    EXPECT_EQ(Convert(POWER_MANA, 100, POWER_RAGE, pools), -1);
    EXPECT_EQ(FromRunes(POWER_MANA, 1, pools), -1);
    // A non-mana native still bridges to a non-mana primary.
    EXPECT_EQ(Convert(POWER_RAGE, 200, POWER_ENERGY, pools), 18);
}
