#pragma once
#include <algorithm>
#include <cstdint>

namespace Loom
{
constexpr std::uint8_t CarrionCount(unsigned base, unsigned rank, unsigned stackLimit, unsigned tenthRoll)
{
    unsigned const tenths = base * std::min(rank, 20u);
    return static_cast<std::uint8_t>(std::min({255u, stackLimit,
        base + tenths / 10 + (tenthRoll < tenths % 10 ? 1u : 0u)}));
}
}
