/*
 * CoffingQuest — mod-evoker
 * Core mechanic scripts for the Evoker 4th talent tree.
 *
 * 8 scripts:
 *   1. spell_ev_form          — Dragon Form (visual + Mgr cleanup on cancel)
 *   2. spell_ev_essence       — Essence core passive (builds Essence stacks)
 *   3. spell_ev_pyre          — Pyre: empowered Fire nuke (consumes Essence)
 *   4. spell_ev_pyre_impact   — Pyre payload: empower- + Mastery-scaled Fire damage
 *   5. spell_ev_wing_buffet   — Wing Buffet: frontal cone knockback + Fire
 *   6. spell_ev_azure_strike  — Azure Strike: 3-target Frost bolt, builds 2 Essence
 *   7. spell_ev_tail_swipe    — Tail Swipe: rear AoE Fire sweep
 *   8. spell_ev_deep_breath   — Deep Breath capstone (channeled AoE Fire breath)
 *   +  Evoker_PlayerScript     — logout / death cleanup
 */

#include "Evoker.h"

// ============================================================
//  1. Dragon Form (205001) — Apply hook is cosmetic; the engine
//     handles the model/power via the shapeshift core patch.  We
//     only clean up EvokerMgr state + the Essence counter when the
//     form drops so stale Essence never carries into caster form.
// ============================================================
class spell_ev_form : public AuraScript
{
    PrepareAuraScript(spell_ev_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(EV_SPELL_ESSENCE_BUFF);
        target->RemoveAurasDueToSpell(EV_SPELL_HOVER_BUFF);

        if (Player* p = target->ToPlayer())
            sEvokerMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_ev_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Essence (205003) — CORE PASSIVE (tier 3).
//     Proc flags (DBC): spell-cast success (any Evoker / Fire spell).
//     Each proc while in Dragon Form adds an Essence stack up to the cap.
//     Renewing Scales grants its HoT once the player reaches the cap.
// ============================================================
class spell_ev_essence : public AuraScript
{
    PrepareAuraScript(spell_ev_essence);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_ESSENCE_BUFF });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        Unit* caster = GetTarget();
        if (!Evoker::InForm(caster))
            return;

        Aura* e = caster->GetAura(EV_SPELL_ESSENCE_BUFF);
        uint8 cur = e ? e->GetStackAmount() : 0;
        if (cur < Evoker::ESSENCE_CAP)
        {
            caster->CastSpell(caster, EV_SPELL_ESSENCE_BUFF, true);
            ++cur;
        }

        // Renewing Scales: while at 5 Essence, grant a periodic-heal buff.
        if (Player* p = caster->ToPlayer())
        {
            if (cur >= Evoker::ESSENCE_CAP
                && Evoker::GetRank(p, EV_SPELL_RENEWING_SCALES_R1, 3)
                && sEvokerMgr->CanRenew(p->GetGUID(), getMSTime()))
            {
                uint8 rank = Evoker::GetRank(p, EV_SPELL_RENEWING_SCALES_R1, 3);
                int32 bp = int32(p->GetMaxHealth() * 0.01f * rank);  // 1/2/3% max HP per tick
                p->CastCustomSpell(p, EV_SPELL_RENEWING_HOT, &bp, nullptr, nullptr, true);
            }
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ev_essence::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Pyre (205002) — empowered Fire nuke.  Consumes all Essence,
//     snapshots the empower into the manager, then fires the Fire
//     impact payload (205070) which scales by the consumed Essence.
//     DBC drives cast time / mana; the impact carries the damage.
// ============================================================
class spell_ev_pyre : public SpellScript
{
    PrepareSpellScript(spell_ev_pyre);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_PYRE_IMPACT });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        uint8 essence = Evoker::ConsumeEssence(caster);
        sEvokerMgr->SetEmpower(caster->GetGUID(), essence);
        caster->CastSpell(target, EV_SPELL_PYRE_IMPACT, true);
    }

    void AfterCastClear()
    {
        if (Unit* caster = GetCaster())
            sEvokerMgr->SetEmpower(caster->GetGUID(), 0);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ev_pyre::HandleHit, EFFECT_0, SPELL_EFFECT_DUMMY);
        AfterCast += SpellCastFn(spell_ev_pyre::AfterCastClear);
    }
};

// ============================================================
//  4. Pyre impact (205070) — the Fire payload.  Scales the DBC base
//     damage by the snapshot Essence (EmpowerPerEssence each) and by
//     Draconic Mastery (+20%/rank).  Bound to SCHOOL_DAMAGE EFFECT_0.
// ============================================================
class spell_ev_pyre_impact : public SpellScript
{
    PrepareSpellScript(spell_ev_pyre_impact);

    void ScaleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* p = caster->ToPlayer();

        uint8 ess = sEvokerMgr->GetEmpower(caster->GetGUID());
        float mult = 1.0f + (ess * Evoker::EmpowerPerEssence(p))
                          + Evoker::MasteryEffectBonus(p);
        if (mult > 1.0f)
            SetHitDamage(int32(GetHitDamage() * mult));
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ev_pyre_impact::ScaleDamage, EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  5. Wing Buffet (205005) — frontal cone knockback + Fire damage.
//     DBC handles the knockback (EFFECT_0 KNOCK_BACK).  We sweep the
//     30yd / 90-degree frontal cone and deal the Fire payload (205071)
//     to each enemy, then build 1 Essence.
// ============================================================
class spell_ev_wing_buffet : public SpellScript
{
    PrepareSpellScript(spell_ev_wing_buffet);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_WING_BUFFET_DMG });
    }

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;

        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(caster, caster, 10.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, 10.0f);

        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            // 90-degree frontal cone (±0.785 rad).
            if (!caster->HasInArc(static_cast<float>(M_PI) / 2.0f, t))
                continue;
            caster->CastSpell(t, EV_SPELL_WING_BUFFET_DMG, true);
        }

        Evoker::BuildEssence(caster, 1);
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_ev_wing_buffet::HandleCast);
    }
};

