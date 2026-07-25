/*
 * CoffingQuest — mod-lichbane
 * Capstone / passive support scripts for the Lichbane (Warlich) tree.
 *
 * 12 registered scripts.  Each implements talent logic too complex for a
 * pure DBC aura effect (procs, form-gated stat tweaks, the Empowered-Rime
 * Mastery marker, and the Eternal-Frost haste mirror).  Final-rank capstone
 * bonuses are folded into the rank-spell script of their talent line.
 *
 * Pure-DBC talents (no script — handled entirely by their Spell.dbc record):
 *   Frostfever Mastery (226101-105)  MOD_DAMAGE_PERCENT_DONE, frost+shadow
 *   Necrotic Resilience(226111-113)  MOD_DAMAGE_PERCENT_TAKEN
 * These still appear in spells[]/talents[] of the structured spec, but they
 * carry no spell_script_names row.
 */

#include "Lichbane.h"

// ============================================================
//  1. Glacial Spike (226121-226122) — While in Warlich Form, Frost
//     damage has a 50/100% chance to detonate for bonus Frost equal
//     to 15% of the caster's frost spell power.
//     DBC ProcFlags: PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS.
// ============================================================
class spell_lb_glacial_spike : public AuraScript
{
    PrepareAuraScript(spell_lb_glacial_spike);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_GLACIAL_SPIKE_HIT });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Lichbane::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        return (d->GetSchoolMask() & SPELL_SCHOOL_MASK_FROST) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;

        int32 chance = aurEff->GetAmount() * 50;        // R1=50, R2=100
        if (!roll_chance_i(chance))
            return;

        int32 dmg = int32(caster->SpellBaseDamageBonusDone(
                              SPELL_SCHOOL_MASK_FROST) * 0.15f);
        if (dmg < 1)
            dmg = 1;
        caster->CastCustomSpell(target, LB_SPELL_GLACIAL_SPIKE_HIT,
            &dmg, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_lb_glacial_spike::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_lb_glacial_spike::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  2. Permafrost (226131-226133) — Frost/Shadow damage in Warlich
//     Form has a 12/24/36% chance to chill the target, slowing it by
//     50% for 6s (helper debuff 226072).
//     DBC ProcFlags: PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS.
// ============================================================
class spell_lb_permafrost : public AuraScript
{
    PrepareAuraScript(spell_lb_permafrost);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_PERMAFROST_SLOW });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Lichbane::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        return (d->GetSchoolMask() &
                (SPELL_SCHOOL_MASK_FROST | SPELL_SCHOOL_MASK_SHADOW)) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;

        int32 chance = aurEff->GetAmount() * 12;        // 12/24/36
        if (!roll_chance_i(chance))
            return;

        caster->CastSpell(target, LB_SPELL_PERMAFROST_SLOW, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_lb_permafrost::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_lb_permafrost::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Permafrost slow debuff (226072) — clamps the movement-slow to a
//     negative amount regardless of how the rank passes it.  Helper.
//     DBC: EFFECT_0 = MOD_DECREASE_SPEED.
// ============================================================
class spell_lb_permafrost_slow : public AuraScript
{
    PrepareAuraScript(spell_lb_permafrost_slow);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        // Force a 50% slow (negative).  DBC bp may be stored positive.
        int32 v = aurEff->GetAmount();
        amount = -std::abs(v ? v : 50);
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_lb_permafrost_slow::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DECREASE_SPEED);
    }
};

// ============================================================
//  4. Unholy Vigor (226141-226145) — +2/4/6/8/10% max health, but
//     ONLY while in Warlich Form.  DBC drives MOD_INCREASE_HEALTH_PERCENT;
//     we zero it out of form via the amount calculator.
// ============================================================
class spell_lb_unholy_vigor : public AuraScript
{
    PrepareAuraScript(spell_lb_unholy_vigor);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner || !Lichbane::InForm(owner))
            amount = 0;
        else
            amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_lb_unholy_vigor::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_INCREASE_HEALTH_PERCENT);
    }
};

