/*
 * CoffingQuest — mod-ursoc
 * Core mechanic scripts for the "Ursoc's Fury" 4th talent tree.
 *
 * 7 scripts:
 *   1. spell_ur_form            — Claws of Ursoc form (cleanup hook)
 *   2. spell_ur_core            — Primal Rage core passive (stack builder)
 *   3. spell_ur_stack           — Primal Rage stacking aura (5-stack empower flag)
 *   4. spell_ur_savage_maul     — active 1 (empowered: x2 + Thrash cleave)
 *   5. spell_ur_thunderclap     — active 2 (empowered: Rend bleed on all)
 *   6. spell_ur_guardians_wrath — active 3 (retaliation channel + self-heal)
 *   7. spell_ur_pulverize       — active 4 (consume bleeds → crit buff + burst)
 *
 *   + Ursoc_PlayerScript        — stack-on-taken-hit + state cleanup
 */

#include "Ursoc.h"

// ============================================================
//  1. Claws of Ursoc (222001) — Shapeshift into the Ursoc bear.
//     On removal (form cancelled) clear Primal Rage stacks and
//     all per-player state.
// ============================================================
class spell_ur_form : public AuraScript
{
    PrepareAuraScript(spell_ur_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(UR_SPELL_STACK);
        target->RemoveAurasDueToSpell(UR_SPELL_RAGE_DR);

        if (Player* p = target->ToPlayer())
            sUrsocMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_ur_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Primal Rage (222003 / talent rank 222150) — core passive.
//     Procs on melee damage you DEAL while in Ursoc Form and adds
//     a Primal Rage stack.  (Damage you TAKE is handled in the
//     PlayerScript / Reactive path; DBC ProcFlags on this passive
//     = PROC_FLAG_DONE_MELEE_AUTO_ATTACK | PROC_FLAG_DONE_SPELL_MELEE_DMG_CLASS.)
//
//     Vicious Cycle talent: small chance to add a SECOND stack.
// ============================================================
class spell_ur_core : public AuraScript
{
    PrepareAuraScript(spell_ur_core);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_STACK });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        Unit* caster = GetTarget();
        if (!caster || !Ursoc::InForm(caster))
            return;

        caster->CastSpell(caster, UR_SPELL_STACK, true);

