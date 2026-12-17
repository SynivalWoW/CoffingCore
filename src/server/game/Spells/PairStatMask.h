#ifndef ACORE_PAIR_STAT_MASK_H
#define ACORE_PAIR_STAT_MASK_H

#include "Define.h"
#include "ItemTemplate.h"

#include <array>

namespace LoomPairStat
{
constexpr uint32 FirstSpell = 129247;
constexpr uint32 LastSpell = 129277;

// ChrSpecs stores item-mod values; the pair aura mask counts
// SPELL_AURA_MOD_STAT indexes (Strength 0 .. Spirit 4). Translating by value
// instead of shifting the item-mod value keeps every stat on its own bit.
constexpr uint32 StatBit(int32 itemMod)
{
    switch (itemMod)
    {
        case ITEM_MOD_STRENGTH: return 0;
        case ITEM_MOD_AGILITY: return 1;
        case ITEM_MOD_STAMINA: return 2;
        case ITEM_MOD_INTELLECT: return 3;
        case ITEM_MOD_SPIRIT: return 4;
        default: return 5;
    }
}

template <typename Stat>
constexpr uint32 Mask(std::array<Stat, 3> const& itemMods)
{
    uint32 mask = 0;
    for (Stat itemMod : itemMods)
    {
        uint32 const bit = StatBit(static_cast<int32>(itemMod));
        if (bit < 5)
            mask |= uint32(1) << bit;
    }
    return mask;
}

constexpr bool IsPairSpell(uint32 spell)
{
    return spell >= FirstSpell && spell <= LastSpell;
}

constexpr bool Applies(int32 misc, int32 stat, uint32 spell)
{
    if (IsPairSpell(spell))
        return misc >= 1 && misc <= 31 && (misc & (1 << stat));
    if (misc == -1)
        return true;
    if (misc >= 0 && misc <= 4)
        return misc == stat;
    return misc >= 5 && misc <= 31 && (misc & (1 << stat));
}
}

#endif
