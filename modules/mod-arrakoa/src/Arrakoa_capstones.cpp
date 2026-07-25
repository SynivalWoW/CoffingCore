/*
 * CoffingQuest — mod-arrakoa
 * Capstone / talent support scripts for the Arrakoa tree.
 *
 * The core passive (Solace & Shadow, 224003) lives in Arrakoa_core.cpp.
 * This file holds every other scripted talent, the Solstice Mastery marker,
 * and the Convergence capstone.
 *
 * Talents whose entire effect is a plain DBC aura (flat stat / %-modifier /
 * cooldown modifier) still get a marker AuraScript so the spell_script_names
 * row resolves cleanly and so other scripts can probe rank via HasAura.
 *
 * Registered scripts:
 *   1.  spell_ak_resolve            — Feathered Resolve (T1, marker: +mana/+SP via DBC)
 *   2.  spell_ak_solar_affinity     — Solar Affinity (T1, marker: +healing via DBC)
 *   3.  spell_ak_lunar_affinity     — Lunar Affinity (T2, marker: +shadow dmg via DBC)
 *   4.  spell_ak_radiant_plumage    — Radiant Plumage (T2, proc heal pulse)
 *   5.  spell_ak_umbral_talons      — Umbral Talons (T2, proc shadow DoT)
 *   6.  spell_ak_twin_cresting      — Twin Cresting (T3, marker; logic in core passive)
 *   7.  spell_ak_plumed_swift       — Plumed Swiftness (T3, marker: Dive CD via DBC)
 *   8.  spell_ak_duality            — Feathered Duality (T4, marker; logic in form script)
 *   9.  spell_ak_sunfire_mantle     — Sunfire Mantle (T4, reflect holy when struck)
 *   10. spell_ak_piercing_gloom     — Piercing Gloom (T4, marker: resist pen via DBC)
 *   11. spell_ak_equinox_veil       — Equinox Veil (T5, 5-stack pool grants haste)
 *   12. spell_ak_wingbeat_barrier   — Wingbeat Barrier (T5, marker; logic in dive script)
 *   13. spell_ak_eclipsing_strikes  — Eclipsing Strikes (T5, marker; logic in nova script)
 *   14. spell_ak_solstice_mastery   — Solstice Mastery (T6 CAPSTONE MASTERY marker)
 *   15. spell_ak_convalescence      — Feathered Convalescence (T6, marker: +spirit via DBC)
 *   16. spell_ak_sunkeeper          — Aspect of the Sunkeeper (T7, marker; gates capstone)
 *   17. spell_ak_voidcaller         — Shade of the Voidcaller (T7, marker; gates capstone)
 *   18. spell_ak_capstone           — Convergence (T7 CAPSTONE, form-adaptive periodic)
 */

#include "Arrakoa.h"

// ============================================================
//  1. Feathered Resolve (224100-224102) — T1.  +mana / +spell power.
//     Fully DBC (MOD_MANA / MOD_SPELL_DAMAGE_DONE).  Marker only.
// ============================================================
class spell_ak_resolve : public AuraScript
{
    PrepareAuraScript(spell_ak_resolve);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  2. Solar Affinity (224103-224105) — T1.  +healing done while in Aspect.
//     DBC MOD_HEALING_DONE_PERCENT; we gate it on the Aspect form.
// ============================================================
class spell_ak_solar_affinity : public AuraScript
{
    PrepareAuraScript(spell_ak_solar_affinity);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner || !Arrakoa::InAspect(owner))
            amount = 0;
        else
            amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_ak_solar_affinity::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_HEALING_DONE_PERCENT);
    }
};

// ============================================================
//  3. Lunar Affinity (224106-224108) — T2.  +shadow damage while in Shade.
//     DBC MOD_DAMAGE_PERCENT_DONE (shadow school); gated on Shade form.
// ============================================================
class spell_ak_lunar_affinity : public AuraScript
{
    PrepareAuraScript(spell_ak_lunar_affinity);

