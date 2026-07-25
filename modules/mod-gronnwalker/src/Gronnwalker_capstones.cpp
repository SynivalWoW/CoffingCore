/*
 * CoffingQuest — mod-gronnwalker
 * Talent / capstone-support scripts for the Gronnwalker tree.
 *
 * Procs & active logic (need C++):
 *   spell_gw_crushing_blows   (203131-203133) — melee crit → bonus strike
 *   spell_gw_gronns_reflexes  (203181-203182) — dodge/block → counterattack (6s ICD)
 *   spell_gw_earthshaker      (203191-203195) — melee hit → 5%/rank Shockwave
 *   spell_gw_unbreakable      (203171-203173) — form-gated -dmg-taken
 *   spell_gw_ground_quake     (203070)        — Mastery-scaled AoE quake helper
 *   spell_gw_counterattack    (203071)        — counterattack weapon strike helper
 *   spell_gw_sanguine_hp      (203075)        — Sanguine Hide +max-HP per rank
 *
 * Marker auras (effect lives entirely in Spell.dbc; the script only
 * declares the ScriptName so the engine validates the binding, exactly
 * as mod-windsaber does for its pure-stat talents):
 *   spell_gw_gronnhide        (203101-203105) — armor%
 *   spell_gw_brutal_strength  (203111-203113) — AP%
 *   spell_gw_savage_might     (203151-203155) — melee damage%
 *   spell_gw_titanic_momentum (203201-203203) — move/atk-speed proc marker
 *   spell_gw_sanguine_hide    (203211-203213) — HP-proc marker
 *   spell_gw_colossal_reach   (203221-203223) — Boulder splash marker
 *   spell_gw_cataclysm_mastery(203231-203233) — capstone Mastery marker
 *   spell_gw_towering_build   (203241-203243) — HP% marker
 */

#include "Gronnwalker.h"
#include "Random.h"
#include "Timer.h"

