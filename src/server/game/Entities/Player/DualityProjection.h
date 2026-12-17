#pragma once
#include <array>
#include <cstdint>

namespace DualityProjection
{
enum class Action { None, Apply, Remove };
inline constexpr std::array<std::uint32_t, 3> Spells{129243, 129245, 129246};
constexpr bool Contains(std::uint32_t id)
{
    for (auto spell : Spells)
        if (spell == id)
            return true;
    return false;
}
constexpr Action Decide(bool enabled, bool usable, bool native, bool present, bool ours)
{
    if (native)
        return Action::None;
    if (enabled && usable)
        return present ? Action::None : Action::Apply;
    return present && ours ? Action::Remove : Action::None;
}
}
