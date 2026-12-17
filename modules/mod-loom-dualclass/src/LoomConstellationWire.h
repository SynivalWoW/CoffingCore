#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace Loom::ConstellationWire
{
using U32 = std::uint32_t;

struct Row
{
    U32 NodeId{};
    U32 Rank{};
    std::string State;
    U32 Cost{};
};

struct State
{
    U32 CatalogHash{};
    U32 Revision{};
    U32 HeroLevel{};
    std::uint64_t Xp{};
    std::uint64_t Threads{};
    std::vector<Row> Rows;
};

constexpr std::size_t MaximumBody = 65536;

// Header: version, catalogHash, revision, heroLevel, xp, threads, nodeCount,
// nonce. Row: nodeId, rank, state, cost. Static names and coordinates stay in
// the addon.
inline std::string Encode(State const& state, U32 nonce)
{
    std::string body = "1\t" + std::to_string(state.CatalogHash) + "\t" +
        std::to_string(state.Revision) + "\t" + std::to_string(state.HeroLevel) + "\t" +
        std::to_string(state.Xp) + "\t" + std::to_string(state.Threads) + "\t" +
        std::to_string(state.Rows.size()) + "\t" + std::to_string(nonce);
    for (Row const& row : state.Rows)
        body += "\n" + std::to_string(row.NodeId) + "\t" + std::to_string(row.Rank) + "\t" +
            row.State + "\t" + std::to_string(row.Cost);
    return body;
}

inline bool Fits(State const& state, U32 nonce)
{
    return Encode(state, nonce).size() <= MaximumBody;
}
}
