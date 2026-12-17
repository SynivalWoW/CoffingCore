#include "LoomSecondaryBoardGraph.h"

#include <algorithm>
#include <functional>
#include <string_view>

namespace Loom::SecondaryBoard
{
namespace
{
std::string Field(std::string_view value)
{
    std::string out;
    out.reserve(value.size());
    for (char ch : value)
        out.push_back(ch == '\t' || ch == '\r' || ch == '\n' ? ' ' : ch);
    return out;
}

}

std::string ClampText(std::string_view text, std::size_t bytes)
{
    std::string value = Field(text);
    if (value.size() <= bytes)
        return value;
    // Do not split a UTF-8 sequence: back off over continuation bytes.
    std::size_t end = bytes;
    while (end && (static_cast<unsigned char>(value[end]) & 0xC0) == 0x80)
        --end;
    value.resize(end);
    return value;
}

Layout BuildLayout(EntryMap const& entries, U32 source)
{
    Layout layout;
    std::map<U32, U32> depth;
    std::set<U32> visiting;

    // Iterative DFS; recursion depth is bounded by the reviewed prerequisite
    // chains but an authored cycle must not overflow the stack.
    struct Frame
    {
        U32 Entry;
        std::size_t Next{};
        U32 Best{};
    };

    for (auto const& [key, entry] : entries)
    {
        if (key.first != source || depth.contains(entry.EntryId))
            continue;

        std::vector<Frame> stack;
        visiting.clear();
        visiting.insert(entry.EntryId);
        stack.push_back({entry.EntryId});
        while (!stack.empty())
        {
            Frame& frame = stack.back();
            auto const owned = entries.find({source, frame.Entry});
            if (owned == entries.end())
            {
                depth[frame.Entry] = 0;
                stack.pop_back();
                continue;
            }
            Entry const& node = owned->second;
            if (frame.Next < node.RequiredEntryIds.size())
            {
                U32 const required = node.RequiredEntryIds[frame.Next++];
                if (!required || depth.contains(required) || visiting.contains(required))
                    continue;
                visiting.insert(required);
                stack.push_back({required});
                continue;
            }
            frame.Best = 0;
            for (U32 required : node.RequiredEntryIds)
            {
                if (!required)
                    continue;
                auto found = depth.find(required);
                if (found != depth.end())
                    frame.Best = std::max(frame.Best, found->second + 1);
                else if (required == frame.Entry)
                    frame.Best = std::max(frame.Best, 1u); // self-parent: one step, no loop
            }
            depth[frame.Entry] = frame.Best;
            visiting.erase(frame.Entry);
            stack.pop_back();
        }
    }

    // Row is a stable topological index: shallow nodes first, then entry id.
    std::vector<std::pair<U32, U32>> order;
    order.reserve(depth.size());
    for (auto const& [entry, value] : depth)
        order.emplace_back(value, entry);
    std::sort(order.begin(), order.end());

    U32 row = 0;
    for (auto const& [value, entry] : order)
        layout[{source, entry}] = {value, row++};
    return layout;
}

std::string Encode(Snapshot const& snapshot, U32 nonce)
{
    std::string body = "1";
    for (U32 value : {snapshot.Revision, snapshot.Secondary, snapshot.Source, snapshot.Spec,
        snapshot.SpecRevision})
    {
        body += '\t';
        body += std::to_string(value);
    }
    body += '\t';
    body += std::to_string(snapshot.Balance);
    body += '\t';
    body += std::to_string(snapshot.Rows.size());
    body += '\t';
    body += std::to_string(nonce);

    for (Node const& node : snapshot.Rows)
    {
        body += '\n';
        body += std::to_string(node.Entry);
        for (U32 value : {node.Lane, node.Branch, node.Parents[0], node.Parents[1],
            node.Parents[2], node.X, node.Y, node.Rank, node.MaxRank, node.Cost})
        {
            body += '\t';
            body += std::to_string(value);
        }
        body += '\t';
        body += node.State;
        body += '\t';
        body += Field(node.Name);
        body += '\t';
        body += Field(node.Description);
        body += '\t';
        body += Field(node.Icon);
    }
    return body;
}

bool Fits(Snapshot const& snapshot, U32 nonce)
{
    constexpr std::size_t MaxBody = 65536;
    return snapshot.Rows.size() <= 100 && Encode(snapshot, nonce).size() < MaxBody;
}
}
