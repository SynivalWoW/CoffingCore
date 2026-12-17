#ifndef LOOM_PARAGON_GRAPH_H
#define LOOM_PARAGON_GRAPH_H

#include <algorithm>
#include <array>
#include <charconv>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

namespace Loom::Paragon
{
enum class Tree : std::uint8_t { Paragon = 1, Ascendance = 2 };
enum class Effect : std::uint8_t { Health, Damage, Healing, Mitigation, Stamina, Primary, Count };

// Diablo IV caps a character at five boards including the starting board.
// Loom ships three boards per class and four for Druid, so the cap is
// enforced as a graph invariant with room for one future board.
inline constexpr unsigned MaxBoards = 5;

// An endless node has no practical rank cap. The ceiling exists only to keep
// receipt ranks, cost arithmetic and the cached bonus array bounded.
inline constexpr unsigned EndlessCeiling = 1000;

struct ClassTheme
{
    std::string_view name;
    std::array<std::string_view, 3> wings;
};

// Indexed by the verified CoAC playable class IDs (SharedDefines.h, 1..32).
inline constexpr std::array<ClassTheme, 33> Themes{{
    {},
    {"Warrior", {"Iron Vanguard", "Siegebreaker", "Rallying Banner"}},
    {"Paladin", {"Aegis of Dawn", "Crusader's Oath", "Beacon of Mercy"}},
    {"Hunter", {"Ironhide Bond", "Hawkeye", "Trail Mender"}},
    {"Rogue", {"Veilguard", "Deathmark", "Shroudkeeper"}},
    {"Priest", {"Hallowed Ward", "Mindfire", "Graceweaver"}},
    {"Death Knight", {"Gravewarden", "Frostbane", "Crimson Covenant"}},
    {"Shaman", {"Stoneheart", "Stormcaller", "Wellspring"}},
    {"Mage", {"Prismatic Aegis", "Arcane Vortex", "Leytender"}},
    {"Warlock", {"Soul Ward", "Netherbrand", "Soulkeeper"}},
    {"Hero", {"Way of Resolve", "Way of Might", "Way of Grace"}},
    {"Druid", {"Ironbark", "Wildfang", "Dreamtender"}},
    {"Barbarian", {"Ironhide", "Red Fury", "Clanward"}},
    {"Witch Doctor", {"Bone Ward", "Blight Hex", "Ancestor's Mercy"}},
    {"Felsworn", {"Felguard", "Dreadblade", "Pactkeeper"}},
    {"Witch Hunter", {"Silver Ward", "Sanctified Shot", "Lantern Keeper"}},
    {"Stormbringer", {"Gale Ward", "Thunderfall", "Rainmaker"}},
    {"Knight of Xoroth", {"Obsidian Plate", "Ruinblade", "Dread Pact"}},
    {"Guardian", {"Last Bastion", "Shieldbreaker", "Shield of Fellowship"}},
    {"Templar", {"Temple Guard", "Judgment Blade", "Vigil Keeper"}},
    {"Bloodmage", {"Sanguine Ward", "Bloodflare", "Bloodwell"}},
    {"Ranger", {"Thornhide", "Eagle's Reach", "Greenpath"}},
    {"Chronomancer", {"Time Ward", "Fracture Hour", "Second Dawn"}},
    {"Necromancer", {"Ossuary Ward", "Gravefire", "Pale Benediction"}},
    {"Pyromancer", {"Ashen Carapace", "Wildfire", "Hearthkeeper"}},
    {"Cultist", {"Veil of Ash", "Profane Mark", "Keeper of Rites"}},
    {"Starcaller", {"Astral Bulwark", "Falling Star", "Starlight Well"}},
    {"Sun Cleric", {"Solar Aegis", "Scorching Word", "Dawnbringer"}},
    {"Tinker", {"Reinforced Chassis", "Overclock", "Field Medic"}},
    {"Venomancer", {"Carapace", "Virulent Bloom", "Alchemical Remedy"}},
    {"Reaper", {"Grave Mantle", "Soulcleaver", "Soul Reprieve"}},
    {"Primalist", {"Earthhide", "Feral Surge", "Grove Renewal"}},
    {"Runemaster", {"Rune of Stone", "Rune of Ruin", "Rune of Renewal"}},
}};

// Board anatomy follows a Diablo IV board: the root is the entry gate at the
// bottom edge, two rare clusters split from it, the legendary node sits at the
// centre, and the endless node lies beyond it toward the far edge.
struct Node
{
    std::uint8_t slot;
    Tree tree;
    std::uint8_t branch;
    std::uint8_t parent;
    std::uint8_t x;
    std::uint8_t y;
    std::uint8_t maxRank;
    std::uint8_t minLevel;
    std::uint32_t price;
    Effect effect;
    std::uint16_t basisPoints;
    std::string_view label;
};

inline constexpr std::array<Node, 32> Nodes{{
    {1, Tree::Paragon, 1, 0, 50, 88, 1, 10, 50, Effect::Health, 100, ""},
    {2, Tree::Paragon, 1, 1, 30, 68, 3, 12, 70, Effect::Health, 100, "Vitality"},
    {3, Tree::Paragon, 1, 1, 62, 68, 3, 12, 100, Effect::Mitigation, 100, "Steadfast"},
    {4, Tree::Paragon, 1, 3, 50, 44, 1, 15, 240, Effect::Health, 250, "Bulwark"},
    {5, Tree::Paragon, 2, 0, 50, 88, 1, 10, 50, Effect::Damage, 100, ""},
    {6, Tree::Paragon, 2, 5, 30, 68, 3, 12, 70, Effect::Health, 100, "Prepared"},
    {7, Tree::Paragon, 2, 5, 62, 68, 3, 12, 100, Effect::Damage, 100, "Relentless"},
    {8, Tree::Paragon, 2, 7, 50, 44, 1, 15, 240, Effect::Damage, 250, "Execution"},
    {9, Tree::Paragon, 3, 0, 50, 88, 1, 10, 50, Effect::Healing, 100, ""},
    {10, Tree::Paragon, 3, 9, 30, 68, 3, 12, 70, Effect::Health, 100, "Shelter"},
    {11, Tree::Ascendance, 1, 1, 19, 82, 1, 20, 400, Effect::Mitigation, 150, ""},
    {12, Tree::Ascendance, 1, 11, 11, 56, 3, 20, 150, Effect::Health, 100, "Endurance"},
    {13, Tree::Ascendance, 1, 11, 27, 56, 3, 20, 150, Effect::Mitigation, 100, "Fortification"},
    {14, Tree::Ascendance, 1, 13, 19, 26, 1, 25, 420, Effect::Mitigation, 250, "Unbroken"},
    {15, Tree::Ascendance, 2, 5, 50, 82, 1, 20, 400, Effect::Damage, 150, ""},
    {16, Tree::Ascendance, 2, 15, 42, 56, 3, 20, 150, Effect::Health, 100, "Tenacity"},
    {17, Tree::Ascendance, 2, 15, 58, 56, 3, 20, 150, Effect::Damage, 100, "Devastation"},
    {18, Tree::Ascendance, 2, 17, 50, 26, 1, 25, 420, Effect::Damage, 250, "Overwhelm"},
    {19, Tree::Ascendance, 3, 9, 81, 82, 1, 20, 400, Effect::Healing, 150, ""},
    {20, Tree::Ascendance, 3, 19, 73, 56, 3, 20, 150, Effect::Health, 100, "Shelter"},
    {21, Tree::Ascendance, 3, 19, 89, 56, 3, 20, 150, Effect::Healing, 100, "Restoration"},
    {22, Tree::Ascendance, 3, 21, 81, 26, 1, 25, 420, Effect::Healing, 250, "Benediction"},
    {23, Tree::Paragon, 3, 9, 62, 68, 3, 12, 100, Effect::Healing, 100, "Mending"},
    {24, Tree::Paragon, 3, 23, 50, 44, 1, 15, 240, Effect::Healing, 250, "Resurgence"},
    {25, Tree::Paragon, 4, 0, 50, 88, 1, 10, 50, Effect::Damage, 100, ""},
    {26, Tree::Paragon, 4, 25, 30, 68, 3, 12, 70, Effect::Healing, 100, "Astral Tides"},
    {27, Tree::Paragon, 4, 25, 62, 68, 3, 12, 100, Effect::Damage, 100, "Astral Focus"},
    {28, Tree::Paragon, 4, 27, 50, 44, 1, 15, 240, Effect::Damage, 250, "Moonfall"},
    {29, Tree::Paragon, 1, 4, 50, 20, 0, 20, 300, Effect::Stamina, 25, "Eternal Resolve"},
    {30, Tree::Paragon, 2, 8, 50, 20, 0, 20, 300, Effect::Primary, 20, "Eternal Edge"},
    {31, Tree::Paragon, 3, 24, 50, 20, 0, 20, 300, Effect::Healing, 20, "Eternal Grace"},
    {32, Tree::Paragon, 4, 28, 50, 20, 0, 20, 300, Effect::Primary, 20, "Eternal Moon"},
}};

constexpr Node const* FindNode(unsigned slot)
{
    return slot >= 1 && slot <= Nodes.size() ? &Nodes[slot - 1] : nullptr;
}

constexpr bool IsEndless(Node const& node)
{
    return node.maxRank == 0;
}

constexpr bool IsOath(Node const& node)
{
    return node.tree == Tree::Ascendance && node.parent && FindNode(node.parent)->tree == Tree::Paragon;
}

constexpr bool IsLegendary(Node const& node)
{
    if (node.tree != Tree::Paragon || !node.parent || IsEndless(node))
        return false;
    for (Node const& child : Nodes)
        if (child.parent == node.slot && IsEndless(child))
            return true;
    return false;
}

constexpr bool AvailableForClass(Node const& node, unsigned classId)
{
    return !(node.tree == Tree::Paragon && node.branch == 4) || classId == 11;
}

inline std::string Name(unsigned classId, Node const& node)
{
    if (IsEndless(node))
        return "Endless: " + std::string(node.label);
    if (IsOath(node))
        return std::string(Themes[classId].wings[node.branch - 1]);
    if (IsLegendary(node))
        return "Legendary: " + std::string(node.label);
    if (node.parent)
        return std::string(node.label);
    constexpr std::array<std::string_view, 4> druidBoards{"Bear", "Cat", "Restoration", "Balance"};
    constexpr std::array<std::string_view, 3> boards{"Resolve", "Might", "Renewal"};
    return classId == 11 ? std::string(druidBoards[node.branch - 1]) :
        std::string(Themes[classId].name) + ": " + std::string(boards[node.branch - 1]);
}

constexpr bool ValidGraph()
{
    std::array<unsigned, 5> boards{};
    std::array<unsigned, 5> endless{};
    std::array<unsigned, 4> wings{};
    std::array<bool, Nodes.size() + 1> hasChild{};
    for (Node const& node : Nodes)
        if (node.parent)
            hasChild[node.parent] = true;
    for (std::size_t index = 0; index < Nodes.size(); ++index)
    {
        Node const& node = Nodes[index];
        if (node.slot != index + 1 || node.parent >= node.slot || node.x > 100 || node.y > 100 ||
            !node.minLevel || !node.price || !node.basisPoints || node.effect >= Effect::Count ||
            !node.branch || node.branch >= boards.size())
            return false;
        if (node.tree != Tree::Paragon && node.tree != Tree::Ascendance)
            return false;
        if (IsEndless(node))
        {
            Node const* parent = FindNode(node.parent);
            if (node.tree != Tree::Paragon || !parent || parent->tree != Tree::Paragon ||
                parent->branch != node.branch || parent->maxRank != 1 || hasChild[node.slot])
                return false;
            ++endless[node.branch];
        }
        else if (node.maxRank > 26)
            return false;
        if (node.tree == Tree::Ascendance && (!node.parent || node.branch >= wings.size()))
            return false;
        if (node.label.empty() != (node.parent == 0 || IsOath(node)))
            return false;
        if (node.parent == 0 || IsOath(node))
        {
            if (node.maxRank != 1)
                return false;
            if (node.parent == 0)
                ++boards[node.branch];
            else if (FindNode(node.parent)->branch == node.branch && FindNode(node.parent)->parent == 0)
                ++wings[node.branch];
            else
                return false;
        }
        else if (FindNode(node.parent)->tree != node.tree || FindNode(node.parent)->branch != node.branch ||
            FindNode(node.parent)->minLevel > node.minLevel)
            return false;
    }
    return boards == std::array<unsigned, 5>{0, 1, 1, 1, 1} &&
        endless == std::array<unsigned, 5>{0, 1, 1, 1, 1} && wings == std::array<unsigned, 4>{0, 1, 1, 1};
}

static_assert(ValidGraph());

using Ranks = std::array<std::uint16_t, Nodes.size() + 1>;

constexpr unsigned BoardsUsed(Ranks const& ranks)
{
    std::array<bool, 5> used{};
    for (Node const& node : Nodes)
        if (ranks[node.slot] && node.tree == Tree::Paragon)
            used[node.branch] = true;
    unsigned count = 0;
    for (bool value : used)
        count += value ? 1 : 0;
    return count;
}

// A dual-class character owns two independent rank sets. The five-board cap is
// a character cap, so a board occupied in either set consumes one slot.
constexpr unsigned BoardsUsed(Ranks const& primary, Ranks const& secondary)
{
    std::array<bool, 10> used{};
    auto mark = [&used](Ranks const& ranks, unsigned offset)
    {
        for (Node const& node : Nodes)
            if (ranks[node.slot] && node.tree == Tree::Paragon)
                used[offset + node.branch] = true;
    };
    mark(primary, 0);
    mark(secondary, 5);
    unsigned count = 0;
    for (bool value : used)
        count += value ? 1 : 0;
    return count;
}

constexpr unsigned ActiveBranch(Ranks const& ranks)
{
    unsigned branch = 0;
    for (Node const& node : Nodes)
        if (IsOath(node) && ranks[node.slot])
        {
            if (branch)
                return 4; // Contradictory receipts must not activate more than one wing.
            branch = node.branch;
        }
    return branch;
}

constexpr bool ValidRanks(unsigned classId, Ranks const& ranks)
{
    unsigned const branch = ActiveBranch(ranks);
    if (branch > 3 || ranks[0])
        return false;
    for (Node const& node : Nodes)
        if (ranks[node.slot] && ((IsEndless(node) ? ranks[node.slot] > EndlessCeiling : ranks[node.slot] > node.maxRank) ||
            !AvailableForClass(node, classId) || (node.tree == Tree::Ascendance && branch != node.branch) ||
            (node.parent && ranks[node.parent] < FindNode(node.parent)->maxRank)))
            return false;
    return BoardsUsed(ranks) <= MaxBoards;
}

constexpr bool ValidCombinedRanks(unsigned classId, Ranks const& ranks,
    unsigned otherClassId, Ranks const& otherRanks)
{
    if (!ValidRanks(classId, ranks))
        return false;
    if (!otherClassId)
        return true;
    return ValidRanks(otherClassId, otherRanks) && BoardsUsed(ranks, otherRanks) <= MaxBoards;
}

constexpr bool CanAddRank(unsigned classId, Ranks const& ranks, Node const& node)
{
    if (ranks[node.slot] >= (IsEndless(node) ? EndlessCeiling : node.maxRank))
        return false;
    Ranks next = ranks;
    ++next[node.slot];
    return ValidRanks(classId, next);
}

constexpr bool CanAddRank(unsigned classId, Ranks const& ranks, Node const& node,
    unsigned otherClassId, Ranks const& otherRanks)
{
    if (ranks[node.slot] >= (IsEndless(node) ? EndlessCeiling : node.maxRank))
        return false;
    Ranks next = ranks;
    ++next[node.slot];
    if (!ValidRanks(classId, next))
        return false;
    if (!otherClassId)
        return true;
    return ValidRanks(otherClassId, otherRanks) && BoardsUsed(next, otherRanks) <= MaxBoards;
}

constexpr std::uint64_t Cost(Node const& node, unsigned currentRank)
{
    if (IsEndless(node) ? currentRank >= EndlessCeiling : currentRank >= node.maxRank)
        return 0;
    return std::uint64_t(node.price) * (1 + currentRank);
}

constexpr std::uint32_t Scale(std::uint32_t amount, unsigned basisPoints, std::uint32_t maximum, bool reduce = false)
{
    if (!basisPoints)
        return amount;
    std::uint64_t const delta = std::uint64_t(amount) * basisPoints / 10000u;
    if (reduce)
        return delta >= amount ? 0 : amount - static_cast<std::uint32_t>(delta);
    return static_cast<std::uint32_t>(std::min<std::uint64_t>(std::uint64_t(amount) + delta, maximum));
}

constexpr std::string_view Availability(Node const& node, Ranks const& ranks,
    unsigned activeBranch, unsigned level, std::uint64_t funds, bool unlocked = true)
{
    if (!unlocked)
        return "level";
    if (node.tree == Tree::Ascendance && activeBranch && activeBranch != node.branch)
        return "branch";
    if (IsEndless(node) ? ranks[node.slot] >= EndlessCeiling : ranks[node.slot] >= node.maxRank)
        return "capped";
    if (level < node.minLevel)
        return "level";
    if (node.parent && ranks[node.parent] < FindNode(node.parent)->maxRank)
        return "prerequisite";
    if (funds < Cost(node, ranks[node.slot]))
        return "funds";
    return "ready";
}

constexpr unsigned NodeId(unsigned classId, unsigned slot)
{
    return classId * 100 + slot;
}

constexpr bool SupportedClass(unsigned classId)
{
    return classId && classId < Themes.size();
}

inline std::string Prefix(unsigned classId)
{
    return std::string("loomtree.") + char('a' + (classId - 1) / 26) + char('a' + (classId - 1) % 26) + '.';
}

inline std::string SlotCode(Node const& node)
{
    unsigned const slot = node.slot - 1;
    return std::string(1, char('a' + slot / 26)) + char('a' + slot % 26);
}

inline std::string Purpose(unsigned classId, Node const& node, unsigned purchasedRank)
{
    std::string prefix = Prefix(classId);
    if (IsOath(node))
        return prefix + "root." + char('a' + node.branch - 1);
    if (IsEndless(node))
        return prefix + SlotCode(node) + ".e" + std::to_string(purchasedRank);
    return prefix + SlotCode(node) + '.' + char('a' + purchasedRank - 1);
}

constexpr bool EndlessRanksContiguous(unsigned count, unsigned minimum, unsigned maximum)
{
    return !count || (minimum == 1 && maximum == count);
}

struct ParsedPurpose
{
    unsigned slot;
    unsigned rank;
    bool endless;
};

inline std::optional<ParsedPurpose> ParsePurpose(unsigned classId, std::string_view purpose)
{
    if (!SupportedClass(classId) || !purpose.starts_with("loomtree."))
        return std::nullopt;
    purpose.remove_prefix(9);
    if (purpose.size() < 4 || purpose[0] != char('a' + (classId - 1) / 26) ||
        purpose[1] != char('a' + (classId - 1) % 26) || purpose[2] != '.')
        return std::nullopt;
    purpose.remove_prefix(3);

    if (purpose.starts_with("root."))
    {
        purpose.remove_prefix(5);
        if (purpose.size() != 1 || purpose[0] < 'a' || purpose[0] > 'c')
            return std::nullopt;
        unsigned const branch = purpose[0] - 'a' + 1;
        for (Node const& node : Nodes)
            if (IsOath(node) && node.branch == branch)
                return ParsedPurpose{node.slot, 1, false};
        return std::nullopt;
    }

    if (purpose.size() < 4 || purpose[0] < 'a' || purpose[0] > 'z' ||
        purpose[1] < 'a' || purpose[1] > 'z' || purpose[2] != '.')
        return std::nullopt;
    unsigned const slot = (purpose[0] - 'a') * 26 + (purpose[1] - 'a') + 1;
    Node const* node = FindNode(slot);
    if (!node || !AvailableForClass(*node, classId) || IsOath(*node))
        return std::nullopt;
    purpose.remove_prefix(3);

    if (IsEndless(*node))
    {
        if (purpose.empty() || purpose.front() != 'e')
            return std::nullopt;
        purpose.remove_prefix(1);
        if (purpose.empty() || purpose.size() > 4 || (purpose.size() > 1 && purpose.front() == '0'))
            return std::nullopt;
        unsigned rank = 0;
        auto const [ptr, ec] = std::from_chars(purpose.data(), purpose.data() + purpose.size(), rank);
        if (ec != std::errc{} || ptr != purpose.data() + purpose.size() || !rank || rank > EndlessCeiling)
            return std::nullopt;
        return ParsedPurpose{slot, rank, true};
    }

    if (purpose.size() != 1 || purpose[0] < 'a' || purpose[0] > 'z')
        return std::nullopt;
    unsigned const rank = purpose[0] - 'a' + 1;
    if (rank > node->maxRank)
        return std::nullopt;
    return ParsedPurpose{slot, rank, false};
}

inline std::optional<unsigned> EndlessRankFromPurpose(unsigned classId, Node const& node, std::string_view purpose)
{
    std::optional<ParsedPurpose> const parsed = ParsePurpose(classId, purpose);
    if (!parsed || !parsed->endless || parsed->slot != node.slot)
        return std::nullopt;
    return parsed->rank;
}

struct BuyRequest
{
    unsigned id;
    unsigned expectedRank;
    std::string_view operation;
};

inline std::optional<BuyRequest> ParseBuy(std::string_view body)
{
    if (body.size() > 48 || !body.starts_with("buy\t"))
        return std::nullopt;
    body.remove_prefix(4);
    auto readNumber = [&body](unsigned& value)
    {
        std::size_t const end = body.find('\t');
        if (end == std::string_view::npos || !end || (end > 1 && body.front() == '0'))
            return false;
        auto const [ptr, ec] = std::from_chars(body.data(), body.data() + end, value);
        if (ec != std::errc{} || ptr != body.data() + end)
            return false;
        body.remove_prefix(end + 1);
        return true;
    };
    BuyRequest request{};
    if (!readNumber(request.id) || !readNumber(request.expectedRank) ||
        request.expectedRank > EndlessCeiling || body.size() != 32)
        return std::nullopt;
    for (char ch : body)
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')))
            return std::nullopt;
    request.operation = body;
    return request;
}
}

#endif