    void CalcAmount(AuraEffect const* aurEff, int32& amount, bool& /*canBeRecalc*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner || !Arrakoa::InShade(owner))
            amount = 0;
        else
            amount = aurEff->GetAmount();
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_ak_lunar_affinity::CalcAmount,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_DONE);
    }
};

// ============================================================
//  4. Radiant Plumage (224109-224111) — T2.  While in Aspect, your heals have
//     a 10/20/30% chance to also pulse a small holy heal to the same target.
//     Requires DBC ProcFlags = heal-done.
// ============================================================
class spell_ak_radiant_plumage : public AuraScript
{
    PrepareAuraScript(spell_ak_radiant_plumage);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_RADIANCE_HEAL });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Arrakoa::InAspect(actor))
            return false;
        return eventInfo.GetHealInfo() && eventInfo.GetHealInfo()->GetHeal() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        // 10% per rank.
        int32 chance = aurEff->GetAmount();
        if (chance <= 0)
            chance = 10;
        if (!roll_chance_i(chance))
            return;

        Unit* tgt = eventInfo.GetActionTarget();
        if (!tgt || !tgt->IsAlive())
            tgt = caster;
        caster->CastSpell(tgt, AK_SPELL_RADIANCE_HEAL, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ak_radiant_plumage::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ak_radiant_plumage::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  5. Umbral Talons (224112-224114) — T2.  While in Shade, your damaging hits
//     have a 10/20/30% chance to apply / refresh a shadow DoT (224074).
//     Requires DBC ProcFlags = spell/melee damage done.
// ============================================================
class spell_ak_umbral_talons : public AuraScript
{
    PrepareAuraScript(spell_ak_umbral_talons);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_UMBRAL_DOT });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Arrakoa::InShade(actor))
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
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        int32 chance = aurEff->GetAmount();
        if (chance <= 0)
            chance = 10;
        if (!roll_chance_i(chance))
            return;

        caster->CastSpell(target, AK_SPELL_UMBRAL_DOT, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ak_umbral_talons::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ak_umbral_talons::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  6. Twin Cresting (224115-224116) — T3.  Critical heals/hits bank a second
//     Sun/Shadow stack.  The grant logic lives in the core passive
//     (spell_ak_core) which probes this talent's rank; marker only here.
// ============================================================
class spell_ak_twin_cresting : public AuraScript
{
    PrepareAuraScript(spell_ak_twin_cresting);
    void Register() override { /* marker aura; logic in spell_ak_core */ }
};

