#include "IntegrationTestFixture.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "LoomSecondaryOwnership.h"
#include "ObjectMgr.h"
#include "SpellInfoTestHelper.h"
#include "SpellMgr.h"
#include "gtest/gtest.h"

#include <initializer_list>
#include <mutex>
#include <vector>

using namespace Loom::DualClass;

void Addmod_loom_dualclassScripts();

namespace
{
constexpr std::uint32_t CLASS_SET_ID = 60001;
constexpr std::uint32_t GLOBAL_SET_ID = 60002;
constexpr std::uint32_t MAGE_SET_2_ID = 60003;
constexpr std::uint32_t CLASS_ITEM_ID = 60010;
constexpr std::uint32_t GLOBAL_ITEM_ID = 60011;
constexpr std::uint32_t MAGE_ITEM_2_ID = 60012;
constexpr std::uint32_t CLASS_SPELL_ID = 990001;
constexpr std::uint32_t GLOBAL_SPELL_ID = 990002;
constexpr std::uint32_t SHARED_SPELL_ID = 990003;

TestSpellEntryHelper ClassSpellEntry;
TestSpellEntryHelper GlobalSpellEntry;
TestSpellEntryHelper SharedSpellEntry;
SpellInfo* ClassSpell = nullptr;
SpellInfo* GlobalSpell = nullptr;
SpellInfo* SharedSpell = nullptr;
std::once_flag SpellRegistration;
std::once_flag ScriptRegistration;

void EnsureLoomScripts()
{
    std::call_once(ScriptRegistration, [] { Addmod_loom_dualclassScripts(); });
}

void EnsureRuntimeSpells()
{
    std::call_once(SpellRegistration, []
    {
        ClassSpellEntry
            .WithId(CLASS_SPELL_ID)
            .WithEffect(0, SPELL_EFFECT_APPLY_AURA, SPELL_AURA_MOD_INCREASE_HEALTH)
            .WithEffectBasePoints(0, 100)
            .WithEffectImplicitTargetA(0, TARGET_UNIT_CASTER);
        GlobalSpellEntry
            .WithId(GLOBAL_SPELL_ID)
            .WithEffect(0, SPELL_EFFECT_APPLY_AURA, SPELL_AURA_MOD_INCREASE_HEALTH)
            .WithEffectBasePoints(0, 200)
            .WithEffectImplicitTargetA(0, TARGET_UNIT_CASTER);
        SharedSpellEntry
            .WithId(SHARED_SPELL_ID)
            .WithEffect(0, SPELL_EFFECT_APPLY_AURA, SPELL_AURA_MOD_INCREASE_HEALTH)
            .WithEffectBasePoints(0, 300)
            .WithEffectImplicitTargetA(0, TARGET_UNIT_CASTER);
        ClassSpell = sSpellMgr->RegisterRuntimeSpell(*ClassSpellEntry.Get());
        GlobalSpell = sSpellMgr->RegisterRuntimeSpell(*GlobalSpellEntry.Get());
        SharedSpell = sSpellMgr->RegisterRuntimeSpell(*SharedSpellEntry.Get());
    });
}

class LoomSetOwnershipPlayerTest : public IntegrationTestFixture
{
protected:
    void SetUp() override
    {
        IntegrationTestFixture::SetUp();
        EnsureLoomScripts();
        EnsureRuntimeSpells();
        ASSERT_NE(ClassSpell, nullptr);
        ASSERT_NE(GlobalSpell, nullptr);
        ASSERT_NE(SharedSpell, nullptr);

        InstallItem(CLASS_ITEM_ID, 1u << (CLASS_MAGE - 1), CLASS_SET_ID);
        InstallItem(GLOBAL_ITEM_ID, 0xFFFFFFFF, GLOBAL_SET_ID);
        InstallItem(MAGE_ITEM_2_ID, 1u << (CLASS_MAGE - 1), MAGE_SET_2_ID);
        InstallSet(CLASS_SET_ID, CLASS_ITEM_ID, {CLASS_SPELL_ID, SHARED_SPELL_ID});
        InstallSet(GLOBAL_SET_ID, GLOBAL_ITEM_ID, {GLOBAL_SPELL_ID, SHARED_SPELL_ID});
        InstallSet(MAGE_SET_2_ID, MAGE_ITEM_2_ID, {CLASS_SPELL_ID, SHARED_SPELL_ID});
    }

