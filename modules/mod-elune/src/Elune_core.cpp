/*
 * CoffingQuest — mod-elune
 * Core mechanic scripts for the "Elune's Wrath" 4th talent tree.
 *
 * 4 active abilities + 1 core passive + their helper aura scripts:
 *   1. spell_el_form              — Moonkin (Elune) Form (visual + Mgr cleanup)
 *   2. spell_el_eclipse_tide      — Eclipse Tide CORE PASSIVE (builds the meter)
 *   3. spell_el_eclipse           — Eclipse meter buff (empower bookkeeping)
 *   4. spell_el_starsurge         — Starsurge active (instant arcane, big Eclipse)
 *   5. spell_el_moonfire          — Moonfire active (arcane bolt + DoT, Sunfire)
 *   6. spell_el_wrath_of_elune    — Wrath of Elune channel (lunar beam ticks)
 *   7. spell_el_starfall          — Starfall active (periodic star rain AoE)
 *   8. Elune_PlayerScript         — form login fixups + Mgr lifecycle cleanup
 */

#include "Elune.h"
#include "SharedDefines.h"

// ============================================================
//  1. Moonkin (Elune) Form (223001) — clean up Eclipse meter and
//     per-player Mgr state when the form drops.
// ============================================================
class spell_el_form : public AuraScript
{
    PrepareAuraScript(spell_el_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(EL_SPELL_ECLIPSE);
        target->RemoveAurasDueToSpell(EL_SPELL_CELESTIAL_ALIGNMENT);
        if (Player* p = target->ToPlayer())
            sEluneMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_el_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Eclipse Tide (223003 / rank 223161) — CORE PASSIVE.
//     Procs whenever an offensive arcane/nature spell deals damage
//     while in form; adds an Eclipse stack.  Arcane (Lunar) and
//     Nature (Solar) both feed the one meter.  Improved Moonfire /
//     Moonfury still apply through the base spell — this only meters.
// ============================================================
class spell_el_eclipse_tide : public AuraScript
{
    PrepareAuraScript(spell_el_eclipse_tide);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_ECLIPSE });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Elune::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        // Only arcane / nature magical damage builds Eclipse.
        uint32 mask = d->GetSchoolMask();
        return (mask & (SPELL_SCHOOL_MASK_ARCANE | SPELL_SCHOOL_MASK_NATURE)) != 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        if (Unit* c = GetTarget())
            Elune::AddEclipse(c, 1);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_el_eclipse_tide::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_el_eclipse_tide::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Eclipse meter buff (223004) — bookkeeping only.  On full
//     removal it clears the empower flag (covers natural expiry as
//     well as consumption, so a stale flag never lingers).
// ============================================================
class spell_el_eclipse : public AuraScript
{
    PrepareAuraScript(spell_el_eclipse);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes mode)
    {
        if (mode != AURA_EFFECT_HANDLE_REAL)
            return;
        if (Unit* owner = GetUnitOwner())
            if (Player* p = owner->ToPlayer())
                if (!sEluneMgr->IsAlignmentActive(p->GetGUID()))
                    sEluneMgr->SetEmpowered(p->GetGUID(), false);
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_el_eclipse::OnRemove, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  4. Starsurge (223002 / rank 223131) — ACTIVE.  Instant arcane
//     nuke that builds 2 Eclipse stacks; if empowered, +50% damage
//     and a free arcane splash to nearby enemies.  DBC supplies the
//     base SCHOOL_DAMAGE; the script scales + handles empower.
// ============================================================
class spell_el_starsurge : public SpellScript
{
    PrepareSpellScript(spell_el_starsurge);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_ECLIPSE_SPLASH });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;
        // Only the primary (explicit) target empowers/builds.
        if (target != GetExplTargetUnit())
            return;

        // Scale base damage with arcane spell power (coeff 0.43).
        int32 dmg = GetHitDamage() + Elune::SpellBonus(caster, 0.43f);

        bool empowered = Elune::ConsumeEmpower(caster);
        if (empowered)
        {
            dmg = int32(dmg * 1.5f);
            // Free arcane splash around the target.
            int32 splash = int32(dmg * 0.40f);
            caster->CastCustomSpell(target, EL_SPELL_ECLIPSE_SPLASH,
                &splash, nullptr, nullptr, true);
        }
        SetHitDamage(dmg);

