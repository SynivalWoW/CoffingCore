/*
 * CoffingQuest — mod-ursoc
 * Capstone / passive support scripts for the "Ursoc's Fury" tree.
 *
 * 14 registered scripts.  Each implements logic too complex for a
 * pure DBC aura effect.  Flat passives (Thick Hide armor%, Bloodletting,
 * Furious Regeneration, Rend and Tear, the Mastery CD/effect modifier)
 * are pure DBC and carry only a marker script so the rank ids validate
 * and have a tuning home.
 *
 *   1.  spell_ur_thick_hide        — marker (DBC armor% per rank)
 *   2.  spell_ur_bloodletting      — marker (DBC bleed-damage% per rank)
 *   3.  spell_ur_furious_regen     — marker (DBC +max-health% per rank)
 *   4.  spell_ur_iron_fur          — proc: absorb shield on taking a hit
 *   5.  spell_ur_iron_fur_absorb   — the absorb aura (222073)
 *   6.  spell_ur_reactive_strikes  — proc: retaliate on dodge/parry/block
 *   7.  spell_ur_rend_and_tear     — marker (DBC: +bleed crit/damage)
 *   8.  spell_ur_gore              — proc: grant next-Maul Gore buff
 *   9.  spell_ur_gore_buff         — the Gore marker buff (222076)
 *   10. spell_ur_bloodthirsty      — marker (logic in Guardian's Wrath)
 *   11. spell_ur_endurance         — gated -dmg-taken% (form-gated)
 *   12. spell_ur_mastery           — marker (DBC CD/effect modifier)
 *   13. spell_ur_rage_of_ursoc     — CAPSTONE retaliation engine
 *   14. spell_ur_rage_retaliate    — the shared retaliation strike (222075)
 */

#include "Ursoc.h"

// ============================================================
//  1. Thick Hide (222100-222104) — passive +3% armor per rank
//     (15% at R5).  Pure DBC (MOD_RESISTANCE_PCT, school NORMAL);
//     marker keeps the rank ids validated.
// ============================================================
class spell_ur_thick_hide : public AuraScript
{
    PrepareAuraScript(spell_ur_thick_hide);
    void Register() override { /* DBC-driven passive; marker only */ }
};

// ============================================================
//  2. Bloodletting (222110-222113) — passive +6% bleed damage per
//     rank (24% at R4).  Pure DBC marker.
// ============================================================
class spell_ur_bloodletting : public AuraScript
{
    PrepareAuraScript(spell_ur_bloodletting);
    void Register() override { /* DBC-driven passive; marker only */ }
};

// ============================================================
//  2b. Furious Regeneration (222150-222151) — passive +6% maximum
//      health per rank (12% at R2).  Pure DBC marker
//      (MOD_INCREASE_HEALTH_PERCENT = 133).
// ============================================================
class spell_ur_furious_regen : public AuraScript
{
    PrepareAuraScript(spell_ur_furious_regen);
    void Register() override { /* DBC-driven passive; marker only */ }
};

