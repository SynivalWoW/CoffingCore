#include "LoomPairNames.h"

#include "AscensionCoATalentData.h"
#include "AscensionSpecLoot.h"
#include "AscensionSpecialization.h"
#include "LoomDualClass.h"
#include "LoomSecondaryTalents.h"
#include "PairStatMask.h"
#include "Player.h"

#include <array>
#include <map>
#include <mutex>
#include <string>
#include <utility>

namespace Loom::PairNames
{
namespace
{
// Ordered by CoAC ChrClasses id. Keep byte-identical with LoomPairNames.lua;
// tests/test_loom_pair_names.py fails on any divergence.
constexpr std::array<std::array<char const*, 2>, 33> Motifs{{
    {"", ""},
    {"Iron", "Vanguard"},
    {"Hallowed", "Justicar"},
    {"Wild", "Stalker"},
    {"Veiled", "Cutthroat"},
    {"Sacred", "Confessor"},
    {"Runebound", "Deathlord"},
    {"Totemic", "Stormcaller"},
    {"Arcane", "Magister"},
    {"Nether", "Hexbinder"},
    {"Unbound", "Paragon"},
    {"Verdant", "Shapekeeper"},
    {"Savage", "Ravager"},
    {"Voodoo", "Hexspeaker"},
    {"Fel", "Glaivebearer"},
    {"Ashen", "Inquisitor"},
    {"Tempest", "Thunderlord"},
    {"Xorothian", "Dreadknight"},
    {"Stone", "Aegis"},
    {"Consecrated", "Crusader"},
    {"Sanguine", "Arcanist"},
    {"Thorn", "Trailwarden"},
    {"Timeless", "Epochweaver"},
    {"Grave", "Lichbinder"},
    {"Cinder", "Flameweaver"},
    {"Twilight", "Harbinger"},
    {"Astral", "Stargazer"},
    {"Solar", "Lightbringer"},
    {"Clockwork", "Artificer"},
    {"Venom", "Fangcaller"},
    {"Umbral", "Soulreaver"},
    {"Primal", "Beastlord"},
    {"Glyphforged", "Runesmith"},
}};

// The primary side of a pair. Custom classes answer through the active
// advancement specialization; stock classes keep the 3.3.5 talent trees, so
// their active tree is the highest-points talent tab, resolved through
// TalentTab.dbc. A missing profile contributes nothing rather than a guess.
std::array<std::uint8_t, 3> PrimaryProfile(Player const* player)
{
    // Hero has one nominal ChrSpecs row, but its real stat follows the
    // wildcard build it copies; a fixed profile is never a valid answer.
    if (player->getClass() == CLASS_HERO)
        return {};
    if (IsAscensionCustomClassId(player->getClass()))
    {
        if (AscensionCompatData::CoASpecProfile const* profile = AscensionCompatData::GetCoASpecProfile(
                GetAscensionActiveSpecialization(player), player->getClass()))
            return profile->PrimaryStats;
        return AscensionSpecLoot::ActivePrimaryStats(player);
    }
    if (AscensionCompatData::CoASpecProfile const* profile =
            AscensionCompatData::GetCoAClassTabProfile(player->getClass(), player->GetMostPointsTalentTree()))
        return profile->PrimaryStats;
    return {};
}

std::string_view Override(std::uint32_t primary, std::uint32_t secondary)
{
    if (primary == 8 && secondary == 1) return "Spellblade";
    if (primary == 1 && secondary == 8) return "Runebreaker";
    if (primary == 23 && secondary == 17) return "Xorothian Lichlord";
    if (primary == 17 && secondary == 23) return "Graveforged Dreadknight";
    return {};
}
}

// The reserved block is spelled out here for the client and in PairStatMask.h
// for the aura handler; a renumber in one place must not desync the other.
static_assert(FirstSpell == LoomPairStat::FirstSpell && LastSpell == LoomPairStat::LastSpell,
    "Loom pair spell block must match PairStatMask.h");

bool Valid(std::uint32_t primary, std::uint32_t secondary)
{
    return primary >= 1 && primary <= 32 && secondary >= 1 && secondary <= 32 &&
        primary != secondary;
}

std::string_view Name(std::uint32_t primary, std::uint32_t secondary)
{
    if (!Valid(primary, secondary))
        return {};
    if (auto override = Override(primary, secondary); !override.empty())
        return override;
    // The Lua table is indexed by the secondary's first motif and the
    // primary's second: "Arcane" .. " " .. "Deathlord".
    static std::map<std::pair<std::uint32_t, std::uint32_t>, std::string> cache;
    static std::mutex mutex;
    std::lock_guard lock(mutex);
    auto key = std::make_pair(primary, secondary);
    auto found = cache.find(key);
    if (found != cache.end())
        return found->second;
    std::string value = std::string(Motifs[secondary][0]) + " " + Motifs[primary][1];
    return cache.emplace(key, std::move(value)).first->second;
}

std::uint32_t StatMask(Player const* player)
{
    if (!player)
        return 0;

    // Primary side: the active primary specialization profile. A missing
    // profile contributes nothing rather than a guessed default. Hero is the
    // exception: it owns no fixed profile, so its half is empty instead of
    // fatal and the secondary half still applies.
    std::array<std::uint8_t, 3> const primary = PrimaryProfile(player);
    if (primary == std::array<std::uint8_t, 3>{} && !PrimaryProfileOptional(player->getClass()))
        return 0;
    std::uint32_t const mask = LoomPairStat::Mask(primary);

    auto secondary = DualClass::GetSecondaryClass(player);
    if (!secondary)
        return 0;
    if (*secondary == CLASS_HERO)
        return mask; // Hero secondary keeps only the primary profile.
    std::uint32_t const spec = DualClass::GetSecondaryTalentSpec(player);
    if (!spec)
        return 0;
    if (AscensionCompatData::CoASpecProfile const* profile =
            AscensionCompatData::GetCoASpecProfile(spec, *secondary))
    {
        if (profile->PrimaryStats == std::array<std::uint8_t, 3>{})
            return 0;
        return mask | LoomPairStat::Mask(profile->PrimaryStats);
    }
    return 0; // No matching specialization profile.
}
}