// ============================================================
//  Crushing Blows (203131-203133) — melee crit in form has a
//  33/66/100% chance to deal a bonus strike (0.15*AP, Mastery-scaled).
//  DBC proc flags: DONE_MELEE_AUTO_ATTACK (proc-on-crit gated in script).
// ============================================================
class spell_gw_crushing_blows : public AuraScript
{
    PrepareAuraScript(spell_gw_crushing_blows);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ GW_SPELL_CRUSHING_BONUS });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // Only on a critical melee strike, while in Gronn form.
        Unit* actor = eventInfo.GetActor();
        if (!Gronnwalker::InForm(actor))
            return false;
        return (eventInfo.GetHitMask() & PROC_EX_CRITICAL_HIT) != 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!caster || !victim || !victim->IsAlive())
            return;

        uint8 rank = uint8(GetId() - GW_SPELL_CRUSHING_BLOWS_R1) + 1;  // 1..3
        if (!roll_chance_i(rank * 33))
            return;

        int32 dmg = int32(caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.15f
                          * Gronnwalker::MasteryMul(caster->ToPlayer()));
        int32 bp0 = dmg;
        caster->CastCustomSpell(victim, GW_SPELL_CRUSHING_BONUS,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_gw_crushing_blows::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_gw_crushing_blows::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Crushing Bonus strike (203070 family helper, 203073) — applies
//  the caller-supplied bonus damage.  School damage helper that just
//  carries the bp0 value through to the victim.
// ============================================================
class spell_gw_crushing_bonus : public SpellScript
{
    PrepareSpellScript(spell_gw_crushing_bonus);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        // bp0 (caller-set) arrives as the effect base value; if a base
        // value is present, use it verbatim as the hit damage.
        if (int32 bp = GetEffectValue())
            SetHitDamage(bp);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_gw_crushing_bonus::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  Gronn's Reflexes (203181-203182) — on dodge/block in form,
//  counterattack for 50/100% weapon damage.  6s ICD (Mgr-tracked).
// ============================================================
class spell_gw_gronns_reflexes : public AuraScript
{
    PrepareAuraScript(spell_gw_gronns_reflexes);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ GW_SPELL_COUNTERATTACK });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // Only on a successful dodge or block of an incoming melee hit.
        uint32 hitMask = eventInfo.GetHitMask();
        return (hitMask & (PROC_EX_DODGE | PROC_EX_BLOCK)) != 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* attacker = eventInfo.GetActor();
        if (!caster || !attacker || !attacker->IsAlive() || !Gronnwalker::InForm(caster))
            return;

        Player* p = caster->ToPlayer();
        if (!p)
            return;
        if (!sGronnwalkerMgr->CanCounter(p->GetGUID(), getMSTime()))
            return;

        // R1 = 50% weapon damage, R2 = 100%.
        uint8 rank = uint8(GetId() - GW_SPELL_GRONNS_REFLEXES_R1) + 1;  // 1..2
        float weaponAvg =
            (caster->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             caster->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        int32 bp0 = int32(weaponAvg * (0.50f * float(rank)));
        caster->CastCustomSpell(attacker, GW_SPELL_COUNTERATTACK,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_gw_gronns_reflexes::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_gw_gronns_reflexes::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Counterattack strike (203071) — carries the caller's weapon-damage
//  value (bp0) through as the hit damage.
// ============================================================
class spell_gw_counterattack : public SpellScript
{
    PrepareSpellScript(spell_gw_counterattack);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        if (int32 bp = GetEffectValue())
            SetHitDamage(bp);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_gw_counterattack::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  Earthshaker (203191-203195) — melee hits in form have 5% per rank
//  to unleash Warrior Shockwave (46968).  Rank from the aura's own ID.
// ============================================================
class spell_gw_earthshaker : public AuraScript
{
    PrepareAuraScript(spell_gw_earthshaker);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        return Gronnwalker::InForm(actor);
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!caster || !victim || !victim->IsAlive())
            return;

        uint8 rank = uint8(GetId() - GW_SPELL_EARTHSHAKER_R1) + 1;  // 1..5
        if (!roll_chance_i(rank * 5))
            return;

        caster->CastSpell(victim, GW_SPELL_SHOCKWAVE_EXTERNAL, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_gw_earthshaker::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_gw_earthshaker::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Unbreakable (203171-203173) — -3/6/9% damage taken, but only
//  while in Gronn form.  DBC's MOD_DAMAGE_PERCENT_TAKEN does the
//  math; CalcAmount zeroes it out of form (same idiom as Windsaber's
//  Eye of the Storm).
// ============================================================
class spell_gw_unbreakable : public AuraScript
{
    PrepareAuraScript(spell_gw_unbreakable);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner || !Gronnwalker::InForm(owner))
            amount = 0;
        else
            amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_gw_unbreakable::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  Ground Quake (203070) — hidden helper.  AoE seismic burst at the
//  impact point.  The school-damage effect carries either the
//  caller-supplied bp0 (Gronn's Fury smash) or its own DBC base
//  (5-Wrath consume).  Cataclysm Mastery scales the final amount.
// ============================================================
class spell_gw_ground_quake : public SpellScript
{
    PrepareSpellScript(spell_gw_ground_quake);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;

        int32 dmg = GetEffectValue();          // caller bp0, if any
        if (dmg <= 0)
            dmg = GetHitDamage();               // else DBC base damage

        // Mastery scaling (capstone-line ability).
        dmg = int32(dmg * Gronnwalker::MasteryMul(caster->ToPlayer()));
        SetHitDamage(dmg);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_gw_ground_quake::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  Sanguine Hide buff (203075) — hidden helper applied on reaching
//  5 Wrath stacks when Sanguine Hide is talented.  Grants +max-HP
//  scaled by the talent rank (3/6/9%).  CalcAmount reads the rank.
// ============================================================
class spell_gw_sanguine_hp : public AuraScript
{
    PrepareAuraScript(spell_gw_sanguine_hp);

    void CalcAmount(AuraEffect const* /*aurEff*/, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        Player* p = owner ? owner->ToPlayer() : nullptr;
        uint8 rank = Gronnwalker::GetRank(p, GW_SPELL_SANGUINE_HIDE_R1, 3); // 1..3
        amount = rank * 3; // +3/6/9% max health
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_gw_sanguine_hp::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_INCREASE_HEALTH_PERCENT);
    }
};

// ============================================================
//  Marker auras — effect lives entirely in Spell.dbc.  Each declares
//  its ScriptName so the spell_script_names binding validates, mirroring
//  mod-windsaber's pure-stat / proc-marker talents.
// ============================================================
class spell_gw_gronnhide : public AuraScript
{
    PrepareAuraScript(spell_gw_gronnhide);
    void Register() override { /* marker: armor% in DBC */ }
};

class spell_gw_brutal_strength : public AuraScript
{
    PrepareAuraScript(spell_gw_brutal_strength);
    void Register() override { /* marker: attack-power% in DBC */ }
};

class spell_gw_savage_might : public AuraScript
{
    PrepareAuraScript(spell_gw_savage_might);
    void Register() override { /* marker: melee damage% in DBC */ }
};

class spell_gw_titanic_momentum : public AuraScript
{
    PrepareAuraScript(spell_gw_titanic_momentum);
    void Register() override { /* marker: 5-stack movement/atk-speed proc */ }
};

class spell_gw_sanguine_hide : public AuraScript
{
    PrepareAuraScript(spell_gw_sanguine_hide);
    void Register() override { /* marker: 5-stack +HP proc driver */ }
};

class spell_gw_colossal_reach : public AuraScript
{
    PrepareAuraScript(spell_gw_colossal_reach);
    void Register() override { /* marker: Boulder Toss range/splash (read in core) */ }
};

class spell_gw_cataclysm_mastery : public AuraScript
{
    PrepareAuraScript(spell_gw_cataclysm_mastery);
    void Register() override { /* marker: capstone Mastery (-10% CD/+20% effect per rank) */ }
};

class spell_gw_towering_build : public AuraScript
{
    PrepareAuraScript(spell_gw_towering_build);
    void Register() override { /* marker: max-HP% / model scale in DBC */ }
};

void AddSC_gronnwalker_capstones()
{
    // Scripted procs / active helpers
    RegisterSpellScript(spell_gw_crushing_blows);
    RegisterSpellScript(spell_gw_crushing_bonus);
    RegisterSpellScript(spell_gw_gronns_reflexes);
    RegisterSpellScript(spell_gw_counterattack);
    RegisterSpellScript(spell_gw_earthshaker);
    RegisterSpellScript(spell_gw_unbreakable);
    RegisterSpellScript(spell_gw_ground_quake);
    RegisterSpellScript(spell_gw_sanguine_hp);

    // Marker auras (DBC-driven)
    RegisterSpellScript(spell_gw_gronnhide);
    RegisterSpellScript(spell_gw_brutal_strength);
    RegisterSpellScript(spell_gw_savage_might);
    RegisterSpellScript(spell_gw_titanic_momentum);
    RegisterSpellScript(spell_gw_sanguine_hide);
    RegisterSpellScript(spell_gw_colossal_reach);
    RegisterSpellScript(spell_gw_cataclysm_mastery);
    RegisterSpellScript(spell_gw_towering_build);
}