// ============================================================
//  6. Azure Strike (205006) — 3-target Frost bolt.  DBC hits the
//     primary; we chain up to 2 extra nearby enemies with the same
//     Frost payload and build 2 Essence (the tree's Essence engine).
// ============================================================
class spell_ev_azure_strike : public SpellScript
{
    PrepareSpellScript(spell_ev_azure_strike);

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* primary = GetHitUnit();
        if (!caster || !primary)
            return;

        int32 dmg = GetHitDamage();

        // Splash the same Frost damage to up to 2 additional nearby foes.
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
            Unit::DealDamage(caster, t, dmg, nullptr, DIRECT_DAMAGE,
                SPELL_SCHOOL_MASK_FROST, GetSpellInfo(), false);
            if (++hit >= 2)
                break;
        }
    }

    void HandleAfter()
    {
        if (Unit* caster = GetCaster())
            Evoker::BuildEssence(caster, 2);  // Azure Strike is the core Essence generator.
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ev_azure_strike::HandleHit, EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
        AfterCast += SpellCastFn(spell_ev_azure_strike::HandleAfter);
    }
};

// ============================================================
//  7. Tail Swipe (205007) — rear AoE sweep.  Deals the Fire payload
//     (205072) to every enemy in the 8yd REAR 180-degree arc and
//     builds 1 Essence.  Classic dragon "tail" cleave behind you.
// ============================================================
class spell_ev_tail_swipe : public SpellScript
{
    PrepareSpellScript(spell_ev_tail_swipe);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_TAIL_SWIPE_DMG });
    }

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;

        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(caster, caster, 8.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, 8.0f);

        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            // Rear 180-degree arc: NOT within the frontal hemisphere.
            if (caster->HasInArc(static_cast<float>(M_PI), t))
                continue;
            caster->CastSpell(t, EV_SPELL_TAIL_SWIPE_DMG, true);
        }

        Evoker::BuildEssence(caster, 1);
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_ev_tail_swipe::HandleCast);
    }
};

// ============================================================
//  8. Deep Breath (205009) — CAPSTONE (tier 7).  PERIODIC_DUMMY aura,
//     500ms ticks, 6 impacts.  Snapshots Essence at apply (empower);
//     each tick fires the AoE Fire breath payload (205073) on all
//     enemies in front and builds 1 Essence so the rotation re-arms.
// ============================================================
class spell_ev_deep_breath : public AuraScript
{
    PrepareAuraScript(spell_ev_deep_breath);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_DEEP_BREATH_TICK });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        uint8 essence = Evoker::ConsumeEssence(caster);
        sEvokerMgr->SetEmpower(caster->GetGUID(), essence);
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;

        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(caster, caster, 30.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, 30.0f);

        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            if (!caster->HasInArc(static_cast<float>(M_PI) / 2.0f, t))
                continue;  // 90-degree frontal breath
            caster->CastSpell(t, EV_SPELL_DEEP_BREATH_TICK, true);
        }

        Evoker::BuildEssence(caster, 1);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* caster = GetTarget())
            sEvokerMgr->SetEmpower(caster->GetGUID(), 0);
    }

    void Register() override
    {
        OnEffectApply += AuraEffectApplyFn(
            spell_ev_deep_breath::OnApply, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ev_deep_breath::HandleTick, EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_ev_deep_breath::OnRemove, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  The Deep Breath tick payload (205073) reuses the same empower/
//  Mastery scaler as Pyre, so register that SpellScript class here too
//  via spell_ev_pyre_impact (bound to 205073 in the SQL).  Kept as a
//  thin alias so each scripted spell maps to a real class name.
// ============================================================
class spell_ev_deep_breath_tick : public SpellScript
{
    PrepareSpellScript(spell_ev_deep_breath_tick);

    void ScaleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* p = caster->ToPlayer();
        uint8 ess = sEvokerMgr->GetEmpower(caster->GetGUID());
        float mult = 1.0f + (ess * Evoker::EmpowerPerEssence(p))
                          + Evoker::MasteryEffectBonus(p);
        if (mult > 1.0f)
            SetHitDamage(int32(GetHitDamage() * mult));
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ev_deep_breath_tick::ScaleDamage, EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  PlayerScript — logout / death cleanup of the per-player state.
// ============================================================
class Evoker_PlayerScript : public PlayerScript
{
public:
    Evoker_PlayerScript() : PlayerScript("Evoker_PlayerScript") { }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sEvokerMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sEvokerMgr->CleanupPlayer(player->GetGUID());
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_evoker_core()
{
    RegisterSpellScript(spell_ev_form);
    RegisterSpellScript(spell_ev_essence);
    RegisterSpellScript(spell_ev_pyre);
    RegisterSpellScript(spell_ev_pyre_impact);
    RegisterSpellScript(spell_ev_wing_buffet);
    RegisterSpellScript(spell_ev_azure_strike);
    RegisterSpellScript(spell_ev_tail_swipe);
    RegisterSpellScript(spell_ev_deep_breath);
    RegisterSpellScript(spell_ev_deep_breath_tick);
    new Evoker_PlayerScript();
}
