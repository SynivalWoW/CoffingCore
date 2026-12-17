#include "LoomPerkCatalog.h"

#include <gtest/gtest.h>
#include <array>
#include <string_view>
#include <unordered_set>

TEST(LoomPerkCatalog, OffersMoreThanSixPerksWithoutEquipSlots)
{
    EXPECT_GT(Loom::GetPerkCatalog().size(), 6u);
    for (Loom::PerkDefinition const& perk : Loom::GetPerkCatalog())
        EXPECT_GT(perk.maxRank, 0u);
}

TEST(LoomPerkCatalog, HasUniqueStableIdsAndAllFiveCategories)
{
    std::unordered_set<uint16> ids;
    std::unordered_set<uint8> categories;
    std::unordered_set<std::string_view> purposes;
    for (Loom::PerkDefinition const& perk : Loom::GetPerkCatalog())
    {
        EXPECT_TRUE(ids.insert(perk.id).second);
        categories.insert(static_cast<uint8>(perk.category));
        EXPECT_FALSE(perk.name.empty());
        EXPECT_FALSE(perk.description.empty());
        EXPECT_FALSE(perk.icon.empty());
        EXPECT_TRUE(purposes.insert(perk.receiptPurpose).second);
    }
    EXPECT_EQ(categories.size(), 5u);
    ASSERT_NE(Loom::FindPerk(2001), nullptr);
    EXPECT_TRUE(Loom::FindPerk(2001)->purchasable);
    EXPECT_FALSE(Loom::FindPerk(1001)->purchasable);
}

TEST(LoomPerkCatalog, CalculatesNextRankCostAndStopsAtCap)
{
    Loom::PerkDefinition const* perk = Loom::FindPerk(1001);
    ASSERT_NE(perk, nullptr);
    EXPECT_EQ(Loom::NextRankCost(*perk, 0), 100u);
    EXPECT_EQ(Loom::NextRankCost(*perk, 4), 500u);
    EXPECT_EQ(Loom::NextRankCost(*perk, 19), 2000u);
    EXPECT_FALSE(Loom::NextRankCost(*perk, 20));
    EXPECT_FALSE(Loom::FindPerk(9999));
}

TEST(LoomPerkCatalog, SharedPerksHaveFourFullCategoriesAndAutomaticCapstoneDefinitions)
{
    std::array<unsigned, 5> counts{};
    for (Loom::PerkDefinition const& perk : Loom::GetPerkCatalog())
    {
        if (perk.capstoneName.empty())
            continue;

        EXPECT_FALSE(perk.capstoneDescription.empty());
        EXPECT_EQ(perk.maxRank, 20u);
        ++counts[static_cast<uint8>(perk.category)];
    }
    EXPECT_EQ(counts, (std::array<unsigned, 5>{15, 15, 15, 0, 15}));
    ASSERT_NE(Loom::FindPerk(5016), nullptr);
    EXPECT_TRUE(Loom::FindPerk(5016)->purchasable);
    EXPECT_EQ(Loom::FindPerk(2001)->receiptPurpose, "perk.bound_heart");
    EXPECT_EQ(Loom::FindPerk(5015), nullptr);
    EXPECT_TRUE(Loom::FindPerk(5002)->purchasable);
}

TEST(LoomPerkCatalog, BoundHeartAddsOnePercentPerRankWithoutOverflow)
{
    EXPECT_FLOAT_EQ(Loom::BoundHeartMaxHealth(1000.0f, 0), 1000.0f);
    EXPECT_FLOAT_EQ(Loom::BoundHeartMaxHealth(1000.0f, 3), 1030.0f);
    EXPECT_LE(Loom::BoundHeartMaxHealth(4294967040.0f, 5), 4294967040.0f);
}

