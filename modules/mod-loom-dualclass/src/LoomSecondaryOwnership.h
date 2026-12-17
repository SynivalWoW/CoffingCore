#ifndef LOOM_SECONDARY_OWNERSHIP_H
#define LOOM_SECONDARY_OWNERSHIP_H

#include <array>
#include <cstdint>

struct ItemSetEntry;
class Player;
class SpellInfo;

namespace Loom::DualClass
{
constexpr std::uint8_t HeroClass = 10;

// A class-owned grant is active when its owner is the native class or the
// selected secondary. Hero projects every source, so it keeps all class grants
// available while its own spec and purchase rules still apply.
constexpr bool IsActiveOwner(std::uint8_t nativeClass, std::uint8_t secondaryClass,
    std::uint8_t ownerClass)
{
    if (!ownerClass)
        return true;
    if (ownerClass == nativeClass)
        return true;
    return secondaryClass &&
        (secondaryClass == ownerClass || secondaryClass == HeroClass);
}

constexpr std::uint8_t SingleClassFromMask(std::uint32_t mask)
{
    if (!mask || (mask & (mask - 1)))
        return 0;
    for (std::uint8_t classId = 1; classId <= 32; ++classId)
        if (mask == (std::uint32_t(1) << (classId - 1)))
            return classId;
    return 0;
}

struct SetOwnership
{
    std::array<std::uint32_t, 10> ItemClassMasks{};
};

// Class ownership comes only from a single-class item restriction. Spell
// families are not authoritative: real all-class sets share class families,
// and missing item rows cannot be resolved safely from their bonuses.
// Conflicting owners or broad multi-class masks leave the set global.
std::uint8_t OwnerForSet(SetOwnership const& ownership);
std::uint8_t OwnerForSet(ItemSetEntry const* set);

constexpr bool SetBonusAllowed(bool scriptAllows, std::uint8_t nativeClass,
    std::uint8_t secondaryClass, std::uint8_t ownerClass)
{
    return scriptAllows && IsActiveOwner(nativeClass, secondaryClass, ownerClass);
}

bool CanApplySetSpell(Player const& player, SpellInfo const& spell, std::uint8_t secondaryClass);
bool CanApplySetSpellForSet(Player const& player, SpellInfo const& spell, std::uint8_t secondaryClass,
    std::uint32_t setid);
bool CanRemoveSetSpell(Player const& player, SpellInfo const& spell, std::uint8_t secondaryClass,
    std::uint32_t setid);
void RefreshSetBonuses(Player& player, std::uint8_t secondaryClass);
}

#endif
