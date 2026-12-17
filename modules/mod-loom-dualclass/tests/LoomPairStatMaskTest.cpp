#include "PairStatMask.h"

#include "gtest/gtest.h"

TEST(LoomPairStatMask, ReservedPairSpellsTreatEveryMiscValueAsFiveStatMask)
{
    for (std::uint32_t spell = LoomPairStat::FirstSpell; spell <= LoomPairStat::LastSpell; ++spell)
    {
        EXPECT_TRUE(LoomPairStat::Applies(1, 0, spell));
        EXPECT_FALSE(LoomPairStat::Applies(1, 1, spell));
        EXPECT_TRUE(LoomPairStat::Applies(2, 1, spell));
        EXPECT_TRUE(LoomPairStat::Applies(31, 4, spell));
        EXPECT_FALSE(LoomPairStat::Applies(31, 5, spell));
        EXPECT_FALSE(LoomPairStat::Applies(0, 0, spell));
        EXPECT_FALSE(LoomPairStat::Applies(-1, 0, spell));
    }
}

TEST(LoomPairStatMask, ReservedBlockIsTheOnlySaveRefusedPairRange)
{
    EXPECT_FALSE(LoomPairStat::IsPairSpell(129246));
    EXPECT_TRUE(LoomPairStat::IsPairSpell(129247));
    EXPECT_TRUE(LoomPairStat::IsPairSpell(129277));
    EXPECT_FALSE(LoomPairStat::IsPairSpell(129278));
}

TEST(LoomPairStatMask, ChrSpecsItemModsMapToDistinctSpellStatBits)
{
    using Stats = std::array<std::uint8_t, 3>;
    // ItemTemplate values: Agility 3, Strength 4, Intellect 5, Spirit 6,
    // Stamina 7. The aura mask counts Strength 0 .. Spirit 4.
    EXPECT_EQ(LoomPairStat::StatBit(ITEM_MOD_STRENGTH), 0u);
    EXPECT_EQ(LoomPairStat::StatBit(ITEM_MOD_AGILITY), 1u);
    EXPECT_EQ(LoomPairStat::StatBit(ITEM_MOD_STAMINA), 2u);
    EXPECT_EQ(LoomPairStat::StatBit(ITEM_MOD_INTELLECT), 3u);
    EXPECT_EQ(LoomPairStat::StatBit(ITEM_MOD_SPIRIT), 4u);
    EXPECT_EQ(LoomPairStat::StatBit(ITEM_MOD_MANA), 5u);

    EXPECT_EQ(LoomPairStat::Mask(Stats{ITEM_MOD_STRENGTH, ITEM_MOD_AGILITY, ITEM_MOD_STAMINA}), 1u | 2u | 4u);
    EXPECT_EQ(LoomPairStat::Mask(Stats{ITEM_MOD_INTELLECT, ITEM_MOD_SPIRIT, 0}), 8u | 16u);
    // Spellblade (Mage/Warrior) and Runebreaker (Warrior/Mage): Int + Str.
    EXPECT_EQ(LoomPairStat::Mask(Stats{ITEM_MOD_INTELLECT, ITEM_MOD_STRENGTH, 0}), 9u);
    EXPECT_EQ(LoomPairStat::Mask(Stats{0, 0, 0}), 0u);
}

TEST(LoomPairStatMask, NativeTotalStatSpellsKeepTheirLegacyMiscSemantics)
{
    EXPECT_TRUE(LoomPairStat::Applies(-1, 0, 1));
    EXPECT_TRUE(LoomPairStat::Applies(1, 1, 1));
    EXPECT_FALSE(LoomPairStat::Applies(1, 0, 1));
    EXPECT_TRUE(LoomPairStat::Applies(5, 0, 1));
    EXPECT_TRUE(LoomPairStat::Applies(5, 2, 1));
    EXPECT_FALSE(LoomPairStat::Applies(5, 1, 1));
}
