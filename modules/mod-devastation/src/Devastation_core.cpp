/*
 * CoffingQuest — mod-devastation
 * Core mechanic scripts for the Devastation 4th talent tree (Warrior).
 *
 * 9 registered scripts:
 *   1. spell_dv_form            — Devastation Form (Molten Armor + cleanup)
 *   2. spell_dv_core            — Molten Fury passive (swing -> Molten stack)
 *   3. spell_dv_stack           — Molten stacks helper (5-stack visual gate)
 *   4. spell_dv_molten_slam     — active 1: single-target smash (detonates @5)
 *   5. spell_dv_earth_render    — active 2: frontal cleave (detonates @5)
 *   6. spell_dv_molten_breath   — active 3: fire breath cone (detonates @5)
 *   7. spell_dv_cataclysm_leap  — active 4: leap + AoE slam + Lava Pool
 *   8. spell_dv_capstone        — Deathwing's Fury (periodic molten smashes)
 *   9. Devastation_PlayerScript — killing-blow Molten stack + state cleanup
 *
 * DBC drives the base weapon/fire damage of each active; these scripts add
 * the Molten Fury detonation, talent riders, and the capstone tick logic.
 */

#include "Devastation.h"

// ============================================================
//  Shared detonation helper — called by every active ability.
//  When the caster has 5 Molten stacks AND this is the primary
//  (explicit) target, consume the stacks, double the hit, spawn
//  the Earthrend AoE, and ignite Worldbreaker bonus if talented.
// ============================================================
namespace
{
    void ApplyMoltenDetonation(SpellScript* script, Unit* caster, Unit* target)
    {
        if (!caster || !target)
            return;

        // Only the explicit target detonates (AoE riders don't double).
        if (script->GetHitUnit() != script->GetExplTargetUnit())
            return;

        if (!Devastation::ConsumeMax(caster))
            return;

        // Detonation: double the base hit of the triggering ability.
        script->SetHitDamage(script->GetHitDamage() * 2);

        // Earthrend AoE shockwave centered on the struck target.
        caster->CastSpell(target, DV_SPELL_EARTHREND, true);

        // Worldbreaker R3 (T7 synergy): detonations also apply Cinders DoT
        // to everything caught in the Earthrend and refund a Molten stack.
        if (Player* player = caster->ToPlayer())
            if (Aura* wb = player->GetAura(DV_SPELL_WORLDBREAKER_R3))
            {
                int32 ranks = wb->GetStackAmount();          // 1..3
                int32 bp = ranks * 200;                       // fire/tick scaler
                caster->CastCustomSpell(target, DV_SPELL_CINDER_DOT,
                    &bp, nullptr, nullptr, true);
                Devastation::AddStack(caster, 1);             // momentum refund
            }
    }
}

