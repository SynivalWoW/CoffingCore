/*
 * CoffingQuest — mod-arrakoa core (Priest dual-form: Aspect heal / Shade shadow).
 *
 * The Solace/Shadow pool (224004) persists across form swaps — there is no
 * form-cleanup of the pool; only ArrakoaMgr transient state is cleaned on
 * logout/death.
 *
 * Scripts in this file:
 *   1. spell_ak_form        — Aspect/Shade shapeshift apply/remove (form-swap procs)
 *   2. spell_ak_core        — Solace & Shadow core passive (T3): heal/damage build pool
 *   3. spell_ak_dive        — Sunfeather Dive (active): leap + form-adaptive impact
 *   4. spell_ak_lance       — Spirit Lance (active): form-adaptive heal/damage launcher
 *   5. spell_ak_nova        — Shadow Nova (active): form-adaptive AoE burst
 *   + Arrakoa_PlayerScript  — ArrakoaMgr cleanup on logout/death
 */

#include "Arrakoa.h"

// ============================================================
//  1. Aspect / Shade Form (224002 / 224005) — shared shapeshift script.
//     On entering a form, if Feathered Duality (224119+) is trained, grant an
//     absorb shield (subject to an 8s ICD).  On the swap itself, Dawn/Dusk-
//     feather bursts fire when the OTHER form was just left (handled by casting
//     the matching helper based on the form being applied).
// ============================================================
class spell_ak_form : public AuraScript
{
    PrepareAuraScript(spell_ak_form);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_DUALITY_ABSORB, AK_SPELL_DAWNFEATHER, AK_SPELL_DUSKFEATHER });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes mode)
    {
        if (mode != AURA_EFFECT_HANDLE_REAL)
            return;
        Unit* target = GetTarget();
        if (!target)
            return;
        Player* player = target->ToPlayer();
        if (!player)
            return;

        // --- Feathered Duality (T4): entering a form grants an absorb. ---
        if (uint8 rank = Arrakoa::TalentRank(player, AK_TAL_DUALITY_BASE, 3))
        {
            uint32 now = getMSTime();
            if (sArrakoaMgr->CanDualityShield(player->GetGUID(), now))
            {
                // 4/8/12% of spell power as absorb.
                int32 sp = player->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_HOLY);
                int32 shield = CalculatePct(sp, rank * 4);
                if (shield < 1) shield = rank * 4;   // floor so it always does something
                int32 bp0 = shield;
                player->CastCustomSpell(player, AK_SPELL_DUALITY_ABSORB, &bp0, nullptr, nullptr, true);
            }
        }

        // --- Dawn / Duskfeather: the form just entered defines which burst fires.
        //     Entering Aspect -> Dawnfeather heal; entering Shade -> Duskfeather nuke.
        //     Only meaningful once the player has actually been in a form before,
        //     which we approximate by requiring the pool aura or a selected target. ---
        uint8 form = GetSpellInfo()->Id == AK_SPELL_ASPECT ? FORM_ARRAKOA_HEALER : FORM_ARRAKOA_SHADOW;
        if (form == FORM_ARRAKOA_HEALER)
        {
            player->CastSpell(player, AK_SPELL_DAWNFEATHER, true);
        }
        else
        {
            if (Unit* sel = player->GetSelectedUnit())
                if (player->IsValidAttackTarget(sel))
                    player->CastSpell(sel, AK_SPELL_DUSKFEATHER, true);
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_ak_form::OnApply, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Solace & Shadow (224003) — CORE PASSIVE (T3).
//     Heals dealt in Aspect and damage dealt in Shade each add a stack of the
//     shared Sun/Shadow pool (224004, max 5).  Twin Cresting (T3 talent) adds a
//     second stack when the triggering hit/heal was a critical.
// ============================================================
class spell_ak_core : public AuraScript
{
    PrepareAuraScript(spell_ak_core);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_STACK });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Arrakoa::InForm(actor))
            return false;

        // In Aspect we want HEAL events; in Shade we want DAMAGE events.
        if (Arrakoa::InAspect(actor))
            return eventInfo.GetHealInfo() && eventInfo.GetHealInfo()->GetHeal() > 0;

        // Shade: any spell/melee damage the actor deals.
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* c = GetTarget();
        if (!c || !Arrakoa::InForm(c))
            return;

        Arrakoa::AddPool(c, 1);

        // Twin Cresting (T3): a critical heal (Aspect) or critical hit (Shade)
        // banks a second stack.
        if (uint8 rank = Arrakoa::TalentRank(c, AK_TAL_TWIN_CRESTING_B, 2))
        {
            bool crit = false;
            if (DamageInfo* d = eventInfo.GetDamageInfo())
                crit = (d->GetHitMask() & PROC_HIT_CRITICAL) != 0;
            // Rank 2 also grants the extra stack on a flat chance even without a crit.
            if (crit || (rank >= 2 && roll_chance_i(15)))
                Arrakoa::AddPool(c, 1);
        }
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ak_core::CheckProc);
        OnEffectProc += AuraEffectProcFn(spell_ak_core::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Sunfeather Dive (224001) — ACTIVE.  A feathered leap to the target.
//     DBC drives the JUMP/CHARGE; the script resolves the landing impact:
//       Shade  -> holy/shadow burst on the target (224070) + a pool stack;
//       Aspect -> Wingbeat Barrier (T5) heals/shields nearby allies on landing.
//     Plumed Swiftness (T3) is wired in DBC (cooldown/speed) — script-agnostic.
// ============================================================
class spell_ak_dive : public SpellScript
{
    PrepareSpellScript(spell_ak_dive);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_DIVE_DMG, AK_SPELL_RADIANCE_HEAL });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // Empowered dive: consume a full pool for a bigger impact.
        bool emp = Arrakoa::ConsumeMax(player);

        if (Arrakoa::InShade(player) && target && player->IsValidAttackTarget(target))
        {
            // Holy-tinged shadow impact (the Arrakoa dive scorches with sun-fire).
            player->CastSpell(target, AK_SPELL_DIVE_DMG, true);
            if (emp)
                player->CastSpell(target, AK_SPELL_DIVE_DMG, true);   // double impact
            Arrakoa::AddPool(player, 1);
        }
        else
        {
            // Aspect (or no enemy): a radiant landing — heal the diver.
            player->CastSpell(player, AK_SPELL_RADIANCE_HEAL, true);
            if (emp)
                player->CastSpell(player, AK_SPELL_RADIANCE_HEAL, true);
        }

        // Wingbeat Barrier (T5): landing pulses a heal to up to 5 nearby allies.
        if (uint8 rank = Arrakoa::TalentRank(player, AK_TAL_WINGBEAT_BASE, 2))
        {
            std::list<Unit*> allies;
            Acore::AnyFriendlyUnitInObjectRangeCheck check(player, player, 10.0f);
            Acore::UnitListSearcher<Acore::AnyFriendlyUnitInObjectRangeCheck>
                searcher(player, allies, check);
            Cell::VisitObjects(player, searcher, 10.0f);

            int hit = 0;
            for (Unit* a : allies)
            {
                if (a == player || !a->IsAlive())
                    continue;
                player->CastSpell(a, AK_SPELL_RADIANCE_HEAL, true);
                if (++hit >= (rank == 1 ? 3 : 5))
                    break;
            }
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(spell_ak_dive::HandleHit, EFFECT_0, SPELL_EFFECT_DUMMY);
    }
};

