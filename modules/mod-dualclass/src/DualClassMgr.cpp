/*
 * mod-dualclass — DualClassMgr.cpp
 * CoffingQuest custom module. AzerothCore MAIN (post-PR #21020).
 */

#include "DualClassMgr.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"

DualClassMgr* DualClassMgr::instance()
{
    static DualClassMgr instance;
    return &instance;
}

uint32 DualClassMgr::ComboKey(uint8 a, uint8 b)
{
    return static_cast<uint32>(a) * 100 + static_cast<uint32>(b);
}

void DualClassMgr::NormalizePair(uint8& classA, uint8& classB)
{
    if (classA > classB)
        std::swap(classA, classB);
}

void DualClassMgr::LoadComboNames()
{
    std::lock_guard<std::mutex> lock(_mutex);
    _comboNames.clear();
    _comboTitleIds.clear();

    //                                               0        1        2              3
    QueryResult result = WorldDatabase.Query("SELECT class_a, class_b, display_name, title_id FROM dualclass_combo_names");
    if (!result)
    {
        LOG_ERROR("module.dualclass", "[mod-dualclass] dualclass_combo_names is empty or missing. Module will not function.");
        return;
    }

    uint32 count = 0;
    do
    {
        Field* fields = result->Fetch();
        uint8 a = fields[0].Get<uint8>();
        uint8 b = fields[1].Get<uint8>();
        std::string name = fields[2].Get<std::string>();
        uint32 titleId = fields[3].Get<uint32>();

        uint32 key = ComboKey(a, b);
        _comboNames[key] = name;
        _comboTitleIds[key] = titleId;
        ++count;
    } while (result->NextRow());

    LOG_INFO("module.dualclass", "[mod-dualclass] Loaded {} combo names.", count);
}

void DualClassMgr::LoadSpellGrants()
{
    std::lock_guard<std::mutex> lock(_mutex);
    _spellGrants.clear();

    //                                               0                1                2                   3                 4
    QueryResult result = WorldDatabase.Query("SELECT secondary_class, source_spell_id, source_spell_name, cloned_spell_id, min_level FROM dualclass_spell_grants");
    if (!result)
    {
        LOG_ERROR("module.dualclass", "[mod-dualclass] dualclass_spell_grants is empty or missing. Module will not function.");
        return;
    }

    uint32 count = 0;
    do
    {
        Field* fields = result->Fetch();
        DualClassSpellGrant grant;
        grant.secondaryClass = fields[0].Get<uint8>();
        grant.sourceSpellId = fields[1].Get<uint32>();
        grant.sourceSpellName = fields[2].Get<std::string>();
        grant.clonedSpellId = fields[3].Get<uint32>();
        grant.minLevel = fields[4].Get<uint8>();

        if (grant.clonedSpellId == 0)
        {
            LOG_ERROR("module.dualclass", "[mod-dualclass] Grant '{}' (class {}) has cloned_spell_id=0 — DBC clone not yet populated. Skipping grant, will not be learnable.",
                grant.sourceSpellName, grant.secondaryClass);
            continue;
        }

        _spellGrants[grant.secondaryClass].push_back(grant);
        ++count;
    } while (result->NextRow());

    LOG_INFO("module.dualclass", "[mod-dualclass] Loaded {} spell grants.", count);
}

void DualClassMgr::LoadComboBuffs()
{
    std::lock_guard<std::mutex> lock(_mutex);
    _comboBuffs.clear();

    //                                               0        1        2     3          4           5          6         7
    QueryResult result = WorldDatabase.Query("SELECT class_a, class_b, slot, buff_name, archetype, pct_value, spell_id, spell_group_id FROM dualclass_combo_buffs");
    if (!result)
    {
        LOG_ERROR("module.dualclass", "[mod-dualclass] dualclass_combo_buffs is empty or missing. Module will not function.");
        return;
    }

    uint32 count = 0;
    do
    {
        Field* fields = result->Fetch();
        DualClassComboBuff buff;
        buff.classA = fields[0].Get<uint8>();
        buff.classB = fields[1].Get<uint8>();
        std::string slotStr = fields[2].Get<std::string>();
        buff.slot = (slotStr == "A") ? DualClassBuffSlot::SLOT_A : DualClassBuffSlot::SLOT_B;
        buff.buffName = fields[3].Get<std::string>();
        buff.archetype = fields[4].Get<std::string>();
        buff.pctValue = fields[5].Get<float>();
        buff.spellId = fields[6].Get<uint32>();
        buff.spellGroupId = fields[7].Get<uint32>();

        if (buff.spellId == 0)
        {
            LOG_ERROR("module.dualclass", "[mod-dualclass] Buff '{}' has spell_id=0 — DBC clone not yet populated. Skipping, will not be castable.",
                buff.buffName);
            continue;
        }

        _comboBuffs[ComboKey(buff.classA, buff.classB)].push_back(buff);
        ++count;
    } while (result->NextRow());

    LOG_INFO("module.dualclass", "[mod-dualclass] Loaded {} combo buffs.", count);
}