// ============================================================
//  3. Iron Fur (222140-222142) — taking damage in Ursoc Form has a
//     15/30/45% chance to wrap you in an armor-of-rage absorb shield
//     (= 8% AP) for 8s.  8s ICD via UrsocMgr.
//     DBC ProcFlags on the rank spell = PROC_FLAG_TAKEN_DAMAGE.
// ============================================================
class spell_ur_iron_fur : public AuraScript
{
    PrepareAuraScript(spell_ur_iron_fur);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_THICK_HIDE_ABS });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActionTarget();
        return actor && Ursoc::InForm(actor)
               && eventInfo.GetDamageInfo()
               && eventInfo.GetDamageInfo()->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* target = GetTarget();
        if (!target)
            return;
        Player* player = target->ToPlayer();
        if (!player)
            return;

        int32 chance = aurEff->GetAmount() * 15;     // R1=15, R2=30, R3=45
        if (!roll_chance_i(chance))
            return;

        uint32 now = getMSTime();
        if (!sUrsocMgr->CanIronFur(player->GetGUID(), now))
            return;

        int32 shield = int32(player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.08f);
        int32 bp0 = shield;
        player->CastCustomSpell(player, UR_SPELL_THICK_HIDE_ABS,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ur_iron_fur::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ur_iron_fur::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  4. Iron Fur absorb (222073) — SCHOOL_ABSORB shield.  bp0 (set by
//     the caller from AP) is the absorb amount; clamp non-negative.
// ============================================================
class spell_ur_iron_fur_absorb : public AuraScript
{
    PrepareAuraScript(spell_ur_iron_fur_absorb);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = std::abs(aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_ur_iron_fur_absorb::CalcAmount,
            EFFECT_0, SPELL_AURA_SCHOOL_ABSORB);
    }
};

// ============================================================
//  5. Reactive Strikes (222160-222162) — when you avoid an attack
//     (dodge / parry / block) in Ursoc Form, lash back for physical
//     equal to 20/35/50% of weapon damage.  1.5s ICD via UrsocMgr.
//     DBC ProcFlags on the rank spell =
//       PROC_FLAG_TAKEN_MELEE_AUTO_ATTACK | PROC_FLAG_TAKEN_SPELL_MELEE_DMG_CLASS,
//     ProcFlagsEx = PROC_EX_DODGE | PROC_EX_PARRY | PROC_EX_BLOCK.
// ============================================================
class spell_ur_reactive_strikes : public AuraScript
{
    PrepareAuraScript(spell_ur_reactive_strikes);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_RETALIATE });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActionTarget();   // us (the avoider)
        return actor && Ursoc::InForm(actor) && eventInfo.GetProcTarget();
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* attacker = eventInfo.GetProcTarget();  // whoever hit us
        if (!caster || !attacker || !attacker->IsAlive())
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        uint32 now = getMSTime();
        if (!sUrsocMgr->CanRetaliate(player->GetGUID(), now))
            return;

        // aurEff->GetAmount() is the rank (1/2/3); map to 20/35/50% weapon.
        int32 pct;
        switch (aurEff->GetAmount())
        {
            case 1:  pct = 20; break;
            case 2:  pct = 35; break;
            default: pct = 50; break;
        }

        int32 dmg = int32(Ursoc::WeaponAvg(player) * (pct / 100.0f));
        if (dmg < 1)
            dmg = 1;
        player->CastCustomSpell(attacker, UR_SPELL_RETALIATE,
            &dmg, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ur_reactive_strikes::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ur_reactive_strikes::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  6. Rend and Tear (222180-222182) — +10/20/30% damage to bleeding
//     targets and +5/10/15% bleed crit.  Both halves are pure DBC
//     (MOD_DAMAGE_DONE_VERSUS / MOD_INCREASES_SPELL_CRIT...); marker.
// ============================================================
class spell_ur_rend_and_tear : public AuraScript
{
    PrepareAuraScript(spell_ur_rend_and_tear);
    void Register() override { /* DBC-driven passive; marker only */ }
};

// ============================================================
//  7. Gore (222210-222213) — your melee hits in Ursoc Form have a
//     15% chance to make your NEXT Savage Maul deal +6% per rank.
//     We store the rank in the Gore buff's stack amount so the Maul
//     consumer can read it.  DBC ProcFlags on the rank spell =
//     PROC_FLAG_DONE_MELEE_AUTO_ATTACK.
// ============================================================
class spell_ur_gore : public AuraScript
{
    PrepareAuraScript(spell_ur_gore);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_GORE_BUFF });
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster || !Ursoc::InForm(caster))
            return;
        if (!roll_chance_i(15))
            return;

        uint8 rank = uint8(aurEff->GetAmount());     // 1..4
        if (rank < 1)
            rank = 1;

        caster->CastSpell(caster, UR_SPELL_GORE_BUFF, true);
        if (Aura* buff = caster->GetAura(UR_SPELL_GORE_BUFF))
        {
            buff->SetStackAmount(rank);              // rank → +6%/rank in Maul
            buff->RefreshDuration();
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ur_gore::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  8. Gore buff (222076) — marker buff consumed by Savage Maul.  Its
//     stack count carries the Gore rank.  No behaviour of its own.
// ============================================================
class spell_ur_gore_buff : public AuraScript
{
    PrepareAuraScript(spell_ur_gore_buff);
    void Register() override { /* consumed by spell_ur_savage_maul */ }
};

// ============================================================
//  9. Bloodthirsty (222220-222222) — marker.  The +6%/rank self-heal
//     on Guardian's Wrath ticks is applied inside spell_ur_guardians_wrath
//     (it queries this talent's rank).  Marker validates the ids.
// ============================================================
class spell_ur_bloodthirsty : public AuraScript
{
    PrepareAuraScript(spell_ur_bloodthirsty);
    void Register() override { /* logic lives in Guardian's Wrath */ }
};

// ============================================================
//  10. Ursoc's Endurance (222240-222244) — -2% damage taken per rank
//      (10% at R5) while in Ursoc Form.  DBC carries
//      MOD_DAMAGE_PERCENT_TAKEN; we negate it out of form so it never
//      applies in caster/cat/travel forms.
// ============================================================
class spell_ur_endurance : public AuraScript
{
    PrepareAuraScript(spell_ur_endurance);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (owner && Ursoc::InForm(owner))
            amount = aurEff->GetAmount();   // e.g. -2/-4/-6/-8/-10
        else
            amount = 0;
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_ur_endurance::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  11. Mastery: Primal Fury (222250-222252) — the locked T6 Capstone
//      Mastery.  -10% CD per rank (30% max) and +20% effect per rank
//      (60% max) on Rage of Ursoc.  Wired via DBC on each rank with
//      two SPELL_AURA_ADD_PCT_MODIFIER effects (EFFECT_0 MiscValue
//      SPELLMOD_COOLDOWN=10, EFFECT_1 MiscValue SPELLMOD_EFFECT1=12),
//      EffectSpellClassMask matched to Rage of Ursoc.  Marker here.
// ============================================================
class spell_ur_mastery : public AuraScript
{
    PrepareAuraScript(spell_ur_mastery);
    void Register() override { /* DBC-driven modifier; marker only */ }
};

// ============================================================
//  12. Rage of Ursoc (222009 / talent 222260) — CAPSTONE.
//      A 10s avatar of Ursoc (DBC: PERIODIC_DUMMY EFFECT_0, 1s ticks).
//      While active you gain a damage-taken reduction (222078) and
//      every second you SLAM your victim for big weapon+AP physical,
//      healing for 10% of it.  Empowered (cast at 5 Primal Rage
//      stacks): ticks are +50% and also refund a Primal Rage stack.
//      Mastery: Primal Fury scales the per-tick damage via the DBC
//      effect-% modifier; nothing extra needed here for that.
// ============================================================
class spell_ur_rage_of_ursoc : public AuraScript
{
    PrepareAuraScript(spell_ur_rage_of_ursoc);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ UR_SPELL_RETALIATE, UR_SPELL_RAGE_DR,
                                   UR_SPELL_BLOODTHIRST_HEAL });
    }

    void OnApply(AuraEffect const* aurEff, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;

        bool emp = Ursoc::ConsumeMax(owner);
        if (Player* p = owner->ToPlayer())
            sUrsocMgr->SetRageEmpowered(p->GetGUID(), emp);

        // Defensive aura for the duration: -15% (or -25% empowered) taken.
        int32 dr = emp ? -25 : -15;
        owner->CastCustomSpell(owner, UR_SPELL_RAGE_DR, &dr, nullptr, nullptr, true);

        // aurEff->GetAmount() is the per-tick AP coefficient *100 (DBC
        // BasePoints, e.g. 50 == 0.50 AP).  Stored for the tick handler.
        _apCoeffPct = aurEff->GetAmount() > 0 ? aurEff->GetAmount() : 50;
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        owner->RemoveAurasDueToSpell(UR_SPELL_RAGE_DR);
        if (Player* p = owner->ToPlayer())
            sUrsocMgr->SetRageEmpowered(p->GetGUID(), false);
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* victim = caster->GetVictim();
        if (!victim || !victim->IsAlive())
            return;

        bool emp = false;
        if (Player* p = caster->ToPlayer())
            emp = sUrsocMgr->IsRageEmpowered(p->GetGUID());

        float ap = caster->GetTotalAttackPowerValue(BASE_ATTACK);
        int32 dmg = int32(Ursoc::WeaponAvg(caster) + ap * (_apCoeffPct / 100.0f));
        if (emp)
            dmg = int32(dmg * 1.5f);

        caster->CastCustomSpell(victim, UR_SPELL_RETALIATE, &dmg, nullptr, nullptr, true);

        if (int32 heal = CalculatePct(dmg, 10))
            caster->CastCustomSpell(caster, UR_SPELL_BLOODTHIRST_HEAL,
                &heal, nullptr, nullptr, true);

        if (emp)
            Ursoc::AddRage(caster);
    }

    void Register() override
    {
        OnEffectApply += AuraEffectApplyFn(
            spell_ur_rage_of_ursoc::OnApply,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_ur_rage_of_ursoc::OnRemove,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ur_rage_of_ursoc::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }

private:
    int32 _apCoeffPct = 50;
};