// ============================================================
//  4. Spirit Lance (224006) — ACTIVE, form-adaptive launcher.
//     Aspect: holy heal to self (and friendly target if selected).
//     Shade : shadow damage to the enemy target.
//     A full pool empowers the cast (double pulse).  Piercing Gloom (T4) makes
//     the Shade damage partially ignore resist (handled in the helper's school).
// ============================================================
class spell_ak_lance : public SpellScript
{
    PrepareSpellScript(spell_ak_lance);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_DMG, AK_SPELL_HEAL, AK_SPELL_UMBRAL_DOT });
    }

    void HandleCast()
    {
        Unit* c = GetCaster();
        if (!c)
            return;
        bool emp = Arrakoa::ConsumeMax(c);

        if (Arrakoa::InShade(c))
        {
            if (Unit* t = GetExplTargetUnit())
            {
                c->CastSpell(t, AK_SPELL_DMG, true);
                if (emp)
                    c->CastSpell(t, AK_SPELL_DMG, true);   // empowered: double impact

                // Umbral Talons (T2): Lance also smears a shadow DoT.
                if (Arrakoa::TalentRank(c, AK_TAL_UMBRAL_BASE, 3))
                    c->CastSpell(t, AK_SPELL_UMBRAL_DOT, true);
            }
        }
        else // Aspect (or default): heal
        {
            Unit* healTarget = c;
            if (Unit* t = GetExplTargetUnit())
                if (c->IsFriendlyTo(t))
                    healTarget = t;

            c->CastSpell(healTarget, AK_SPELL_HEAL, true);
            if (emp)
                c->CastSpell(healTarget, AK_SPELL_HEAL, true);
        }
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_ak_lance::HandleCast);
    }
};

