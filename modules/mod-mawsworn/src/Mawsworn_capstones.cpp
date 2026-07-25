/*
 * CoffingQuest — mod-mawsworn
 * Talent / passive / Mastery / capstone support scripts for the
 * Mawsworn (DK Jailer) tree.  Each implements logic too complex for
 * pure DBC aura effects.  Multi-rank passives bind every rank to one
 * shared script that scales from the rank's BasePoints at runtime.
 *
 * Marker auras (Cruel Bindings, Unyielding Grasp, Dominating Will,
 * Chains of Servitude, Dominator's Mastery) are pure-DBC modifiers;
 * their script is a registered no-op so the spell_script_names row is
 * valid and the talent shows it is "scripted/handled".
 */

#include "Mawsworn.h"

// ============================================================
//  1. Runic Siphon DoT (225072) — shadow DoT applied by Soulrend.
//     Each tick returns runic power to the caster (10 per tick).
//     BasePoints (per-tick damage) is supplied by the caster.
// ============================================================
class spell_mw_runic_siphon_dot : public AuraScript
{
    PrepareAuraScript(spell_mw_runic_siphon_dot);

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* p = caster->ToPlayer();
        if (!p)
            return;
        // Return 10 runic power per tick (Jailer keeps its resource).
        p->ModifyPower(POWER_RUNIC_POWER, 100); // stored *10 internally
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_mw_runic_siphon_dot::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DAMAGE);
    }
};

// ============================================================
//  2. Runic Siphon talent (225141-225143) — marker.  The DoT it
//     applies (and its runic return) lives in Soulrend + the DoT
//     helper above; this rank aura is read by Soulrend for scaling.
// ============================================================
class spell_mw_runic_siphon : public AuraScript
{
    PrepareAuraScript(spell_mw_runic_siphon);
    void Register() override { /* marker aura — read by Soulrend */ }
};