void DualClassMgr::LoadCharacterAssignment(ObjectGuid::LowType guid)
{
    //                                                  0               1                 2          3                  4
    QueryResult result = CharacterDatabase.Query("SELECT primary_class, secondary_class, title_id, active_buff_slot, enabled FROM dualclass_character WHERE guid = {}", guid);
    if (!result)
        return; // no assignment, not an error

    Field* fields = result->Fetch();

    DualClassAssignment a;
    a.guid = guid;
    a.primaryClass = fields[0].Get<uint8>();
    a.secondaryClass = fields[1].Get<uint8>();
    a.titleId = fields[2].Get<uint32>();
    std::string slotStr = fields[3].Get<std::string>();
    a.activeBuffSlot = (slotStr == "A") ? DualClassBuffSlot::SLOT_A :
                        (slotStr == "B") ? DualClassBuffSlot::SLOT_B : DualClassBuffSlot::NONE;
    a.enabled = fields[4].Get<bool>();

    std::lock_guard<std::mutex> lock(_mutex);
    _assignments[guid] = a;
}

void DualClassMgr::UnloadCharacterAssignment(ObjectGuid::LowType guid)
{
    std::lock_guard<std::mutex> lock(_mutex);
    _assignments.erase(guid);
}

bool DualClassMgr::AssignDualClass(ObjectGuid::LowType guid, uint8 primaryClass, uint8 secondaryClass, std::string const& gmName)
{
    if (primaryClass == secondaryClass)
        return false;

    uint8 a = primaryClass, b = secondaryClass;
    NormalizePair(a, b);
    uint32 titleId = GetComboTitleId(a, b);

    CharacterDatabase.Execute(
        "REPLACE INTO dualclass_character (guid, primary_class, secondary_class, title_id, active_buff_slot, enabled, assigned_by) "
        "VALUES ({}, {}, {}, {}, 'NONE', 1, '{}')",
        guid, primaryClass, secondaryClass, titleId, gmName);

    {
        std::lock_guard<std::mutex> lock(_mutex);
        DualClassAssignment assignment;
        assignment.guid = guid;
        assignment.primaryClass = primaryClass;
        assignment.secondaryClass = secondaryClass;
        assignment.titleId = titleId;
        assignment.activeBuffSlot = DualClassBuffSlot::NONE;
        assignment.enabled = true;
        _assignments[guid] = assignment;
    }

    return true;
}

bool DualClassMgr::RemoveDualClass(ObjectGuid::LowType guid)
{
    CharacterDatabase.Execute("UPDATE dualclass_character SET enabled = 0 WHERE guid = {}", guid);
    CharacterDatabase.Execute("DELETE FROM dualclass_character_spells WHERE guid = {}", guid);

    ReleaseAllOwnershipForSource(guid);

    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _assignments.find(guid);
    if (it != _assignments.end())
        it->second.enabled = false;

    return true;
}

DualClassAssignment const* DualClassMgr::GetAssignment(ObjectGuid::LowType guid) const
{
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _assignments.find(guid);
    if (it == _assignments.end())
        return nullptr;
    return &it->second;
}

bool DualClassMgr::HasActiveDualClass(ObjectGuid::LowType guid) const
{
    DualClassAssignment const* a = GetAssignment(guid);
    return a && a->enabled;
}

