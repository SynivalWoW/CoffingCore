#pragma once

#include "LoomConstellationData.h"
#include "LoomSecondaryPurchasePolicy.h"

#include <cstdint>
#include <string_view>

namespace Loom::Constellation
{
using SecondaryPurchases::Ledger;
using U32 = std::uint32_t;
using U64 = std::uint64_t;

inline U32 HeroLevel(std::uint64_t earnedXp)
{
    U32 level = 1;
    for (LevelStep const& step : LevelCurve)
        if (earnedXp >= step.Xp)
            level = step.Level;
        else
            break;
    return level;
}

inline Node const* Find(U32 nodeId)
{
    for (Node const& node : Nodes)
        if (node.Id == nodeId)
            return &node;
    return nullptr;
}

inline Node const* FindByTuple(U32 source, U32 entry, U32 rank)
{
    if (!source || !entry || !rank)
        return nullptr;
    for (Node const& node : Nodes)
        if (node.Source == source && node.Entry == entry && node.Rank == rank)
            return &node;
    return nullptr;
}

inline bool HasNode(Ledger const& ledger, U32 source, U32 entry, U32 rank, U32 spell)
{
    for (auto const& row : ledger)
        if (row.Source == source && row.Entry == entry && row.Rank == rank && row.Spell == spell)
            return true;
    return false;
}

inline bool HasRankConflict(Ledger const& ledger, U32 source, U32 entry, U32 rank, U32 spell)
{
    for (auto const& row : ledger)
        if (row.Source == source && row.Entry == entry && row.Rank == rank && row.Spell != spell)
            return true;
    return false;
}

inline bool IsManifestRank(U32 source, U32 entry, U32 rank, U32 spell)
{
    Node const* node = FindByTuple(source, entry, rank);
    return node && node->Spell == spell;
}

inline std::string_view NodeState(Node const& node, Ledger const& ledger, U32 heroLevel,
    std::uint64_t threads, bool projectable, bool canChange)
{
    if (HasNode(ledger, node.Source, node.Entry, node.Rank, node.Spell))
        return "owned";
    if (HasRankConflict(ledger, node.Source, node.Entry, node.Rank, node.Spell))
        return "locked";
    if (heroLevel < node.RequiredLevel)
        return "level";
    if (node.Parent)
    {
        Node const* parent = Find(node.Parent);
        if (!parent || !HasNode(ledger, parent->Source, parent->Entry, parent->Rank, parent->Spell))
            return "requirements";
    }
    if (!projectable)
        return "locked";
    if (threads < node.Cost)
        return "funds";
    if (!canChange)
        return "blocked";
    return "ready";
}
}
