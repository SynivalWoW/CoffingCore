/*
 * CoffingQuest — mod-devastation
 * Capstone / passive support scripts for the Devastation tree (Warrior).
 *
 * Each script here implements logic too complex for pure DBC aura effects,
 * or backs a hidden helper spell.  Multi-rank passives bind every rank to
 * the one shared script (it scales from the rank's BasePoints at runtime).
 *
 * 13 registered scripts:
 *   1.  spell_dv_molten_armor      — Molten Armor fire-shield (retaliatory burn)
 *   2.  spell_dv_cinderflesh       — Cinderflesh: melee attackers take Fire
 *   3.  spell_dv_sundering_crack   — Sundering Crack: melee proc -> armor debuff
 *   4.  spell_dv_sunder_debuff     — Sundering Crack debuff (armor reduction calc)
 *   5.  spell_dv_crippling_cinders — Crippling Cinders: Fire damage -> slow
 *   6.  spell_dv_magma_plating     — Magma Plating: form-gated -dmg taken
 *   7.  spell_dv_tectonic_surge    — Tectonic Surge: crit -> haste buff
 *   8.  spell_dv_searing_rage      — Searing Rage marker (read by core)
 *   9.  spell_dv_molten_mastery    — Capstone Mastery marker (DBC modifiers)
 *   10. spell_dv_worldbreaker      — Worldbreaker marker (read by core/leap)
 *   11. spell_dv_cinder_dot        — Cinders DoT (Fire periodic helper)
 *   12. spell_dv_lava_pool         — Lava Pool persistent-area Fire tick
 *   13. spell_dv_elementium_dr     — Elementium Hide DR (capstone channel)
 */

#include "Devastation.h"

// ============================================================
//  1. Molten Armor (220070) — Worn while in Devastation Form.
//     A retaliatory fire shield: when the wearer is struck in
//     melee, the attacker is seared for Fire damage scaling from
//     the warrior's attack power.  DBC supplies the flat armor
//     bonus on EFFECT_0; this proc adds the burn on EFFECT_1.
// ============================================================
class spell_dv_molten_armor : public AuraScript
{
    PrepareAuraScript(spell_dv_molten_armor);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // React only to incoming melee damage while in form.
        Unit* victim = eventInfo.GetActionTarget();
        if (!victim || !Devastation::InForm(victim))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* owner = GetTarget();
        if (!owner)
            return;
        Unit* attacker = eventInfo.GetActor();
        if (!attacker || !attacker->IsAlive() || attacker == owner)
            return;

