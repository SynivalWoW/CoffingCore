/*
 * CoffingQuest — mod-voidbrute
 * Talent / Mastery / capstone scripts for the Void Brute tree (Warlock).
 *
 * Most talent ranks are pure DBC aura passives (handled entirely by the
 * orchestrator-injected Spell.dbc records — e.g. Void-Touched's flat Shadow
 * damage %, Brutish Vigor's max-health %, Unholy Sinew's attack power %).
 * The scripts here implement the talents whose behaviour is too dynamic for
 * a static aura: form-gated procs, stack-scaled bonuses, on-tick logic, the
 * Capstone Mastery, and the Voidheart Eruption capstone itself.
 *
 * Scripts:
 *   1. spell_vb_shadowflame        — Shadowflame Coating (T4 melee proc)
 *   2. spell_vb_soul_leech         — Soul Leech (T5 Shadow-damage lifesteal)
 *   3. spell_vb_void_barrier       — Void Barrier (T5 absorb on damage taken)
 *   4. spell_vb_dark_pact          — Dark Pact (T6 DR while Dread >= 3)
 *   5. spell_vb_malevolence        — Malevolence marker (read by Void Smash)
 *   6. spell_vb_void_mastery       — Capstone Mastery (T6) marker
 *   7. spell_vb_voidheart_eruption — Voidheart Eruption capstone (T7)
 *   8. spell_vb_engulfing_dread    — Engulfing Dread debuff (helper aura)
 *   9. spell_vb_void_barrier_shield— Void Barrier absorb (helper aura calc)
 */

#include "VoidBrute.h"
#include "Timer.h"

// ============================================================
//  1. Shadowflame Coating (228171-228173) — T4.  Melee strikes in
//     Void Form have a 10/20/30% chance to scorch the target for
//     Shadow damage (12% AP).  1.5s ICD via VoidBruteMgr so it cannot
//     chain off cleave hits.
//
//     DBC ProcFlags: PROC_FLAG_DONE_MELEE_AUTO_ATTACK |
//                    PROC_FLAG_DONE_SPELL_MELEE_DMG_CLASS.
// ============================================================
class spell_vb_shadowflame : public AuraScript
{
    PrepareAuraScript(spell_vb_shadowflame);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_SHADOWFLAME_PROC });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !VoidBrute::InForm(actor))
            return false;
        return eventInfo.GetActionTarget() && eventInfo.GetActionTarget()->IsAlive();
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        // chance = 10/20/30 — the bound rank's EFFECT_0 BasePoints carries it
        // (the script is attached to every rank id; each fires with its own
        // amount).  Fall back to the rank index if BasePoints were left blank.
        int32 chance = aurEff->GetAmount();
        if (chance <= 0)
            chance = VoidBrute::RankOf(caster, VB_SPELL_SHADOWFLAME_R3, 3) * 10;
        if (!roll_chance_i(chance))
            return;

        if (!sVoidBruteMgr->CanShadowflame(player->GetGUID(), getMSTime()))
            return;

        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.12f);
        if (dmg > 0)
            caster->CastCustomSpell(target, VB_SPELL_SHADOWFLAME_PROC,
                &dmg, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_vb_shadowflame::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_vb_shadowflame::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  2. Soul Leech (228201-228203) — T5.  Any Shadow damage you deal
//     heals you for 4/8/12% of the amount.  Proc-based; reads the
//     damage event's school + amount.
//
//     DBC ProcFlags: PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS_NEG |
//                    PROC_FLAG_DONE_PERIODIC.
// ============================================================
class spell_vb_soul_leech : public AuraScript
{
    PrepareAuraScript(spell_vb_soul_leech);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_DREAD_DRAIN_HEAL });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        return (d->GetSchoolMask() & SPELL_SCHOOL_MASK_SHADOW) != 0;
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

        int32 pct = aurEff->GetAmount();       // 4/8/12 from rank BasePoints
        if (pct <= 0)
            pct = VoidBrute::RankOf(caster, VB_SPELL_SOUL_LEECH_R3, 3) * 4;
        int32 heal = CalculatePct(int32(d->GetDamage()), pct);
        if (heal > 0)
            caster->CastCustomSpell(caster, VB_SPELL_DREAD_DRAIN_HEAL,
                &heal, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_vb_soul_leech::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_vb_soul_leech::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Void Barrier (228211-228212) — T5.  Taking damage in Void Form
//     has a 15/30% chance to wrap you in void energy, absorbing
//     damage equal to 6% of your max health for 8s.  10s ICD.
//
//     DBC ProcFlags: PROC_FLAG_TAKEN_DAMAGE.
// ============================================================
class spell_vb_void_barrier : public AuraScript
{
    PrepareAuraScript(spell_vb_void_barrier);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_VOID_BARRIER });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* victim = eventInfo.GetActionTarget();
        if (!victim || !VoidBrute::InForm(victim))
            return false;
        return eventInfo.GetDamageInfo() && eventInfo.GetDamageInfo()->GetDamage() > 0;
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

        // Rank BasePoints store 1/2; chance = rank * 15 (15% / 30%).
        int32 rank = aurEff->GetAmount();
        if (rank <= 0)
            rank = VoidBrute::RankOf(player, VB_SPELL_VOID_BARRIER_R2, 2);
        if (!roll_chance_i(rank * 15))
            return;

        if (!sVoidBruteMgr->CanVoidBarrier(player->GetGUID(), getMSTime()))
            return;

        int32 shield = CalculatePct(int32(player->GetMaxHealth()), 6);
        if (shield > 0)
            player->CastCustomSpell(player, VB_SPELL_VOID_BARRIER,
                &shield, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_vb_void_barrier::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_vb_void_barrier::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3b. Void Barrier shield (228075) — helper absorb.  bp0 (the shield
//      value) is supplied by the caster; this script clamps it to a
//      proper SCHOOL_ABSORB amount that soaks all damage schools.
// ============================================================
class spell_vb_void_barrier_shield : public AuraScript
{
    PrepareAuraScript(spell_vb_void_barrier_shield);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& canBeRecalculated)
    {
        canBeRecalculated = false;
        // Caster passed the absorb total via bp0; honour it as-is.
        if (aurEff->GetAmount() > 0)
            amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_vb_void_barrier_shield::CalcAmount,
            EFFECT_0, SPELL_AURA_SCHOOL_ABSORB);
    }
};