// ============================================================
//  5. Shadow Nova (224007) — ACTIVE, form-adaptive AoE burst around the caster.
//     Shade : shadow damage to all enemies in 8yd (224071).
//     Aspect: holy heal to all allies in 8yd (224072).
//     Eclipsing Strikes (T5): Nova banks a bonus pool stack (1/2/3 by rank).
// ============================================================
class spell_ak_nova : public SpellScript
{
    PrepareSpellScript(spell_ak_nova);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ AK_SPELL_NOVA_DMG, AK_SPELL_NOVA_HEAL });
    }

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        bool emp = Arrakoa::ConsumeMax(player);
        float radius = emp ? 12.0f : 8.0f;   // empowered Nova is larger

        if (Arrakoa::InShade(player))
        {
            std::list<Unit*> enemies;
            Acore::AnyUnfriendlyUnitInObjectRangeCheck check(player, player, radius);
            Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
                searcher(player, enemies, check);
            Cell::VisitObjects(player, searcher, radius);

            for (Unit* t : enemies)
            {
                if (!t->IsAlive())
                    continue;
                player->CastSpell(t, AK_SPELL_NOVA_DMG, true);
            }
        }
        else // Aspect: AoE heal
        {
            std::list<Unit*> allies;
            Acore::AnyFriendlyUnitInObjectRangeCheck check(player, player, radius);
            Acore::UnitListSearcher<Acore::AnyFriendlyUnitInObjectRangeCheck>
                searcher(player, allies, check);
            Cell::VisitObjects(player, searcher, radius);

            for (Unit* a : allies)
            {
                if (!a->IsAlive())
                    continue;
                player->CastSpell(a, AK_SPELL_NOVA_HEAL, true);
            }
        }

        // Eclipsing Strikes (T5): Nova feeds the shared pool.
        if (uint8 rank = Arrakoa::TalentRank(player, AK_TAL_ECLIPSE_BASE, 3))
            Arrakoa::AddPool(player, rank);
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_ak_nova::HandleCast);
    }
};

// ============================================================
//  PlayerScript — ArrakoaMgr transient-state cleanup.
// ============================================================
class Arrakoa_PlayerScript : public PlayerScript
{
public:
    Arrakoa_PlayerScript() : PlayerScript("Arrakoa_PlayerScript") { }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sArrakoaMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sArrakoaMgr->CleanupPlayer(player->GetGUID());
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_arrakoa_core()
{
    RegisterSpellScript(spell_ak_form);
    RegisterSpellScript(spell_ak_core);
    RegisterSpellScript(spell_ak_dive);
    RegisterSpellScript(spell_ak_lance);
    RegisterSpellScript(spell_ak_nova);
    new Arrakoa_PlayerScript();
}