        // Starsurge banks a heavy 2 stacks of Eclipse (unless it just
        // consumed an empower — then it seeds a fresh meter at 2).
        Elune::AddEclipse(caster, 2);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_el_starsurge::HandleHit,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  5. Moonfire (223007 / rank 223231) — ACTIVE.  Arcane bolt on
//     impact + applies the Moonfire DoT (223071).  Improved Moonfire
//     scales the impact (DBC ADD_PCT_MODIFIER on the talent); the
//     Sunfire nature-DoT-on-crit lives in its own proc AuraScript in
//     Elune_capstones.cpp (crit is read there via ProcEventInfo).
// ============================================================
class spell_el_moonfire : public SpellScript
{
    PrepareSpellScript(spell_el_moonfire);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_MOONFIRE_DOT });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Scale impact with arcane spell power (coeff 0.15).
        int32 dmg = GetHitDamage() + Elune::SpellBonus(caster, 0.15f);
        if (Elune::ConsumeEmpower(caster))
            dmg = int32(dmg * 1.5f);
        SetHitDamage(dmg);

        // Apply / refresh the arcane DoT.
        caster->CastSpell(target, EL_SPELL_MOONFIRE_DOT, true);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_el_moonfire::HandleHit,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  6. Wrath of Elune (223005 / rank 223191) — ACTIVE channel.
//     A lunar beam: 1s ticks of nature damage, builds 1 Eclipse
//     stack per tick.  When empowered at cast, every tick is
//     amplified for the channel's duration.
// ============================================================
class spell_el_wrath_of_elune : public AuraScript
{
    PrepareAuraScript(spell_el_wrath_of_elune);

    bool _empowered = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_WRATH_BEAM_TICK });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            _empowered = Elune::ConsumeEmpower(owner);
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* victim = caster->GetVictim();
        if (!victim)
        {
            if (Player* p = caster->ToPlayer())
                victim = p->GetSelectedUnit();
        }
        if (!victim || !victim->IsAlive())
            return;

        // Beam tick: nature damage scaling with spell power (coeff 0.28).
        int32 dmg = Elune::SpellBonus(caster, 0.28f);
        if (dmg < 1)
            dmg = 1;
        if (_empowered)
            dmg = int32(dmg * 1.5f);
        caster->CastCustomSpell(victim, EL_SPELL_WRATH_BEAM_TICK,
            &dmg, nullptr, nullptr, true);

        // Each tick feeds the Eclipse meter.
        Elune::AddEclipse(caster, 1);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_el_wrath_of_elune::OnApply, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_el_wrath_of_elune::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  7. Starfall (223006 / rank 223221) — ACTIVE.  Periodic star
//     rain: each tick rains arcane stars on enemies near the caster.
//     Gale Winds (talent) widens the radius and adds stars/tick.
// ============================================================
class spell_el_starfall : public AuraScript
{
    PrepareAuraScript(spell_el_starfall);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EL_SPELL_STARFALL_STAR });
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();

        // Base 2 stars / 30yd; Gale Winds adds +1 star and +5yd per rank.
        float radius = 30.0f;
        int32 stars = 2;
        if (player)
        {
            if (Aura* gw = player->GetAura(EL_SPELL_GALE_WINDS_R3))
            {
                uint8 r = gw->GetStackAmount();
                radius += 5.0f * r;
                stars  += r;
            }
        }

        // Gather hostile targets in radius.
        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(caster, caster, radius);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, radius);

        if (targets.empty())
            return;

        // Fire `stars` arcane stars, each at a (cyclically chosen) enemy.
        int fired = 0;
        for (Unit* t : targets)
        {
            if (!t || !t->IsAlive())
                continue;
            int32 dmg = Elune::SpellBonus(caster, 0.30f);
            if (dmg < 1)
                dmg = 1;
            caster->CastCustomSpell(t, EL_SPELL_STARFALL_STAR,
                &dmg, nullptr, nullptr, true);
            if (++fired >= stars)
                break;
        }
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_el_starfall::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — lifecycle cleanup so Mgr maps never leak.
// ============================================================
class Elune_PlayerScript : public PlayerScript
{
public:
    Elune_PlayerScript() : PlayerScript("Elune_PlayerScript") { }

    void OnPlayerLogin(Player* player) override
    {
        // Defensive: clear any stale Eclipse state from a prior session.
        if (player)
            sEluneMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sEluneMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sEluneMgr->CleanupPlayer(player->GetGUID());
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_elune_core()
{
    RegisterSpellScript(spell_el_form);
    RegisterSpellScript(spell_el_eclipse_tide);
    RegisterSpellScript(spell_el_eclipse);
    RegisterSpellScript(spell_el_starsurge);
    RegisterSpellScript(spell_el_moonfire);
    RegisterSpellScript(spell_el_wrath_of_elune);
    RegisterSpellScript(spell_el_starfall);
    new Elune_PlayerScript();
}
