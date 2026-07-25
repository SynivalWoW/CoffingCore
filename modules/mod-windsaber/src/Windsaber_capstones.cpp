/*
 * CoffingQuest — mod-windsaber
 * Capstone / passive support scripts for the Windsaber tree.
 *
 * 14 registered scripts.  Each implements logic too complex
 * for pure DBC aura effects.  Final-rank capstone bonuses are
 * folded into the rank-spell script of their talent line.
 */

#include "Windsaber.h"

// ============================================================
//  1. Primal Gust (200111-200113) — Melee hits have 5/10/15%
//     chance to deal bonus Nature damage equal to 10% AP.
// ============================================================
class spell_ws_primal_gust : public AuraScript
{
    PrepareAuraScript(spell_ws_primal_gust);

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        // Form gate: only in Windsaber Form
        if (!caster->HasAura(WS_SPELL_FORM))
            return;

        // Chance scales with effect base points (5/10/15)
        int32 chance = aurEff->GetAmount();
        if (!roll_chance_i(chance))
            return;

        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.10f);
        Windsaber::DealScriptDamage(caster, target, dmg,
            SPELL_SCHOOL_MASK_NATURE, GetSpellInfo());
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ws_primal_gust::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  2. Howling Winds (200131-200133) — Crits in Windsaber Form
//     grant 5% haste for 8s (33/66/100% proc chance).
// ============================================================
class spell_ws_howling_winds : public AuraScript
{
    PrepareAuraScript(spell_ws_howling_winds);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ WS_SPELL_HOWLING_WINDS_BUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !actor->HasAura(WS_SPELL_FORM))
            return false;
        DamageInfo* dmg = eventInfo.GetDamageInfo();
        if (!dmg)
            return false;
        return (dmg->GetHitMask() & PROC_HIT_CRITICAL) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        int32 chance = aurEff->GetAmount();
        if (!roll_chance_i(chance))
            return;

        caster->CastSpell(caster, WS_SPELL_HOWLING_WINDS_BUFF, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ws_howling_winds::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ws_howling_winds::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  3. Typhoon Slash (200191-200195) — Melee hits deal 1.8-9% AP
//     as Nature to up to 3 nearby enemies + adds to Windfury proc.
// ============================================================
class spell_ws_typhoon_slash : public AuraScript
{
    PrepareAuraScript(spell_ws_typhoon_slash);

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        if (!caster->HasAura(WS_SPELL_FORM))
            return;

        Unit* primary = eventInfo.GetActionTarget();
        if (!primary)
            return;

        // Rank gives 1.8/3.6/5.4/7.2/9.0% AP per hit
        int32 ranks = aurEff->GetAmount();
        float apMul = ranks * 0.018f;
        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * apMul);

        std::list<Unit*> nearby;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(primary, caster, 8.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(primary, nearby, check);
        Cell::VisitObjects(primary, searcher, 8.0f);

        int hit = 0;
        for (Unit* t : nearby)
        {
            if (t == primary || !t->IsAlive())
                continue;
            Windsaber::DealScriptDamage(caster, t, dmg,
                SPELL_SCHOOL_MASK_NATURE, GetSpellInfo());
            if (++hit >= 3)
                break;
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ws_typhoon_slash::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  4. Storm's Embrace (200211-200213) — Nature dmg heals you
//     5/10/15% of damage dealt.  Listens for spell-damage proc.
// ============================================================
class spell_ws_storms_embrace : public AuraScript
{
    PrepareAuraScript(spell_ws_storms_embrace);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        return (d->GetSchoolMask() & SPELL_SCHOOL_MASK_NATURE) != 0
               && d->GetDamage() > 0;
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

        int32 pct = aurEff->GetAmount();
        int32 amt = CalculatePct(d->GetDamage(), pct);
        if (amt > 0)
            caster->CastCustomSpell(caster, 18790, &amt, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ws_storms_embrace::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ws_storms_embrace::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  5. Cyclone Fury buff (200073) — Tracks consumption: removes a
//     charge per melee crit until 3 crits land.  WindsaberMgr
//     owns the count; this aura also exposes the +crit buff.
// ============================================================
class spell_ws_cyclone_fury_buff : public AuraScript
{
    PrepareAuraScript(spell_ws_cyclone_fury_buff);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        // Trigger on any melee swing attempt (we consume the charge
        // for buffed crit chance regardless of whether it crit).
        return (d->GetAttackType() == BASE_ATTACK
                || d->GetAttackType() == OFF_ATTACK);
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        ObjectGuid guid = caster->GetGUID();
        uint8 charges = sWindsaberMgr->GetCycloneCharges(guid);
        if (charges == 0)
        {
            caster->RemoveAurasDueToSpell(WS_SPELL_CYCLONE_FURY_BUFF);
            return;
        }
        sWindsaberMgr->SetCycloneCharges(guid, charges - 1);
        if (charges - 1 == 0)
            caster->RemoveAurasDueToSpell(WS_SPELL_CYCLONE_FURY_BUFF);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ws_cyclone_fury_buff::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ws_cyclone_fury_buff::HandleProc,
            EFFECT_0, SPELL_AURA_MOD_CRIT_PCT);
    }
};

// ============================================================
//  6. Gust Barrier (200241-200242) — Taking damage in Windsaber
//     Form: 10/20% chance to gain absorb shield = 5% AP for 8s.
//     10s ICD enforced via WindsaberMgr.
// ============================================================
class spell_ws_gust_barrier : public AuraScript
{
    PrepareAuraScript(spell_ws_gust_barrier);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ WS_SPELL_GUST_BARRIER_SHIELD });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActionTarget();
        return actor && actor->HasAura(WS_SPELL_FORM)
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

        int32 chance = aurEff->GetAmount() * 10; // R1=10, R2=20
        if (!roll_chance_i(chance))
            return;

        uint32 now = getMSTime();
        if (!sWindsaberMgr->CanGustBarrier(player->GetGUID(), now))
            return;

        int32 shield = static_cast<int32>(
            player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.05f);
        int32 bp0 = shield;
        player->CastCustomSpell(player, WS_SPELL_GUST_BARRIER_SHIELD,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ws_gust_barrier::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ws_gust_barrier::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  7. Wind's Favor (200261-200262) — Marker only.  Reducing the
//     Zephyr Rush cooldown by 3/6s is correctly done via DBC:
//     change the talent ranks' EffectApplyAuraName to
//     SPELL_AURA_ADD_FLAT_MODIFIER (107), EffectMiscValue to
//     SPELLMOD_COOLDOWN (10), set EffectSpellClassMask to match
//     Zephyr Rush, and BasePoints to -3000/-6000.  Engine then
//     applies the modifier automatically on each cast.
// ============================================================
class spell_ws_winds_favor : public AuraScript
{
    PrepareAuraScript(spell_ws_winds_favor);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  8. Eternal Tempest (200291-200293) — Gale Force stacks also
//     grant 1/2/3% haste per stack.  Periodically sync with the
//     Gale Force buff stack count.
// ============================================================
class spell_ws_eternal_tempest : public AuraScript
{
    PrepareAuraScript(spell_ws_eternal_tempest);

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

        int32 perStack = aurEff->GetAmount();
        Aura* gf = p->GetAura(WS_SPELL_GALE_FORCE_BUFF);
        int32 want = gf ? gf->GetStackAmount() * perStack : 0;

        Aura* cur = p->GetAura(WS_SPELL_ETERNAL_TEMPEST_HASTE);
        if (want <= 0)
        {
            if (cur)
                p->RemoveAurasDueToSpell(WS_SPELL_ETERNAL_TEMPEST_HASTE);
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
            p->CastCustomSpell(p, WS_SPELL_ETERNAL_TEMPEST_HASTE,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_ws_eternal_tempest::CalcPeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ws_eternal_tempest::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  9. Eye of the Storm (200171-200173) — -2/4/6% damage taken
//     in Windsaber Form.  DBC's MOD_DAMAGE_PERCENT_TAKEN does
//     the math; we gate it on the form aura.
// ============================================================
class spell_ws_eye_of_storm : public AuraScript
{
    PrepareAuraScript(spell_ws_eye_of_storm);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        // Negate the reduction when not in form
        if (!owner->HasAura(WS_SPELL_FORM))
            amount = 0;
        else
            amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_ws_eye_of_storm::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  10. Tempest Mastery (200311-200313) — Marker.  -10/20/30% CD
//      and +20/40/60% duration on Storm Surge are wired via DBC:
//      two AuraName effects on each talent rank using
//      SPELL_AURA_ADD_PCT_MODIFIER (108) with EffectMiscValue
//      SPELLMOD_COOLDOWN (10) and SPELLMOD_DURATION (8),
//      EffectSpellClassMask matched to Storm Surge.
// ============================================================
class spell_ws_tempest_mastery : public AuraScript
{
    PrepareAuraScript(spell_ws_tempest_mastery);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  11. Maelstrom Prowess (200221-200222) — Reduces Gale Force
//      required cap by 1/2.  Cap check lives in spell_ws_gale_force;
//      this script is a no-op marker (its presence is what the
//      cap calculator queries).
// ============================================================
class spell_ws_maelstrom_prowess : public AuraScript
{
    PrepareAuraScript(spell_ws_maelstrom_prowess);

    void Register() override { /* marker aura; no hooks */ }
};

// ============================================================
//  12a. Shredding Gale talent (200181-200182) — Procs on critical
//       Windstrike hits and applies the armor-reduction debuff.
//       Requires DBC ProcFlags = PROC_FLAG_DONE_SPELL_MELEE_DMG_CLASS
//       (0x4) on the talent rank spell.
// ============================================================
class spell_ws_shredding_gale : public AuraScript
{
    PrepareAuraScript(spell_ws_shredding_gale);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ WS_SPELL_SHREDDING_GALE_DEBUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        SpellInfo const* s = eventInfo.GetSpellInfo();
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!s || !d)
            return false;
        if (s->Id != WS_SPELL_WINDSTRIKE)
            return false;
        return (d->GetHitMask() & PROC_HIT_CRITICAL) != 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;
        // 4% per rank
        int32 pct = aurEff->GetAmount() * 4;
        int32 bp0 = pct;
        caster->CastCustomSpell(target, WS_SPELL_SHREDDING_GALE_DEBUFF,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ws_shredding_gale::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ws_shredding_gale::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  12b. Shredding Gale debuff (200071) — applied by spell_ws_shredding_gale.
//       Sunder-style armor reduction.  Hidden helper.
// ============================================================
class spell_ws_shredding_gale_debuff : public AuraScript
{
    PrepareAuraScript(spell_ws_shredding_gale_debuff);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        // bp0 is set by the caller from the talent rank
        amount = -std::abs(aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_ws_shredding_gale_debuff::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_RESISTANCE_PCT);
    }
};

// ============================================================
//  13. Wind Walker (200301-200302) — pure passive marker.  The
//      grant logic lives in Windsaber_PlayerScript inside the
//      core file.  This script merely registers presence and
//      logs validation.
// ============================================================
class spell_ws_wind_walker : public AuraScript
{
    PrepareAuraScript(spell_ws_wind_walker);

    void Register() override { /* marker aura */ }
};

// ============================================================
//  14. Stormcaller's Wrath (200251-200255) — Windfury extra
//      attacks deal +4/8/12/16/20% damage.  Marker aura whose
//      stack count is read by the Windfury proc in core.
// ============================================================
class spell_ws_stormcaller : public AuraScript
{
    PrepareAuraScript(spell_ws_stormcaller);

    void Register() override { /* marker aura */ }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_windsaber_capstones()
{
    RegisterSpellScript(spell_ws_primal_gust);
    RegisterSpellScript(spell_ws_howling_winds);
    RegisterSpellScript(spell_ws_typhoon_slash);
    RegisterSpellScript(spell_ws_storms_embrace);
    RegisterSpellScript(spell_ws_cyclone_fury_buff);
    RegisterSpellScript(spell_ws_gust_barrier);
    RegisterSpellScript(spell_ws_winds_favor);
    RegisterSpellScript(spell_ws_eternal_tempest);
    RegisterSpellScript(spell_ws_eye_of_storm);
    RegisterSpellScript(spell_ws_tempest_mastery);
    RegisterSpellScript(spell_ws_maelstrom_prowess);
    RegisterSpellScript(spell_ws_shredding_gale);
    RegisterSpellScript(spell_ws_shredding_gale_debuff);
    RegisterSpellScript(spell_ws_wind_walker);
    RegisterSpellScript(spell_ws_stormcaller);
}
