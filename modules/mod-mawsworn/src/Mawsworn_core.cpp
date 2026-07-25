/*
 * CoffingQuest — mod-mawsworn
 * Core mechanic scripts for the Mawsworn (DK Jailer) 4th talent tree.
 *
 * Scripts:
 *   1. spell_mw_form               — Jailer Form (visual + state cleanup)
 *   2. spell_mw_dominion           — Dominion core passive (stack builder proc)
 *   3. spell_mw_dominion_stack     — Dominion stack aura (empower latch helper)
 *   4. spell_mw_soulrend           — Soulrend Strike (active 1)
 *   5. spell_mw_domination_chains  — Domination Chains (active 2)
 *   6. spell_mw_shadow_shackles    — Shadow Shackles (active 3)
 *   7. spell_mw_maw_of_damnation   — Maw of Damnation capstone (active 4 / channel)
 *   8. Mawsworn_PlayerScript       — killing-blow + cleanup hooks
 */

#include "Mawsworn.h"

// ============================================================
//  1. Jailer Form (225001) — cleanup MawswornMgr + Dominion
//     stacks when the form is cancelled.
// ============================================================
class spell_mw_form : public AuraScript
{
    PrepareAuraScript(spell_mw_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(MW_SPELL_DOMINION_STACK);
        if (Player* p = target->ToPlayer())
            sMawswornMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_mw_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Dominion (225003) — core passive.  Procs on melee swings
//     and rune-power spends (DBC ProcFlags supply both) to build
//     a Dominion stack.  Unyielding Grasp lengthens the window;
//     the stack aura's own duration handles that via DBC, here we
//     just feed stacks.
// ============================================================
class spell_mw_dominion : public AuraScript
{
    PrepareAuraScript(spell_mw_dominion);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_DOMINION_STACK });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Mawsworn::BuildStack(caster);
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_mw_dominion::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Dominion stack aura (225070) — the real stacking helper.
//     EFFECT_0 = MOD_DAMAGE_PERCENT_DONE (a small per-stack damage
//     bonus).  On full removal it also clears the Eternal Torment
//     strength buff (which is otherwise kept synced by the periodic
//     Eternal Torment aura in Mawsworn_capstones.cpp).
// ============================================================
class spell_mw_dominion_stack : public AuraScript
{
    PrepareAuraScript(spell_mw_dominion_stack);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            owner->RemoveAurasDueToSpell(MW_SPELL_ETERNAL_TORMENT);
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_mw_dominion_stack::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_DAMAGE_PERCENT_DONE, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  4. Soulrend Strike (225002) — active 1.  DBC provides the
//     base weapon strike (NORMALIZED_WEAPON_DMG).  We add:
//       * Runic Siphon: apply a shadow DoT that returns runic power.
//       * Empowered (5 Dominion): double damage + 50% stronger siphon.
//     (Tormentor's crit window is a separate proc AuraScript on the
//      Tormentor talent — see Mawsworn_capstones.cpp.)
// ============================================================
class spell_mw_soulrend : public SpellScript
{
    PrepareSpellScript(spell_mw_soulrend);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_RUNIC_SIPHON_DOT });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        bool empowered = Mawsworn::ConsumeEmpower(player);
        if (empowered)
            SetHitDamage(GetHitDamage() * 2);

        // Runic Siphon: apply the returning shadow DoT (rank scales tick).
        Aura* rs = player->GetAura(MW_SPELL_RUNIC_SIPHON_R3);
        if (!rs)
            rs = player->GetAura(MW_SPELL_RUNIC_SIPHON_R3 - 1);
        if (!rs)
            rs = player->GetAura(MW_SPELL_RUNIC_SIPHON_R3 - 2);
        if (rs)
        {
            int32 ranks = rs->GetStackAmount();           // 1..3
            int32 perTick = static_cast<int32>(
                player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.04f * ranks);
            if (empowered)
                perTick = static_cast<int32>(perTick * 1.5f);
            int32 bp0 = perTick;
            player->CastCustomSpell(target, MW_SPELL_RUNIC_SIPHON_DOT,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_mw_soulrend::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  5. Domination Chains (225005) — active 2.  Chain-pulls the
//     primary target and lashes shadow damage to nearby enemies.
//     DBC provides the dummy effect + visual; logic here.
//       * Pull primary target to the caster.
//       * Deal chain (shadow) damage to up to 4 enemies in 8yd.
//       * Plagued Chains: also apply a spreading disease.
//       * Empowered: hits 2 extra targets and roots them 2s.
// ============================================================
class spell_mw_domination_chains : public SpellScript
{
    PrepareSpellScript(spell_mw_domination_chains);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_CHAIN_DAMAGE, MW_SPELL_SHACKLE_ROOT,
                                   MW_SPELL_PLAGUE_CHAINS_DOT });
    }

