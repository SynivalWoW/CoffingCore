/*
 * mod-loom-loot — CoffingQuest
 * Configuration loader implementation.
 */
#include "LoomLootConfig.h"
#include "Config.h"

LoomLootConfig* LoomLootConfig::instance()
{
    static LoomLootConfig instance;
    return &instance;
}

void LoomLootConfig::Load()
{
    Enable                 = sConfigMgr->GetOption<bool>("LoomLoot.Enable", true);

    AutoLootEnable         = sConfigMgr->GetOption<bool>("LoomLoot.AutoLoot.Enable", true);
    AutoLootSoloOnly       = sConfigMgr->GetOption<bool>("LoomLoot.AutoLoot.SoloOnly", true);

    AutoSkinEnable         = sConfigMgr->GetOption<bool>("LoomLoot.AutoSkin.Enable", true);
    AutoSkinRequireSkill   = sConfigMgr->GetOption<bool>("LoomLoot.AutoSkin.RequireSkill", true);
    AutoSkinDespawn        = sConfigMgr->GetOption<bool>("LoomLoot.AutoSkin.Despawn", true);

    AutoGatherEnable       = sConfigMgr->GetOption<bool>("LoomLoot.AutoGather.Enable", true);
    AutoGatherRadius       = sConfigMgr->GetOption<float>("LoomLoot.AutoGather.Radius", 30.0f);
    AutoGatherIntervalMs   = sConfigMgr->GetOption<uint32>("LoomLoot.AutoGather.IntervalMs", 1000);
    AutoGatherRequireSkill = sConfigMgr->GetOption<bool>("LoomLoot.AutoGather.RequireSkill", true);

    AutoSellEnable         = sConfigMgr->GetOption<bool>("LoomLoot.AutoSell.Enable", true);
    AutoSellRequireVendor  = sConfigMgr->GetOption<bool>("LoomLoot.AutoSell.RequireVendor", false);
    AutoSellVendorRange    = sConfigMgr->GetOption<float>("LoomLoot.AutoSell.VendorRange", 10.0f);
    AutoSellCombatDelayMs  = sConfigMgr->GetOption<uint32>("LoomLoot.AutoSell.CombatDelaySeconds", 3) * 1000;
    AutoSellWhites         = sConfigMgr->GetOption<bool>("LoomLoot.AutoSell.SellWhites", true);
    AutoSellSummary        = sConfigMgr->GetOption<bool>("LoomLoot.AutoSell.Summary", true);

    AffixesEnable          = sConfigMgr->GetOption<bool>("LoomLoot.Affixes.Enable", true);
    AffixReconcileMs       = sConfigMgr->GetOption<uint32>("LoomLoot.Affixes.ReconcileMs", 1000);
    AffixMaxStackPct       = sConfigMgr->GetOption<float>("LoomLoot.Affixes.MaxStackPct", 100.0f);

    AffixOpenWorldChance   = sConfigMgr->GetOption<float>("LoomLoot.Affixes.OpenWorld.Chance", 15.0f);
    AffixOpenWorldLowPct   = sConfigMgr->GetOption<float>("LoomLoot.Affixes.OpenWorld.LowPct", 25.0f);
    AffixOpenWorldHighPct  = sConfigMgr->GetOption<float>("LoomLoot.Affixes.OpenWorld.HighPct", 50.0f);
    AffixOpenWorldHighRoll = sConfigMgr->GetOption<float>("LoomLoot.Affixes.OpenWorld.HighRollChance", 25.0f);

    AffixBossChance        = sConfigMgr->GetOption<float>("LoomLoot.Affixes.Boss.Chance", 35.0f);
    AffixBossPct           = sConfigMgr->GetOption<float>("LoomLoot.Affixes.Boss.Pct", 50.0f);

    // Clamp the overflow guard to a sane floor so a misconfig can't disable the cap.
    if (AffixMaxStackPct < 0.0f)
        AffixMaxStackPct = 0.0f;
}