// ============================================================
//  5. Soul Harvest (226151-226153) — marker.  The kill-triggered heal
//     and Rime pulse live in Lichbane_PlayerScript (core).  This script
//     exists so the rank aura validates and so the PlayerScript can
//     probe its stack count for the rank.
// ============================================================
class spell_lb_soul_harvest : public AuraScript
{
    PrepareAuraScript(spell_lb_soul_harvest);
    void Register() override { /* marker aura — logic in PlayerScript */ }
};

// ============================================================
//  6. Deathchill (226161-226163) — +5/10/15% spell crit chance, but only
//     while in Warlich Form.  DBC drives MOD_SPELL_CRIT_SCHOOL on the
//     helper buff 226076; the rank aura is a form-gated marker that
//     applies/removes that buff on a 1s self-check tick.
// ============================================================
class spell_lb_deathchill : public AuraScript
{
    PrepareAuraScript(spell_lb_deathchill);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_DEATHCHILL_CRIT });
    }

    void CalcPeriodic(AuraEffect const* /*aurEff*/, bool& isPeriodic, int32& amplitude)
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

        bool inForm = Lichbane::InForm(owner);
        Aura* buff = owner->GetAura(LB_SPELL_DEATHCHILL_CRIT);

        if (!inForm)
        {
            if (buff)
                owner->RemoveAurasDueToSpell(LB_SPELL_DEATHCHILL_CRIT);
            return;
        }

        int32 want = aurEff->GetAmount() * 5;            // 5/10/15
        if (buff)
        {
            if (AuraEffect* eff = buff->GetEffect(EFFECT_0))
                eff->ChangeAmount(want, false);
            buff->RefreshDuration();
        }
        else
        {
            int32 bp0 = want;
            owner->CastCustomSpell(owner, LB_SPELL_DEATHCHILL_CRIT,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_lb_deathchill::CalcPeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_lb_deathchill::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  7. Bone Shield Mastery (226171-226173) — marker.  The bonus charge
//     count is read by spell_lb_bone_armor (core).  No hooks needed.
// ============================================================
class spell_lb_bone_mastery : public AuraScript
{
    PrepareAuraScript(spell_lb_bone_mastery);
    void Register() override { /* marker aura — read by Bone Armor */ }
};

// ============================================================
//  8. Empowered Rime (226181-226183) — CAPSTONE MASTERY marker.
//     -10% CD per rank on the four actives is wired via DBC
//     ADD_PCT_MODIFIER (108) / SPELLMOD_COOLDOWN, EffectSpellClassMask
//     matched to Frost Lance + Shadow Reaper + Bone Armor + Soul Reaper.
//     +20% effect per rank is read at runtime by LB_MasteryEffectMul()
//     in Lichbane_core.cpp (probes this aura's stack count), so this
//     script only needs to validate and hold the aura.
// ============================================================
class spell_lb_empowered_rime : public AuraScript
{
    PrepareAuraScript(spell_lb_empowered_rime);
    void Register() override { /* marker aura — CD via DBC, effect via core */ }
};

// ============================================================
//  9. Chillblains (226191-226193) — When you SHATTER Rime (any active),
//     you also have a 33/66/100% chance to erupt a frost burst that
//     slows all enemies within 8yd by 50% for 4s.  Implemented as a
//     proc on taking frost damage from the shatter helpers, gated by
//     form; simpler and robust: proc on the Frost Nova helper landing.
//     DBC ProcFlags on the talent rank: PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS.
// ============================================================
class spell_lb_chillblains : public AuraScript
{
    PrepareAuraScript(spell_lb_chillblains);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_CHILLBLAINS_AOE });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Lichbane::InForm(actor))
            return false;
        SpellInfo const* s = eventInfo.GetSpellInfo();
        if (!s)
            return false;
        // Only the shatter bursts seed Chillblains.
        return s->Id == LB_SPELL_FROST_NOVA;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target)
            return;

        int32 chance = aurEff->GetAmount() * 33;        // 33/66/99(~100)
        if (chance >= 99)
            chance = 100;
        if (!roll_chance_i(chance))
            return;

        // AoE slow centred on the struck target.
        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(target, caster, 8.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(target, targets, check);
        Cell::VisitObjects(target, searcher, 8.0f);

        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            caster->CastSpell(t, LB_SPELL_CHILLBLAINS_AOE, true);
        }
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_lb_chillblains::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_lb_chillblains::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  10. Chillblains AoE slow (226073) — helper.  Clamp slow negative.
//      DBC: EFFECT_0 = MOD_DECREASE_SPEED.
// ============================================================
class spell_lb_chillblains_aoe : public AuraScript
{
    PrepareAuraScript(spell_lb_chillblains_aoe);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        int32 v = aurEff->GetAmount();
        amount = -std::abs(v ? v : 50);
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_lb_chillblains_aoe::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DECREASE_SPEED);
    }
};