    void HandleDummy(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        Unit* primary = GetExplTargetUnit();
        if (!primary)
            primary = player->GetSelectedUnit();
        if (!primary || !primary->IsAlive())
            return;

        bool empowered = Mawsworn::ConsumeEmpower(player);

        // Pull the primary target to melee range.
        primary->GetMotionMaster()->MoveCharge(
            player->GetPositionX(), player->GetPositionY(),
            player->GetPositionZ(), 25.0f);

        // Chain damage = 35% AP per link (+50% empowered).
        float apMul = empowered ? 0.525f : 0.35f;
        int32 dmg = static_cast<int32>(
            player->GetTotalAttackPowerValue(BASE_ATTACK) * apMul);

        bool hasPlague = player->GetAura(MW_SPELL_PLAGUED_CHAINS_R2) ||
                         player->GetAura(MW_SPELL_PLAGUED_CHAINS_R2 - 1);

        uint8 maxLinks = empowered ? 6 : 4;

        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(player, player, 8.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(player, targets, check);
        Cell::VisitObjects(player, searcher, 8.0f);

        uint8 hit = 0;
        // Always hit the primary first.
        {
            int32 bp0 = dmg;
            player->CastCustomSpell(primary, MW_SPELL_CHAIN_DAMAGE,
                &bp0, nullptr, nullptr, true);
            if (hasPlague)
                player->CastSpell(primary, MW_SPELL_PLAGUE_CHAINS_DOT, true);
            if (empowered)
                player->CastSpell(primary, MW_SPELL_SHACKLE_ROOT, true);
            ++hit;
        }

        for (Unit* t : targets)
        {
            if (t == primary || !t->IsAlive())
                continue;
            if (hit >= maxLinks)
                break;
            int32 bp0 = dmg;
            player->CastCustomSpell(t, MW_SPELL_CHAIN_DAMAGE,
                &bp0, nullptr, nullptr, true);
            if (hasPlague)
                player->CastSpell(t, MW_SPELL_PLAGUE_CHAINS_DOT, true);
            if (empowered)
                player->CastSpell(t, MW_SPELL_SHACKLE_ROOT, true);
            ++hit;
        }
    }

    void Register() override
    {
        OnEffectHit += SpellEffectFn(
            spell_mw_domination_chains::HandleDummy,
            EFFECT_0, SPELL_EFFECT_DUMMY);
    }
};

// ============================================================
//  6. Shadow Shackles (225006) — active 3.  Roots the target and
//     erupts a Shadow Nova around it.
//       * Apply the shackle root helper to the primary target.
//       * Cast Shadow Nova (AoE shadow) centred on the target.
//       * Unyielding Grasp lengthens root (handled via DBC duration
//         modifier on the rank); we extend Nova radius when empowered.
//       * Empowered: Nova damage +50% and refunds a Dominion stack
//         immediately (so the rotation flows).
// ============================================================
class spell_mw_shadow_shackles : public SpellScript
{
    PrepareSpellScript(spell_mw_shadow_shackles);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_SHACKLE_ROOT, MW_SPELL_SHADOW_NOVA });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        bool empowered = Mawsworn::ConsumeEmpower(player);

        // Root the primary target.
        player->CastSpell(target, MW_SPELL_SHACKLE_ROOT, true);

        // Shadow Nova around the target.
        int32 nova = static_cast<int32>(
            player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.45f);
        if (empowered)
            nova = static_cast<int32>(nova * 1.5f);
        int32 bp0 = nova;
        player->CastCustomSpell(target, MW_SPELL_SHADOW_NOVA,
            &bp0, nullptr, nullptr, true);

        // Empowered grace: hand back one Dominion stack to keep the loop alive.
        if (empowered)
            Mawsworn::BuildStack(player);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_mw_shadow_shackles::HandleHit,
            EFFECT_0, SPELL_EFFECT_DUMMY);
    }
};

