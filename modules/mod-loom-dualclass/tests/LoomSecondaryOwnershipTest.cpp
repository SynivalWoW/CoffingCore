#include "LoomSecondaryOwnership.h"

#include "gtest/gtest.h"

using namespace Loom::DualClass;

TEST(LoomSecondaryOwnership, NativeAndActiveSecondaryOwnTheGrant)
{
    EXPECT_TRUE(IsActiveOwner(1, 0, 1));
    EXPECT_FALSE(IsActiveOwner(1, 0, 2));
    EXPECT_TRUE(IsActiveOwner(1, 6, 6));
    EXPECT_FALSE(IsActiveOwner(1, 7, 6));
    EXPECT_TRUE(IsActiveOwner(1, 0, 0));
    EXPECT_TRUE(IsActiveOwner(7, 10, 6));
    EXPECT_TRUE(IsActiveOwner(1, 10, 11));
    EXPECT_FALSE(IsActiveOwner(1, 7, 11));
}

TEST(LoomSecondaryOwnership, SingleClassMasksRejectAmbiguity)
{
    EXPECT_EQ(SingleClassFromMask(0), 0);
    EXPECT_EQ(SingleClassFromMask(1u << 0), 1);
    EXPECT_EQ(SingleClassFromMask(1u << 5), 6);
    EXPECT_EQ(SingleClassFromMask(1u << 31), 32);
    EXPECT_EQ(SingleClassFromMask((1u << 5) | (1u << 6)), 0);
    EXPECT_EQ(SingleClassFromMask(0xFFFFFFFF), 0);
}

TEST(LoomSecondaryOwnership, SetGateRequiresBothScriptApprovalAndOwnership)
{
    EXPECT_TRUE(SetBonusAllowed(true, 1, 6, 6));
    EXPECT_TRUE(SetBonusAllowed(true, 6, 0, 6));
    EXPECT_FALSE(SetBonusAllowed(false, 1, 6, 6));
    EXPECT_FALSE(SetBonusAllowed(true, 1, 7, 6));
}

TEST(LoomSecondaryOwnership, ItemRestrictionsAreTheOnlyOwnerSignal)
{
    SetOwnership itemsOnly;
    itemsOnly.ItemClassMasks[0] = 1u << 5;
    EXPECT_EQ(OwnerForSet(itemsOnly), 6);

    SetOwnership conflictingItems;
    conflictingItems.ItemClassMasks[0] = 1u << 5;
    conflictingItems.ItemClassMasks[1] = 1u << 6;
    EXPECT_EQ(OwnerForSet(conflictingItems), 0);

    SetOwnership broadMask;
    broadMask.ItemClassMasks[0] = (1u << 5) | (1u << 6);
    EXPECT_EQ(OwnerForSet(broadMask), 0);

    // Real all-class dungeon sets have unrestricted item masks and generic
    // bonus spell families. Neither may invent a class owner.
    SetOwnership allClasses;
    allClasses.ItemClassMasks[0] = 0xFFFFFFFF;
    EXPECT_EQ(OwnerForSet(allClasses), 0);

    SetOwnership noItemData;
    EXPECT_EQ(OwnerForSet(noItemData), 0);
}

TEST(LoomSecondaryOwnership, BroadItemMasksDoNotOutvoteOneClassRestriction)
{
    // Tier pieces can mix a class-only item with unrestricted 0x7FFF pieces.
    SetOwnership mixed;
    mixed.ItemClassMasks[0] = 1u << 5; // Death Knight
    mixed.ItemClassMasks[1] = 0x7FFF;  // all classic classes
    EXPECT_EQ(OwnerForSet(mixed), 6);

    SetOwnership broadIncludesOwner;
    broadIncludesOwner.ItemClassMasks[0] = 0x7FFF;
    broadIncludesOwner.ItemClassMasks[1] = 1u << 10; // Druid
    EXPECT_EQ(OwnerForSet(broadIncludesOwner), 11);

    // A broad mask that excludes the only identified owner is a real conflict.
    SetOwnership broadExcludesOwner;
    broadExcludesOwner.ItemClassMasks[0] = 1u << 5;
    broadExcludesOwner.ItemClassMasks[1] = 0xF; // classes 1-4 only
    EXPECT_EQ(OwnerForSet(broadExcludesOwner), 0);

    // With no single-class item, broad restrictions stay global.
    SetOwnership broadOnly;
    broadOnly.ItemClassMasks[0] = 0x7FFF;
    EXPECT_EQ(OwnerForSet(broadOnly), 0);
}