        int32 burn = static_cast<int32>(
            owner->GetTotalAttackPowerValue(BASE_ATTACK) * 0.05f);
        if (burn > 0)
            Unit::DealDamage(owner, attacker, burn, nullptr, SPELL_DIRECT_DAMAGE,
                SPELL_SCHOOL_MASK_FIRE, GetSpellInfo(), false);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_dv_molten_armor::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_dv_molten_armor::HandleProc,
            EFFECT_1, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  2. Cinderflesh (220131-220133) — Passive.  In Devastation Form,
//     melee attackers are scorched for 1/2/3% of the warrior's max
//     health as Fire (on top of Molten Armor's flat burn).  A heavier
//     version of the shield gated behind a talent investment.
// ============================================================
class spell_dv_cinderflesh : public AuraScript
{
    PrepareAuraScript(spell_dv_cinderflesh);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_MAGMA_SHIELD });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* victim = eventInfo.GetActionTarget();
        if (!victim || !Devastation::InForm(victim))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* owner = GetTarget();
        if (!owner)
            return;
        Unit* attacker = eventInfo.GetActor();
        if (!attacker || !attacker->IsAlive() || attacker == owner)
            return;

        // aurEff amount = rank (1/2/3) → 1/2/3% of max health Fire reflect.
        int32 pct = aurEff->GetAmount();
        int32 burn = CalculatePct(static_cast<int32>(owner->GetMaxHealth()), pct);
        if (burn > 0)
            Unit::DealDamage(owner, attacker, burn, nullptr, SPELL_DIRECT_DAMAGE,
                SPELL_SCHOOL_MASK_FIRE, GetSpellInfo(), false);

        // Cinderflesh also crusts a Magma Shield absorb over the warrior
        // on a 10s ICD — molten plate hardening where it was struck.
        if (Player* player = owner->ToPlayer())
            if (sDevastationMgr->CanMagmaShield(player->GetGUID(), getMSTime()))
            {
                int32 absorb = CalculatePct(
                    static_cast<int32>(owner->GetMaxHealth()), pct * 2);
                int32 bp0 = absorb;
                owner->CastCustomSpell(owner, DV_SPELL_MAGMA_SHIELD,
                    &bp0, nullptr, nullptr, true);
            }
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_dv_cinderflesh::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_dv_cinderflesh::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Sundering Crack (220181-220182) — Passive.  Melee swings in
//     Devastation Form have a chance to crack the target's armor,
//     applying / refreshing the Sundering Crack debuff (-4/-8%).
//     An 8s ICD (DevastationMgr) keeps it from perma-pinning.
//     Requires DBC ProcFlags = PROC_FLAG_DONE_MELEE_AUTO_ATTACK.
// ============================================================
class spell_dv_sundering_crack : public AuraScript
{
    PrepareAuraScript(spell_dv_sundering_crack);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_SUNDER_DEBUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Devastation::InForm(actor))
            return false;
        return eventInfo.GetActionTarget() != nullptr;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        if (!sDevastationMgr->CanSunder(player->GetGUID(), getMSTime()))
            return;

        int32 pct = aurEff->GetAmount() * 4;       // R1=4, R2=8
        int32 bp0 = pct;
        caster->CastCustomSpell(target, DV_SPELL_SUNDER_DEBUFF,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_dv_sundering_crack::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_dv_sundering_crack::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  4. Sundering Crack debuff (220074) — Hidden helper.  Sunder-style
//     armor reduction; the magnitude is passed by the caller via
//     CastCustomSpell bp0 (Earth Render = 5, the talent = 4/8).
// ============================================================
class spell_dv_sunder_debuff : public AuraScript
{
    PrepareAuraScript(spell_dv_sunder_debuff);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        // Always a reduction, regardless of the sign the caller passed.
        amount = -std::abs(aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_dv_sunder_debuff::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_RESISTANCE_PCT);
    }
};

// ============================================================
//  5. Crippling Cinders (220191-220193) — Passive.  When the warrior
//     deals Fire damage in Devastation Form, the target's legs sear:
//     10/20/30% chance to apply the Crippling Cinders movement slow.
// ============================================================
class spell_dv_crippling_cinders : public AuraScript
{
    PrepareAuraScript(spell_dv_crippling_cinders);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_CRIPPLE_DEBUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Devastation::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        // Only Fire damage cripples.
        return (d->GetSchoolMask() & SPELL_SCHOOL_MASK_FIRE) != 0
               && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;

        int32 chance = aurEff->GetAmount() * 10;       // 10/20/30
        if (!roll_chance_i(chance))
            return;

        caster->CastSpell(target, DV_SPELL_CRIPPLE_DEBUFF, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_dv_crippling_cinders::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_dv_crippling_cinders::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  6. Magma Plating (220161-220163) — Passive.  -2/4/6% damage taken
//     while in Devastation Form.  DBC's MOD_DAMAGE_PERCENT_TAKEN does
//     the math; we zero it out whenever the warrior is not in form.
// ============================================================
class spell_dv_magma_plating : public AuraScript
{
    PrepareAuraScript(spell_dv_magma_plating);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner || !Devastation::InForm(owner))
            amount = 0;
        else
            amount = aurEff->GetAmount();          // stored negative in DBC
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_dv_magma_plating::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  7. Tectonic Surge (220211-220213) — Passive.  Critical strikes in
//     Devastation Form quake the earth, granting the warrior a short
//     melee-haste buff (33/66/100% chance to refresh on crit).
// ============================================================
class spell_dv_tectonic_surge : public AuraScript
{
    PrepareAuraScript(spell_dv_tectonic_surge);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_TECTONIC_HASTE });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Devastation::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        return (d->GetHitMask() & PROC_HIT_CRITICAL) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        int32 chance = aurEff->GetAmount() * 33;       // 33/66/99 ~ 100
        if (!roll_chance_i(chance))
            return;