std::string DualClassMgr::GetComboName(uint8 classA, uint8 classB) const
{
    NormalizePair(classA, classB);
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _comboNames.find(ComboKey(classA, classB));
    return it != _comboNames.end() ? it->second : "";
}

uint32 DualClassMgr::GetComboTitleId(uint8 classA, uint8 classB) const
{
    NormalizePair(classA, classB);
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _comboTitleIds.find(ComboKey(classA, classB));
    return it != _comboTitleIds.end() ? it->second : 0;
}

std::vector<DualClassSpellGrant> DualClassMgr::GetGrantsForClass(uint8 secondaryClass) const
{
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _spellGrants.find(secondaryClass);
    if (it == _spellGrants.end())
        return {};
    return it->second;
}

std::vector<DualClassSpellGrant> DualClassMgr::GetUnlockedGrants(uint8 secondaryClass, uint8 level) const
{
    std::vector<DualClassSpellGrant> all = GetGrantsForClass(secondaryClass);
    std::vector<DualClassSpellGrant> unlocked;
    for (auto const& g : all)
        if (g.minLevel <= level)
            unlocked.push_back(g);
    return unlocked;
}

std::vector<DualClassComboBuff> DualClassMgr::GetBuffsForCombo(uint8 classA, uint8 classB) const
{
    NormalizePair(classA, classB);
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _comboBuffs.find(ComboKey(classA, classB));
    if (it == _comboBuffs.end())
        return {};
    return it->second;
}

DualClassComboBuff const* DualClassMgr::GetBuff(uint8 classA, uint8 classB, DualClassBuffSlot slot) const
{
    NormalizePair(classA, classB);
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _comboBuffs.find(ComboKey(classA, classB));
    if (it == _comboBuffs.end())
        return nullptr;
    for (auto const& b : it->second)
        if (b.slot == slot)
            return &b;
    return nullptr;
}

void DualClassMgr::SetActiveBuffSlot(ObjectGuid::LowType guid, DualClassBuffSlot slot)
{
    char const* slotStr = (slot == DualClassBuffSlot::SLOT_A) ? "A" :
                           (slot == DualClassBuffSlot::SLOT_B) ? "B" : "NONE";

    CharacterDatabase.Execute("UPDATE dualclass_character SET active_buff_slot = '{}' WHERE guid = {}", slotStr, guid);

    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _assignments.find(guid);
    if (it != _assignments.end())
        it->second.activeBuffSlot = slot;
}

DualClassBuffSlot DualClassMgr::GetActiveBuffSlot(ObjectGuid::LowType guid) const
{
    DualClassAssignment const* a = GetAssignment(guid);
    return a ? a->activeBuffSlot : DualClassBuffSlot::NONE;
}

bool DualClassMgr::TryClaimProximityOwnership(ObjectGuid::LowType targetGuid, uint32 buffSpellId, ObjectGuid::LowType sourceGuid)
{
    std::lock_guard<std::mutex> lock(_mutex);
    ProximityOwnerKey key{targetGuid, buffSpellId};
    auto it = _proximityOwners.find(key);
    if (it == _proximityOwners.end())
    {
        // No owner yet — this source claims it.
        _proximityOwners[key] = sourceGuid;
        return true;
    }
    // Owner already exists — only the SAME source may "reclaim" (i.e. refresh
    // its own buff). A different source is denied per Option A.
    return it->second == sourceGuid;
}

void DualClassMgr::ReleaseProximityOwnership(ObjectGuid::LowType targetGuid, uint32 buffSpellId, ObjectGuid::LowType sourceGuid)
{
    std::lock_guard<std::mutex> lock(_mutex);
    ProximityOwnerKey key{targetGuid, buffSpellId};
    auto it = _proximityOwners.find(key);
    if (it != _proximityOwners.end() && it->second == sourceGuid)
        _proximityOwners.erase(it);
}

void DualClassMgr::ReleaseAllOwnershipForSource(ObjectGuid::LowType sourceGuid)
{
    std::lock_guard<std::mutex> lock(_mutex);
    for (auto it = _proximityOwners.begin(); it != _proximityOwners.end();)
    {
        if (it->second == sourceGuid)
            it = _proximityOwners.erase(it);
        else
            ++it;
    }
}
