/*
 * CoffingQuest — mod-feralheart
 * Core mechanic scripts for the Feralheart 4th talent tree.
 *
 * Scripts in this file:
 *   1. spell_fh_form           — Feralheart Form (state cleanup on cancel)
 *   2. spell_fh_core           — Bloodscent core passive (proc → stack)
 *   3. spell_fh_stack          — Bloodscent stack aura (empower bookkeeping)
 *   4. spell_fh_rake           — Savage Rake   (active #1, bleed builder)
 *   5. spell_fh_pounce         — Feral Pounce  (active #2, leap opener)
 *   6. spell_fh_ferocious_bite — Ferocious Bite(active #3, finisher/consumer)
 *   7. spell_fh_primal_fury    — Primal Fury   (active #4, ferocity CD)
 *   8. spell_fh_apex_predator  — Apex Predator (capstone, tier 7)
 *   9. Feralheart_PlayerScript — capstone target re-lock, logout/death cleanup
 */

#include "Feralheart.h"
#include "ObjectAccessor.h"
#include "Timer.h"

// ============================================================
//  1. Feralheart Form (221001) — purge all Feralheart state on
//     remove (form cancel / death / logout).
// ============================================================
class spell_fh_form : public AuraScript
{
    PrepareAuraScript(spell_fh_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        // Leaving the form drops all Bloodscent state.
        target->RemoveAurasDueToSpell(FH_SPELL_STACK);
        target->RemoveAurasDueToSpell(FH_SPELL_EMPOWER_MARKER);

        if (Player* p = target->ToPlayer())
            sFeralheartMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_fh_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Bloodscent (221003) — core passive.  Procs from melee and
//     bleed periodic damage in Feralheart Form, adding a stack of
//     the Bloodscent aura (221004).  Bloodletting (T3) lets DoT
//     ticks build it too (gated by a 1s ICD in FeralheartMgr).
//     Requires DBC ProcFlags: PROC_FLAG_DONE_MELEE_AUTO_ATTACK |
//     PROC_FLAG_DONE_SPELL_MELEE_DMG_CLASS | PROC_FLAG_DONE_PERIODIC.
// ============================================================
class spell_fh_core : public AuraScript
{
    PrepareAuraScript(spell_fh_core);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_STACK });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Feralheart::InForm(actor))
            return false;

        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;

        // Periodic (bleed-tick) procs only count if Bloodletting is talented.
        SpellInfo const* s = eventInfo.GetSpellInfo();
        bool isPeriodic = s && s->HasAura(SPELL_AURA_PERIODIC_DAMAGE);
        if (isPeriodic)
        {
            Player* p = actor->ToPlayer();
            if (!p || Feralheart::TalentRank(p, FH_SPELL_BLOODLETTING_R1, 3) == 0)
                return false;
            // Throttle DoT-built stacks to at most one per second.
            if (!sFeralheartMgr->CanBleedBuild(p->GetGUID(), getMSTime()))
                return false;
        }
        return true;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        if (Unit* c = GetTarget())
            Feralheart::AddBloodscent(c, 1);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_fh_core::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_fh_core::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Bloodscent stack aura (221004) — when it reaches max stacks,
//     apply a glow marker; when it drops below max or is consumed,
//     clear the marker and the empower flag.
// ============================================================
class spell_fh_stack : public AuraScript
{
    PrepareAuraScript(spell_fh_stack);

    void OnStackChange(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        uint8 cap = Feralheart::BloodscentCap(owner);
        if (GetStackAmount() >= cap)
        {
            if (!owner->HasAura(FH_SPELL_EMPOWER_MARKER))
                owner->CastSpell(owner, FH_SPELL_EMPOWER_MARKER, true);
            sFeralheartMgr->SetEmpowered(owner->GetGUID(), true);
        }
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        owner->RemoveAurasDueToSpell(FH_SPELL_EMPOWER_MARKER);
        sFeralheartMgr->SetEmpowered(owner->GetGUID(), false);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_fh_stack::OnStackChange, EFFECT_0,
            SPELL_AURA_MOD_DAMAGE_PERCENT_DONE, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_fh_stack::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_DAMAGE_PERCENT_DONE, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  4. Savage Rake (221002) — active #1.  DBC deals an instant
//     hit; this script applies the stacking Rake bleed (221070),
//     scaled by Sharp Claws (T1) and grants a Bloodscent stack.
//     Tear Wounds (T2): a crit also seeds a Rip bleed (221071).
// ============================================================
class spell_fh_rake : public SpellScript
{
    PrepareSpellScript(spell_fh_rake);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_RAKE_BLEED, FH_SPELL_RIP_BLEED });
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

