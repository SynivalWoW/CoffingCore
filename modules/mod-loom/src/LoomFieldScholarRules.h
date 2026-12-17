#ifndef MOD_LOOM_FIELD_SCHOLAR_RULES_H
#define MOD_LOOM_FIELD_SCHOLAR_RULES_H

#include <algorithm>
#include <cstdint>
#include <limits>

namespace Loom
{
constexpr std::uint8_t FieldScholarMaxRank = 20;

constexpr std::uint32_t FieldScholarObjectiveXP(std::uint32_t amount, std::uint8_t rank)
{
    std::uint64_t const xp = amount;
    std::uint64_t const bonus = xp * std::min(rank, FieldScholarMaxRank) / 100;
    return static_cast<std::uint32_t>(std::min<std::uint64_t>(xp + bonus,
        std::numeric_limits<std::uint32_t>::max()));
}

constexpr std::uint32_t FieldScholarCappedCredit(std::uint32_t amount, std::uint8_t rank)
{
    return rank == FieldScholarMaxRank ? amount : 0;
}
}

#endif
