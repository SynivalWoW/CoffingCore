#ifndef LOOM_SECONDARY_CATALOG_H
#define LOOM_SECONDARY_CATALOG_H

#include <array>
#include <cstdint>
#include <functional>
#include <map>
#include <utility>
#include <vector>

namespace Loom::SecondaryCatalog
{
using U32 = std::uint32_t;
constexpr U32 HeroClass = 10;
constexpr U32 SharedClassTab = 87;

constexpr bool IsSourceClass(U32 owner)
{
    return owner > 0 && owner <= 32 && owner != HeroClass;
}

enum class LockReason : std::uint8_t
{
    None,
    InvalidSource,
    MissingEntry,
    InvalidRank,
    DuplicateEntry,
    UnmappedTab,
    MalformedRanks,
    MissingSpell,
    MissingPrerequisite,
    CyclicPrerequisite,
    LockedPrerequisite,
    UnsupportedEntry
};

struct TabBinding
{
    U32 ClassId;
    U32 TabId;
    U32 SpecId;
    U32 NativeTalentTabId;
};

struct Entry
{
    U32 ClassId{};
    U32 EntryId{};
    U32 TabId{};
    U32 SpecId{};
    U32 NativeTalentTabId{};
    U32 RequiredLevel{};
    U32 AECost{};
    U32 TECost{};
    U32 TabAEInvestment{};
    U32 TabTEInvestment{};
    U32 GroupId{};
    bool Talent{};
    std::array<U32, 3> RequiredEntryIds{};
    std::array<U32, 5> RankSpells{};
    LockReason Reason{};
};

struct RankResult
{
    LockReason Reason;
    U32 SpellId{};
    Entry const* Node{};
    explicit operator bool() const { return Reason == LockReason::None; }
};

// Tests structural eligibility only; callers still enforce purchase review, level,
// prerequisites, spending, and active-build ownership before granting anything.
constexpr bool CanUseEntry(U32 secondaryClass, U32 activeSpec, Entry const& entry)
{
    return entry.Reason == LockReason::None && IsSourceClass(entry.ClassId) &&
        (secondaryClass == HeroClass ||
            (secondaryClass == entry.ClassId && (!entry.SpecId || activeSpec == entry.SpecId)));
}

class Catalog
{
public:
    using EntryKey = std::pair<U32, U32>; // class, entry
    using EntryMap = std::map<EntryKey, Entry>;

    Catalog() = default;
    Catalog(std::vector<Entry> const& rows, std::vector<TabBinding> const& tabs,
        std::function<bool(U32)> const& spellExists);

    RankResult FindRank(U32 sourceClass, U32 entryId, U32 rank) const;
    Entry const* FindEntryById(U32 entryId) const;
    EntryMap const& Entries() const { return _entries; }

private:
    EntryMap _entries;
    std::map<U32, U32> _ownersByEntryId;
};

// Live server DBC projection, initialized on first use after SpellMgr/data startup.
// A structurally resolved rank is not, by itself, a purchase approval.
Catalog const& GetCatalog();
}

#endif
