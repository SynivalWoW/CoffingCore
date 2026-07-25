/*
 * CoffingQuest — mod-ascendance
 * Capstone / Mastery / passive support scripts for the Ascendance tree.
 *
 * Logic too complex for a pure DBC aura lives here.  Multi-rank talents
 * bind every rank to one shared script; the script scales its effect from
 * the rank's BasePoints (stack count) at runtime.  Pure stat/CD/duration
 * talents are wired entirely in DBC and carry a thin marker AuraScript so
 * the spell_script_names row resolves cleanly.
 *
 * Scripts:
 *   1.  spell_as_capstone           — Ascendance (T7): enter Ascendant Form,
 *                                      pulse elemental novas, free empowers.
 *   2.  spell_as_ascendant_flow     — Capstone Mastery (T6) marker (DBC: -CD/+dur).
 *   3.  spell_as_kindled_power      — Kindled Power (T1) spell-power marker.
 *   4.  spell_as_flowing_spirit     — Flowing Spirit (T1) marker (heal in core).
 *   5.  spell_as_conduit_flame      — Conduit of Flame (T2) marker (DoT in core).
 *   6.  spell_as_static_charge      — Static Charge (T2) crit→haste proc.
 *   7.  spell_as_resonance          — Resonance (T3) marker (bonus in core).
 *   8.  spell_as_glacial_spike      — Glacial Spike (T4) marker (slow in core).
 *   9.  spell_as_molten_skin        — Molten Skin (T4) periodic absorb shield.
 *   10. spell_as_elemental_bulwark  — Elemental Bulwark (T4) resistance, form-gated.
 *   11. spell_as_maelstrom_surge    — Maelstrom Surge (T5) marker (bonus stack in core).
 *   12. spell_as_elemental_fury     — Elemental Fury (T6) marker (+crit, DBC).
 *   Helper auras with calc logic:
 *   13. spell_as_static_haste       — Static Charge haste buff (per-stack amount).
 *   14. spell_as_frost_slow         — Glacial Spike slow (negative amount).
 */

#include "Ascendance.h"
#include "Timer.h"

