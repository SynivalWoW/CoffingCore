#include "LoomSecondaryOwnership.h"

#include "DBCStores.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"

#include <unordered_map>

namespace Loom::DualClass
{
std::uint8_t OwnerForSet(SetOwnership const& ownership)
{
    std::uint8_t itemOwner = 0;
    std::array<std::uint32_t, 10> broadMasks{};
    std::size_t broadMaskCount = 0;
    for (std::uint32_t mask : ownership.ItemClassMasks)
    {
        if (!mask || mask == 0xFFFFFFFF)
            continue;

        // An item restricted to one class identifies the set. Broader masks
        // (for example 0x7FFF used by unrestricted tier pieces) do not create
        // a conflicting owner; they only have to include the identified owner.
        std::uint8_t const owner = SingleClassFromMask(mask);
        if (!owner)
        {
            broadMasks[broadMaskCount++] = mask;
            continue;
        }
        if (itemOwner && itemOwner != owner)
            return 0;
        itemOwner = owner;
    }

    if (itemOwner)
    {
        for (std::size_t i = 0; i < broadMaskCount; ++i)
            if (!(broadMasks[i] & (std::uint32_t(1) << (itemOwner - 1))))
                return 0;
        return itemOwner;
    }

    // A set whose items only carry broad restrictions has no reliable item
    // owner. Do not guess from its bonuses; keep it global.
    return 0;
}

std::uint8_t OwnerForSet(ItemSetEntry const* set)
{
    if (!set)
        return 0;

    SetOwnership ownership;
    for (std::size_t i = 0; i < ownership.ItemClassMasks.size(); ++i)
        if (ItemTemplate const* item = sObjectMgr->GetItemTemplate(set->itemId[i]))
            ownership.ItemClassMasks[i] = item->AllowableClass;
    return OwnerForSet(ownership);
}

namespace
{
std::unordered_map<std::uint32_t, std::uint8_t> const& SetSpellOwners()
{
    static std::unordered_map<std::uint32_t, std::uint8_t> const owners = []
    {
        std::unordered_map<std::uint32_t, std::uint8_t> result;
        for (std::uint32_t id = 0; id < sItemSetStore.GetNumRows(); ++id)
        {
            ItemSetEntry const* set = sItemSetStore.LookupEntry(id);
            if (!set)
                continue;
            std::uint8_t const owner = OwnerForSet(set);
            for (std::uint32_t spell : set->spells)
            {
                if (!spell)
                    continue;
                auto [found, inserted] = result.emplace(spell, owner);
                if (!inserted && found->second != owner)
                    found->second = 0;
            }
        }
        return result;
    }();
    return owners;
}

struct SharedSpellClaims
{
    bool claimed = false;
    bool allowed = false;
};

// A spell shared by sets has no single static owner. The equipped set supplies
// the context: a global set always grants it, a class set only while active.
// Membership comes from the set definition, not ItemSetEffect::spells:
// Item::AddItemsSetItem applies the spell before storing it in that array.
SharedSpellClaims ScanEquippedSetsForSharedSpell(Player const& player, std::uint32_t spellId,
    std::uint8_t secondaryClass, std::uint32_t excludedSetId = 0)
{
    SharedSpellClaims claims;
    for (ItemSetEffect* effect : player.ItemSetEff)
    {
        if (!effect || !effect->item_count || effect->setid == excludedSetId)
            continue;
        ItemSetEntry const* set = sItemSetStore.LookupEntry(effect->setid);
        if (!set)
            continue;
        bool containsSpell = false;
        for (std::size_t i = 0; i < MAX_ITEM_SET_SPELLS; ++i)
        {
            if (set->spells[i] == spellId && set->items_to_triggerspell[i] <= effect->item_count)
            {
                containsSpell = true;
                break;
            }
        }
        if (!containsSpell)
            continue;
        claims.claimed = true;
        std::uint8_t const setOwner = OwnerForSet(set);
        if (!setOwner || IsActiveOwner(player.getClass(), secondaryClass, setOwner))
        {
            claims.allowed = true;
            break;
        }
    }
    return claims;
}

bool SharedSpellAllowedByEquippedSets(Player const& player, std::uint32_t spellId,
    std::uint8_t secondaryClass)
{
    SharedSpellClaims const claims = ScanEquippedSetsForSharedSpell(player, spellId, secondaryClass);
    return claims.allowed || !claims.claimed;
}

// Removal only looks at other sets: none left granting the spell means remove;
// a global set or another active class set still granting it means keep.
bool OtherEquippedSetGrantsSharedSpell(Player const& player, std::uint32_t spellId,
    std::uint8_t secondaryClass, std::uint32_t excludedSetId)
{
    return ScanEquippedSetsForSharedSpell(player, spellId, secondaryClass, excludedSetId).allowed;
}
}

bool CanApplySetSpell(Player const& player, SpellInfo const& spell, std::uint8_t secondaryClass)
{
    if (!spell.Id)
        return true;
    auto const& owners = SetSpellOwners();
    auto const found = owners.find(spell.Id);
    if (found == owners.end())
        return true;
    if (found->second)
        return IsActiveOwner(player.getClass(), secondaryClass, found->second);
    return SharedSpellAllowedByEquippedSets(player, spell.Id, secondaryClass);
}

bool CanApplySetSpellForSet(Player const& player, SpellInfo const& spell, std::uint8_t secondaryClass,
    std::uint32_t setid)
{
    if (!CanApplySetSpell(player, spell, secondaryClass))
        return false;
    auto const found = SetSpellOwners().find(spell.Id);
    // A shared grant already supplied by another equipped set must not be cast
    // again: a second cast can reset a global set's proc, stack or cooldown.
    return found == SetSpellOwners().end() || found->second ||
        !OtherEquippedSetGrantsSharedSpell(player, spell.Id, secondaryClass, setid);
}

bool CanRemoveSetSpell(Player const& player, SpellInfo const& spell, std::uint8_t secondaryClass,
    std::uint32_t setid)
{
    return !OtherEquippedSetGrantsSharedSpell(player, spell.Id, secondaryClass, setid);
}

void RefreshSetBonuses(Player& player, std::uint8_t secondaryClass)
{
    auto const& owners = SetSpellOwners();

    // Global sets are left untouched: their auras were applied by the normal
    // equip path, and removing them here would reset proc, cooldown and stack
    // state on every secondary change. Class sets are reconciled in place.
    for (ItemSetEffect* effect : player.ItemSetEff)
    {
        if (!effect)
            continue;
        ItemSetEntry const* set = sItemSetStore.LookupEntry(effect->setid);
        std::uint8_t const setOwner = OwnerForSet(set);
        if (!setOwner)
            continue;
        bool const scriptAllows = sScriptMgr->OnPlayerCanApplyEquipSpellsItemSet(&player, effect);
        bool const active = SetBonusAllowed(scriptAllows, player.getClass(), secondaryClass, setOwner);
        for (SpellInfo const* spell : effect->spells)
        {
            if (!spell)
                continue;
            auto const found = owners.find(spell->Id);
            if (found == owners.end())
                continue;
            if (!found->second)
            {
                // Apply a shared spell only once. A global or same-owner set
                // that already grants it must keep its proc, cooldown and stack
                // state untouched when another set becomes active.
                bool const otherGrants = OtherEquippedSetGrantsSharedSpell(
                    player, spell->Id, secondaryClass, effect->setid);
                if (active && !otherGrants)
                    player.ApplyEquipSpell(spell, nullptr, true, false, effect->setid);
                else if (!active && !otherGrants)
                    player.ApplyEquipSpell(spell, nullptr, false, false, effect->setid);
                continue;
            }
            if (found->second != setOwner)
                continue;
            player.ApplyEquipSpell(spell, nullptr, false, false, effect->setid);
            if (active)
                player.ApplyEquipSpell(spell, nullptr, true, false, effect->setid);
        }
    }
}
}
