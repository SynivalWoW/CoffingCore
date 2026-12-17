#ifndef LOOM_SECONDARY_PURCHASE_POLICY_H
#define LOOM_SECONDARY_PURCHASE_POLICY_H

#include "LoomSecondaryCatalog.h"

#include <algorithm>
#include <charconv>
#include <optional>
#include <string>
#include <string_view>

namespace Loom::SecondaryPurchases
{
using SecondaryCatalog::U32;
struct Budget { U32 TP, AE, TE; };
struct Context { U32 Secondary, DualRevision, SpecRevision, Spec, Level; Budget Cap; };

// One currency for every advancement board. TP and DBC ability/talent costs
// still shape the rank; the player pays Loom Threads for the purchase.
inline constexpr U32 ThreadCost(U32 ae, U32 te)
{
    if (ae > 100000 || te > 100000)
        return 10000050;
    return 50 + 100 * (ae + te);
}
inline constexpr U32 ThreadCost(SecondaryCatalog::Entry const& entry)
{
    return ThreadCost(entry.AECost, entry.TECost);
}
struct Request { U32 DualRevision, SpecRevision, Secondary, Source, Entry, Rank; std::string Operation; };
struct Allocation { U32 Build, Source, Entry, Rank, Spell, Tab, Group; Budget Cost; };
using Ledger = std::vector<Allocation>;
struct Decision { std::string_view Status; U32 Build{}, Spell{}, Tab{}, Group{}; Budget Cost{}; };

inline std::optional<Request> Parse(std::string_view body)
{
    Request r{};
    for (U32* out : {&r.DualRevision, &r.SpecRevision, &r.Secondary, &r.Source, &r.Entry, &r.Rank})
    {
        auto end = body.find('\t');
        if (end == body.npos) return {};
        auto token = body.substr(0, end);
        if (token.empty() || (token.size() > 1 && token[0] == '0')) return {};
        auto [p, ec] = std::from_chars(token.data(), token.data() + token.size(), *out);
        if (ec != std::errc{} || p != token.data() + token.size()) return {};
        body.remove_prefix(end + 1);
    }
    // The trailing operation id makes the wallet debit idempotent: a retry
    // after a lost reply reuses it instead of charging a second time.
    if (body.size() != 32) return {};
    for (char ch : body)
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) return {};
    r.Operation.assign(body);
    if (!r.DualRevision || !r.Secondary || r.Secondary > 32 || !SecondaryCatalog::IsSourceClass(r.Source) ||
        !r.Entry || !r.Rank || r.Rank > 5) return {};
    return r;
}

struct Spending
{
    std::uint64_t TP{}, AE{}, TE{};
    void Add(Budget cost) { TP += cost.TP; AE += cost.AE; TE += cost.TE; }
    bool Fits(Budget cap) const { return TP <= cap.TP && AE <= cap.AE && TE <= cap.TE; }
};

template <typename Approval>
Decision Check(SecondaryCatalog::Catalog const& catalog, Context const& ctx, Request const& r,
    Ledger const& rows, Approval approved)
{
    if (ctx.Secondary != r.Secondary || ctx.DualRevision != r.DualRevision || ctx.SpecRevision != r.SpecRevision)
        return {"stale"};
    auto result = catalog.FindRank(r.Source, r.Entry, r.Rank);
    if (!result || !SecondaryCatalog::CanUseEntry(ctx.Secondary, ctx.Spec, *result.Node) ||
        !approved(r.Source, r.Entry, r.Rank, result.SpellId)) return {"locked"};
    auto const& node = *result.Node;
    if (ctx.Level < node.RequiredLevel) return {"level"};
    bool const hero = ctx.Secondary == SecondaryCatalog::HeroClass;
    U32 const build = hero ? 0 : node.SpecId;
    auto active = [build](Allocation const& row) { return !row.Build || row.Build == build; };
    U32 highest = 0;
    Spending tab;
    for (auto const& row : rows)
    {
        if (!active(row)) continue;
        if (row.Source == r.Source && row.Entry == r.Entry)
            highest = std::max(highest, row.Rank);
        if (row.Source == r.Source && row.Tab == node.TabId)
            tab.Add(row.Cost);
    }
    if (r.Rank <= highest) return {"owned"};
    if (r.Rank != highest + 1) return {"rank"};
    for (U32 required : node.RequiredEntryIds)
    {
        if (!required) continue;
        auto const* dependency = catalog.FindEntryById(required);
        if (!dependency || !std::any_of(rows.begin(), rows.end(), [&](Allocation const& row)
        {
            if (!active(row) || row.Entry != required || row.Source != dependency->ClassId) return false;
            auto rank = catalog.FindRank(row.Source, row.Entry, row.Rank);
            return rank && rank.SpellId == row.Spell && approved(row.Source, row.Entry, row.Rank, row.Spell);
        })) return {"requirements"};
    }
    if (tab.AE < node.TabAEInvestment || tab.TE + tab.TP < node.TabTEInvestment)
        return {"requirements"};
    if (node.GroupId && std::any_of(rows.begin(), rows.end(), [&](Allocation const& row)
    {
        // A baseline exclusive choice persists through every build of a regular secondary.
        return (build == 0 || active(row)) && row.Source == r.Source && row.Group == node.GroupId &&
            row.Entry != r.Entry;
    })) return {"requirements"};

    Budget cost{0, node.AECost, node.TECost};
    if (ctx.Secondary != SecondaryCatalog::HeroClass && ctx.Secondary <= 11 && node.Talent)
        cost = {1, 0, 0};
    Spending common;
    std::map<U32, Spending> builds;
    for (auto const& row : rows)
        if (row.Build)
            builds[row.Build].Add(row.Cost);
        else
            common.Add(row.Cost);
    if (!build)
    {
        common.Add(cost);
        if (!common.Fits(ctx.Cap)) return {"points"};
        for (auto const& [id, spent] : builds)
            if (!(Spending{common.TP + spent.TP, common.AE + spent.AE, common.TE + spent.TE}).Fits(ctx.Cap))
                return {"points"};
    }
    else
    {
        auto const& spent = builds[build];
        common.TP += spent.TP;
        common.AE += spent.AE;
        common.TE += spent.TE;
        common.Add(cost);
        if (!common.Fits(ctx.Cap)) return {"points"};
    }
    return {"ok", build, result.SpellId, node.TabId, node.GroupId, cost};
}
}

#endif