// ============================================================
//  1. Ascendance (227009) — TIER 7 CAPSTONE.
//     Casting enters Ascendant Form (227001) and, while active,
//     EVERY Ascendance ability is empowered for free (no Overload
//     stacks consumed — handled by AscendanceMgr::IsAscendant).
//     The aura pulses an elemental nova every 1s around the
//     current victim.  Ascendant Flow (Mastery) scales duration
//     and cooldown via DBC modifiers on this spell.
// ============================================================
class spell_as_capstone : public AuraScript
{
    PrepareAuraScript(spell_as_capstone);

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        // Enter the Ascendant Form for the duration of the capstone.
        if (!owner->HasAura(AS_SPELL_FORM))
            owner->CastSpell(owner, AS_SPELL_FORM, true);
        if (Player* p = owner->ToPlayer())
            sAscendanceMgr->SetAscendant(p->GetGUID(), true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        owner->RemoveAurasDueToSpell(AS_SPELL_FORM);
        if (Player* p = owner->ToPlayer())
            sAscendanceMgr->SetAscendant(p->GetGUID(), false);
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* victim = caster->GetVictim();
        if (!victim || !victim->IsAlive())
            return;

        // 60% of spell power as a Fire+Nature nova on the victim.
        int32 dmg = Ascendance::SpellScaled(caster, 0.60f);

        // Elemental Fury R1-R2: empowered novas hit harder (+15/30%).
        if (uint8 efRank = Ascendance::RankIndex(caster, AS_SPELL_ELEMENTAL_FURY_R1, 2))
            dmg += CalculatePct(dmg, int32(efRank) * 15);

        if (dmg > 0)
            caster->CastCustomSpell(victim, AS_SPELL_ASCEND_NOVA,
                &dmg, nullptr, nullptr, true);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_as_capstone::OnApply, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_as_capstone::OnRemove, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_as_capstone::HandleTick, EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  2. Ascendant Flow (227231-227233) — TIER 6 CAPSTONE MASTERY.
//     -10% CD and +20% effect per rank (30%/60% at R3) on the
//     Ascendance capstone.  Implemented in DBC via two
//     SPELL_AURA_ADD_PCT_MODIFIER effects (SPELLMOD_COOLDOWN +
//     SPELLMOD_DURATION) class-masked to 227009.  Marker only.
// ============================================================
class spell_as_ascendant_flow : public AuraScript
{
    PrepareAuraScript(spell_as_ascendant_flow);
    void Register() override { /* marker aura — DBC drives modifiers */ }
};

// ============================================================
//  3. Kindled Power (227101-227105) — TIER 1.  +2/4/6/8/10%
//     Fire/Frost/Nature spell power.  DBC: three
//     SPELL_AURA_MOD_DAMAGE_PERCENT_DONE effects (Fire/Frost/Nature
//     school masks).  Marker only.
// ============================================================
class spell_as_kindled_power : public AuraScript
{
    PrepareAuraScript(spell_as_kindled_power);
    void Register() override { /* marker aura — DBC drives the stat */ }
};

// ============================================================
//  4. Flowing Spirit (227111-227113) — TIER 1.  Spending a full
//     Overload window heals 4/8/12% max health.  The heal fires
//     from DoEmpower() in Ascendance_core.cpp; this is a marker.
// ============================================================
class spell_as_flowing_spirit : public AuraScript
{
    PrepareAuraScript(spell_as_flowing_spirit);
    void Register() override { /* marker aura — heal logic in core */ }
};

// ============================================================
//  5. Conduit of Flame (227121-227123) — TIER 2.  Lava Surge /
//     Searing Bolt apply a Fire ignite DoT (8/16/24% of the hit).
//     DoT is cast from the active scripts in core; marker only.
// ============================================================
class spell_as_conduit_flame : public AuraScript
{
    PrepareAuraScript(spell_as_conduit_flame);
    void Register() override { /* marker aura — DoT logic in core */ }
};

// ============================================================
//  6. Static Charge (227131-227133) — TIER 2.  Critical Ascendance
//     spell hits grant a stacking haste buff (1/2/3% per stack,
//     227076).  Proc passive — requires DBC ProcFlags for
//     done-spell-magic crit; we gate on PROC_HIT_CRITICAL here.
// ============================================================
class spell_as_static_charge : public AuraScript
{
    PrepareAuraScript(spell_as_static_charge);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AS_SPELL_STATIC_HASTE });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        if ((d->GetSchoolMask() & SPELL_SCHOOL_MASK_MAGIC) == 0)
            return false;
        return (d->GetHitMask() & PROC_HIT_CRITICAL) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        // Rank → per-application haste (1/2/3%); buff stacks up to 5.
        int32 perStack = aurEff->GetAmount();
        if (perStack <= 0)
            perStack = 1;
        caster->CastCustomSpell(caster, AS_SPELL_STATIC_HASTE,
            &perStack, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_as_static_charge::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_as_static_charge::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  7. Resonance (227151-227155) — TIER 3.  Empowered abilities
//     deal +4/8/12/16/20% extra damage.  Read by DoEmpower() in
//     core from the talent's stack count; marker only.
// ============================================================
class spell_as_resonance : public AuraScript
{
    PrepareAuraScript(spell_as_resonance);
    void Register() override { /* marker aura — bonus applied in core */ }
};

// ============================================================
//  7b. Tidal Mastery (227146-227147) — TIER 3.  +10/20% healing
//      done (Tidal Wave / Flowing Spirit / Tidal heal).  DBC:
//      SPELL_AURA_MOD_HEALING_DONE_PERCENT.  Marker only.
// ============================================================
class spell_as_tidal_mastery : public AuraScript
{
    PrepareAuraScript(spell_as_tidal_mastery);
    void Register() override { /* marker aura — DBC drives healing %% */ }
};

// ============================================================
//  8. Glacial Spike (227161-227163) — TIER 4.  Tidal Wave applies
//     a movement slow (-30/40/50%).  Slow is cast from core;
//     marker only.
// ============================================================
class spell_as_glacial_spike : public AuraScript
{
    PrepareAuraScript(spell_as_glacial_spike);
    void Register() override { /* marker aura — slow logic in core */ }
};

// ============================================================
//  9. Molten Skin (227171-227173) — TIER 4.  While in combat,
//     periodically gain a Fire absorb shield = 4/6/8% of max
//     health (6s ICD).  Proc on taking damage.
// ============================================================
class spell_as_molten_skin : public AuraScript
{
    PrepareAuraScript(spell_as_molten_skin);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AS_SPELL_FLAME_SHIELD });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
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