    void TearDown() override
    {
        IntegrationTestFixture::TearDown();

        sItemSetStore.SetEntry(CLASS_SET_ID, nullptr);
        sItemSetStore.SetEntry(GLOBAL_SET_ID, nullptr);
        sItemSetStore.SetEntry(MAGE_SET_2_ID, nullptr);

        auto* templates = const_cast<std::vector<ItemTemplate*>*>(sObjectMgr->GetItemTemplateStoreFast());
        for (ItemTemplate* item : _items)
        {
            if (item->ItemId < templates->size())
                (*templates)[item->ItemId] = nullptr;
            delete item;
        }
        _items.clear();
    }

    static void AddSetEffect(TestPlayer* player, std::uint32_t setId, SpellInfo const* spell)
    {
        auto* effect = new ItemSetEffect{};
        effect->setid = setId;
        effect->item_count = 1;
        effect->spells[0] = const_cast<SpellInfo*>(spell);
        player->ItemSetEff.push_back(effect);
    }

private:
    void InstallItem(std::uint32_t id, std::uint32_t allowableClass, std::uint32_t setId)
    {
        auto* item = new ItemTemplate{};
        item->ItemId = id;
        item->AllowableClass = allowableClass;
        item->ItemSet = setId;

        auto* templates = const_cast<std::vector<ItemTemplate*>*>(sObjectMgr->GetItemTemplateStoreFast());
        if (templates->size() <= id)
            templates->resize(id + 1, nullptr);
        (*templates)[id] = item;
        _items.push_back(item);
    }

    static void InstallSet(std::uint32_t id, std::uint32_t itemId, std::initializer_list<std::uint32_t> spellIds)
    {
        auto* set = new ItemSetEntry{};
        set->itemId[0] = itemId;
        std::uint32_t index = 0;
        for (std::uint32_t spellId : spellIds)
        {
            set->spells[index] = spellId;
            set->items_to_triggerspell[index] = 1;
            ++index;
        }
        sItemSetStore.SetEntry(id, set);
    }

    std::vector<ItemTemplate*> _items;
};
}

TEST_F(LoomSetOwnershipPlayerTest, ClassAuraTogglesWithSecondaryWhileGlobalAuraStays)
{
    TestPlayer* player = CreateTestPlayer();
    player->SetByteValue(UNIT_FIELD_BYTES_0, 1, CLASS_WARRIOR);
    player->SetLevel(80);

    AddSetEffect(player, CLASS_SET_ID, ClassSpell);
    AddSetEffect(player, GLOBAL_SET_ID, GlobalSpell);
    player->ItemSetEff.back()->spells[1] = SharedSpell;
    player->ItemSetEff[player->ItemSetEff.size() - 2]->spells[1] = SharedSpell;

    ASSERT_NE(player->AddAura(ClassSpell, 1, player), nullptr);
    ASSERT_NE(player->AddAura(GlobalSpell, 1, player), nullptr);
    ASSERT_NE(player->AddAura(SharedSpell, 1, player), nullptr);
    ASSERT_TRUE(player->HasAura(CLASS_SPELL_ID));
    ASSERT_TRUE(player->HasAura(GLOBAL_SPELL_ID));
    ASSERT_TRUE(player->HasAura(SHARED_SPELL_ID));
    EXPECT_TRUE(CanApplySetSpell(*player, *SharedSpell, CLASS_DEATH_KNIGHT));

    // Warrior with a Death Knight secondary cannot use a Mage-owned set.
    player->SetSecondaryClass(CLASS_DEATH_KNIGHT);
    RefreshSetBonuses(*player, CLASS_DEATH_KNIGHT);
    EXPECT_FALSE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(GLOBAL_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    // Switching the secondary to Mage enables the class aura again.
    player->SetSecondaryClass(CLASS_MAGE);
    RefreshSetBonuses(*player, CLASS_MAGE);
    EXPECT_TRUE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(GLOBAL_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    // Switching back removes it without touching the global set aura.
    player->SetSecondaryClass(CLASS_DEATH_KNIGHT);
    RefreshSetBonuses(*player, CLASS_DEATH_KNIGHT);
    EXPECT_FALSE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(GLOBAL_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));
}

TEST_F(LoomSetOwnershipPlayerTest, SharedClassAuraRequiresActiveOwnerWithoutGlobalSet)
{
    TestPlayer* player = CreateTestPlayer();
    player->SetByteValue(UNIT_FIELD_BYTES_0, 1, CLASS_WARRIOR);
    player->SetLevel(80);

    AddSetEffect(player, CLASS_SET_ID, ClassSpell);
    player->ItemSetEff.back()->spells[1] = SharedSpell;

    ASSERT_NE(player->AddAura(ClassSpell, 1, player), nullptr);
    ASSERT_NE(player->AddAura(SharedSpell, 1, player), nullptr);
    EXPECT_FALSE(CanApplySetSpell(*player, *SharedSpell, CLASS_DEATH_KNIGHT));

    // Without a global set claiming the shared spell, the class set owns it.
    player->SetSecondaryClass(CLASS_DEATH_KNIGHT);
    RefreshSetBonuses(*player, CLASS_DEATH_KNIGHT);
    EXPECT_FALSE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_FALSE(player->HasAura(SHARED_SPELL_ID));

    player->SetSecondaryClass(CLASS_MAGE);
    RefreshSetBonuses(*player, CLASS_MAGE);
    EXPECT_TRUE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));
}