// ============================================================
//  1. Devastation Form (220001) — On apply, cloak the warrior in
//     Molten Armor (armor + fire-shield helper).  On remove, drop
//     all Molten state and clean the per-player manager.
// ============================================================
class spell_dv_form : public AuraScript
{
    PrepareAuraScript(spell_dv_form);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_MOLTEN_ARMOR, DV_SPELL_STACK });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        // Molten Armor: passive armor bump + retaliatory fire shield.
        target->CastSpell(target, DV_SPELL_MOLTEN_ARMOR, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(DV_SPELL_MOLTEN_ARMOR);
        target->RemoveAurasDueToSpell(DV_SPELL_STACK);

        if (Player* p = target->ToPlayer())
            sDevastationMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_dv_form::OnApply, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_dv_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Molten Fury (220003) — Core passive (tier 3).  Each melee
//     swing in Devastation Form builds one Molten stack (max 5).
//     Burning Rage grants an extra stack on crit; Searing Rage
//     increases the damage those stacks foreshadow (its own buff).
//     Requires DBC ProcFlags = PROC_FLAG_DONE_MELEE_AUTO_ATTACK.
// ============================================================
class spell_dv_core : public AuraScript
{
    PrepareAuraScript(spell_dv_core);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_STACK });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        return actor && Devastation::InForm(actor);
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        // Base: one Molten stack per qualifying swing.
        Devastation::AddStack(caster, 1);

        // Burning Rage R3: critical swings build an extra stack
        // (33/66/100% chance per rank) — accelerates detonations.
        if (Player* player = caster->ToPlayer())
        {
            DamageInfo* dmg = eventInfo.GetDamageInfo();
            bool isCrit = dmg && (dmg->GetHitMask() & PROC_HIT_CRITICAL);
            if (isCrit)
                if (Aura* br = player->GetAura(DV_SPELL_BURNING_RAGE_R3))
                {
                    int32 chance = br->GetStackAmount() * 33;  // 33/66/99 ~ 100
                    if (roll_chance_i(chance))
                        Devastation::AddStack(caster, 1);
                }
        }
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_dv_core::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_dv_core::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Molten stacks (220004) — Helper stacking aura.  When it
//     reaches 5 it represents an armed detonation; we apply a
//     short Searing Rage damage buff (per-stack) so the player's
//     next strikes feel the heat even before they spend it.
// ============================================================
class spell_dv_stack : public AuraScript
{
    PrepareAuraScript(spell_dv_stack);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_SEARING_BUFF });
    }

    void OnStack(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        // Searing Rage R5: each Molten stack grants 1/2/3/4/5% bonus
        // damage done (capped at the talent rank) while armed.
        if (Aura* sr = player->GetAura(DV_SPELL_SEARING_RAGE_R5))
        {
            uint8 stacks = GetStackAmount();
            int32 perStack = sr->GetStackAmount();             // ranks 1..5
            int32 want = std::min<int32>(perStack, stacks) * perStack;
            if (want <= 0)
                return;

            if (Aura* buff = player->GetAura(DV_SPELL_SEARING_BUFF))
            {
                if (AuraEffect* eff = buff->GetEffect(EFFECT_0))
                    eff->ChangeAmount(want, false);
                buff->RefreshDuration();
            }
            else
            {
                int32 bp0 = want;
                player->CastCustomSpell(player, DV_SPELL_SEARING_BUFF,
                    &bp0, nullptr, nullptr, true);
            }
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_dv_stack::OnStack, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAPPLY);
    }
};

// ============================================================
//  4. Molten Slam (220002) — Active 1.  Single-target weapon smash
//     that splashes fire.  DBC drives the base normalized weapon
//     damage; we add the Molten Fury detonation and a Cinders DoT.
// ============================================================
class spell_dv_molten_slam : public SpellScript
{
    PrepareSpellScript(spell_dv_molten_slam);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_EARTHREND, DV_SPELL_CINDER_DOT });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Molten Fury detonation (consume 5 stacks -> double + Earthrend).
        ApplyMoltenDetonation(this, caster, target);

        // Molten Slam always leaves a smouldering Cinders DoT.
        int32 bp = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.06f);
        caster->CastCustomSpell(target, DV_SPELL_CINDER_DOT,
            &bp, nullptr, nullptr, true);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_dv_molten_slam::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  5. Earth Render (220005) — Active 2.  Frontal cleave: DBC hits
//     all enemies in a cone; the primary target can detonate.
//     Inherently shatters armor (Sundering Crack debuff) on every
//     enemy it strikes — a cleave that cracks molten plating open.
// ============================================================
class spell_dv_earth_render : public SpellScript
{
    PrepareSpellScript(spell_dv_earth_render);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_EARTHREND, DV_SPELL_SUNDER_DEBUFF });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Detonation only off the primary (explicit) target.
        ApplyMoltenDetonation(this, caster, target);

        // Earth Render always cracks armor on each enemy it cleaves
        // (-5% armor); the proc-based Sundering Crack talent stacks
        // its own deeper shred on top via its AuraScript.
        int32 bp0 = 5;
        caster->CastCustomSpell(target, DV_SPELL_SUNDER_DEBUFF,
            &bp0, nullptr, nullptr, true);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_dv_earth_render::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  6. Molten Breath (220006) — Active 3.  Deathwing's breath: DBC
