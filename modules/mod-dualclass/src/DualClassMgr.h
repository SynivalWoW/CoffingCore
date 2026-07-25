/*
 * mod-dualclass — DualClassMgr.h
 * CoffingQuest custom module. AzerothCore MAIN (post-PR #21020).
 *
 * Singleton managing:
 *   - per-character dual-class assignment state (cached from acore_characters)
 *   - signature spell grant/removal ledger
 *   - combo buff lookup
 *   - 500yd proximity buff ownership cache (Option A: first-source-wins)
 */

#ifndef DUALCLASS_MGR_H
#define DUALCLASS_MGR_H

#include "Common.h"
#include "ObjectGuid.h"
#include <unordered_map>
#include <vector>
#include <string>
#include <mutex>

enum class DualClassBuffSlot : uint8
{
    NONE = 0,
    SLOT_A = 1,
    SLOT_B = 2
};

struct DualClassAssignment
{
    ObjectGuid::LowType guid = 0;
    uint8 primaryClass = 0;
    uint8 secondaryClass = 0;
    uint32 titleId = 0;
    DualClassBuffSlot activeBuffSlot = DualClassBuffSlot::NONE;
    bool enabled = false;
};

struct DualClassSpellGrant
{
    uint8 secondaryClass = 0;
    uint32 sourceSpellId = 0;
    std::string sourceSpellName;
    uint32 clonedSpellId = 0;
    uint8 minLevel = 0;
};

struct DualClassComboBuff
{
    uint8 classA = 0;
    uint8 classB = 0;
    DualClassBuffSlot slot = DualClassBuffSlot::NONE;
    std::string buffName;
    std::string archetype;
    float pctValue = 0.0f;
    uint32 spellId = 0;
    uint32 spellGroupId = 0;
};

// Key for proximity ownership cache: (targetGuid, buffSpellId)
struct ProximityOwnerKey
{
    ObjectGuid::LowType targetGuid;
    uint32 buffSpellId;

    bool operator==(ProximityOwnerKey const& other) const
    {
        return targetGuid == other.targetGuid && buffSpellId == other.buffSpellId;
    }
};

struct ProximityOwnerKeyHash
{
    std::size_t operator()(ProximityOwnerKey const& k) const
    {
        return std::hash<uint64>()((static_cast<uint64>(k.targetGuid) << 32) ^ k.buffSpellId);
    }
};

class DualClassMgr
{
public:
    static DualClassMgr* instance();

    // --- Load / lifecycle ---
    void LoadComboNames();
    void LoadSpellGrants();
    void LoadComboBuffs();
    void LoadCharacterAssignment(ObjectGuid::LowType guid);
    void UnloadCharacterAssignment(ObjectGuid::LowType guid);

    // --- Assignment management ---
    bool AssignDualClass(ObjectGuid::LowType guid, uint8 primaryClass, uint8 secondaryClass, std::string const& gmName);
    bool RemoveDualClass(ObjectGuid::LowType guid);
    DualClassAssignment const* GetAssignment(ObjectGuid::LowType guid) const;
    bool HasActiveDualClass(ObjectGuid::LowType guid) const;

    // --- Combo name / title lookup ---
    std::string GetComboName(uint8 classA, uint8 classB) const;
    uint32 GetComboTitleId(uint8 classA, uint8 classB) const;

    // --- Spell grants ---
    std::vector<DualClassSpellGrant> GetGrantsForClass(uint8 secondaryClass) const;
    std::vector<DualClassSpellGrant> GetUnlockedGrants(uint8 secondaryClass, uint8 level) const;

    // --- Combo buffs ---
    std::vector<DualClassComboBuff> GetBuffsForCombo(uint8 classA, uint8 classB) const;
    DualClassComboBuff const* GetBuff(uint8 classA, uint8 classB, DualClassBuffSlot slot) const;

    // --- Buff toggle state ---
    void SetActiveBuffSlot(ObjectGuid::LowType guid, DualClassBuffSlot slot);
    DualClassBuffSlot GetActiveBuffSlot(ObjectGuid::LowType guid) const;

    // --- Proximity ownership cache (Option A: first-source-wins) ---
    // Returns true if 'source' is allowed to own/apply this buff on 'target'
    // (either no current owner, or 'source' is already the owner).
    bool TryClaimProximityOwnership(ObjectGuid::LowType targetGuid, uint32 buffSpellId, ObjectGuid::LowType sourceGuid);
    // Releases ownership — called when source leaves range, logs off, or
    // disables their dual class. Allows the next in-range source to claim.
    void ReleaseProximityOwnership(ObjectGuid::LowType targetGuid, uint32 buffSpellId, ObjectGuid::LowType sourceGuid);
    void ReleaseAllOwnershipForSource(ObjectGuid::LowType sourceGuid);

    // --- Class pair normalization helper ---
    static void NormalizePair(uint8& classA, uint8& classB);

private:
    DualClassMgr() = default;

    mutable std::mutex _mutex;

    // class_a*100+class_b -> display name / title id
    std::unordered_map<uint32, std::string> _comboNames;
    std::unordered_map<uint32, uint32> _comboTitleIds;

    // secondary_class -> list of grants
    std::unordered_map<uint8, std::vector<DualClassSpellGrant>> _spellGrants;

    // class_a*100+class_b -> [BuffA, BuffB]
    std::unordered_map<uint32, std::vector<DualClassComboBuff>> _comboBuffs;

    // guid -> assignment (only loaded/active characters present)
    std::unordered_map<ObjectGuid::LowType, DualClassAssignment> _assignments;

    // Option A proximity ownership: (target,spell) -> source
    std::unordered_map<ProximityOwnerKey, ObjectGuid::LowType, ProximityOwnerKeyHash> _proximityOwners;

    static uint32 ComboKey(uint8 a, uint8 b);
};

#define sDualClassMgr DualClassMgr::instance()

#endif // DUALCLASS_MGR_H
