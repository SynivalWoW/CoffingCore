/*
 * CoffingQuest — mod-carnage
 * Capstone / passive support scripts for the Carnage tree.
 *
 * 13 scripts.  Pure stat passives (Predatory Strikes, Thick Hide,
 * Brutal Force, Indomitable, Dominant Presence, Earthmother's Gift,
 * Iron Hide, Thick Blood) are handled entirely by DBC aura effects
 * and require no C++ here.
 */

#include "Carnage.h"
#include "Timer.h"

// ============================================================
//  1. Scent of Blood (201121-201122) — Bleed crits restore 2/4%
//     max HP.  Proc on critical periodic-damage events from us.
// ============================================================
class spell_cg_scent_of_blood : public AuraScript
{
    PrepareAuraScript(spell_cg_scent_of_blood);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        if (!(d->GetHitMask() & PROC_HIT_CRITICAL))
            return false;
        SpellInfo const* s = d->GetSpellInfo();
        if (!s)
            return false;
        return s->HasAura(SPELL_AURA_PERIODIC_DAMAGE)
            || s->Id == CG_SPELL_RENDING_CLAWS
            || s->Id == CG_SPELL_DEEP_WOUNDS_BLEED;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        int32 pct = aurEff->GetAmount(); // 2/4
        int32 healAmt = static_cast<int32>(
            caster->GetMaxHealth() * pct / 100);
        if (healAmt > 0)
            caster->CastCustomSpell(caster, 18790, &healAmt,
                nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_cg_scent_of_blood::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_cg_scent_of_blood::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  2. Deep Wounds (201131-201133) — Crits cause a bleed for
//     5/10/15% of crit damage over 6s.
// ============================================================
class spell_cg_deep_wounds : public AuraScript
{
    PrepareAuraScript(spell_cg_deep_wounds);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ CG_SPELL_DEEP_WOUNDS_BLEED });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && (d->GetHitMask() & PROC_HIT_CRITICAL)
            && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return;