        caster->CastSpell(caster, DV_SPELL_TECTONIC_HASTE, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_dv_tectonic_surge::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_dv_tectonic_surge::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  8. Searing Rage (220171-220175) — Passive marker.  Its presence
//     and rank are read by spell_dv_stack (core) to convert armed
//     Molten stacks into a stacking damage-done buff.  No hooks.
// ============================================================
class spell_dv_searing_rage : public AuraScript
{
    PrepareAuraScript(spell_dv_searing_rage);
    void Register() override { /* marker aura; logic lives in core */ }
};

// ============================================================
//  9. Molten Mastery (220241-220243) — Capstone Mastery marker.
//     -10/20/30% cooldown and +20/40/60% effect on Deathwing's Fury
//     are wired via DBC: two AuraName effects per rank using
//     SPELL_AURA_ADD_PCT_MODIFIER (108) with EffectMiscValue
//     SPELLMOD_COOLDOWN (10) and SPELLMOD_EFFECT1 (12) / duration,
//     EffectSpellClassMask matched to Deathwing's Fury.  No hooks.
// ============================================================
class spell_dv_molten_mastery : public AuraScript
{
    PrepareAuraScript(spell_dv_molten_mastery);
    void Register() override { /* marker aura; DBC modifiers do the work */ }
};

// ============================================================
//  10. Worldbreaker (220261-220263) — Passive marker.  Read by the
//      active-ability detonation helper and Cataclysm Leap (core):
//      detonations also apply Cinders + refund a Molten stack, and
//      the leap eruption is empowered per rank.  No hooks.
// ============================================================
class spell_dv_worldbreaker : public AuraScript
{
    PrepareAuraScript(spell_dv_worldbreaker);
    void Register() override { /* marker aura; logic lives in core */ }
};

// ============================================================
//  11. Cinders DoT (220071) — Hidden helper.  Periodic Fire burn
//      applied by Molten Slam and Worldbreaker detonations.  The
//      caller may pass a per-tick scaler via bp0; we floor it so a
//      zero-scaler cast still ticks the DBC base amount.
// ============================================================
class spell_dv_cinder_dot : public AuraScript
{
    PrepareAuraScript(spell_dv_cinder_dot);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        // Never let an empowered cast reduce the base tick.
        if (amount < aurEff->GetAmount())
            amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_dv_cinder_dot::CalcAmount,
            EFFECT_0, SPELL_AURA_PERIODIC_DAMAGE);
    }
};

// ============================================================
//  12. Lava Pool (220076) — Hidden helper.  Persistent-area Fire
//      tick spawned by Cataclysm Leap.  DBC drives the periodic
//      damage; this script clamps each tick so enemies standing in
//      the pool always take at least the base burn even after armor.
// ============================================================
class spell_dv_lava_pool : public AuraScript
{
    PrepareAuraScript(spell_dv_lava_pool);

    void HandleTick(AuraEffect const* aurEff)
    {
        Unit* caster = GetCaster();
        Unit* target = GetTarget();
        if (!caster || !target || !target->IsAlive())
            return;
        // Top up the DBC tick with a small AP-scaled Fire bleed so the
        // pool stays relevant against armored targets.
        int32 bonus = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.04f);
        if (bonus > 0)
            Unit::DealDamage(caster, target, bonus, nullptr, SPELL_DIRECT_DAMAGE,
                SPELL_SCHOOL_MASK_FIRE, aurEff->GetSpellInfo(), false);
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_dv_lava_pool::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DAMAGE);
    }
};

// ============================================================
//  13. Elementium Hide DR (220078) — Hidden helper.  -30% damage
//      taken applied by Deathwing's Fury for the channel duration.
//      The magnitude is passed by the capstone via bp0; clamp it to
//      a reduction so a stray positive value can't grant more damage.
// ============================================================
class spell_dv_elementium_dr : public AuraScript
{
    PrepareAuraScript(spell_dv_elementium_dr);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = -std::abs(aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_dv_elementium_dr::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_devastation_capstones()
{
    RegisterSpellScript(spell_dv_molten_armor);
    RegisterSpellScript(spell_dv_cinderflesh);
    RegisterSpellScript(spell_dv_sundering_crack);
    RegisterSpellScript(spell_dv_sunder_debuff);
    RegisterSpellScript(spell_dv_crippling_cinders);
    RegisterSpellScript(spell_dv_magma_plating);
    RegisterSpellScript(spell_dv_tectonic_surge);
    RegisterSpellScript(spell_dv_searing_rage);
    RegisterSpellScript(spell_dv_molten_mastery);
    RegisterSpellScript(spell_dv_worldbreaker);
    RegisterSpellScript(spell_dv_cinder_dot);
    RegisterSpellScript(spell_dv_lava_pool);
    RegisterSpellScript(spell_dv_elementium_dr);
}
