/*
 * mod-loom-loot — CoffingQuest
 * Configuration singleton. All tunables live here and are (re)read on
 * WorldScript::OnAfterConfigLoad so `.reload config` re-applies them live.
 */
#ifndef LOOM_LOOT_CONFIG_H
#define LOOM_LOOT_CONFIG_H

#include "Define.h"

class LoomLootConfig
{
public:
    static LoomLootConfig* instance();

    void Load();

    // Master
    bool  Enable                = true;

    // Auto-loot
    bool  AutoLootEnable        = true;
    bool  AutoLootSoloOnly      = true;   // skip group need/greed/master situations

    // Auto-skin
    bool  AutoSkinEnable        = true;
    bool  AutoSkinRequireSkill  = true;   // false => skin regardless of skill (bypass aura always works)
    bool  AutoSkinDespawn       = true;   // despawn corpse once skinned

    // Auto-gather
    bool  AutoGatherEnable      = true;
    float AutoGatherRadius      = 30.0f;
    uint32 AutoGatherIntervalMs = 1000;   // scan throttle per player
    bool  AutoGatherRequireSkill = true;

    // Auto-sell
    bool   AutoSellEnable        = true;
    bool   AutoSellRequireVendor = false; // true => only sells while a vendor is in range
    float  AutoSellVendorRange   = 10.0f;
    uint32 AutoSellCombatDelayMs = 3000;  // out-of-combat delay before selling
    bool   AutoSellWhites        = true;  // sell non-protected Common (Trade Goods always protected)
    bool   AutoSellSummary       = true;  // print sale summary to chat

    // Affixes
    bool   AffixesEnable         = true;
    uint32 AffixReconcileMs      = 1000;  // equipped-affix reconciliation throttle per player
    float  AffixMaxStackPct      = 100.0f;// hard cap on total % a single player can receive (overflow guard)

    // Open-world rolls (Uncommon+)
    float  AffixOpenWorldChance  = 15.0f; // % chance any qualifying drop is boosted
    float  AffixOpenWorldLowPct  = 25.0f; // lower tier boost
    float  AffixOpenWorldHighPct = 50.0f; // upper tier boost
    float  AffixOpenWorldHighRoll= 25.0f; // % of boosted rolls that hit the high tier

    // Boss rolls (Rare+ from dungeon/raid)
    float  AffixBossChance       = 35.0f; // % chance a qualifying boss drop is boosted
    float  AffixBossPct          = 50.0f; // boss boost magnitude

private:
    LoomLootConfig() = default;
};

#define sLoomLootConfig LoomLootConfig::instance()

#endif // LOOM_LOOT_CONFIG_H
