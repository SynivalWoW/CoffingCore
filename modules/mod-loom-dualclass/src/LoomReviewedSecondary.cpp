#include "LoomSecondaryPurchases.h"
#include "LoomDualClass.h"
#include "LoomReviewedSecondaryData.h"
#include "Config.h"
#include "Player.h"
#include "ObjectMgr.h"
#include "SpellMgr.h"
#include "SpellInfo.h"

namespace
{
using Loom::SecondaryPurchases::Reviewed::Contract;

bool RuneCostRanksEnabled()
{
    return sConfigMgr->GetOption<bool>("Loom.Secondary.RuneCostRanks", false);
}

Contract const* Find(uint32 owner, uint32 entry, uint32 rank)
{
    for (auto const& c : Loom::SecondaryPurchases::Reviewed::Ranks)
        if (c.owner == owner && c.entry == entry && c.rank == rank)
            return &c;
    return nullptr;
}

bool Matches(Contract const& c, SpellInfo const& s)
{
    auto scripts = sObjectMgr->GetSpellScriptsBounds(s.Id);
    if (scripts.first != scripts.second || s.IsChanneled() || s.ManaPerSecond ||
        s.ManaPerSecondPerLevel || s.Stances || s.StancesNot ||
        (s.RuneCostID && s.PowerType == POWER_MANA && s.ManaCostPercentage))
        return false;

    for (uint8 i = 0; i < 3; ++i)
    {
        auto const& e = s.Effects[i];
        if (e.Effect != c.effect[i] || uint32(e.TargetA.GetTarget()) != c.target[i] ||
            uint32(e.ApplyAuraName) != c.aura[i] || e.TriggerSpell != c.trigger[i] ||
            e.MiscValue != c.misc[i])
            return false;
    }
    return true;
}
}

bool Loom::SecondaryPurchases::IsReviewedRank(U32 owner, U32 entry, U32 rank, U32 spell)
{
    if (!spell)
        return false;
    auto const* contract = Find(owner, entry, rank);
    if (!contract || contract->spell != spell)
        return false;
    auto const* info = sSpellMgr->GetSpellInfo(spell);
    if (!info || !Matches(*contract, *info))
        return false;
    return !info->RuneCostID || RuneCostRanksEnabled();
}

bool Loom::DualClass::CanProjectSecondarySpell(Player const& player, uint32 spell)
{
    auto const* info = sSpellMgr->GetSpellInfo(spell);
    if (!info || player.GetLevel() < info->SpellLevel)
        return false;
    if (spell == 1102136 && !player.HasSpell(spell))
    {
        auto const* inherited = sSpellMgr->GetSpellInfo(9402136);
        auto const* contract = Find(8, 18394, 1);
        if (!inherited || !contract || inherited->GetCategory() || inherited->RecoveryTime != 8000 ||
            inherited->CategoryRecoveryTime || !Matches(*contract, *inherited))
            return false;
    }
    if (info->IsPassive())
        return true;
    auto power = player.getPowerType();
    return (power == POWER_MANA || power == POWER_RAGE || power == POWER_ENERGY || power == POWER_RUNIC_POWER ||
        power == POWER_FOCUS) && player.GetCreatePowers(power) > 0 && player.GetMaxPower(power) > 0;
}