        // Sharp Claws (T1): +2% bleed damage per rank (max 10%).
        int32 bleedPct = Feralheart::TalentRank(
            player, FH_SPELL_SHARP_CLAWS_R1, 5) * 2;

        // Base Rake bleed tick = 18% AP, +Sharp Claws %.
        int32 tick = static_cast<int32>(
            player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.18f);
        tick += CalculatePct(tick, bleedPct);

        int32 bp0 = tick;
        player->CastCustomSpell(target, FH_SPELL_RAKE_BLEED,
            &bp0, nullptr, nullptr, true);

        // Tear Wounds (T2): Rake has a 33/66/100% chance (by rank) to also
        // seed a heavier Rip bleed on the target.
        if (uint8 twRank = Feralheart::TalentRank(player, FH_SPELL_TEAR_WOUNDS_R1, 3))
        {
            if (roll_chance_i(twRank * 33))
            {
                int32 ripTick = static_cast<int32>(
                    player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.24f);
                ripTick += CalculatePct(ripTick, bleedPct);
                int32 rbp = ripTick;
                player->CastCustomSpell(target, FH_SPELL_RIP_BLEED,
                    &rbp, nullptr, nullptr, true);
            }
        }

        // Building a bleed grants a Bloodscent stack.
        Feralheart::AddBloodscent(player, 1);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_fh_rake::HandleHit, EFFECT_0,
            SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  5. Feral Pounce (221005) — active #2.  DBC drives the leap
//     (CHARGE).  This script applies the opener stun (221072) and,
//     if cast from stealth with Ravage (T6), primes the next Bite.
// ============================================================
class spell_fh_pounce : public SpellScript
{
    PrepareSpellScript(spell_fh_pounce);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_POUNCE_STUN });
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

        bool fromStealth = player->HasStealthAura();

        // Opener stun (longer when opening from stealth).
        player->CastSpell(target, FH_SPELL_POUNCE_STUN, true);

        // Pouncing from stealth primes an empowered next Ferocious Bite.
        if (fromStealth)
            sFeralheartMgr->SetRavagePrimed(player->GetGUID(), true);

        // Pouncing into melee builds a Bloodscent stack.
        Feralheart::AddBloodscent(player, 1);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_fh_pounce::HandleHit, EFFECT_0,
            SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  6. Ferocious Bite (221006) — active #3, the finisher.  Damage
//     scales with current Bloodscent stacks (consumed on hit).
//     Empowered (cap reached, or Ravage-primed) → +50% and refresh
//     all bleeds.  Rending Bite (T4) adds bonus per stack consumed.
// ============================================================
class spell_fh_ferocious_bite : public SpellScript
{
    PrepareSpellScript(spell_fh_ferocious_bite);

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        ObjectGuid guid = player->GetGUID();
        uint8 stacks = Feralheart::BloodscentStacks(player);

        bool empowered = sFeralheartMgr->IsEmpowered(guid) ||
                         sFeralheartMgr->IsRavagePrimed(guid);

        // Base finisher bonus: +15% per Bloodscent stack consumed.
        int32 dmg = GetHitDamage();
        int32 bonusPct = stacks * 15;

        // Rending Bite (T4): +2% per stack per rank (max +10% per stack).
        if (uint8 rbRank = Feralheart::TalentRank(player, FH_SPELL_RENDING_BITE_R1, 5))
            bonusPct += stacks * (rbRank * 2);

        if (bonusPct > 0)
            dmg += CalculatePct(dmg, bonusPct);

        if (empowered)
            dmg = static_cast<int32>(dmg * 1.5f);

        SetHitDamage(dmg);

        // Empowered bite refreshes our active bleeds on the target.
        if (empowered)
        {
            if (Aura* rake = target->GetAura(FH_SPELL_RAKE_BLEED, guid))
                rake->RefreshDuration();
            if (Aura* rip = target->GetAura(FH_SPELL_RIP_BLEED, guid))
                rip->RefreshDuration();
            if (Aura* thr = target->GetAura(FH_SPELL_THRASH_BLEED, guid))
                thr->RefreshDuration();
        }

