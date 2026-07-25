/*
 * CoffingQuest — mod-elune
 * Talent / Mastery / capstone scripts for the "Elune's Wrath" tree.
 *
 * Each script implements logic too complex for a pure DBC aura effect.
 * Final-rank scaling is read from the rank spell's BasePoints / stack
 * amount at runtime, so one script serves every rank of its talent.
 *
 * Registered scripts (12):
 *   1.  spell_el_natures_grace    — crit → cast-haste proc (Nature's Grace)
 *   2.  spell_el_owlkin_frenzy    — dmg taken → frenzy proc (Owlkin Frenzy)
 *   3.  spell_el_moonkin_aura     — crit → party mana proc (Moonkin Aura)
 *   4.  spell_el_genesis          — periodic-crit → self-heal proc (Genesis)
 *   5.  spell_el_sunfire          — Moonfire crit → nature DoT proc (Sunfire)
 *   6.  spell_el_celestial_focus  — nuke → micro-stun proc (Celestial Focus)
 *   7.  spell_el_lunar_guidance   — marker (DBC: SP from Intellect)
 *   8.  spell_el_gale_winds       — marker (read by Starfall in core)
 *   9.  spell_el_moonfury         — marker (DBC: +arcane/nature spell dmg)
 *   10. spell_el_lunar_mastery    — CAPSTONE MASTERY marker (DBC modifiers)
 *   11. spell_el_celestial_alignment — CAPSTONE (every nuke empowered + shield)
 *   12. spell_el_lunar_shield     — Celestial Alignment absorb-shield helper
 */

#include "Elune.h"
#include "SharedDefines.h"
#include "Group.h"
#include "GroupReference.h"
#include "Random.h"
#include "Timer.h"