        if (!sAscendanceMgr->CanMoltenSkin(player->GetGUID(), getMSTime()))
            return;

        // 4/6/8% of max health (rank stored in effect amount: 4/6/8).
        int32 pct = aurEff->GetAmount();
        if (pct <= 0)
            pct = 4;
        int32 shield = int32(player->CountPctFromMaxHealth(pct));
        if (shield > 0)
            player->CastCustomSpell(player, AS_SPELL_FLAME_SHIELD,
                &shield, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_as_molten_skin::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_as_molten_skin::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  10. Elemental Bulwark (227181-227182) — TIER 4.  +X% all-school
//      resistance.  DBC supplies SPELL_AURA_MOD_RESISTANCE_PCT; we
//      simply expose the amount (no gating beyond DBC).  Marker.
// ============================================================
class spell_as_elemental_bulwark : public AuraScript
{
    PrepareAuraScript(spell_as_elemental_bulwark);
    void Register() override { /* marker aura — DBC drives resistance */ }
};

// ============================================================
//  11. Maelstrom Surge (227221-227223) — TIER 5.  Overload builds
//      faster (chance for a bonus stack) and grants spell power.
//      The bonus-stack roll lives in Ascendance::AddStack (header);
//      the spell-power half is DBC.  Marker only.
// ============================================================
class spell_as_maelstrom_surge : public AuraScript
{
    PrepareAuraScript(spell_as_maelstrom_surge);
    void Register() override { /* marker aura — bonus stack roll in header */ }
};

// ============================================================
//  12. Elemental Fury (227251-227252) — TIER 6.  Empowered abilities
//      gain +crit and the Ascendance nova hits harder (read in the
//      capstone tick).  +crit half is DBC.  Marker only.
// ============================================================
class spell_as_elemental_fury : public AuraScript
{
    PrepareAuraScript(spell_as_elemental_fury);
    void Register() override { /* marker aura — nova bonus in capstone tick */ }
};

// ============================================================
//  13. Static Charge haste buff (227076) — helper.  Caller passes
//      per-stack haste in bp0; we keep the amount and let it stack.
// ============================================================
class spell_as_static_haste : public AuraScript
{
    PrepareAuraScript(spell_as_static_haste);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        // Positive melee/ranged/spell haste — keep caller's value (>=1).
        amount = std::max<int32>(1, aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_as_static_haste::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK);
    }
};

// ============================================================
//  14. Glacial Spike slow (227077) — helper.  Caller passes a
//      negative movement-speed amount in bp0.
// ============================================================
class spell_as_frost_slow : public AuraScript
{
    PrepareAuraScript(spell_as_frost_slow);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = -std::abs(aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_as_frost_slow::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DECREASE_SPEED);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_ascendance_capstones()
{
    RegisterSpellScript(spell_as_capstone);
    RegisterSpellScript(spell_as_ascendant_flow);
    RegisterSpellScript(spell_as_kindled_power);
    RegisterSpellScript(spell_as_flowing_spirit);
    RegisterSpellScript(spell_as_conduit_flame);
    RegisterSpellScript(spell_as_static_charge);
    RegisterSpellScript(spell_as_resonance);
    RegisterSpellScript(spell_as_tidal_mastery);
    RegisterSpellScript(spell_as_glacial_spike);
    RegisterSpellScript(spell_as_molten_skin);
    RegisterSpellScript(spell_as_elemental_bulwark);
    RegisterSpellScript(spell_as_maelstrom_surge);
    RegisterSpellScript(spell_as_elemental_fury);
    RegisterSpellScript(spell_as_static_haste);
    RegisterSpellScript(spell_as_frost_slow);
}