        // Vicious Cycle (222190-222192): 8/16/24% chance for a bonus stack.
        if (uint8 rank = Ursoc::GetRank(caster, UR_VICIOUS_BASE, 3))
            if (roll_chance_i(rank * 8))
                caster->CastSpell(caster, UR_SPELL_STACK, true);
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ur_core::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Primal Rage stack (222004) — the stacking helper aura
//     (DBC: max 5 stacks, ~12s, MOD_DAMAGE_PERCENT_DONE +1%/stack
//     so it visibly rewards stacking).  No extra C++ behaviour is
//     needed beyond presence, but we keep a script so the aura is
//     validated and future tuning has a home.
// ============================================================
class spell_ur_stack : public AuraScript
{
    PrepareAuraScript(spell_ur_stack);
    void Register() override { /* presence-only stacking aura */ }
};

// ============================================================
//  4. Savage Maul (222002) — active 1.  Heavy single-target weapon
//     strike.  DBC drives 220% normalized weapon damage on EFFECT_0.
//     Empowered (5 Primal Rage stacks): double the hit AND apply a
//     Thrash bleed that splashes to nearby enemies (cleave).
//     Gore talent: consume a Gore buff for bonus damage.
// ============================================================
class spell_ur_savage_maul : public SpellScript
{
    PrepareSpellScript(spell_ur_savage_maul);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_CLEAVE, UR_SPELL_THRASH_DOT });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Gore (222210-222213): consume the proc buff for +6%/rank damage.
        if (Aura* gore = caster->GetAura(UR_SPELL_GORE_BUFF))
        {
            int32 pct = gore->GetStackAmount() * 6;   // bp set from rank on apply
            SetHitDamage(GetHitDamage() + CalculatePct(GetHitDamage(), pct));
            caster->RemoveAurasDueToSpell(UR_SPELL_GORE_BUFF);
        }

        // Empowered finisher: only the primary target triggers it.
        if (target == GetExplTargetUnit() && Ursoc::ConsumeMax(caster))
        {
            SetHitDamage(GetHitDamage() * 2);

            // Thrash bleed on the primary + splash to up to 4 neighbours.
            caster->CastSpell(target, UR_SPELL_THRASH_DOT, true);

            std::list<Unit*> nearby;
            Acore::AnyUnfriendlyUnitInObjectRangeCheck check(target, caster, 8.0f);
            Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
                searcher(target, nearby, check);
            Cell::VisitObjects(target, searcher, 8.0f);

            int hit = 0;
            for (Unit* t : nearby)
            {
                if (t == target || !t->IsAlive())
                    continue;
                caster->CastSpell(t, UR_SPELL_CLEAVE, true);
                caster->CastSpell(t, UR_SPELL_THRASH_DOT, true);
                if (++hit >= 4)
                    break;
            }
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ur_savage_maul::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  5. Thunderclap Roar (222005) — active 2.  Frontal AoE physical
//     burst (DBC: SCHOOL_DAMAGE on EFFECT_0, 8yd cone) plus an
//     attack-speed slow (DBC aura on EFFECT_1).  We add:
//       * Aggravate talent — +5%/rank damage on the burst.
//       * Empowered (5 stacks) — apply a Rend bleed to every target hit.
// ============================================================
class spell_ur_thunderclap : public SpellScript
{
    PrepareSpellScript(spell_ur_thunderclap);

    bool _empowered = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_REND_DOT });
    }

    void HandleCast()
    {
        // Snapshot + consume the empower window once, at cast time, so
        // every target in the AoE is treated consistently.
        _empowered = Ursoc::ConsumeMax(GetCaster());
    }

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Aggravate (222130-222132): +5/10/15% Thunderclap damage.
        if (uint8 rank = Ursoc::GetRank(caster, UR_AGGRAVATE_BASE, 3))
            SetHitDamage(GetHitDamage() + CalculatePct(GetHitDamage(), rank * 5));

        if (_empowered)
            caster->CastSpell(target, UR_SPELL_REND_DOT, true);
    }

    void Register() override
    {
        OnCast    += SpellCastFn(spell_ur_thunderclap::HandleCast);
        OnEffectHitTarget += SpellEffectFn(
            spell_ur_thunderclap::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  6. Guardian's Wrath (222006) — active 3.  A 4s channel (DBC:
//     PERIODIC_DUMMY on EFFECT_0, 1s amplitude).  Each tick strikes
//     your current victim for weapon + AP physical and heals you for
//     a fraction of the damage.  Empowered (5 stacks) ticks +50% and
//     each tick also refunds a Primal Rage stack (sustain engine).
//     Bloodthirsty talent adds extra self-healing per tick.
// ============================================================
class spell_ur_guardians_wrath : public AuraScript
{
    PrepareAuraScript(spell_ur_guardians_wrath);

    bool _empowered = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_RETALIATE, UR_SPELL_BLOODTHIRST_HEAL });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        _empowered = Ursoc::ConsumeMax(GetTarget());
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* victim = caster->GetVictim();
        if (!victim || !victim->IsAlive())
            return;

        float ap = caster->GetTotalAttackPowerValue(BASE_ATTACK);
        int32 dmg = int32(Ursoc::WeaponAvg(caster) + ap * 0.20f);
        if (_empowered)
            dmg = int32(dmg * 1.5f);

        // Deal physical via the shared retaliation helper (so school /
        // crit handling is consistent with Reactive Strikes & capstone).
        caster->CastCustomSpell(victim, UR_SPELL_RETALIATE, &dmg, nullptr, nullptr, true);

        // Base self-heal: 15% of the damage dealt.
        int32 heal = CalculatePct(dmg, 15);

        // Bloodthirsty (222220-222222): +6%/rank of damage as extra heal.
        if (uint8 rank = Ursoc::GetRank(caster, UR_BLOODTHIRSTY_BASE, 3))
            heal += CalculatePct(dmg, rank * 6);

        if (heal > 0)
            caster->CastCustomSpell(caster, UR_SPELL_BLOODTHIRST_HEAL,
                &heal, nullptr, nullptr, true);

        if (_empowered)
            Ursoc::AddRage(caster);
    }

    void Register() override
    {
        OnEffectApply += AuraEffectApplyFn(
            spell_ur_guardians_wrath::OnApply,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ur_guardians_wrath::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  7. Pulverize (222007) — active 4.  Consumes the Thrash/Rend
//     bleeds on the target: DBC drives a base 180% weapon strike on
//     EFFECT_0; here we add ~20% bonus per bleed consumed and grant a
//     stacking crit buff (Pulverize) — one stack per bleed consumed.
//     Empowered (5 stacks): the bleeds are NOT consumed (refreshed at
//     full) and the crit buff is doubled.
// ============================================================
class spell_ur_pulverize : public SpellScript
{
    PrepareSpellScript(spell_ur_pulverize);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_PULVERIZE_BUFF,
                                   UR_SPELL_THRASH_DOT, UR_SPELL_REND_DOT });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Count the Ursoc bleeds present (cast by this player).
        uint8 bleeds = 0;
        if (target->GetAura(UR_SPELL_THRASH_DOT, caster->GetGUID())) ++bleeds;
        if (target->GetAura(UR_SPELL_REND_DOT,   caster->GetGUID())) ++bleeds;

        bool empowered = Ursoc::ConsumeMax(caster);

        if (bleeds)
        {
            // +20% damage per consumed bleed.
            SetHitDamage(GetHitDamage() + CalculatePct(GetHitDamage(), bleeds * 20));

            if (!empowered)
            {
                // Normal: the bleeds are consumed.
                target->RemoveAura(UR_SPELL_THRASH_DOT, caster->GetGUID());
                target->RemoveAura(UR_SPELL_REND_DOT,   caster->GetGUID());
            }
            // Empowered: leave the bleeds ticking (effectively refreshed).

            // Crit buff: 1 stack per bleed (doubled when empowered).
            uint8 stacks = empowered ? uint8(bleeds * 2) : bleeds;
            caster->CastSpell(caster, UR_SPELL_PULVERIZE_BUFF, true);
            if (Aura* buff = caster->GetAura(UR_SPELL_PULVERIZE_BUFF))
            {
                buff->SetStackAmount(std::min<uint8>(6, stacks));
                buff->RefreshDuration();
            }
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ur_pulverize::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  PlayerScript — Primal Rage "damage TAKEN" half of the core
//  mechanic, plus full state cleanup.  AzerothCore's PlayerScript
//  does not expose an OnTakeDamage hook, so the taken-damage stack
//  generation is implemented as a proc on the FORM aura itself via
//  spell_ur_form_taken below; this PlayerScript handles lifecycle.
// ============================================================
class Ursoc_PlayerScript : public PlayerScript
{
public:
    Ursoc_PlayerScript() : PlayerScript("Ursoc_PlayerScript") { }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sUrsocMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sUrsocMgr->CleanupPlayer(player->GetGUID());
    }
};

// ============================================================
//  spell_ur_form_taken (222001 — second script on the form aura)
//  Builds a Primal Rage stack when you TAKE melee/spell damage while
//  in Ursoc Form.  DBC: add PROC_FLAG_TAKEN_DAMAGE to the form aura
//  and a SPELL_AURA_DUMMY EFFECT_1 so this proc handler binds there.
//  (Two AuraScripts on one spell_id is supported — see windsaber's
//  elemental_convergence split.)
// ============================================================
class spell_ur_form_taken : public AuraScript
{
    PrepareAuraScript(spell_ur_form_taken);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_STACK });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* victim = eventInfo.GetActionTarget();   // the one taking the hit
        DamageInfo* d = eventInfo.GetDamageInfo();
        return victim && Ursoc::InForm(victim) && d && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        if (Unit* victim = GetTarget())
            victim->CastSpell(victim, UR_SPELL_STACK, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ur_form_taken::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ur_form_taken::HandleProc, EFFECT_1, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_ursoc_core()
{
    RegisterSpellScript(spell_ur_form);
    RegisterSpellScript(spell_ur_form_taken);
    RegisterSpellScript(spell_ur_core);
    RegisterSpellScript(spell_ur_stack);
    RegisterSpellScript(spell_ur_savage_maul);
    RegisterSpellScript(spell_ur_thunderclap);
    RegisterSpellScript(spell_ur_guardians_wrath);
    RegisterSpellScript(spell_ur_pulverize);
    new Ursoc_PlayerScript();
}
