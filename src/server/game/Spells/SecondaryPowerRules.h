#ifndef SECONDARY_POWER_RULES_H
#define SECONDARY_POWER_RULES_H

#include "SharedDefines.h"

#include <algorithm>
#include <climits>
#include <cstdint>

// A projected secondary spell keeps its authored cost but pays the caster's
// primary resource. One rune is the bridge between resources:
//   one rune = 8% base mana = 100/6 rage = 15 energy = 12 focus = 15 runic power.
// Rage is stored in tenths and a full bar is 100 without talents (1000 tenths),
// so six runes must fit one bar: 1000 / 6 = 166 tenths per rune (996 for six).
// Mana costs are a fraction of the class that authored them, so the native and
// primary sides carry separate base-mana references.
namespace Loom::SecondaryPower
{
constexpr int32 ManaPctPerRune = 8;
constexpr int32 RagePerRune = 1000 / 6;
constexpr int32 EnergyPerRune = 15;
constexpr int32 FocusPerRune = 12;
constexpr int32 RunicPerRune = 150;

struct Pools
{
    uint32 NativeBaseMana{};  // secondary class, for the spell's authored mana cost
    uint32 PrimaryBaseMana{}; // caster class, when the primary resource is mana
    uint32 MaxMana{};
    uint32 MaxRage{};
    uint32 MaxEnergy{};
    uint32 MaxFocus{};
    uint32 MaxRunic{};
};

// Native units for one rune on the requested side. Mana is a percentage, so it
// uses that side's base pool; a zero pool means the exchange is unsupported.
constexpr int32 NativePerRune(Powers power, Pools const& pools, bool primary)
{
    switch (power)
    {
        case POWER_MANA:
        {
            uint32 const base = primary ? pools.PrimaryBaseMana : pools.NativeBaseMana;
            return int32(base * uint32(ManaPctPerRune) / 100);
        }
        case POWER_RAGE: return RagePerRune;
        case POWER_ENERGY: return EnergyPerRune;
        case POWER_FOCUS: return FocusPerRune;
        case POWER_RUNIC_POWER: return RunicPerRune;
        default: return 0;
    }
}

// A rune cost is expressed in runes, not in the native power's units.
inline int32 FromRunes(Powers primary, int32 runes, Pools const& pools)
{
    if (runes <= 0) return 0;
    int32 const perRune = NativePerRune(primary, pools, true);
    if (!perRune) return -1;
    return perRune * runes;
}

// Converts a computed native cost. Returns -1 when the pair is unsupported;
// a positive native cost always produces at least one point of the primary.
// Health is never converted: a health-cost spell keeps paying health.
inline int32 Convert(Powers native, int32 cost, Powers primary, Pools const& pools)
{
    if (cost <= 0) return 0;
    if (native == primary) return cost;
    if (native == POWER_HEALTH) return cost;
    if (primary == POWER_HEALTH) return -1;

    int32 const nativeRune = NativePerRune(native, pools, false);
    int32 const primaryRune = NativePerRune(primary, pools, true);
    if (!nativeRune || !primaryRune) return -1;
    int64 const converted = (int64(cost) * primaryRune + nativeRune / 2) / nativeRune;
    return converted > 0 ? int32(std::min<int64>(converted, INT32_MAX)) : 1;
}
}

#endif
