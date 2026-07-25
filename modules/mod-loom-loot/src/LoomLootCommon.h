/*
 * mod-loom-loot — CoffingQuest
 * Shared constants, spell/string IDs, and lightweight helpers.
 *
 * ID NAMESPACING (cross-module collision guard):
 *   - Marker/bypass spells:  60010, 60011
 *   - Loom cosmetic passives: 600100 - 600105
 *   - acore_string entries:   51000 - 51019   (kept clear of mod-aoe-loot's 50000-50007)
 * Nothing in this module includes another Loom module's headers. Inter-module
 * contact, if ever needed, is through the database or a runtime spell-id lookup.
 */
#ifndef LOOM_LOOT_COMMON_H
#define LOOM_LOOT_COMMON_H

#include "Define.h"
#include "SharedDefines.h"

namespace LoomLoot
{
    // ---- Marker / bypass auras (regenerated idempotently in db-world SQL) ----
    enum MarkerSpells : uint32
    {
        SPELL_BOTANISTS_INSIGHT = 60010, // herb-gather skill bypass
        SPELL_SKINNERS_EDGE     = 60011, // skinning skill bypass

        SPELL_LOOM_COSMETIC_1   = 600100,
        SPELL_LOOM_COSMETIC_2   = 600101,
        SPELL_LOOM_COSMETIC_3   = 600102,
        SPELL_LOOM_COSMETIC_4   = 600103,
        SPELL_LOOM_COSMETIC_5   = 600104,
        SPELL_LOOM_COSMETIC_6   = 600105
    };

    // ---- acore_string entries ----
    enum StringIds : uint32
    {
        STR_AUTOSELL_SUMMARY = 51000, // "Auto-sold %u item(s) for %s."
        STR_AUTOSELL_EMPTY   = 51001  // (reserved)
    };

    // ---- Gathering profession skill lines ----
    enum GatherSkills : uint32
    {
        SKILL_HERBALISM = 182,
        SKILL_MINING    = 186,
        SKILL_SKINNING  = 393
    };

    // ---- Lock key skill-types (Lock.dbc Type[] == LOCK_KEY_SKILL, Index[] == these) ----
    enum LockTypes : uint32
    {
        LOCKTYPE_HERBALISM = 2,
        LOCKTYPE_MINING    = 3
    };

    // ---- Where a stat/armor affix roll originates ----
    enum AffixSource : uint8
    {
        AFFIX_SRC_OPENWORLD = 0,
        AFFIX_SRC_BOSS      = 1
    };

    // A rolled affix result, stored per-item in characters.loom_loot_item_affixes.
    struct AffixRoll
    {
        uint32 prefixId = 0; // 0 = none
        uint32 suffixId = 0; // 0 = none
        float  armorPct = 0.0f;
        float  statPct  = 0.0f;
        uint8  source   = AFFIX_SRC_OPENWORLD;

        bool HasBoost() const { return armorPct > 0.0f || statPct > 0.0f; }
    };
}

#endif // LOOM_LOOT_COMMON_H