//     deals Fire damage in a cone.  We add Incinerating Strikes
//     bonus fire and let the primary target detonate.
// ============================================================
class spell_dv_molten_breath : public SpellScript
{
    PrepareSpellScript(spell_dv_molten_breath);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_EARTHREND });
    }

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();

        // Incinerating Strikes R5: +4/8/12/16/20% Fire damage on Molten
        // Breath (and other fire abilities — handled per-spell here).
        if (player)
            if (Aura* inc = player->GetAura(DV_SPELL_INCINERATE_R5))
            {
                int32 pct = inc->GetStackAmount() * 4;
                SetHitDamage(GetHitDamage() + CalculatePct(GetHitDamage(), pct));
            }

        // Detonation only off the primary (explicit) target.
        ApplyMoltenDetonation(this, caster, target);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_dv_molten_breath::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  7. Cataclysm Leap (220007) — Active 4.  DBC drives the JUMP to
//     the destination; on the dummy effect we erupt an AoE molten
//     slam at the landing point and leave a lingering Lava Pool.
//     Worldbreaker deepens the pool (it empowers all detonations).
// ============================================================
class spell_dv_cataclysm_leap : public SpellScript
{
    PrepareSpellScript(spell_dv_cataclysm_leap);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_EARTHREND, DV_SPELL_LAVA_POOL_TICK });
    }

    void HandleSlam(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;

        // Landing point: explicit destination, else the caster.
        float x = caster->GetPositionX();
        float y = caster->GetPositionY();
        float z = caster->GetPositionZ();
        if (WorldLocation const* dest = GetExplTargetDest())
        {
            x = dest->GetPositionX();
            y = dest->GetPositionY();
            z = dest->GetPositionZ();
        }

        // Eruption damage scales with AP; consume Molten stacks for a
        // bigger blast if armed (this is the leap's "detonation").
        bool armed = Devastation::ConsumeMax(caster);
        float apMul = armed ? 0.90f : 0.45f;

        // Worldbreaker R3 empowers the eruption (+10/20/30%).
        if (Player* player = caster->ToPlayer())
            if (Aura* wb = player->GetAura(DV_SPELL_WORLDBREAKER_R3))
                apMul += wb->GetStackAmount() * 0.10f;

        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * apMul);

        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(caster, caster, 8.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, 8.0f);

        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            Unit::DealDamage(caster, t, dmg, nullptr, SPELL_DIRECT_DAMAGE,
                SPELL_SCHOOL_MASK_FIRE, GetSpellInfo(), false);
        }

        // Lava Pool: spawn a lingering ground DoT at the impact point
        // (respect the per-player ICD so it can't be carpet-spammed).
        // DBC drives the pool's persistent-area Fire tick.
        if (Player* player = caster->ToPlayer())
            if (sDevastationMgr->CanLavaPool(player->GetGUID(), getMSTime()))
                caster->CastSpell(x, y, z, DV_SPELL_LAVA_POOL_TICK, true);
    }

    void Register() override
    {
        OnEffectHit += SpellEffectFn(
            spell_dv_cataclysm_leap::HandleSlam,
            EFFECT_1, SPELL_EFFECT_DUMMY);
    }
};

// ============================================================
//  8. Deathwing's Fury (220009) — Capstone.  Channelled aura whose
//     periodic tick rains a molten smash on the current victim:
//     heavy physical + fire, a self-heal, and a Molten stack each
//     tick.  Consuming 5 stacks at cast empowers every tick (+50%).
//     Molten Mastery (T6) -CD/+effect is wired via DBC modifiers;
//     Elementium Fury grants damage reduction while it channels.
// ============================================================
class spell_dv_capstone : public AuraScript
{
    PrepareAuraScript(spell_dv_capstone);