// ============================================================
//  4. Dark Pact (228231-228232) — T6.  While you hold 3+ Dread, you
//     take 4/8% less damage.  Implemented as a damage-taken aura whose
//     amount is recalculated against the live Dread count each time the
//     engine queries it (via a 0.5s periodic forced recalc).
// ============================================================
class spell_vb_dark_pact : public AuraScript
{
    PrepareAuraScript(spell_vb_dark_pact);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& canBeRecalculated)
    {
        canBeRecalculated = true;
        Unit* owner = GetUnitOwner();
        if (!owner || VoidBrute::GetDread(owner) < 3)
        {
            amount = 0;
            return;
        }
        // R1 = -4, R2 = -8 (stored positive in BasePoints; negate for DR)
        int32 perRank = aurEff->GetAmount();
        amount = -std::abs(perRank);
    }

    void CalcPeriodic(AuraEffect const* /*aurEff*/, bool& isPeriodic, int32& amplitude)
    {
        isPeriodic = true;
        amplitude = 500;  // re-evaluate the Dread gate twice a second
    }

    void HandlePeriodic(AuraEffect const* aurEff)
    {
        PreventDefaultAction();
        // Force the MOD_DAMAGE_PERCENT_TAKEN amount to recompute.
        const_cast<AuraEffect*>(aurEff)->RecalculateAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_vb_dark_pact::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_vb_dark_pact::CalcPeriodic,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_vb_dark_pact::HandlePeriodic,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  5. Malevolence (228151-228153) — T3 support.  Pure marker; the
//     per-stack Shadow-damage bonus is read by spell_vb_void_smash at
//     hit time.  No hooks needed (its effect amount carries the 2/4/6
//     per-Dread-stack value).
// ============================================================
class spell_vb_malevolence : public AuraScript
{
    PrepareAuraScript(spell_vb_malevolence);
    void Register() override { /* marker aura — read by Void Smash */ }
};

// ============================================================
//  6. Void Mastery (228241-228243) — T6 CAPSTONE MASTERY.  Marker.
//     The -10% CD per rank (30% max) and +20% effect per rank (60%
//     max) on Voidheart Eruption are wired in DBC: each rank carries
//     two SPELL_AURA_ADD_PCT_MODIFIER effects (EffectMiscValue
//     SPELLMOD_COOLDOWN (10) and SPELLMOD_EFFECT1/ALL_EFFECTS (12/23))
//     with EffectSpellClassMask matched to Voidheart Eruption.  The
//     capstone's tick handler ALSO reads this aura so the +effect
//     applies to the script-driven AP burst.
// ============================================================
class spell_vb_void_mastery : public AuraScript
{
    PrepareAuraScript(spell_vb_void_mastery);
    void Register() override { /* marker aura — read by capstone tick */ }
};

// ============================================================
//  7. Voidheart Eruption (228009) — T7 CAPSTONE.  Channelled void
//     detonation: a PERIODIC_DUMMY aura (~4s, 1s ticks) that erupts
//     Shadow damage in 8yd around the Warlock every tick and leeches a
//     portion back as healing.  Casting it consumes the full Dread bar
//     to empower (+50% per tick).  Void Mastery (T6) adds +20/40/60%
//     to every eruption tick.
// ============================================================
class spell_vb_voidheart_eruption : public SpellScript
{
    PrepareSpellScript(spell_vb_voidheart_eruption);

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;
        bool emp = VoidBrute::ConsumeMax(caster);
        sVoidBruteMgr->SetEruptionEmpowered(player->GetGUID(), emp);
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_vb_voidheart_eruption::HandleCast);
    }
};