// ============================================================
//  3. Grave Strength (225111-225113) — melee hits in form heal you
//     for 1/2/3% of damage dealt as a Soul Fragment.
// ============================================================
class spell_mw_grave_strength : public AuraScript
{
    PrepareAuraScript(spell_mw_grave_strength);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_SOUL_FRAGMENT });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Mawsworn::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return;

        int32 pct = aurEff->GetAmount();          // 1/2/3
        int32 amt = CalculatePct(static_cast<int32>(d->GetDamage()), pct);
        if (amt > 0)
        {
            int32 bp0 = amt;
            caster->CastCustomSpell(caster, MW_SPELL_SOUL_FRAGMENT,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_mw_grave_strength::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_mw_grave_strength::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  4. Shadowed Resolve (225131-225133) — -2/4/6% damage taken
//     while in the Jailer form.  DBC's MOD_DAMAGE_PERCENT_TAKEN
//     does the math; we zero it out when not in form.
// ============================================================
class spell_mw_shadowed_resolve : public AuraScript
{
    PrepareAuraScript(spell_mw_shadowed_resolve);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (owner && Mawsworn::InForm(owner))
            amount = aurEff->GetAmount();
        else
            amount = 0;
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_mw_shadowed_resolve::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  5. Cruel Bindings (225101-225103) — marker.  Snaring foes hit
//     by chains is wired via DBC (the chain helper applies the
//     decrease-speed effect on its rank).  No-op script.
// ============================================================
class spell_mw_cruel_bindings : public AuraScript
{
    PrepareAuraScript(spell_mw_cruel_bindings);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  6. Plagued Chains talent (225121-225122) — marker read by
//     Domination Chains to decide whether to spread the disease.
// ============================================================
class spell_mw_plagued_chains : public AuraScript
{
    PrepareAuraScript(spell_mw_plagued_chains);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  7. Plagued Chains disease (225075) — periodic shadow/disease
//     damage applied to chain targets.  Pure DBC ticking; the
//     script just validates and lets the engine handle ticks.
// ============================================================
class spell_mw_plague_chains_dot : public AuraScript
{
    PrepareAuraScript(spell_mw_plague_chains_dot);
    void Register() override { /* DBC PERIODIC_DAMAGE drives ticks */ }
};

// ============================================================
//  8. Tormentor talent (225151-225152) — critical Soulrend Strikes
//     open a short window of +5/10% melee crit (Tormentor buff).
//     Requires DBC ProcFlags allowing spell-melee-damage procs on
//     the rank spell.
// ============================================================
class spell_mw_tormentor : public AuraScript
{
    PrepareAuraScript(spell_mw_tormentor);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_TORMENTOR_BUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        SpellInfo const* s = eventInfo.GetSpellInfo();
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!s || !d)
            return false;
        if (s->Id != MW_SPELL_SOULREND)
            return false;
        return (d->GetHitMask() & PROC_HIT_CRITICAL) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        // 5% per rank (rank stored in BasePoints as 1/2 -> *5).
        int32 critPct = aurEff->GetAmount() * 5;
        int32 bp0 = critPct;
        caster->CastCustomSpell(caster, MW_SPELL_TORMENTOR_BUFF,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_mw_tormentor::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_mw_tormentor::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  9. Tormentor buff (225076) — short +crit window.  BasePoints
//     (crit %) supplied by Soulrend.  DBC MOD_CRIT_PCT applies it.
// ============================================================
class spell_mw_tormentor_buff : public AuraScript
{
    PrepareAuraScript(spell_mw_tormentor_buff);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = aurEff->GetAmount(); // already positive crit % from caster bp0
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_mw_tormentor_buff::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_CRIT_PCT);
    }
};

// ============================================================
//  10. Anguish (225161-225163) — melee hits in form deal bonus
//      shadow damage equal to 4/8/12% AP (15% proc chance).
// ============================================================
class spell_mw_anguish : public AuraScript
{
    PrepareAuraScript(spell_mw_anguish);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        return actor && Mawsworn::InForm(actor);
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        if (!roll_chance_i(15))
            return;

        // 4/8/12% AP per rank (rank stored in BasePoints as 4/8/12)
        int32 pct = aurEff->GetAmount();
        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * (pct / 100.0f));
        if (dmg > 0)
            Unit::DealDamage(caster, target, dmg, nullptr,
                SPELL_DIRECT_DAMAGE, SPELL_SCHOOL_MASK_SHADOW,
                GetSpellInfo(), false);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_mw_anguish::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_mw_anguish::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  11. Unyielding Grasp (225171-225173) — marker.  +1/2/3s root
//      and snare duration on Shadow Shackles / Domination Chains
//      is done via DBC ADD_FLAT_MODIFIER (SPELLMOD_DURATION) on the
//      rank, class-masked to the relevant spells.  No-op script.
// ============================================================
class spell_mw_unyielding_grasp : public AuraScript
{
    PrepareAuraScript(spell_mw_unyielding_grasp);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  12. Dominating Will (225181-225183) — marker.  +3/6/9% damage
//      to shadow abilities, applied via DBC MOD_DAMAGE_PERCENT_DONE
//      with the shadow school mask on each rank.  No-op script.
// ============================================================
class spell_mw_dominating_will : public AuraScript
{
    PrepareAuraScript(spell_mw_dominating_will);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  13. Chains of Servitude (225191-225192) — marker.  -2/4s CD on
//      Domination Chains via DBC ADD_FLAT_MODIFIER (SPELLMOD_COOLDOWN)
//      class-masked to Domination Chains.  No-op script.
// ============================================================
class spell_mw_chains_servitude : public AuraScript
{
    PrepareAuraScript(spell_mw_chains_servitude);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  14. Maw-Forged Plate (225201-225203) — taking damage in form has
//      a 10/20/30% chance to wrap you in shadow plate absorbing
//      8% AP for 8s.  15s ICD via MawswornMgr.
// ============================================================
class spell_mw_mawforged_plate : public AuraScript
{
    PrepareAuraScript(spell_mw_mawforged_plate);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_MAWFORGED_SHIELD });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* victim = eventInfo.GetActionTarget();
        if (!victim || !Mawsworn::InForm(victim))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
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

        int32 chance = aurEff->GetAmount() * 10; // 10/20/30
        if (!roll_chance_i(chance))
            return;

        uint32 now = getMSTime();
        if (!sMawswornMgr->CanMawForged(player->GetGUID(), now))
            return;

        int32 shield = static_cast<int32>(
            player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.08f);
        int32 bp0 = shield;
        player->CastCustomSpell(player, MW_SPELL_MAWFORGED_SHIELD,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_mw_mawforged_plate::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_mw_mawforged_plate::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  15. Maw-Forged shield (225077) — the absorb itself.  BasePoints
//      (absorb amount) supplied by the proc above.
// ============================================================
class spell_mw_mawforged_shield : public AuraScript
{
    PrepareAuraScript(spell_mw_mawforged_shield);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_mw_mawforged_shield::CalcAmount,
            EFFECT_0, SPELL_AURA_SCHOOL_ABSORB);
    }
};

// ============================================================
//  16. Dreadlord's Might (225211-225213) — while in form, gaining a
//      Dominion stack has a chance to grant a stacking shadow-damage
//      buff (Dreadlord's Might helper).  Listens for the stack proc.
// ============================================================
class spell_mw_dreadlord_might : public AuraScript
{
    PrepareAuraScript(spell_mw_dreadlord_might);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_DREADLORD_BUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        return actor && Mawsworn::InForm(actor);
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        // Rank stores the per-rank damage % (1/2/3) as BasePoints.
        int32 perRank = aurEff->GetAmount();
        if (!roll_chance_i(20))
            return;

        int32 bp0 = perRank;
        caster->CastCustomSpell(caster, MW_SPELL_DREADLORD_BUFF,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_mw_dreadlord_might::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_mw_dreadlord_might::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  17. Dreadlord's Might buff (225080) — stacking +damage% buff.
//      BasePoints (per-rank %) supplied by the proc.
// ============================================================
class spell_mw_dreadlord_buff : public AuraScript
{
    PrepareAuraScript(spell_mw_dreadlord_buff);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_mw_dreadlord_buff::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_DONE);
    }
};

// ============================================================
//  18. Shadow Glut (225221-225223) — when Dominion is already at 5
//      stacks, further stack procs convert into a Dreadlord's Might
//      stack instead of being wasted (overflow).  Listens for the
//      stack-builder proc and checks current Dominion stacks.
// ============================================================
class spell_mw_shadow_glut : public AuraScript
{
    PrepareAuraScript(spell_mw_shadow_glut);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_DREADLORD_BUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Mawsworn::InForm(actor))
            return false;
        Aura* a = actor->GetAura(MW_SPELL_DOMINION_STACK);
        return a && a->GetStackAmount() >= 5;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        // Convert overflow into a Dreadlord's Might stack scaled by rank.
        int32 perRank = aurEff->GetAmount(); // 1/2/3
        int32 bp0 = perRank;
        caster->CastCustomSpell(caster, MW_SPELL_DREADLORD_BUFF,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_mw_shadow_glut::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_mw_shadow_glut::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  19. Soul Reaper (225231-225233) — melee hits against targets
//      below 35% HP have a chance to detonate a shadow execute
//      (Soul Reaper nuke) for bonus damage scaling with rank.
// ============================================================
class spell_mw_soul_reaper : public AuraScript
{
    PrepareAuraScript(spell_mw_soul_reaper);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_SOUL_REAPER_NUKE });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Mawsworn::InForm(actor))
            return false;
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return false;
        return target->GetHealthPct() <= 35.0f;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        if (!roll_chance_i(30))
            return;

        // 30/60/90% AP execute as Shadow.
        int32 ranks = aurEff->GetAmount(); // 1/2/3
        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.30f * ranks);
        int32 bp0 = dmg;
        caster->CastCustomSpell(target, MW_SPELL_SOUL_REAPER_NUKE,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_mw_soul_reaper::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_mw_soul_reaper::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  20. Soul Reaper nuke (225079) — the execute hit.  BasePoints
//      (shadow damage) supplied by the proc; DBC SCHOOL_DAMAGE.
// ============================================================
class spell_mw_soul_reaper_nuke : public SpellScript
{
    PrepareSpellScript(spell_mw_soul_reaper_nuke);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        // Damage value is delivered through bp0 -> EFFECT_0 base points;
        // engine resolves SCHOOL_DAMAGE.  Bonus: execute crits harder.
        Unit* target = GetHitUnit();
        if (target && target->GetHealthPct() <= 15.0f)
            SetHitDamage(static_cast<int32>(GetHitDamage() * 1.25f));
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_mw_soul_reaper_nuke::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  21. Dominator's Mastery (225241-225243) — Capstone Mastery.
//      -10/20/30% cooldown and +20/40/60% effect on Mawsworn
//      abilities.  Wired via DBC ADD_PCT_MODIFIER (SPELLMOD_COOLDOWN
//      + SPELLMOD_DAMAGE/EFFECT) on each rank, class-masked to the
//      tree's spells.  No-op marker script.
// ============================================================
class spell_mw_dominators_mastery : public AuraScript
{
    PrepareAuraScript(spell_mw_dominators_mastery);
    void Register() override { /* marker aura — DBC pct modifiers */ }
};

// ============================================================
//  22. Eternal Torment (225251-225253) — Dominion stacks also grant
//      1/2/3% strength per stack.  Periodic (1s) self-sync aura that
//      mirrors the current Dominion stack count into the Eternal
//      Torment strength buff (helper 225078).
// ============================================================
class spell_mw_eternal_torment : public AuraScript
{
    PrepareAuraScript(spell_mw_eternal_torment);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ MW_SPELL_ETERNAL_TORMENT, MW_SPELL_DOMINION_STACK });
    }

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic, int32& amplitude)
    {
        isPeriodic = true;
        amplitude = 1 * IN_MILLISECONDS;
    }

    void HandlePeriodic(AuraEffect const* aurEff)
    {
        PreventDefaultAction();
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* p = owner->ToPlayer();
        if (!p)
            return;

        int32 perStack = aurEff->GetAmount();   // 1/2/3 per rank
        Aura* dom = p->GetAura(MW_SPELL_DOMINION_STACK);
        int32 want = dom ? dom->GetStackAmount() * perStack : 0;

        Aura* cur = p->GetAura(MW_SPELL_ETERNAL_TORMENT);
        if (want <= 0)
        {
            if (cur)
                p->RemoveAurasDueToSpell(MW_SPELL_ETERNAL_TORMENT);
            return;
        }

        if (cur)
        {
            if (AuraEffect* eff = cur->GetEffect(EFFECT_0))
                eff->ChangeAmount(want, false);
            cur->RefreshDuration();
        }
        else
        {
            int32 bp0 = want;
            p->CastCustomSpell(p, MW_SPELL_ETERNAL_TORMENT,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_mw_eternal_torment::CalcPeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_mw_eternal_torment::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  23. Eternal Torment buff (225078) — the strength buff itself.
//      BasePoints (strength %) supplied by the dominion_stack sync.
// ============================================================
class spell_mw_eternal_torment_buff : public AuraScript
{
    PrepareAuraScript(spell_mw_eternal_torment_buff);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_mw_eternal_torment_buff::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_STAT);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_mawsworn_capstones()
{
    RegisterSpellScript(spell_mw_runic_siphon_dot);
    RegisterSpellScript(spell_mw_runic_siphon);
    RegisterSpellScript(spell_mw_grave_strength);
    RegisterSpellScript(spell_mw_shadowed_resolve);
    RegisterSpellScript(spell_mw_cruel_bindings);
    RegisterSpellScript(spell_mw_plagued_chains);
    RegisterSpellScript(spell_mw_plague_chains_dot);
    RegisterSpellScript(spell_mw_tormentor);
    RegisterSpellScript(spell_mw_tormentor_buff);
    RegisterSpellScript(spell_mw_anguish);
    RegisterSpellScript(spell_mw_unyielding_grasp);
    RegisterSpellScript(spell_mw_dominating_will);
    RegisterSpellScript(spell_mw_chains_servitude);
    RegisterSpellScript(spell_mw_mawforged_plate);
    RegisterSpellScript(spell_mw_mawforged_shield);
    RegisterSpellScript(spell_mw_dreadlord_might);
    RegisterSpellScript(spell_mw_dreadlord_buff);
    RegisterSpellScript(spell_mw_shadow_glut);
    RegisterSpellScript(spell_mw_soul_reaper);
    RegisterSpellScript(spell_mw_soul_reaper_nuke);
    RegisterSpellScript(spell_mw_dominators_mastery);
    RegisterSpellScript(spell_mw_eternal_torment);
    RegisterSpellScript(spell_mw_eternal_torment_buff);
}