// ============================================================
//  1. Nature's Grace (223151-223153) — A spell critical in form
//     grants a short cast-haste buff (223075).  33/66/100% proc
//     chance by rank, 3s internal cooldown so it can't chain.
//     Requires DBC ProcFlags = PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS.
// ============================================================
class spell_el_natures_grace : public AuraScript
{
    PrepareAuraScript(spell_el_natures_grace);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_NATURES_GRACE_BUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Elune::InForm(actor))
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
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // 33% per rank chance.
        int32 chance = aurEff->GetAmount() * 33;
        if (!roll_chance_i(chance))
            return;
        uint32 now = getMSTime();
        if (!sEluneMgr->CanNaturesGrace(player->GetGUID(), now))
            return;
        caster->CastSpell(caster, EL_SPELL_NATURES_GRACE_BUFF, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_el_natures_grace::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_el_natures_grace::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  2. Owlkin Frenzy (223181-223183) — Taking direct damage in form
//     has a chance to send you into a frenzy: instant-cast + bonus
//     spell power for 8s (223074).  15/30/45% proc chance by rank.
//     Requires DBC ProcFlags = PROC_FLAG_TAKEN_DAMAGE.
// ============================================================
class spell_el_owlkin_frenzy : public AuraScript
{
    PrepareAuraScript(spell_el_owlkin_frenzy);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_OWLKIN_FRENZY_BUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* victim = eventInfo.GetActionTarget();
        if (!victim || !Elune::InForm(victim))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        int32 chance = aurEff->GetAmount() * 15; // R1=15, R2=30, R3=45
        if (!roll_chance_i(chance))
            return;
        caster->CastSpell(caster, EL_SPELL_OWLKIN_FRENZY_BUFF, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_el_owlkin_frenzy::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_el_owlkin_frenzy::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  3. Moonkin Aura (223171-223173) — Your spell crits restore mana
//     to you and nearby party members (223077).  Restores 1/2/3% of
//     base mana per rank.  Requires DBC ProcFlags =
//     PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS.
// ============================================================
class spell_el_moonkin_aura : public AuraScript
{
    PrepareAuraScript(spell_el_moonkin_aura);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_MOONKIN_RESTORE });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Elune::InForm(actor))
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
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        int32 pct = aurEff->GetAmount();               // 1/2/3
        int32 mana = CalculatePct(int32(player->GetCreateMana()), pct);
        if (mana <= 0)
            return;

        auto restore = [&](Player* p)
        {
            int32 bp0 = mana;
            p->CastCustomSpell(p, EL_SPELL_MOONKIN_RESTORE,
                &bp0, nullptr, nullptr, true);
        };

        restore(player);
        if (Group* grp = player->GetGroup())
        {
            for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
            {
                Player* member = ref->GetSource();
                if (!member || member == player || !member->IsAlive())
                    continue;
                if (member->getPowerType() != POWER_MANA)
                    continue;
                if (member->GetDistance(player) <= 30.0f)
                    restore(member);
            }
        }
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_el_moonkin_aura::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_el_moonkin_aura::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  4. Genesis (223141-223143) — Your periodic arcane/nature damage
//     can crit, and a fraction of that damage heals you (223078).
//     Heals 10/20/30% of the periodic tick by rank.  Requires DBC
//     ProcFlags = PROC_FLAG_DONE_PERIODIC.
// ============================================================
class spell_el_genesis : public AuraScript
{
    PrepareAuraScript(spell_el_genesis);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_GENERIC_HEAL });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Elune::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        uint32 mask = d->GetSchoolMask();
        return (mask & (SPELL_SCHOOL_MASK_ARCANE | SPELL_SCHOOL_MASK_NATURE)) != 0;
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
        int32 pct = aurEff->GetAmount() * 10;          // 10/20/30
        int32 heal = CalculatePct(int32(d->GetDamage()), pct);
        if (heal <= 0)
            return;
        caster->CastCustomSpell(caster, EL_SPELL_GENERIC_HEAL,
            &heal, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_el_genesis::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_el_genesis::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  5. Sunfire (223211-223212) — A CRITICAL Moonfire impact also
//     applies the Sunfire nature DoT (223072).  Crit is read here
//     from ProcEventInfo (the SpellScript can't see it cleanly).
//     R1 50% / R2 100% chance.  Requires DBC ProcFlags =
//     PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS.
// ============================================================
class spell_el_sunfire : public AuraScript
{
    PrepareAuraScript(spell_el_sunfire);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_SUNFIRE_DOT });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Elune::InForm(actor))
            return false;
        SpellInfo const* s = eventInfo.GetSpellInfo();
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!s || !d)
            return false;
        // Only a Moonfire impact (not the DoT) that critically hits.
        if (s->Id != EL_SPELL_MOONFIRE && s->Id != EL_SPELL_MOONFIRE_R1)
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
        int32 chance = aurEff->GetAmount() * 50;       // R1=50, R2=100
        if (!roll_chance_i(chance))
            return;
        caster->CastSpell(target, EL_SPELL_SUNFIRE_DOT, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_el_sunfire::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_el_sunfire::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  6. Celestial Focus (223241-223243) — Your Starsurge / Wrath of
//     Elune have a chance to daze-stun the target briefly (uses the
//     generic 99 Stun via a short cast).  Also grants passive crit
//     (the +crit is on the talent via DBC MOD_SPELL_CRIT_CHANCE).
//     5/10/15% proc chance.  Requires DBC ProcFlags =
//     PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS.
// ============================================================
class spell_el_celestial_focus : public AuraScript
{
    PrepareAuraScript(spell_el_celestial_focus);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Elune::InForm(actor))
            return false;
        SpellInfo const* s = eventInfo.GetSpellInfo();
        if (!s)
            return false;
        // Only the two big direct nukes can daze.
        return s->Id == EL_SPELL_STARSURGE || s->Id == EL_SPELL_STARSURGE_R1
            || s->Id == EL_SPELL_WRATH_BEAM_TICK;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;
        int32 chance = aurEff->GetAmount() * 5;        // 5/10/15
        if (!roll_chance_i(chance))
            return;
        // 65929 = a short 1s stun used widely on 3.3.5 cores.
        caster->CastSpell(target, 65929, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_el_celestial_focus::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_el_celestial_focus::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  7. Lunar Guidance (223101-223105) — MARKER.  "+5/10/15/20/25%
//     of Intellect as spell power" is wired purely in DBC via
//     SPELL_AURA_MOD_SPELL_DAMAGE_OF_STAT_PERCENT (174) with
//     EffectMiscValue = STAT_INTELLECT (3) on each rank.  No hook.
// ============================================================
class spell_el_lunar_guidance : public AuraScript
{
    PrepareAuraScript(spell_el_lunar_guidance);
    void Register() override { /* marker aura; DBC does the work */ }
};

// ============================================================
//  8. Gale Winds (223201-223203) — MARKER.  Its stack count is read
//     by spell_el_starfall in the core file to widen the radius and
//     add stars per tick.  No hook needed here.
// ============================================================
class spell_el_gale_winds : public AuraScript
{
    PrepareAuraScript(spell_el_gale_winds);
    void Register() override { /* marker aura; read by Starfall */ }
};

// ============================================================
//  9. Moonfury (223251-223255) — MARKER.  "+2/4/6/8/10% arcane and
//     nature spell damage" is wired in DBC via two
//     SPELL_AURA_MOD_DAMAGE_PERCENT_DONE (79) effects with
//     EffectMiscValue school masks Arcane (64) and Nature (8).
// ============================================================
class spell_el_moonfury : public AuraScript
{
    PrepareAuraScript(spell_el_moonfury);
    void Register() override { /* marker aura; DBC does the work */ }
};

// ============================================================
//  10. Lunar Mastery (223261-223263) — CAPSTONE MASTERY.  MARKER.
//      -10/20/30% Celestial Alignment cooldown AND +20/40/60%
//      Celestial Alignment effect (duration) is wired in DBC via two
//      SPELL_AURA_ADD_PCT_MODIFIER (108) effects with EffectMiscValue
//      SPELLMOD_COOLDOWN (10) and SPELLMOD_DURATION (8), each
//      EffectSpellClassMask matched to Celestial Alignment.
// ============================================================
class spell_el_lunar_mastery : public AuraScript
{
    PrepareAuraScript(spell_el_lunar_mastery);
    void Register() override { /* marker aura; DBC SPELLMOD does the work */ }
};

// ============================================================
//  11. Celestial Alignment (223009 / rank 223271) — CAPSTONE.
//      For its duration every nuke is treated as empowered (no meter
//      needed) and the Druid is wrapped in a lunar absorb shield
//      (223076) sized from spell power.  Sets the Mgr alignment flag
//      so Elune::ConsumeEmpower returns true throughout, then clears
//      it (and any leftover Eclipse) on expiry.
// ============================================================
class spell_el_celestial_alignment : public AuraScript
{
    PrepareAuraScript(spell_el_celestial_alignment);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_LUNAR_SHIELD });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        sEluneMgr->SetAlignment(player->GetGUID(), true);

        // Lunar shield: absorb = spell power * 4 (a chunky panic button).
        int32 shield = Elune::SpellBonus(player, 4.0f);
        if (shield < 1)
            shield = 1;
        int32 bp0 = shield;
        player->CastCustomSpell(player, EL_SPELL_LUNAR_SHIELD,
            &bp0, nullptr, nullptr, true);

        // Prime the Eclipse meter so the very first nuke also splashes.
        Elune::AddEclipse(player, 5);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        if (Player* player = owner->ToPlayer())
        {
            sEluneMgr->SetAlignment(player->GetGUID(), false);
            sEluneMgr->SetEmpowered(player->GetGUID(), false);
        }
        owner->RemoveAurasDueToSpell(EL_SPELL_LUNAR_SHIELD);
        owner->RemoveAurasDueToSpell(EL_SPELL_ECLIPSE);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_el_celestial_alignment::OnApply, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_el_celestial_alignment::OnRemove, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  12. Lunar Shield (223076) — Celestial Alignment absorb helper.
//      Clamps the script-supplied absorb amount onto EFFECT_0.
// ============================================================
class spell_el_lunar_shield : public AuraScript
{
    PrepareAuraScript(spell_el_lunar_shield);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        // Honour the caster-supplied bp0 (spell-power-scaled absorb).
        amount = std::abs(aurEff->GetAmount());
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_el_lunar_shield::CalcAmount,
            EFFECT_0, SPELL_AURA_SCHOOL_ABSORB);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_elune_capstones()
{
    RegisterSpellScript(spell_el_natures_grace);
    RegisterSpellScript(spell_el_owlkin_frenzy);
    RegisterSpellScript(spell_el_moonkin_aura);
    RegisterSpellScript(spell_el_genesis);
    RegisterSpellScript(spell_el_sunfire);
    RegisterSpellScript(spell_el_celestial_focus);
    RegisterSpellScript(spell_el_lunar_guidance);
    RegisterSpellScript(spell_el_gale_winds);
    RegisterSpellScript(spell_el_moonfury);
    RegisterSpellScript(spell_el_lunar_mastery);
    RegisterSpellScript(spell_el_celestial_alignment);
    RegisterSpellScript(spell_el_lunar_shield);
}