        int32 pct = aurEff->GetAmount() * 5; // 5/10/15
        int32 total = CalculatePct(d->GetDamage(), pct);
        int32 perTick = total / 3; // 3 ticks over 6s
        int32 bp0 = perTick;
        caster->CastCustomSpell(target, CG_SPELL_DEEP_WOUNDS_BLEED,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_cg_deep_wounds::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_cg_deep_wounds::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Battle Instincts (201181-201182) — Dodge/parry → counter-
//     attack for 50/100% weapon damage.  6s ICD per player.
// ============================================================
class spell_cg_battle_instincts : public AuraScript
{
    PrepareAuraScript(spell_cg_battle_instincts);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        uint32 hit = d->GetHitMask();
        return (hit & (PROC_HIT_DODGE | PROC_HIT_PARRY)) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* p = caster->ToPlayer();
        if (!p)
            return;

        ObjectGuid guid = p->GetGUID();
        uint32 now = getMSTime();
        if (!sCarnageMgr->CanBattleCounter(guid, now))
            return;

        Unit* attacker = eventInfo.GetActor();
        if (!attacker)
            return;

        float weaponAvg =
            (p->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             p->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        int32 pct = aurEff->GetAmount() * 50; // 50/100
        int32 dmg = static_cast<int32>(weaponAvg * pct / 100);
        Carnage::DealScriptDamage(p, attacker, dmg,
            SPELL_SCHOOL_MASK_NORMAL, GetSpellInfo());
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_cg_battle_instincts::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_cg_battle_instincts::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  4. Seismic Impact (201221-201225) — Melee hits 5% per rank
//     chance to fire Warrior Shockwave (46968) on the target.
// ============================================================
class spell_cg_seismic_impact : public AuraScript
{
    PrepareAuraScript(spell_cg_seismic_impact);

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster || !caster->HasAura(CG_SPELL_FORM))
            return;
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        int32 chance = aurEff->GetAmount() * 5;
        if (!roll_chance_i(chance))
            return;

        caster->CastSpell(target, CG_SPELL_SHOCKWAVE_EXTERNAL, true);
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_cg_seismic_impact::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  5. Aftershock (201007) — Capstone passive.  Requires 5/5
//     Seismic Impact.  Carnage Fury (2 bonus attacks chance)
//     + Seismic Cleave (AoE per melee hit).  Each proc OR melee
//     ability use reduces all ability CDs by 2s (debounced).
// ============================================================
class spell_cg_aftershock : public AuraScript
{
    PrepareAuraScript(spell_cg_aftershock);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({
            CG_SPELL_CARNAGE_FURY,
            CG_SPELL_SEISMIC_CLEAVE
        });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* p = caster->ToPlayer();
        if (!p)
            return;
        if (!p->HasAura(CG_SPELL_FORM))
            return;

        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        // Carnage Fury: 15% chance for 2 bonus weapon attacks
        if (roll_chance_i(15))
            for (int i = 0; i < 2; ++i)
                p->CastSpell(target, CG_SPELL_CARNAGE_FURY, true);

        // Seismic Cleave: passive AoE on every melee hit
        // Damage scales from AP (10% AP per nearby enemy hit)
        int32 dmg = static_cast<int32>(
            p->GetTotalAttackPowerValue(BASE_ATTACK) * 0.10f);
        std::list<Unit*> nearby;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(target, p, 5.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(target, nearby, check);
        Cell::VisitObjects(target, searcher, 5.0f);
        int hit = 0;
        for (Unit* t : nearby)
        {
            if (t == target || !t->IsAlive())
                continue;
            // logged as Seismic Cleave (241061, the reserved cleave row);
            // per-target amount stays the script-computed 10% AP
            Carnage::DealScriptDamage(p, t, dmg,
                SPELL_SCHOOL_MASK_NORMAL,
                sSpellMgr->GetSpellInfo(CG_SPELL_SEISMIC_CLEAVE));
            if (++hit >= 3)
                break;
        }

        // Reduce all Carnage ability CDs by 2s (debounced 0.5s)
        ObjectGuid guid = p->GetGUID();
        uint32 now = getMSTime();
        if (sCarnageMgr->CanAftershockReduce(guid, now))
        {
            static uint32 const cdSpells[] = {
                CG_SPELL_EVISCERATING_MAUL,
                CG_SPELL_BLOOD_FRENZY,
                CG_SPELL_BLOODBATH,
                CG_SPELL_WARLORDS_COMMAND,
                CG_SPELL_PRIMAL_RAMPAGE
            };
            for (uint32 id : cdSpells)
                p->ModifySpellCooldown(id, -2000);
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_cg_aftershock::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  6. Sanguine Fortitude (201241-201243) — At 5 Frenzy stacks:
//     +5/10/15% max HP.  Periodic check syncs HP buff.
// ============================================================
class spell_cg_sanguine_fortitude : public AuraScript
{
    PrepareAuraScript(spell_cg_sanguine_fortitude);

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

        Aura* frenzy = owner->GetAura(CG_SPELL_FRENZY_BUFF);
        bool atCap = frenzy && frenzy->GetStackAmount() >= 5;
        Aura* hpBuff = owner->GetAura(CG_SPELL_SANGUINE_HP_BUFF);

        if (atCap && !hpBuff)
        {
            int32 pct = aurEff->GetAmount() * 5; // 5/10/15
            int32 bp0 = pct;
            owner->CastCustomSpell(owner, CG_SPELL_SANGUINE_HP_BUFF,
                &bp0, nullptr, nullptr, true);
        }
        else if (!atCap && hpBuff)
        {
            owner->RemoveAurasDueToSpell(CG_SPELL_SANGUINE_HP_BUFF);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_cg_sanguine_fortitude::CalcPeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_cg_sanguine_fortitude::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  7. Unending Fury (201271-201273) — Frenzy stacks also reduce
//     damage taken by 1/2/3% per stack.  Synced like Sanguine.
// ============================================================
class spell_cg_unending_fury : public AuraScript
{
    PrepareAuraScript(spell_cg_unending_fury);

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

        Aura* frenzy = owner->GetAura(CG_SPELL_FRENZY_BUFF);
        uint8 stacks = frenzy ? frenzy->GetStackAmount() : 0;
        int32 perStack = aurEff->GetAmount(); // 1/2/3
        int32 want = -static_cast<int32>(stacks) * perStack;

        Aura* dr = owner->GetAura(CG_SPELL_UNENDING_FURY_DR);
        if (want == 0)
        {
            if (dr) owner->RemoveAurasDueToSpell(CG_SPELL_UNENDING_FURY_DR);
            return;
        }
        if (dr)
        {
            if (AuraEffect* eff = dr->GetEffect(EFFECT_0))
                eff->ChangeAmount(want, false);
            dr->RefreshDuration();
        }
        else
        {
            int32 bp0 = want;
            owner->CastCustomSpell(owner, CG_SPELL_UNENDING_FURY_DR,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_cg_unending_fury::CalcPeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_cg_unending_fury::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  8. Undying Rage (201301-201303) — Below 20% HP: heal 5/10/15%
//     max HP instantly.  3 min ICD via CarnageMgr.
// ============================================================
class spell_cg_undying_rage : public AuraScript
{
    PrepareAuraScript(spell_cg_undying_rage);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* victim = eventInfo.GetActionTarget();
        if (!victim)
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        // Trigger only when the damage drops us under 20% HP
        return (victim->GetHealth() <= victim->GetMaxHealth() * 0.20f);
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* owner = GetTarget();
        if (!owner)
            return;
        Player* p = owner->ToPlayer();
        if (!p)
            return;

        uint32 now = getMSTime();
        if (!sCarnageMgr->CanUndyingRage(p->GetGUID(), now))
            return;

        int32 pct = aurEff->GetAmount() * 5; // 5/10/15
        int32 healAmt = static_cast<int32>(
            p->GetMaxHealth() * pct / 100);
        p->CastCustomSpell(p, 18790, &healAmt, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_cg_undying_rage::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_cg_undying_rage::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  9. Mortal Wounds debuff (201073) — Healing reduction.
//     Applied by Eviscerating Maul; this script just normalizes
//     amount and prevents stacking from multiple casters.
// ============================================================
class spell_cg_mortal_wounds_debuff : public AuraScript
{
    PrepareAuraScript(spell_cg_mortal_wounds_debuff);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*recalc*/)
    {
        // bp0 is set by caster; ensure negative
        amount = -std::abs(aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_cg_mortal_wounds_debuff::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_HEALING_PCT);
    }
};

// ============================================================
//  10. Blood Shield absorb (201075) — Caster-amount absorb.
// ============================================================
class spell_cg_blood_shield_absorb : public AuraScript
{
    PrepareAuraScript(spell_cg_blood_shield_absorb);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*recalc*/)
    {
        amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_cg_blood_shield_absorb::CalcAmount,
            EFFECT_0, SPELL_AURA_SCHOOL_ABSORB);
    }
};

// ============================================================
//  11. Crimson Rend (201251-201252) — Marker for Rending Claws
//      cap expansion.  No hook; presence is checked in core.
// ============================================================
class spell_cg_crimson_rend : public AuraScript
{
    PrepareAuraScript(spell_cg_crimson_rend);

    void Register() override { /* marker aura */ }
};

// ============================================================
//  12. Taste for Blood (201161-201162) — Marker for crit-vs-
//      bleeding bonus.  Checked inside spell_cg_rending_claws.
// ============================================================
class spell_cg_taste_for_blood : public AuraScript
{
    PrepareAuraScript(spell_cg_taste_for_blood);

    void Register() override { /* marker aura */ }
};

// ============================================================
//  13. Apex Predator (201321-201323) — Marker.  Eviscerating
//      Maul checks for it and rolls the double-damage chance.
// ============================================================
class spell_cg_apex_predator : public AuraScript
{
    PrepareAuraScript(spell_cg_apex_predator);

    void Register() override { /* marker aura */ }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_carnage_capstones()
{
    RegisterSpellScript(spell_cg_scent_of_blood);
    RegisterSpellScript(spell_cg_deep_wounds);
    RegisterSpellScript(spell_cg_battle_instincts);
    RegisterSpellScript(spell_cg_seismic_impact);
    RegisterSpellScript(spell_cg_aftershock);
    RegisterSpellScript(spell_cg_sanguine_fortitude);
    RegisterSpellScript(spell_cg_unending_fury);
    RegisterSpellScript(spell_cg_undying_rage);
    RegisterSpellScript(spell_cg_mortal_wounds_debuff);
    RegisterSpellScript(spell_cg_blood_shield_absorb);
    RegisterSpellScript(spell_cg_crimson_rend);
    RegisterSpellScript(spell_cg_taste_for_blood);
    RegisterSpellScript(spell_cg_apex_predator);
}