    bool _empowered = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ DV_SPELL_EARTHREND, DV_SPELL_ELEMENTIUM_DR });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;

        // Spend any armed Molten stacks to empower the whole channel.
        _empowered = Devastation::ConsumeMax(owner);

        if (Player* player = owner->ToPlayer())
        {
            sDevastationMgr->SetFuryActive(player->GetGUID(), true);

            // Elementium Hide: Deathwing's molten plating hardens during
            // the channel for an inherent -30% damage taken (the warrior
            // is rooted in place raining smashes, so the mitigation is
            // baked into the capstone rather than a separate talent).
            int32 bp0 = -30;
            player->CastCustomSpell(player, DV_SPELL_ELEMENTIUM_DR,
                &bp0, nullptr, nullptr, true);
        }
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
        {
            owner->RemoveAurasDueToSpell(DV_SPELL_ELEMENTIUM_DR);
            if (Player* p = owner->ToPlayer())
                sDevastationMgr->SetFuryActive(p->GetGUID(), false);
        }
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* victim = caster->GetVictim();
        if (!victim || !victim->IsAlive())
            return;

        // Molten smash: weapon-scaled physical + AP-scaled fire.
        float weaponAvg =
            (caster->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             caster->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        float ap = caster->GetTotalAttackPowerValue(BASE_ATTACK);

        int32 phys = static_cast<int32>(weaponAvg * 0.60f + ap * 0.20f);
        int32 fire = static_cast<int32>(ap * 0.25f);
        if (_empowered)
        {
            phys = static_cast<int32>(phys * 1.5f);
            fire = static_cast<int32>(fire * 1.5f);
        }

        Unit::DealDamage(caster, victim, phys, nullptr, SPELL_DIRECT_DAMAGE,
            SPELL_SCHOOL_MASK_NORMAL, GetSpellInfo(), false);
        Unit::DealDamage(caster, victim, fire, nullptr, SPELL_DIRECT_DAMAGE,
            SPELL_SCHOOL_MASK_FIRE, GetSpellInfo(), false);

        // Self-heal 10% of damage dealt — Deathwing endures.
        if (int32 heal = int32((phys + fire) * 0.10f))
            caster->ModifyHealth(heal);

        // Keep momentum: each tick also builds a Molten stack.
        Devastation::AddStack(caster, 1);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_dv_capstone::OnApply,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_dv_capstone::OnRemove,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_dv_capstone::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — killing blows in Devastation Form stoke the
//  forge (instant Molten stack) and full per-player cleanup on
//  logout / death so manager ICDs never leak across sessions.
// ============================================================
class Devastation_PlayerScript : public PlayerScript
{
public:
    Devastation_PlayerScript() : PlayerScript("Devastation_PlayerScript") { }

    void OnPlayerPVPKill(Player* killer, Player* /*victim*/) override
    {
        StokeForge(killer);
    }

    void OnPlayerCreatureKill(Player* killer, Creature* victim) override
    {
        if (!killer || !victim)
            return;
        if (killer->isHonorOrXPTarget(victim))
            StokeForge(killer);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sDevastationMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sDevastationMgr->CleanupPlayer(player->GetGUID());
    }

private:
    void StokeForge(Player* p)
    {
        if (!p || !Devastation::InForm(p))
            return;
        if (!p->HasAura(DV_SPELL_CORE))
            return;
        Devastation::AddStack(p, 1);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_devastation_core()
{
    RegisterSpellScript(spell_dv_form);
    RegisterSpellScript(spell_dv_core);
    RegisterSpellScript(spell_dv_stack);
    RegisterSpellScript(spell_dv_molten_slam);
    RegisterSpellScript(spell_dv_earth_render);
    RegisterSpellScript(spell_dv_molten_breath);
    RegisterSpellScript(spell_dv_cataclysm_leap);
    RegisterSpellScript(spell_dv_capstone);
    new Devastation_PlayerScript();
}