// ============================================================
//  11. Necrotic Aegis (226201-226203) — Taking damage in Warlich Form
//      has a 10/20/30% chance to wrap you in a necrotic shield absorbing
//      6% of max health for 8s.  10s ICD via LichbaneMgr.
//      DBC ProcFlags on the rank: PROC_FLAG_TAKEN_DAMAGE.
// ============================================================
class spell_lb_necrotic_aegis : public AuraScript
{
    PrepareAuraScript(spell_lb_necrotic_aegis);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_NECROTIC_SHIELD });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // The aura owner is the one taking damage; gate on its form.
        Unit* owner = GetTarget();
        if (!owner || !Lichbane::InForm(owner))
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

        int32 chance = aurEff->GetAmount() * 10;        // 10/20/30
        if (!roll_chance_i(chance))
            return;

        uint32 now = getMSTime();
        if (!sLichbaneMgr->CanNecroticAegis(player->GetGUID(), now))
            return;

        int32 shield = int32(player->GetMaxHealth() * 0.06f);
        if (shield < 1)
            shield = 1;
        int32 bp0 = shield;
        player->CastCustomSpell(player, LB_SPELL_NECROTIC_SHIELD,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_lb_necrotic_aegis::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_lb_necrotic_aegis::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  12. Eternal Frost (226211-226215) — Each Rime stack also grants
//      1/2/3/4/5% spell haste (the talent's whole point: rewards
//      holding stacks).  A 1s self-tick syncs a haste mirror buff
//      (226079) to (stacks * perRank).  DBC drives MOD_DAMAGE_PERCENT_DONE
//      on the rank itself for the flat frost/shadow damage bump; the
//      haste mirror is the scripted half.
// ============================================================
class spell_lb_eternal_frost : public AuraScript
{
    PrepareAuraScript(spell_lb_eternal_frost);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_ETERNAL_FROST_HASTE });
    }

    void CalcPeriodic(AuraEffect const* /*aurEff*/, bool& isPeriodic, int32& amplitude)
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

        int32 perStack = aurEff->GetAmount();            // 1..5 (% per Rime stack)
        int32 stacks   = Lichbane::RimeStacks(p);
        int32 want = (Lichbane::InForm(p) ? stacks * perStack : 0);

        Aura* cur = p->GetAura(LB_SPELL_ETERNAL_FROST_HASTE);
        if (want <= 0)
        {
            if (cur)
                p->RemoveAurasDueToSpell(LB_SPELL_ETERNAL_FROST_HASTE);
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
            p->CastCustomSpell(p, LB_SPELL_ETERNAL_FROST_HASTE,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_lb_eternal_frost::CalcPeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_lb_eternal_frost::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_lichbane_capstones()
{
    RegisterSpellScript(spell_lb_glacial_spike);
    RegisterSpellScript(spell_lb_permafrost);
    RegisterSpellScript(spell_lb_permafrost_slow);
    RegisterSpellScript(spell_lb_unholy_vigor);
    RegisterSpellScript(spell_lb_soul_harvest);
    RegisterSpellScript(spell_lb_deathchill);
    RegisterSpellScript(spell_lb_bone_mastery);
    RegisterSpellScript(spell_lb_empowered_rime);
    RegisterSpellScript(spell_lb_chillblains);
    RegisterSpellScript(spell_lb_chillblains_aoe);
    RegisterSpellScript(spell_lb_necrotic_aegis);
    RegisterSpellScript(spell_lb_eternal_frost);
}
