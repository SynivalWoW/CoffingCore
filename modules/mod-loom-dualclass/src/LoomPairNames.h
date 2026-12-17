#ifndef LOOM_PAIR_NAMES_H
#define LOOM_PAIR_NAMES_H

#include "SharedDefines.h"

#include <array>
#include <cstdint>
#include <string_view>

class Player;

namespace Loom::PairNames
{
// True when both ids are real CoA classes and the pair is not a mirror.
bool Valid(std::uint32_t primary, std::uint32_t secondary);

// Full combo name: directional override first, then
// motifs[secondary][0] .. " " .. motifs[primary][1].
std::string_view Name(std::uint32_t primary, std::uint32_t secondary);

// Hero copies a wildcard build and owns no fixed profile, so its missing half
// must not suppress the other half of the pair.
constexpr bool PrimaryProfileOptional(std::uint32_t playerClass)
{
    return playerClass == CLASS_HERO;
}

// Bit i is set for stat index i (0 Strength, 1 Agility, 2 Stamina,
// 3 Intellect, 4 Spirit). 0 means "no buff": a missing profile is never
// guessed into a default.
std::uint32_t StatMask(Player const* player);

// Reserved client block: mask 1..31 maps to 129246 + mask.
constexpr std::uint32_t FirstSpell = 129247;
constexpr std::uint32_t LastSpell = 129277;
constexpr std::uint32_t SpellForMask(std::uint32_t mask)
{
    return mask >= 1 && mask <= 31 ? FirstSpell + mask - 1 : 0;
}
}

#endif
