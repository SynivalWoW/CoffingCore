#include "LoomSecondaryCatalog.h"

#include <algorithm>

namespace Loom::SecondaryCatalog
{
Catalog::Catalog(std::vector<Entry> const& rows, std::vector<TabBinding> const& tabs,
    std::function<bool(U32)> const& spellExists)
{
    std::map<EntryKey, TabBinding> specByTab;
    for (TabBinding const& tab : tabs)
    {
        auto [it, inserted] = specByTab.try_emplace({tab.ClassId, tab.TabId}, tab);
        if (!inserted)
            it->second.SpecId = 0; // Duplicate mappings are ambiguous, including identical copies.
    }

    for (Entry const& source : rows)
    {
        if (!source.EntryId || !IsSourceClass(source.ClassId))
            continue;
        auto [pos, inserted] = _entries.try_emplace({source.ClassId, source.EntryId}, source);
        Entry& entry = pos->second;
        if (!inserted)
        {
            entry.Reason = LockReason::DuplicateEntry;
            continue;
        }

        auto [owner, uniqueId] = _ownersByEntryId.try_emplace(entry.EntryId, entry.ClassId);
        if (!uniqueId)
        {
            if (owner->second)
                _entries.at({owner->second, entry.EntryId}).Reason = LockReason::DuplicateEntry;
            owner->second = 0;
            entry.Reason = LockReason::DuplicateEntry;
            continue;
        }

        entry.SpecId = 0;
        entry.NativeTalentTabId = 0;
        if (entry.TabId != SharedClassTab)
        {
            auto const spec = specByTab.find({entry.ClassId, entry.TabId});
            if (spec == specByTab.end() || !spec->second.SpecId)
            {
                if (entry.Reason == LockReason::None)
                    entry.Reason = LockReason::UnmappedTab;
                continue;
            }
            entry.SpecId = spec->second.SpecId;
            entry.NativeTalentTabId = spec->second.NativeTalentTabId;
            // The authored tab groups these Mage baseline spells by school,
            // not by specialization eligibility. Preserve TabId for investment.
            if (entry.ClassId == 8 && !entry.Talent &&
                ((entry.EntryId == 18394 && entry.RankSpells[0] == 1102136) ||
                 (entry.EntryId == 18396 && entry.RankSpells[0] == 1102948) ||
                 (entry.EntryId == 18404 && entry.RankSpells[0] == 1130455)))
                entry.SpecId = 0;
        }
        if (entry.Reason != LockReason::None)
            continue;

        bool endOfRanks = false;
        bool missingSpell = false;
        for (auto it = entry.RankSpells.begin(); it != entry.RankSpells.end(); ++it)
        {
            if (!*it)
                endOfRanks = true;
            else if (endOfRanks || std::find(entry.RankSpells.begin(), it, *it) != it)
            {
                entry.Reason = LockReason::MalformedRanks;
                break;
            }
            else if (!spellExists || !spellExists(*it))
                missingSpell = true;
        }
        if (!entry.RankSpells.front())
            entry.Reason = LockReason::MalformedRanks;
        else if (missingSpell && entry.Reason == LockReason::None)
            entry.Reason = LockReason::MissingSpell;
    }

    struct Frame
    {
        Entry* Node;
        std::size_t Next{};
    };
    std::map<U32, std::size_t> active;
    std::vector<Frame> stack;
    std::map<U32, bool> finished;
    auto push = [&](Entry& node)
    {
        active.emplace(node.EntryId, stack.size());
        stack.push_back({&node});
    };
    for (auto& item : _entries)
    {
        Entry& root = item.second;
        if (root.Reason != LockReason::None || finished.contains(root.EntryId))
            continue;
        push(root);
        while (!stack.empty())
        {
            Frame& frame = stack.back();
            Entry& node = *frame.Node;
            if (frame.Next == node.RequiredEntryIds.size())
            {
                finished.emplace(node.EntryId, true);
                active.erase(node.EntryId);
                stack.pop_back();
                continue;
            }
            U32 const requiredId = node.RequiredEntryIds[frame.Next];
            if (!requiredId)
            {
                ++frame.Next;
                continue;
            }
            auto const owner = _ownersByEntryId.find(requiredId);
            if (owner == _ownersByEntryId.end() || !owner->second)
            {
                if (node.Reason == LockReason::None)
                    node.Reason = LockReason::MissingPrerequisite;
                ++frame.Next;
                continue;
            }
            Entry& required = _entries.at({owner->second, requiredId});
            if (auto const cycle = active.find(requiredId); cycle != active.end())
            {
                for (std::size_t i = cycle->second; i < stack.size(); ++i)
                    stack[i].Node->Reason = LockReason::CyclicPrerequisite;
                ++frame.Next;
                continue;
            }
            if (required.Reason == LockReason::None && !finished.contains(requiredId))
                push(required); // Revisit this slot when the dependency has been resolved.
            else
            {
                if (required.Reason != LockReason::None && node.Reason == LockReason::None)
                    node.Reason = LockReason::LockedPrerequisite;
                ++frame.Next;
            }
        }
    }
}

RankResult Catalog::FindRank(U32 sourceClass, U32 entryId, U32 rank) const
{
    if (!IsSourceClass(sourceClass))
        return {LockReason::InvalidSource};
    auto const pos = _entries.find({sourceClass, entryId});
    if (pos == _entries.end())
        return {LockReason::MissingEntry};
    Entry const& entry = pos->second;
    if (entry.Reason != LockReason::None)
        return {entry.Reason, 0, &entry};
    if (!rank || rank > entry.RankSpells.size() || !entry.RankSpells[rank - 1])
        return {LockReason::InvalidRank, 0, &entry};
    return {LockReason::None, entry.RankSpells[rank - 1], &entry};
}

Entry const* Catalog::FindEntryById(U32 entryId) const
{
    auto const owner = _ownersByEntryId.find(entryId);
    return owner != _ownersByEntryId.end() && owner->second ? &_entries.at({owner->second, entryId}) : nullptr;
}
}