// ============================================================
//  7. Maw of Damnation (225009) — capstone (active 4).  A 4s
//     channel of escalating shadow torment around the caster.
//     Periodic dummy ticks: each tick deals Shadow Nova around the
//     caster's victim, siphons life, and (if empowered at cast)
//     deals +50%.  Dominator's Mastery DBC handles the -CD/+effect.
//     Eternal Torment strength buff stays live for the channel.
// ============================================================
class spell_mw_maw_of_damnation : public AuraScript
{
    PrepareAuraScript(spell_mw_maw_of_damnation);

    bool _empowered = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_SHADOW_NOVA });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        _empowered = Mawsworn::ConsumeEmpower(owner);
        if (Player* p = owner->ToPlayer())
            sMawswornMgr->SetMawActive(p->GetGUID(), true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            if (Player* p = owner->ToPlayer())
                sMawswornMgr->SetMawActive(p->GetGUID(), false);
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* victim = caster->GetVictim();
        if (!victim)
            victim = caster->ToPlayer() ? caster->ToPlayer()->GetSelectedUnit() : nullptr;
        if (!victim || !victim->IsAlive())
            return;

        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.30f +
            Mawsworn::WeaponAvg(caster) * 0.5f);
        if (_empowered)
            dmg = static_cast<int32>(dmg * 1.5f);

        int32 bp0 = dmg;
        caster->CastCustomSpell(victim, MW_SPELL_SHADOW_NOVA,
            &bp0, nullptr, nullptr, true);

        // Siphon 15% of the burst as self-healing.
        if (int32 heal = static_cast<int32>(dmg * 0.15f))
            caster->ModifyHealth(heal);

        // Sustain Dominion while channelling the Maw.
        Mawsworn::BuildStack(caster);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_mw_maw_of_damnation::OnApply, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_mw_maw_of_damnation::OnRemove, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_mw_maw_of_damnation::HandleTick, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — Soul Reaper killing-blow nuke trigger,
//  Dreadlord's Might damage buff refresh, and full state cleanup.
// ============================================================
class Mawsworn_PlayerScript : public PlayerScript
{
public:
    Mawsworn_PlayerScript() : PlayerScript("Mawsworn_PlayerScript") { }

    void OnPlayerCreatureKill(Player* killer, Creature* victim) override
    {
        if (!killer || !victim)
            return;
        if (killer->isHonorOrXPTarget(victim))
            HandleKill(killer);
    }

    void OnPlayerPVPKill(Player* killer, Player* /*victim*/) override
    {
        HandleKill(killer);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sMawswornMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sMawswornMgr->CleanupPlayer(player->GetGUID());
    }

private:
    void HandleKill(Player* p)
    {
        if (!p || !Mawsworn::InForm(p))
            return;

        // Soul Reaper: killing a foe builds an extra Dominion stack and,
        // at higher ranks, refreshes Dreadlord's Might.
        if (p->GetAura(MW_SPELL_SOUL_REAPER_R3) ||
            p->GetAura(MW_SPELL_SOUL_REAPER_R3 - 1) ||
            p->GetAura(MW_SPELL_SOUL_REAPER_R3 - 2))
        {
            Mawsworn::BuildStack(p);

            if (Aura* dm = p->GetAura(MW_SPELL_DREADLORD_BUFF))
                dm->RefreshDuration();
        }
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_mawsworn_core()
{
    RegisterSpellScript(spell_mw_form);
    RegisterSpellScript(spell_mw_dominion);
    RegisterSpellScript(spell_mw_dominion_stack);
    RegisterSpellScript(spell_mw_soulrend);
    RegisterSpellScript(spell_mw_domination_chains);
    RegisterSpellScript(spell_mw_shadow_shackles);
    RegisterSpellScript(spell_mw_maw_of_damnation);
    new Mawsworn_PlayerScript();
}
