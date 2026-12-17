#include "LoomPairBuff.h"
#include "AscensionClientSpellRows.h"
#include "AscensionSpecialization.h"
#include "LoomDualClass.h"
#include "LoomPairNames.h"
#include "LoomSecondaryCatalog.h"
#include "LoomSecondaryTalents.h"
#include "Log.h"
#include "Player.h"
#include "PlayerScript.h"
#include "SpellInfo.h"
#include "SpellMgr.h"

namespace
{
template <typename Visitor>
void VisitSecondarySpells(uint32 secondary, uint32 spec, Visitor&& visitor)
{
    for (auto const& [key, entry] : Loom::SecondaryCatalog::GetCatalog().Entries())
    {
        (void)key;
        if (!Loom::SecondaryCatalog::CanUseEntry(secondary, spec, entry))
            continue;
        for (uint32 rank : entry.RankSpells)
            if (rank)
                visitor(rank);
    }
}

bool IsSecondarySpell(uint32 secondary, uint32 spec, uint32 spell)
{
    bool found = false;
    VisitSecondarySpells(secondary, spec, [&](uint32 rank) { found = found || rank == spell; });
    return found;
}

void SendCostPatches(Player* player, uint32 secondary, uint32 spec)
{
    VisitSecondarySpells(secondary, spec, [&](uint32 spell)
    {
        if (player->IsSecondaryOnlySpell(spell))
            AscensionSendSpellCostPatch(player, spell);
    });
}

class LoomPairBuffPlayer final : public PlayerScript
{
public:
    LoomPairBuffPlayer() : PlayerScript("loom_pair_buff_player",
        {PLAYERHOOK_ON_AFTER_SPEC_SLOT_CHANGED, PLAYERHOOK_ON_LEARN_SPELL,
         PLAYERHOOK_ON_FREE_TALENT_POINTS_CHANGED}) { }

    void OnPlayerAfterSpecSlotChanged(Player* player, uint8 /*newSlot*/) override
    {
        // A spec change during the login window must not reconcile against a
        // projection that has not been restored yet.
        if (player->IsInWorld())
            Loom::PairBuff::Refresh(player);
    }

    // Stock classes have no advancement spec switch; their active profile is
    // the highest-points talent tab, which moves on every learn and reset.
    void OnPlayerFreeTalentPointsChanged(Player* player, uint32 /*points*/) override
    {
        if (player->IsInWorld() && !IsAscensionCustomClassId(player->getClass()))
            Loom::PairBuff::Refresh(player);
    }

    void OnPlayerLearnSpell(Player* player, uint32 spellId) override
    {
        auto const secondary = Loom::DualClass::GetSecondaryClass(player);
        if (!secondary)
            return;
        uint32 const spec = Loom::DualClass::GetSecondaryTalentSpec(player);
        if (IsSecondarySpell(*secondary, spec, spellId) && player->IsSecondaryOnlySpell(spellId))
            AscensionSendSpellCostPatch(player, spellId);
    }
};
}

void Loom::PairBuff::Refresh(Player* player, bool applyAura)
{
    if (!player)
        return;

    if (auto const secondary = Loom::DualClass::GetSecondaryClass(player))
        SendCostPatches(player, *secondary, Loom::DualClass::GetSecondaryTalentSpec(player));

    // The pair aura belongs to the pair, not to the projection: a missing
    // Duality contract must not zero the mask StatMask already resolved.
    uint32 const next = Loom::PairNames::SpellForMask(Loom::PairNames::StatMask(player));

    // Reconcile the reserved block, not just the pair this session last saw:
    // a permanent aura saved before a spec change, a cleared secondary class or
    // a cancelled buff must not survive a login.
    for (uint32 spell = Loom::PairNames::FirstSpell; spell <= Loom::PairNames::LastSpell; ++spell)
    {
        if (spell == next)
            continue;
        if (player->HasAura(spell))
            player->RemoveAurasDueToSpell(spell);
        if (player->HasSpell(spell))
            player->removeSpell(spell, SPEC_MASK_ALL, true);
    }

    if (!next)
        return;

    if (!sSpellMgr->GetSpellInfo(next))
    {
        LOG_DEBUG("module.loom", "Pair buff spell {} is not in the loaded Spell.dbc", next);
        return;
    }

    // A temporary spell makes the aura manually recastable after a cancel;
    // it is not persisted, so login learns it again and refreshes the aura.
    if (!player->HasSpell(next))
        player->learnSpell(next, true);

    if (applyAura && player->IsInWorld() && !player->HasAura(next))
        player->AddAura(next, player);
}

void AddSC_loom_pair_buff()
{
    new LoomPairBuffPlayer();
    // A custom-class specialization switch changes the primary profile while
    // the player stays in the world; the old mask's aura must not survive it.
    AddAscensionActiveSpecializationHandler([](Player* player)
    {
        if (player && player->IsInWorld())
            Loom::PairBuff::Refresh(player);
    });
}