class spell_vb_voidheart_eruption_aura : public AuraScript
{
    PrepareAuraScript(spell_vb_voidheart_eruption_aura);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_ERUPTION_DAMAGE, VB_SPELL_DREAD_DRAIN_HEAL });
    }

    // Returns the Void Mastery bonus percent (0/20/40/60) for a player.
    // Ranks are distinct ids (228241..228243); rank == which id is present.
    static int32 GetMasteryBonus(Player* player)
    {
        return VoidBrute::RankOf(player, VB_SPELL_VOID_MASTERY_R3, 3) * 20;
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        bool emp = sVoidBruteMgr->IsEruptionEmpowered(player->GetGUID());
        int32 masteryPct = GetMasteryBonus(player);

        int32 baseDmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * VoidBruteConst::ERUPTION_AP);
        baseDmg += static_cast<int32>(
            caster->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_SHADOW) * 0.30f);
        if (emp)
            baseDmg += CalculatePct(baseDmg, 50);
        if (masteryPct > 0)
            baseDmg += CalculatePct(baseDmg, masteryPct);
        if (baseDmg < 1)
            baseDmg = 1;

        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(
            caster, caster, VoidBruteConst::ERUPTION_RADIUS);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, VoidBruteConst::ERUPTION_RADIUS);

        int32 totalDealt = 0;
        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            Unit::DealDamage(caster, t, baseDmg, nullptr, SPELL_DIRECT_DAMAGE,
                SPELL_SCHOOL_MASK_SHADOW, GetSpellInfo(), false);
            totalDealt += baseDmg;
        }

        // Voidheart leech: heal for 10% of total Shadow damage erupted.
        if (int32 heal = CalculatePct(totalDealt, 10))
            caster->CastCustomSpell(caster, VB_SPELL_DREAD_DRAIN_HEAL,
                &heal, nullptr, nullptr, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            if (Player* p = owner->ToPlayer())
                sVoidBruteMgr->SetEruptionEmpowered(p->GetGUID(), false);
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_vb_voidheart_eruption_aura::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_vb_voidheart_eruption_aura::OnRemove,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  8. Engulfing Dread debuff (228076) — helper.  Damage-taken amp the
//     victim suffers (applied by Corrupting Howl with Engulfing Dread
//     R2).  bp0 carries the percent; we keep it positive (amp).
// ============================================================
class spell_vb_engulfing_dread : public AuraScript
{
    PrepareAuraScript(spell_vb_engulfing_dread);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& canBeRecalculated)
    {
        canBeRecalculated = false;
        if (aurEff->GetAmount() != 0)
            amount = std::abs(aurEff->GetAmount());  // positive = +damage taken
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_vb_engulfing_dread::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_voidbrute_capstones()
{
    RegisterSpellScript(spell_vb_shadowflame);
    RegisterSpellScript(spell_vb_soul_leech);
    RegisterSpellScript(spell_vb_void_barrier);
    RegisterSpellScript(spell_vb_void_barrier_shield);
    RegisterSpellScript(spell_vb_dark_pact);
    RegisterSpellScript(spell_vb_malevolence);
    RegisterSpellScript(spell_vb_void_mastery);
    RegisterSpellScript(spell_vb_voidheart_eruption);
    RegisterSpellScript(spell_vb_voidheart_eruption_aura);
    RegisterSpellScript(spell_vb_engulfing_dread);
}