// ============================================================
//  7. Plumed Swiftness (224117-224118) — T3.  -Cooldown on Sunfeather Dive and
//     +movement speed while a form is active.  DBC ADD_FLAT_MODIFIER
//     (SPELLMOD_COOLDOWN on Dive) + MOD_SPEED_ALWAYS.  Marker only.
// ============================================================
class spell_ak_plumed_swift : public AuraScript
{
    PrepareAuraScript(spell_ak_plumed_swift);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  8. Feathered Duality (224119-224121) — T4.  Swapping forms grants an absorb.
//     Shield cast + ICD live in the form script (spell_ak_form); marker here.
// ============================================================
class spell_ak_duality : public AuraScript
{
    PrepareAuraScript(spell_ak_duality);
    void Register() override { /* marker aura; logic in spell_ak_form */ }
};

// ============================================================
//  9. Sunfire Mantle (224122-224124) — T4.  While in Aspect, being struck has a
//     15/30/45% chance to scorch the attacker for holy damage (224076).
//     Requires DBC ProcFlags = taken melee/spell damage.
// ============================================================
class spell_ak_sunfire_mantle : public AuraScript
{
    PrepareAuraScript(spell_ak_sunfire_mantle);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_SUNFIRE_DMG });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* victim = eventInfo.GetActionTarget();   // the one being hit (us)
        if (!victim || !Arrakoa::InAspect(victim))
            return false;
        return eventInfo.GetDamageInfo() && eventInfo.GetDamageInfo()->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* owner = GetTarget();
        if (!owner)
            return;
        Unit* attacker = eventInfo.GetActor();
        if (!attacker || !attacker->IsAlive() || !owner->IsValidAttackTarget(attacker))
            return;

        // 15% per rank.
        int32 chance = aurEff->GetAmount();
        if (chance <= 0)
            chance = 15;
        if (!roll_chance_i(chance))
            return;

        owner->CastSpell(attacker, AK_SPELL_SUNFIRE_DMG, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ak_sunfire_mantle::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ak_sunfire_mantle::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  10. Piercing Gloom (224125-224126) — T4.  Shade damage ignores a portion of
//      the target's shadow resistance.  Modeled in DBC via the helper spells'
//      school/attributes plus a MOD_IGNORE_TARGET_RESIST effect; marker here.
// ============================================================
class spell_ak_piercing_gloom : public AuraScript
{
    PrepareAuraScript(spell_ak_piercing_gloom);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  11. Equinox Veil (224127-224129) — T5.  Whenever the Sun/Shadow pool hits 5
//      stacks you gain 4/8/12% haste for a short time (224077).  Driven by a
//      periodic tick that watches the pool stack count.
// ============================================================
class spell_ak_equinox_veil : public AuraScript
{
    PrepareAuraScript(spell_ak_equinox_veil);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_EQUINOX_HASTE, AK_SPELL_STACK });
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

        Aura* pool = owner->GetAura(AK_SPELL_STACK);
        bool full = pool && pool->GetStackAmount() >= 5;

        if (!full)
            return;

        // 4% per rank.
        int32 pct = aurEff->GetAmount();
        if (pct <= 0)
            pct = 4;

        if (Aura* cur = owner->GetAura(AK_SPELL_EQUINOX_HASTE))
        {
            cur->RefreshDuration();
        }
        else
        {
            int32 bp0 = pct;
            owner->CastCustomSpell(owner, AK_SPELL_EQUINOX_HASTE, &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(
            spell_ak_equinox_veil::CalcPeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ak_equinox_veil::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  12. Wingbeat Barrier (224130-224131) — T5.  Sunfeather Dive's landing heals
//      nearby allies.  Logic lives in the dive script (spell_ak_dive); marker.
// ============================================================
class spell_ak_wingbeat_barrier : public AuraScript
{
    PrepareAuraScript(spell_ak_wingbeat_barrier);
    void Register() override { /* marker aura; logic in spell_ak_dive */ }
};

// ============================================================
//  13. Eclipsing Strikes (224132-224134) — T5.  Shadow Nova banks 1/2/3 bonus
//      pool stacks.  Logic lives in the nova script (spell_ak_nova); marker.
// ============================================================
class spell_ak_eclipsing_strikes : public AuraScript
{
    PrepareAuraScript(spell_ak_eclipsing_strikes);
    void Register() override { /* marker aura; logic in spell_ak_nova */ }
};

// ============================================================
//  14. Solstice Mastery (224135-224137) — T6 CAPSTONE MASTERY (marker).
//      -10% CD per rank (30% max) and +20% effect per rank (60% max) on the
//      Convergence capstone.  Both halves are wired in DBC on each rank:
//        ADD_PCT_MODIFIER (108) / SPELLMOD_COOLDOWN (10)  → -10/-20/-30
//        ADD_PCT_MODIFIER (108) / SPELLMOD_EFFECT_1..3    → +20/+40/+60
//      with EffectSpellClassMask matched to Convergence (224009).  The Mastery
//      effect multiplier is ALSO read by the capstone tick below for the splash
//      helpers, which are cast (not bonus-modified) and so need the script bump.
// ============================================================
class spell_ak_solstice_mastery : public AuraScript
{
    PrepareAuraScript(spell_ak_solstice_mastery);
    void Register() override { /* marker aura; DBC drives CD/effect modifiers */ }
};

// ============================================================
//  15. Feathered Convalescence (224138-224140) — T6.  +spirit / passive regen
//      out of combat.  DBC MOD_STAT(spirit) / MOD_POWER_REGEN.  Marker only.
// ============================================================
class spell_ak_convalescence : public AuraScript
{
    PrepareAuraScript(spell_ak_convalescence);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  16. Aspect of the Sunkeeper (224141-224142) — T7.  Deepens the Aspect side
//      of Convergence (its heal splash).  Gate/marker probed by the capstone.
// ============================================================
class spell_ak_sunkeeper : public AuraScript
{
    PrepareAuraScript(spell_ak_sunkeeper);
    void Register() override { /* marker aura; probed by spell_ak_capstone */ }
};

// ============================================================
//  17. Shade of the Voidcaller (224143-224144) — T7.  Deepens the Shade side of
//      Convergence (its damage splash).  Gate/marker probed by the capstone.
// ============================================================
class spell_ak_voidcaller : public AuraScript
{
    PrepareAuraScript(spell_ak_voidcaller);
    void Register() override { /* marker aura; probed by spell_ak_capstone */ }
};

// ============================================================
//  18. Convergence (224009) — T7 CAPSTONE.  A channelled aura that ticks every
//      second, form-adaptively:
//        Shade  -> shadow damage to your victim (224060), plus a Void Winds
//                  splash (224081) to nearby enemies if Voidcaller is trained;
//        Aspect -> holy heal to yourself (224061), plus a Solar Winds splash
//                  (224080) to nearby allies if Sunkeeper is trained.
//      Each tick also banks a pool stack so Convergence keeps the pool primed.
//      Solstice Mastery (T6) multiplies the splash counts/radius.
// ============================================================
class spell_ak_capstone : public AuraScript
{
    PrepareAuraScript(spell_ak_capstone);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_DMG, AK_SPELL_HEAL,
                                   AK_SPELL_SOLAR_WIND_HEAL, AK_SPELL_VOID_WIND_DMG, AK_SPELL_STACK });
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* c = GetTarget();
        if (!c)
            return;

        // Solstice Mastery (T6): +1 splash target & +2yd radius per rank.
        uint8 mastery = Arrakoa::TalentRank(c, AK_TAL_MASTERY_BASE, 3);
        float radius = 8.0f + 2.0f * mastery;
        int maxSplash = 3 + mastery;

        if (Arrakoa::InShade(c))
        {
            if (Unit* v = c->GetVictim())
                c->CastSpell(v, AK_SPELL_DMG, true);

            // Void Winds splash — requires Shade of the Voidcaller (T7).
            if (Arrakoa::TalentRank(c, AK_TAL_VOIDCALLER_BASE, 2))
            {
                std::list<Unit*> enemies;
                Acore::AnyUnfriendlyUnitInObjectRangeCheck check(c, c, radius);
                Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
                    searcher(c, enemies, check);
                Cell::VisitObjects(c, searcher, radius);

                int hit = 0;
                for (Unit* t : enemies)
                {
                    if (!t->IsAlive() || t == c->GetVictim())
                        continue;
                    c->CastSpell(t, AK_SPELL_VOID_WIND_DMG, true);
                    if (++hit >= maxSplash)
                        break;
                }
            }
        }
        else // Aspect
        {
            c->CastSpell(c, AK_SPELL_HEAL, true);

            // Solar Winds splash — requires Aspect of the Sunkeeper (T7).
            if (Arrakoa::TalentRank(c, AK_TAL_SUNKEEPER_BASE, 2))
            {
                std::list<Unit*> allies;
                Acore::AnyFriendlyUnitInObjectRangeCheck check(c, c, radius);
                Acore::UnitListSearcher<Acore::AnyFriendlyUnitInObjectRangeCheck>
                    searcher(c, allies, check);
                Cell::VisitObjects(c, searcher, radius);

                int hit = 0;
                for (Unit* a : allies)
                {
                    if (!a->IsAlive() || a == c)
                        continue;
                    c->CastSpell(a, AK_SPELL_SOLAR_WIND_HEAL, true);
                    if (++hit >= maxSplash)
                        break;
                }
            }
        }

        // Keep the pool primed while channelling.
        if (Arrakoa::InForm(c))
            Arrakoa::AddPool(c, 1);
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ak_capstone::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_arrakoa_capstones()
{
    RegisterSpellScript(spell_ak_resolve);
    RegisterSpellScript(spell_ak_solar_affinity);
    RegisterSpellScript(spell_ak_lunar_affinity);
    RegisterSpellScript(spell_ak_radiant_plumage);
    RegisterSpellScript(spell_ak_umbral_talons);
    RegisterSpellScript(spell_ak_twin_cresting);
    RegisterSpellScript(spell_ak_plumed_swift);
    RegisterSpellScript(spell_ak_duality);
    RegisterSpellScript(spell_ak_sunfire_mantle);
    RegisterSpellScript(spell_ak_piercing_gloom);
    RegisterSpellScript(spell_ak_equinox_veil);
    RegisterSpellScript(spell_ak_wingbeat_barrier);
    RegisterSpellScript(spell_ak_eclipsing_strikes);
    RegisterSpellScript(spell_ak_solstice_mastery);
    RegisterSpellScript(spell_ak_convalescence);
    RegisterSpellScript(spell_ak_sunkeeper);
    RegisterSpellScript(spell_ak_voidcaller);
    RegisterSpellScript(spell_ak_capstone);
}