// ============================================================
//  13. Retaliation strike (222075) — the shared physical hit used by
//      Reactive Strikes, Guardian's Wrath and Rage of Ursoc.  bp0 is
//      the damage (SCHOOL_DAMAGE EFFECT_0, school NORMAL); clamp it so
//      a stray negative can never heal the target.
// ============================================================
class spell_ur_rage_retaliate : public SpellScript
{
    PrepareSpellScript(spell_ur_rage_retaliate);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        if (GetHitDamage() < 0)
            SetHitDamage(0);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ur_rage_retaliate::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_ursoc_capstones()
{
    RegisterSpellScript(spell_ur_thick_hide);
    RegisterSpellScript(spell_ur_bloodletting);
    RegisterSpellScript(spell_ur_furious_regen);
    RegisterSpellScript(spell_ur_iron_fur);
    RegisterSpellScript(spell_ur_iron_fur_absorb);
    RegisterSpellScript(spell_ur_reactive_strikes);
    RegisterSpellScript(spell_ur_rend_and_tear);
    RegisterSpellScript(spell_ur_gore);
    RegisterSpellScript(spell_ur_gore_buff);
    RegisterSpellScript(spell_ur_bloodthirsty);
    RegisterSpellScript(spell_ur_endurance);
    RegisterSpellScript(spell_ur_mastery);
    RegisterSpellScript(spell_ur_rage_of_ursoc);
    RegisterSpellScript(spell_ur_rage_retaliate);
}
