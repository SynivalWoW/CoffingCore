#include "LoomSecondaryCatalog.h"

#include "ClientDBC.h"
#include "DBCStores.h"
#include "Log.h"
#include "SpellMgr.h"

#include <algorithm>
#include <cctype>
#include <string>
#include <string_view>

namespace Loom::SecondaryCatalog
{
namespace
{
// CharacterAdvancement uses a physical 692-byte stride despite advertising 179
// fields. ClientDBC uses the record stride and bounds-checks these DWORD reads.
enum AdvancementField : U32
{
    EntryId = 0, EntryType = 1, Requirement = 2, RankSpell = 5,
    AbilityCost = 14, TalentCost = 15, Level = 26, Group = 29,
    ClassType = 32, Tab = 33, AbilityInvestment = 38, TalentInvestment = 39
};

std::string Upper(std::string_view value)
{
    std::string result(value);
    std::transform(result.begin(), result.end(), result.begin(),
        [](unsigned char ch) { return static_cast<char>(std::toupper(ch)); });
    return result;
}

// The native talent pane does not use CharacterAdvancementTabTypes IDs.
// ChrSpecs IDs 64–93 are the native class specs. Validate every mapped target
// against the actual core TalentTab store's class mask before exposing it.
U32 NativeTalentTab(U32 owner, U32 spec)
{
    constexpr std::array<U32, 30> NativeTabs = {
        161, 164, 163, // Warrior
        382, 383, 381, // Paladin
        361, 363, 362, // Hunter
        182, 181, 183, // Rogue
        201, 202, 203, // Priest
        398, 399, 400, // Death Knight
        261, 263, 262, // Shaman
        81, 41, 61,    // Mage
        302, 301, 303, // Warlock (ChrSpecs orders Destruction before Demonology)
        283, 281, 282  // Druid
    };
    if (owner > 11 || spec < 64 || spec > 93)
        return 0;
    U32 const tab = NativeTabs[spec - 64];
    auto const* row = sTalentTabStore.LookupEntry(tab);
    return row && row->ClassMask == (U32{1} << (owner - 1)) && !row->petTalentMask ? tab : 0;
}

Catalog Load()
{
    ClientDBC classes, classTypes, tabTypes, specs, advancement;
    if (!classes.Load(GetClientDBCPath("ChrClasses.dbc"), 56) ||
        !classTypes.Load(GetClientDBCPath("CharacterAdvancementClassTypes.dbc"), 3) ||
        !tabTypes.Load(GetClientDBCPath("CharacterAdvancementTabTypes.dbc"), 2) ||
        !specs.Load(GetClientDBCPath("ChrSpecs.dbc"), 3) ||
        !advancement.Load(GetClientDBCPath("CharacterAdvancement.dbc"), TalentInvestment + 1))
    {
        LOG_ERROR("server.loading", "Loom secondary catalog could not load its DBC inputs.");
        return {};
    }

    std::map<std::string, U32> classByToken;
    for (U32 i = 0; i < classes.GetRecordCount(); ++i)
    {
        auto const row = classes.GetRecord(i);
        auto [it, inserted] = classByToken.try_emplace(Upper(row.GetString(55)), row.GetUInt32(0));
        if (!inserted)
            it->second = 0;
    }
    std::map<U32, U32> classByType;
    for (U32 i = 0; i < classTypes.GetRecordCount(); ++i)
    {
        auto const row = classTypes.GetRecord(i);
        auto [it, inserted] = classByType.try_emplace(row.GetUInt32(0), row.GetUInt32(2));
        if (!inserted)
            it->second = 0;
    }
    std::multimap<std::string, U32> tabsByToken;
    for (U32 i = 0; i < tabTypes.GetRecordCount(); ++i)
    {
        auto const row = tabTypes.GetRecord(i);
        tabsByToken.emplace(Upper(row.GetString(1)), row.GetUInt32(0));
    }
    std::vector<TabBinding> tabs;
    for (U32 i = 0; i < specs.GetRecordCount(); ++i)
    {
        auto const row = specs.GetRecord(i);
        U32 const spec = row.GetUInt32(0);
        auto const owner = classByToken.find(Upper(row.GetString(1)));
        if (!spec || owner == classByToken.end() || !IsSourceClass(owner->second))
            continue;
        auto const [first, last] = tabsByToken.equal_range(Upper(row.GetString(2)));
        for (auto it = first; it != last; ++it)
            tabs.push_back({owner->second, it->second, spec, NativeTalentTab(owner->second, spec)});
    }

    std::vector<Entry> entries;
    entries.reserve(advancement.GetRecordCount());
    for (U32 i = 0; i < advancement.GetRecordCount(); ++i)
    {
        auto const row = advancement.GetRecord(i);
        auto const owner = classByType.find(row.GetUInt32(ClassType));
        if (owner == classByType.end() || !IsSourceClass(owner->second))
            continue;

        Entry entry;
        for (U32 rank = 0; rank < entry.RankSpells.size(); ++rank)
            entry.RankSpells[rank] = row.GetUInt32(RankSpell + rank);
        if (std::none_of(entry.RankSpells.begin(), entry.RankSpells.end(), [](U32 spell) { return spell != 0; }))
            continue;
        entry.ClassId = owner->second;
        entry.EntryId = row.GetUInt32(EntryId);
        entry.TabId = row.GetUInt32(Tab);
        entry.GroupId = row.GetUInt32(Group);
        entry.RequiredLevel = row.GetUInt32(Level);
        entry.AECost = row.GetUInt32(AbilityCost);
        entry.TECost = row.GetUInt32(TalentCost);
        entry.TabAEInvestment = row.GetUInt32(AbilityInvestment);
        entry.TabTEInvestment = row.GetUInt32(TalentInvestment);
        for (U32 req = 0; req < entry.RequiredEntryIds.size(); ++req)
            entry.RequiredEntryIds[req] = row.GetUInt32(Requirement + req);
        auto const kind = row.GetString(EntryType);
        entry.Talent = kind == "Talent" || kind == "TalentAbility";
        if (!entry.Talent && kind != "Ability")
            entry.Reason = LockReason::UnsupportedEntry;
        entries.push_back(entry);
    }

    // Do not project via AscensionCoATalentData: it omits standard classes,
    // rewrites some identity gates, and its entry type holds only three ranks.
    Catalog catalog(entries, tabs, [](U32 spell) { return sSpellMgr->GetSpellInfo(spell) != nullptr; });
    auto const ready = std::count_if(catalog.Entries().begin(), catalog.Entries().end(),
        [](auto const& item) { return item.second.Reason == LockReason::None; });
    LOG_INFO("server.loading", "Loom secondary catalog loaded {} rows ({} structurally resolved, {} locked).",
        catalog.Entries().size(), ready, catalog.Entries().size() - static_cast<std::size_t>(ready));
    return catalog;
}
}

Catalog const& GetCatalog()
{
    static Catalog const catalog = Load();
    return catalog;
}
}
