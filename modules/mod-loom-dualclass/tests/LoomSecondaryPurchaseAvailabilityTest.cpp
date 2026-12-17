#include "IntegrationTestFixture.h"
#include "DBCStores.h"
#include "LoomDualClass.h"
#include "LoomSecondaryPurchaseContext.h"
#include "LoomSecondaryPurchases.h"
#include "World.h"
#include "gtest/gtest.h"

using namespace Loom::DualClass;

namespace
{
class LoomSecondaryPurchaseAvailabilityTest : public IntegrationTestFixture
{
protected:
    void SetUp() override
    {
        IntegrationTestFixture::SetUp();
        InstallClass(CLASS_MAGE, 0);
        InstallClass(CLASS_DEATH_KNIGHT, 5);

        _player = CreateTestPlayer();
        _player->SetByteValue(UNIT_FIELD_BYTES_0, 1, CLASS_WARRIOR);
        _player->SetLevel(80);
    }

    void TearDown() override
    {
        sChrClassesStore.SetEntry(CLASS_MAGE, nullptr);
        sChrClassesStore.SetEntry(CLASS_DEATH_KNIGHT, nullptr);
        IntegrationTestFixture::TearDown();
    }

    static void InstallClass(std::uint32_t classId, std::uint32_t expansion)
    {
        auto* entry = new ChrClassesEntry{};
        entry->ClassID = classId;
        entry->expansion = expansion;
        sChrClassesStore.SetEntry(classId, entry);
    }

    TestPlayer* _player = nullptr;
};
}

TEST_F(LoomSecondaryPurchaseAvailabilityTest, DisabledSecondaryIsRejected)
{
    EXPECT_TRUE(IsUsableSecondary(*_player, CLASS_MAGE));

    EXPECT_CALL(*GetWorldMock(), getIntConfig(CONFIG_CHARACTER_CREATING_DISABLED_CLASSMASK))
        .WillOnce(testing::Return(1u << (CLASS_MAGE - 1)));

    EXPECT_FALSE(IsUsableSecondary(*_player, CLASS_MAGE));
}

TEST_F(LoomSecondaryPurchaseAvailabilityTest, PurchaseContextRejectsDisabledStoredSecondary)
{
    EXPECT_CALL(*GetWorldMock(), getIntConfig(CONFIG_CHARACTER_CREATING_DISABLED_CLASSMASK))
        .WillOnce(testing::Return(1u << (CLASS_MAGE - 1)));

    auto context = BuildPurchaseContext(*_player, {CLASS_MAGE, 1, 1, 0});

    EXPECT_FALSE(context.has_value());
}

TEST_F(LoomSecondaryPurchaseAvailabilityTest, SecondaryAboveSessionExpansionIsRejected)
{
    // Death Knight is a WotLK class; a session that only owns vanilla data
    // may not buy into it even when the stored row names it.
    EXPECT_FALSE(IsUsableSecondary(*_player, CLASS_DEATH_KNIGHT));
}

TEST_F(LoomSecondaryPurchaseAvailabilityTest, ValidSecondaryRemainsAvailable)
{
    EXPECT_TRUE(IsUsableSecondary(*_player, CLASS_MAGE));
}

TEST_F(LoomSecondaryPurchaseAvailabilityTest, RunePoweredMainIsBoardLocked)
{
    // The rune bridge has no converted cost, so the board, the catalog preview
    // and the purchase endpoint must all refuse unowned nodes for this main.
    _player->SetByteValue(UNIT_FIELD_BYTES_0, 3, POWER_MANA);
    EXPECT_FALSE(Loom::SecondaryPurchases::IsBoardLocked(*_player));

    _player->SetByteValue(UNIT_FIELD_BYTES_0, 3, POWER_RUNE);
    EXPECT_TRUE(Loom::SecondaryPurchases::IsBoardLocked(*_player));
}