TEST_F(LoomSetOwnershipPlayerTest, RealSetEquipAndUnequipPreservesSharedGlobalAura)
{
    TestPlayer* player = CreateTestPlayer();
    player->SetByteValue(UNIT_FIELD_BYTES_0, 1, CLASS_WARRIOR);
    player->SetLevel(80);
    player->SetSecondaryClass(CLASS_DEATH_KNIGHT);

    auto* classItem = new Item();
    ASSERT_TRUE(classItem->Create(CLASS_ITEM_ID, CLASS_ITEM_ID, player));
    AddItemsSetItem(player, classItem);
    EXPECT_FALSE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_FALSE(player->HasAura(SHARED_SPELL_ID));

    auto* globalItem = new Item();
    ASSERT_TRUE(globalItem->Create(GLOBAL_ITEM_ID, GLOBAL_ITEM_ID, player));
    AddItemsSetItem(player, globalItem);
    EXPECT_FALSE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(GLOBAL_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    player->SetSecondaryClass(CLASS_MAGE);
    RefreshSetBonuses(*player, CLASS_MAGE);
    EXPECT_TRUE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    RemoveItemsSetItem(player, classItem->GetTemplate());
    EXPECT_FALSE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(GLOBAL_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    player->SetSecondaryClass(CLASS_DEATH_KNIGHT);
    RefreshSetBonuses(*player, CLASS_DEATH_KNIGHT);
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));
    EXPECT_TRUE(CanRemoveSetSpell(*player, *GlobalSpell, CLASS_DEATH_KNIGHT, GLOBAL_SET_ID));
    EXPECT_TRUE(CanRemoveSetSpell(*player, *SharedSpell, CLASS_DEATH_KNIGHT, GLOBAL_SET_ID));

    RemoveItemsSetItem(player, globalItem->GetTemplate());
    EXPECT_FALSE(player->HasAura(GLOBAL_SPELL_ID));
    EXPECT_FALSE(player->HasAura(SHARED_SPELL_ID));

    delete classItem;
    delete globalItem;
}

TEST_F(LoomSetOwnershipPlayerTest, SameOwnerSharedAuraSurvivesRemovingOneSet)
{
    TestPlayer* player = CreateTestPlayer();
    player->SetByteValue(UNIT_FIELD_BYTES_0, 1, CLASS_WARRIOR);
    player->SetLevel(80);
    player->SetSecondaryClass(CLASS_MAGE);

    auto* classItem = new Item();
    ASSERT_TRUE(classItem->Create(CLASS_ITEM_ID, CLASS_ITEM_ID, player));
    AddItemsSetItem(player, classItem);
    EXPECT_TRUE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    auto* mageItem = new Item();
    ASSERT_TRUE(mageItem->Create(MAGE_ITEM_2_ID, MAGE_ITEM_2_ID, player));
    AddItemsSetItem(player, mageItem);
    EXPECT_TRUE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    // The second Mage set still grants both spells after the first is removed.
    RemoveItemsSetItem(player, classItem->GetTemplate());
    EXPECT_TRUE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_TRUE(player->HasAura(SHARED_SPELL_ID));

    RemoveItemsSetItem(player, mageItem->GetTemplate());
    EXPECT_FALSE(player->HasAura(CLASS_SPELL_ID));
    EXPECT_FALSE(player->HasAura(SHARED_SPELL_ID));

    delete classItem;
    delete mageItem;
}
