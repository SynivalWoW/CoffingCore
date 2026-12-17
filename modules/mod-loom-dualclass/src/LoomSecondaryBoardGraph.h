#ifndef LOOM_SECONDARY_BOARD_GRAPH_H
#define LOOM_SECONDARY_BOARD_GRAPH_H

#include "LoomSecondaryCatalog.h"

#include <array>
#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <vector>

namespace Loom::SecondaryBoard
{
using SecondaryCatalog::Entry;
using SecondaryCatalog::U32;
using EntryMap = std::map<std::pair<U32, U32>, Entry>; // (class, entry)

enum class Lane : std::uint8_t
{
    Shared = 0,
    Spec = 1
};

// Placement is independent of the player: depth is the longest prerequisite
// chain, row is the topological order inside one snapshot. A missing parent is
// treated as depth 0; a cycle stops at the repeated node instead of recursing.
struct Placement
{
    U32 Depth{};
    U32 Row{};
};
using Layout = std::map<std::pair<U32, U32>, Placement>;

Layout BuildLayout(EntryMap const& entries, U32 source);

struct Node
{
    U32 Entry{};
    U32 Lane{};
    U32 Branch{};
    U32 Rank{};
    U32 MaxRank{};
    U32 Cost{};
    U32 X{};
    U32 Y{};
    std::array<U32, 3> Parents{};
    std::string State = "locked";
    std::string Name;
    std::string Description;
    std::string Icon;
};

struct Snapshot
{
    U32 Revision{};
    U32 Secondary{};
    U32 Source{};
    U32 Spec{};
    U32 SpecRevision{};
    std::uint64_t Balance{};
    std::vector<Node> Rows;
};

// Header: version, revision, secondary, source, spec, specRevision, balance,
// count, nonce (9 fields). Row: entry, lane, branch, parent1..3, x, y, rank,
// maxRank, cost, state, name, description, icon (15 fields).
std::string Encode(Snapshot const& snapshot, U32 nonce);

// True when the encoded body fits one reassembled addon message.
bool Fits(Snapshot const& snapshot, U32 nonce);

// UTF-8 safe truncation used for every free-text field.
std::string ClampText(std::string_view text, std::size_t bytes);
}

#endif
