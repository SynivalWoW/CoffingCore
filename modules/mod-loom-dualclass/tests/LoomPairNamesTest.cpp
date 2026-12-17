#include "../src/LoomPairNames.h"

#include <gtest/gtest.h>

using namespace Loom::PairNames;

TEST(LoomPairNames, CompositionAndOverrides)
{
    EXPECT_STREQ(Name(8, 1).data(), "Spellblade");
    EXPECT_STREQ(Name(1, 8).data(), "Runebreaker");
    EXPECT_STREQ(Name(23, 17).data(), "Xorothian Lichlord");
    EXPECT_STREQ(Name(17, 23).data(), "Graveforged Dreadknight");
    // motifs[secondary][0] .. " " .. motifs[primary][1]
    EXPECT_STREQ(Name(8, 6).data(), "Runebound Magister");
    EXPECT_STREQ(Name(1, 11).data(), "Verdant Vanguard");
    EXPECT_TRUE(Name(4, 4).empty());
    EXPECT_TRUE(Name(0, 8).empty());
    EXPECT_TRUE(Name(33, 8).empty());
}

TEST(LoomPairNames, HeroPrimaryDoesNotSuppressThePair)
{
    EXPECT_TRUE(PrimaryProfileOptional(CLASS_HERO));
    EXPECT_FALSE(PrimaryProfileOptional(CLASS_WARRIOR));
    EXPECT_FALSE(PrimaryProfileOptional(CLASS_MAGE));
    EXPECT_FALSE(PrimaryProfileOptional(CLASS_DEATH_KNIGHT));
}

TEST(LoomPairNames, ReservedSpellBlock)
{
    EXPECT_EQ(SpellForMask(0), 0u);
    EXPECT_EQ(SpellForMask(1), 129247u);
    EXPECT_EQ(SpellForMask(31), 129277u);
    EXPECT_EQ(SpellForMask(32), 0u);
}
