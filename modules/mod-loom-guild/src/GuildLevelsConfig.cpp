/*
 * mod-guild-levels — configuration loader.
 */

#include "GuildLevelsConfig.h"
#include "Config.h"
#include "Log.h"

GuildLevelsConfig* GuildLevelsConfig::instance()
{
    static GuildLevelsConfig inst;
    return &inst;
}

void GuildLevelsConfig::Load(bool reload)
{
    if (reload)
        LOG_INFO("module", "GuildLevels: reloading configuration.");

    _enable = sConfigMgr->GetOption<bool>("LoomGuild.Enable", true);
    _addonSync = sConfigMgr->GetOption<bool>("LoomGuild.AddonSync", true);
    _xpKillPct = sConfigMgr->GetOption<float>("LoomGuild.XpFromKillPlayerXpPct", 0.08f);
    _xpQuestPct = sConfigMgr->GetOption<float>("LoomGuild.XpFromQuestPlayerXpPct", 0.06f);
    _xpExplore = sConfigMgr->GetOption<uint32>("LoomGuild.XpExploreFlat", 35);
    _xpKillFlat = sConfigMgr->GetOption<uint32>("LoomGuild.XpKillBonusFlat", 8);
    _dailyCap = sConfigMgr->GetOption<uint32>("LoomGuild.DailyXpCap", 6200000);
    _weeklyCap = sConfigMgr->GetOption<uint32>("LoomGuild.WeeklyXpCap", 0);
    _cash1 = sConfigMgr->GetOption<float>("LoomGuild.CashFlowLootPct1", 0.05f);
    _cash2 = sConfigMgr->GetOption<float>("LoomGuild.CashFlowLootPct2", 0.10f);
    _mountSpell = sConfigMgr->GetOption<uint32>("LoomGuild.MountSpeedSpellId", 80000011);
    _mobileBankingSpell = sConfigMgr->GetOption<uint32>("LoomGuild.MobileBankingSpellId", 80000012);
    _massResurrectionSpell = sConfigMgr->GetOption<uint32>("LoomGuild.MassResurrectionSpellId", 80000013);
    _mobileBankingGameObject = sConfigMgr->GetOption<uint32>("LoomGuild.MobileBankingGameObjectEntry", 80000020);
    _mobileBankingDurationMs = sConfigMgr->GetOption<uint32>("LoomGuild.MobileBankingDurationMs", 60000);

    if (_xpKillPct < 0.f)
        _xpKillPct = 0.f;
    if (_xpQuestPct < 0.f)
        _xpQuestPct = 0.f;
    if (_cash1 < 0.f)
        _cash1 = 0.f;
    else if (_cash1 > 1.f)
        _cash1 = 1.f;

    if (_cash2 < 0.f)
        _cash2 = 0.f;
    else if (_cash2 > 1.f)
        _cash2 = 1.f;

    if (_mobileBankingDurationMs < 1000)
        _mobileBankingDurationMs = 1000;
}
