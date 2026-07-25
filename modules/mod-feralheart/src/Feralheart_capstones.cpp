/*
 * CoffingQuest — mod-feralheart
 * Talent / Mastery / capstone-support scripts for the Feralheart tree.
 *
 * Scripts in this file:
 *   1.  spell_fh_predatory_swiftness — T4 proc: bleed ticks heal you
 *   2.  spell_fh_thrash              — T5 proc: melee applies AoE bleed
 *   3.  spell_fh_bloodfrenzy         — T5 proc: crits → energy + Bloodscent
 *   4.  spell_fh_primal_instinct     — T5: +crit vs bleeding targets
 *   5.  spell_fh_thrash_bleed        — Thrash AoE bleed helper (clamp)
 *   6.  spell_fh_swift_heal          — Predatory/Apex heal helper (clamp)
 *   7.  spell_fh_thick_hide          — T3: -dmg taken, gated on form
 *   8.  spell_fh_apex_mastery        — T6 Capstone Mastery (marker)
 *   9.  spell_fh_sharp_claws         — T1 marker (read by Rake via TalentRank)
 *   10. spell_fh_unbridled           — T7 marker (read by cap calc)
 */

#include "Feralheart.h"

// ============================================================
//  1. Predatory Swiftness (221171-221173) — T4.  Your bleed
//     periodic damage heals you for 10/20/30% of the tick.
//     Requires DBC ProcFlags = PROC_FLAG_DONE_PERIODIC (0x...) and
//     the proc gated here to bleed schools only.
// ============================================================
class spell_fh_predatory_swiftness : public AuraScript
{
    PrepareAuraScript(spell_fh_predatory_swiftness);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_SWIFT_HEAL });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Feralheart::InForm(actor))
            return false;
        SpellInfo const* s = eventInfo.GetSpellInfo();
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!s || !d || d->GetDamage() == 0)
            return false;
        // Only our bleeds (physical periodic damage from this module).
        if (s->Id != FH_SPELL_RAKE_BLEED &&
            s->Id != FH_SPELL_RIP_BLEED &&
            s->Id != FH_SPELL_THRASH_BLEED)
            return false;
        return true;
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
        // 10% per rank of the bleed tick healed back.
        int32 pct = aurEff->GetAmount() * 10;
        int32 heal = CalculatePct(static_cast<int32>(d->GetDamage()), pct);
        if (heal > 0)
            caster->CastCustomSpell(caster, FH_SPELL_SWIFT_HEAL,
                &heal, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_fh_predatory_swiftness::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_fh_predatory_swiftness::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  2. Thrash (221191-221195) — T5.  Melee strikes in Feralheart
//     Form have a 33/66/100% chance to apply a stacking AoE bleed
//     (221076) to up to 3 nearby enemies.  Requires DBC ProcFlags =
//     PROC_FLAG_DONE_MELEE_AUTO_ATTACK | DONE_SPELL_MELEE_DMG_CLASS.
// ============================================================
class spell_fh_thrash : public AuraScript
{
    PrepareAuraScript(spell_fh_thrash);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_THRASH_BLEED });
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster || !Feralheart::InForm(caster))
            return;
        Unit* primary = eventInfo.GetActionTarget();
        if (!primary || !primary->IsAlive())
            return;

        // 33% per rank chance.
        int32 chance = aurEff->GetAmount() * 33;
        if (!roll_chance_i(chance))
            return;

        // Bleed tick = 12% AP.
        int32 tick = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.12f);
        int32 bp0 = tick;

        std::list<Unit*> nearby;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(primary, caster, 8.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(primary, nearby, check);
        Cell::VisitObjects(primary, searcher, 8.0f);

        int hit = 0;
        // Always apply to the primary target first.
        caster->CastCustomSpell(primary, FH_SPELL_THRASH_BLEED,
            &bp0, nullptr, nullptr, true);
        for (Unit* t : nearby)
        {
            if (t == primary || !t->IsAlive())
                continue;
            caster->CastCustomSpell(t, FH_SPELL_THRASH_BLEED,
                &bp0, nullptr, nullptr, true);
            if (++hit >= 3)
                break;
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_fh_thrash::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Bloodfrenzy (221201-221203) — T5.  Critical strikes in
//     Feralheart Form restore 4/8/12 energy and build a Bloodscent
//     stack.  Requires DBC ProcFlags = DONE melee/spell with
//     PROC_HIT gated to crit here.
// ============================================================
class spell_fh_bloodfrenzy : public AuraScript
{
    PrepareAuraScript(spell_fh_bloodfrenzy);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Feralheart::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        return (eventInfo.GetHitMask() & PROC_HIT_CRITICAL) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // 4 energy per rank.
        int32 energy = aurEff->GetAmount() * 4;
        if (energy > 0)
            player->ModifyPower(POWER_ENERGY, energy);

        // And a Bloodscent stack to keep the combo flowing.
        Feralheart::AddBloodscent(player, 1);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_fh_bloodfrenzy::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_fh_bloodfrenzy::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  4. Primal Instinct (221211-221213) — T5.  +3/6/9% melee crit
//     chance, but only against targets afflicted by one of your
//     bleeds.  DBC's MOD_CRIT_PCT can't condition on the target, so
//     each melee proc against a bleeding foe refreshes a short
//     self crit buff (221080) carrying the rank's crit value.
// ============================================================
class spell_fh_primal_instinct : public AuraScript
{
    PrepareAuraScript(spell_fh_primal_instinct);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ FH_SPELL_INSTINCT_CRIT });
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster || !Feralheart::InForm(caster))
            return;
        Unit* target = eventInfo.GetActionTarget();
        if (!target)
            return;

        ObjectGuid guid = caster->GetGUID();
        bool bleeding =
            target->GetAura(FH_SPELL_RAKE_BLEED, guid) ||
            target->GetAura(FH_SPELL_RIP_BLEED, guid) ||
            target->GetAura(FH_SPELL_THRASH_BLEED, guid);

        AuraEffect* cur = caster->GetAuraEffect(FH_SPELL_INSTINCT_CRIT, EFFECT_0);
        if (!bleeding)
        {
            // Let the buff lapse naturally when no bleed is present.
            return;
        }

        // 3% crit per rank, kept fresh while engaging a bleeding target.
        int32 pct = aurEff->GetAmount() * 3;
        if (cur)
        {
            if (cur->GetAmount() != pct)
                cur->ChangeAmount(pct, false);
            cur->GetBase()->RefreshDuration();
        }
        else
        {
            int32 bp0 = pct;
            caster->CastCustomSpell(caster, FH_SPELL_INSTINCT_CRIT,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_fh_primal_instinct::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  5. Thrash bleed (221076) — AoE bleed helper.  Caller passes the
//     per-tick amount via bp0; we ensure it is treated as physical
//     periodic damage and never negative.
// ============================================================
class spell_fh_thrash_bleed : public AuraScript
{
    PrepareAuraScript(spell_fh_thrash_bleed);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        amount = std::max<int32>(0, aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_fh_thrash_bleed::CalcAmount,
            EFFECT_0, SPELL_AURA_PERIODIC_DAMAGE);
    }
};

// ============================================================
//  6. Swift Heal (221077) — self-heal helper for Predatory
//     Swiftness and the Apex Predator leech.  Caller passes the
//     heal via bp0; clamp non-negative.
// ============================================================
class spell_fh_swift_heal : public SpellScript
{
    PrepareSpellScript(spell_fh_swift_heal);

    void HandleHeal(SpellEffIndex /*effIndex*/)
    {
        if (GetHitHeal() < 0)
            SetHitHeal(0);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_fh_swift_heal::HandleHeal, EFFECT_0, SPELL_EFFECT_HEAL);
    }
};

// ============================================================
//  7. Thick Hide (221151-221153) — T3.  -3/6/9% damage taken, but
//     only while in Feralheart Form.  DBC's MOD_DAMAGE_PERCENT_TAKEN
//     does the math; we zero it out of form.
// ============================================================
class spell_fh_thick_hide : public AuraScript
{
    PrepareAuraScript(spell_fh_thick_hide);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        amount = Feralheart::InForm(owner) ? aurEff->GetAmount() : 0;
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_fh_thick_hide::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  8. Apex Mastery (221241-221243) — T6 Capstone Mastery.  Marker.
//     -10/20/30% Apex Predator cooldown and +20/40/60% effect are
//     wired via DBC: two effects on each rank using
//     SPELL_AURA_ADD_PCT_MODIFIER (108) with EffectMiscValue
//     SPELLMOD_COOLDOWN (10) and SPELLMOD_EFFECT_2/duration, with
//     EffectSpellClassMask matched to Apex Predator (221009).  The
//     +damage portion is additionally read in the capstone tick via
//     Feralheart::TalentRank().
// ============================================================
class spell_fh_apex_mastery : public AuraScript
{
    PrepareAuraScript(spell_fh_apex_mastery);
    void Register() override { /* marker aura; logic in DBC + capstone tick */ }
};

// ============================================================
//  9. Sharp Claws (221101-221105) — T1 marker.  +2% bleed damage
//     per rank is read by spell_fh_rake via Feralheart::TalentRank().
// ============================================================
class spell_fh_sharp_claws : public AuraScript
{
    PrepareAuraScript(spell_fh_sharp_claws);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  10. Unbridled Ferocity (221251-221252) — T7 marker.  Raises the
//      Bloodscent cap by +1 per rank; the cap calculator in the
//      header reads this aura's presence directly via TalentRank.
// ============================================================
class spell_fh_unbridled : public AuraScript
{
    PrepareAuraScript(spell_fh_unbridled);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_feralheart_capstones()
{
    RegisterSpellScript(spell_fh_predatory_swiftness);
    RegisterSpellScript(spell_fh_thrash);
    RegisterSpellScript(spell_fh_bloodfrenzy);
    RegisterSpellScript(spell_fh_primal_instinct);
    RegisterSpellScript(spell_fh_thrash_bleed);
    RegisterSpellScript(spell_fh_swift_heal);
    RegisterSpellScript(spell_fh_thick_hide);
    RegisterSpellScript(spell_fh_apex_mastery);
    RegisterSpellScript(spell_fh_sharp_claws);
    RegisterSpellScript(spell_fh_unbridled);
}
