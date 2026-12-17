#ifndef MOD_LOOM_PERK_CATALOG_H
#define MOD_LOOM_PERK_CATALOG_H

#include "Define.h"

#include <array>
#include <algorithm>
#include <optional>
#include <string_view>

namespace Loom
{
enum class PerkCategory : uint8
{
    Offensive = 0,
    Defensive = 1,
    Support = 2,
    ClassFocused = 3,
    Utility = 4
};

struct PerkDefinition
{
    uint16 id;
    PerkCategory category;
    std::string_view name;
    std::string_view description;
    std::string_view icon;
    std::string_view receiptPurpose;
    uint8 maxRank;
    uint32 firstRankCost;
    uint32 rankCostStep;
    bool purchasable;
    std::string_view capstoneName{};
    std::string_view capstoneDescription{};
};

inline std::array<PerkDefinition, 63> const& GetPerkCatalog()
{
    static constexpr std::array<PerkDefinition, 63> catalog = {{
#include "LoomSharedPerkDefinitions.inc"
        {2001, PerkCategory::Defensive, "Bound Heart (Legacy)", "+1% maximum health per rank.",
            "Interface\\Icons\\Spell_Holy_Devotion", "perk.bound_heart", 5, 100, 100, true},
        {4001, PerkCategory::ClassFocused, "First Calling", "+1% primary-class ability damage per rank.",
            "Interface\\Icons\\Spell_Arcane_ArcaneResilience", "perk.first_calling", 5, 100, 100, false},
        {4002, PerkCategory::ClassFocused, "Deep Practice", "+1% primary-class resource regeneration per rank.",
            "Interface\\Icons\\Spell_Nature_Rejuvenation", "perk.deep_practice", 5, 100, 100, false},
    }};
    return catalog;
}

inline PerkDefinition const* FindPerk(uint16 id)
{
    for (PerkDefinition const& perk : GetPerkCatalog())
        if (perk.id == id)
            return &perk;
    return nullptr;
}

inline std::optional<uint64> NextRankCost(PerkDefinition const& perk, uint8 currentRank)
{
    if (currentRank >= perk.maxRank)
        return std::nullopt;
    return uint64(perk.firstRankCost) + uint64(perk.rankCostStep) * currentRank;
}

inline float BoundHeartMaxHealth(float base, uint8 rank)
{
    return std::min(base * (1.0f + 0.01f * rank), 4294967040.0f);
}
}

#endif