        // Consume all stacks and clear the Ravage prime.
        Feralheart::ConsumeBloodscent(player);
        sFeralheartMgr->SetRavagePrimed(guid, false);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_fh_ferocious_bite::HandleHit, EFFECT_0,
            SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  7. Primal Fury (221007) — active #4, ferocity cooldown.  Grants
//     the Primal Fury haste+crit buff (221073) and immediately fills
//     Bloodscent.  Frenzied Regeneration (T6) adds a self-heal helper
//     (221079) over the duration.
// ============================================================
class spell_fh_primal_fury : public SpellScript
{
    PrepareSpellScript(spell_fh_primal_fury);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_FURY_BUFF, FH_SPELL_REGEN_HEAL });
    }

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // Core ferocity buff (haste + crit) for the duration.
        player->CastSpell(player, FH_SPELL_FURY_BUFF, true);

        // Immediately fill Bloodscent — Primal Fury is a burst enabler.
        Feralheart::AddBloodscent(player, Feralheart::BloodscentCap(player));

        // Frenzied Regeneration (T6): periodic self-heal helper for the duration.
        if (Feralheart::TalentRank(player, FH_SPELL_FRENZIED_REGEN_R1, 3))
            player->CastSpell(player, FH_SPELL_REGEN_HEAL, true);
    }

    void Register() override
    {
        AfterCast += SpellCastFn(spell_fh_primal_fury::HandleCast);
    }
};

// ============================================================
//  8. Apex Predator (221009) — capstone (tier 7).  A 6s pursuit:
//     periodic empowered strikes on the locked target, each builds
//     Bloodscent and leeches.  Consumes Bloodscent on apply for an
//     up-front burst.  Apex Mastery (T6) scales CD/effect via DBC
//     modifiers; the +effect is read here through the buff stacks.
// ============================================================
class spell_fh_apex_predator : public AuraScript
{
    PrepareAuraScript(spell_fh_apex_predator);

    bool _empowered = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_APEX_STRIKE });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;
        ObjectGuid guid = player->GetGUID();

        // Lock the current target for the pursuit.
        if (Unit* sel = player->GetSelectedUnit())
            sFeralheartMgr->SetApexTarget(guid, sel->GetGUID());

        // Up-front empower if Bloodscent is at/over a meaningful threshold.
        _empowered = Feralheart::BloodscentStacks(player) >= 3;
        Feralheart::ConsumeBloodscent(player);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            sFeralheartMgr->SetApexTarget(owner->GetGUID(), ObjectGuid::Empty);
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        ObjectGuid tguid = sFeralheartMgr->GetApexTarget(player->GetGUID());
        Unit* target = tguid ? ObjectAccessor::GetUnit(*player, tguid)
                             : player->GetVictim();
        if (!target || !target->IsAlive())
            return;

        // Strike: 35% AP + weapon-average physical.
        float weaponAvg =
            (player->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             player->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        int32 dmg = static_cast<int32>(
            player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.35f + weaponAvg);

        // Empowered pursuit: +50% per the snapshot taken on apply.
        if (_empowered)
            dmg = static_cast<int32>(dmg * 1.5f);

        // Apex Mastery (T6): +20% damage per rank (max +60%).
        if (uint8 amRank = Feralheart::TalentRank(player, FH_SPELL_APEX_MASTERY_R1, 3))
            dmg += CalculatePct(dmg, amRank * 20);

        int32 bp0 = dmg;
        player->CastCustomSpell(target, FH_SPELL_APEX_STRIKE,
            &bp0, nullptr, nullptr, true);

        // Leech 15% of the strike back as healing.
        if (int32 heal = CalculatePct(dmg, 15))
            player->CastCustomSpell(player, FH_SPELL_SWIFT_HEAL,
                &heal, nullptr, nullptr, true);

        // Each strike builds Bloodscent (fuels post-capstone finishers).
        Feralheart::AddBloodscent(player, 1);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_fh_apex_predator::OnApply, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_fh_apex_predator::OnRemove, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_fh_apex_predator::HandleTick, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — Apex Predator target re-lock on kill, plus full
//  FeralheartMgr state cleanup on logout / death.
// ============================================================
class Feralheart_PlayerScript : public PlayerScript
{
public:
    Feralheart_PlayerScript() : PlayerScript("Feralheart_PlayerScript") { }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sFeralheartMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sFeralheartMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerCreatureKill(Player* killer, Creature* victim) override
    {
        // Apex Predator: killing the locked target re-locks onto a new victim.
        if (!killer || !victim)
            return;
        if (!killer->HasAura(FH_SPELL_CAPSTONE))
            return;
        if (Unit* next = killer->GetVictim())
            sFeralheartMgr->SetApexTarget(killer->GetGUID(), next->GetGUID());
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_feralheart_core()
{
    RegisterSpellScript(spell_fh_form);
    RegisterSpellScript(spell_fh_core);
    RegisterSpellScript(spell_fh_stack);
    RegisterSpellScript(spell_fh_rake);
    RegisterSpellScript(spell_fh_pounce);
    RegisterSpellScript(spell_fh_ferocious_bite);
    RegisterSpellScript(spell_fh_primal_fury);
    RegisterSpellScript(spell_fh_apex_predator);
    new Feralheart_PlayerScript();
}
