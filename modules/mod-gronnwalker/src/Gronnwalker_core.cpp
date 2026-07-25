/*
 * CoffingQuest — mod-gronnwalker
 * Core mechanic scripts for the Gronnwalker 4th talent tree.
 *
 *   1. spell_gw_form              — Gronnwalker Form (cleanup hook)
 *   2. spell_gw_mountainous_wrath — core passive: swings/hits-taken build Wrath
 *   3. spell_gw_gronn_charge      — active #1: leap-charge + slam
 *   4. spell_gw_boulder_toss      — active #2: ranged boulder + Colossal splash
 *   5. spell_gw_seismic_smash     — active #3: weapon slam + 5-Wrath consume
 *   6. spell_gw_primal_roar       — active #4: self-heal + party AP buff
 *   7. spell_gw_gronns_fury       — capstone: periodic colossal smashes
 *   +  Gronnwalker_PlayerScript   — logout/death cleanup
 */

#include "Gronnwalker.h"

// ============================================================
//  1. Gronnwalker Form (203001) — clean up state on shift-out.
// ============================================================
class spell_gw_form : public AuraScript
{
    PrepareAuraScript(spell_gw_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(GW_SPELL_WRATH_BUFF);
        target->RemoveAurasDueToSpell(GW_SPELL_TITANIC_MOMENTUM);
        target->RemoveAurasDueToSpell(GW_SPELL_SANGUINE_HP);
        if (Player* p = target->ToPlayer())
            sGronnwalkerMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_gw_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Mountainous Wrath (203003) — core passive.
//     Proc flags (DBC): DONE_MELEE_AUTO_ATTACK | TAKEN_DAMAGE.
//     Each proc (while in form) adds a Wrath stack (203004, max 5).
//     At 5 stacks, apply Titanic Momentum / Sanguine Hide if talented.
// ============================================================
class spell_gw_mountainous_wrath : public AuraScript
{
    PrepareAuraScript(spell_gw_mountainous_wrath);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ GW_SPELL_WRATH_BUFF });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!Gronnwalker::InForm(caster))
            return;

        caster->CastSpell(caster, GW_SPELL_WRATH_BUFF, true);

        if (Aura* w = caster->GetAura(GW_SPELL_WRATH_BUFF))
        {
            if (w->GetStackAmount() >= 5)
            {
                Player* p = caster->ToPlayer();
                if (p && Gronnwalker::GetRank(p, GW_SPELL_TITANIC_MOMENTUM_R1, 3))
                    caster->CastSpell(caster, GW_SPELL_TITANIC_MOMENTUM, true);
                if (p && Gronnwalker::GetRank(p, GW_SPELL_SANGUINE_HIDE_R1, 3))
                    caster->CastSpell(caster, GW_SPELL_SANGUINE_HP, true);
            }
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_gw_mountainous_wrath::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Gronn Charge (203002) — active #1.  DBC drives the CHARGE
//     (leap) + a 50% snare; the script adds a weapon-damage slam
//     on arrival, plus the 5-Wrath consume bonus (heavy hit + quake).
// ============================================================
class spell_gw_gronn_charge : public SpellScript
{
    PrepareSpellScript(spell_gw_gronn_charge);

    void HandleSlam(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Base slam: ~80% weapon damage + 15% AP.
        float weaponAvg =
            (caster->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             caster->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        int32 dmg = int32(weaponAvg * 0.80f
                          + caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.15f);

        // 5-Wrath consume: doubled slam + Ground Quake at the target.
        if (Gronnwalker::ConsumeMaxWrath(caster))
        {
            dmg *= 2;
            caster->CastSpell(target, GW_SPELL_GROUND_QUAKE, true);
        }

        caster->DealDamage(caster, target, dmg, nullptr,
            DIRECT_DAMAGE, SPELL_SCHOOL_MASK_NORMAL, GetSpellInfo(), false);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_gw_gronn_charge::HandleSlam,
            EFFECT_0, SPELL_EFFECT_DUMMY);
    }
};

// ============================================================
//  4. Boulder Toss (203007) — active #2.  DBC handles base ranged
//     boulder damage.  Script: 5-Wrath consume bonus (heavy hit +
//     quake) and Colossal Reach splash to nearby enemies.
// ============================================================
class spell_gw_boulder_toss : public SpellScript
{
    PrepareSpellScript(spell_gw_boulder_toss);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* primary = GetHitUnit();
        if (!caster || !primary)
            return;

        int32 dmg = GetHitDamage();

        // 5-Wrath consume: guaranteed heavy hit (doubled) + quake.
        if (Gronnwalker::ConsumeMaxWrath(caster))
        {
            dmg *= 2;
            SetHitDamage(dmg);
            caster->CastSpell(primary, GW_SPELL_GROUND_QUAKE, true);
        }

        // Colossal Reach: splash 40/60/80% of the impact to up to 3
        // enemies within 8yd of the primary target.
        Player* p = caster->ToPlayer();
        uint8 reach = p ? Gronnwalker::GetRank(p, GW_SPELL_COLOSSAL_REACH_R1, 3) : 0;
        if (reach)
        {
            int32 splash = CalculatePct(dmg, 20 + reach * 20); // 40/60/80%
            if (splash > 0)
            {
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
                    caster->DealDamage(caster, t, splash, nullptr,
                        SPELL_DIRECT_DAMAGE, SPELL_SCHOOL_MASK_NORMAL,
                        GetSpellInfo(), false);
                    if (++hit >= 3)
                        break;
                }
            }
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_gw_boulder_toss::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  5. Seismic Smash (203005) — active #3.  Weapon damage to target;
//     DBC handles the AoE stun (EFFECT_1 area).  Script: 5-Wrath
//     consume bonus (heavy hit + quake).
// ============================================================
class spell_gw_seismic_smash : public SpellScript
{
    PrepareSpellScript(spell_gw_seismic_smash);

    bool _maxWrath = false;

    void HandleCast()
    {
        _maxWrath = Gronnwalker::ConsumeMaxWrath(GetCaster());
    }

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        if (!_maxWrath)
            return;
        // Guaranteed heavy hit + Ground Quake at the target.
        SetHitDamage(GetHitDamage() * 2);
        if (Unit* caster = GetCaster())
            if (Unit* tgt = GetHitUnit())
                caster->CastSpell(tgt, GW_SPELL_GROUND_QUAKE, true);
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_gw_seismic_smash::HandleCast);
        OnEffectHitTarget += SpellEffectFn(
            spell_gw_seismic_smash::HandleDamage,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  6. Primal Roar (203006) — active #4.  Self-heal (DBC EFFECT_0
//     heal) + grant party within 20yd the +10% AP buff (203072).
// ============================================================
class spell_gw_primal_roar : public SpellScript
{
    PrepareSpellScript(spell_gw_primal_roar);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ GW_SPELL_PRIMAL_ROAR_AP });
    }

    void HandleAfterCast()
    {
        Unit* caster = GetCaster();
        Player* player = caster ? caster->ToPlayer() : nullptr;
        if (!player)
            return;

        std::list<Player*> members;
        if (Group* group = player->GetGroup())
        {
            for (GroupReference* itr = group->GetFirstMember(); itr; itr = itr->next())
                if (Player* m = itr->GetSource())
                    if (m->IsAlive() && m->IsWithinDistInMap(player, 20.0f))
                        members.push_back(m);
        }
        else
            members.push_back(player);

        for (Player* m : members)
            player->CastSpell(m, GW_SPELL_PRIMAL_ROAR_AP, true);
    }

    void Register() override
    {
        AfterCast += SpellCastFn(spell_gw_primal_roar::HandleAfterCast);
    }
};

// ============================================================
//  7. Gronn's Fury (203009) — capstone.  PERIODIC_DUMMY, 500ms ticks.
//     Each tick: a colossal smash on the current victim (weapon + AP)
//     delivered as Ground Quake, self-heal 10% of damage, and a Wrath
//     stack.  +50% per smash if cast at 5 Wrath stacks (empowered).
//     Cataclysm Mastery scales the per-smash damage (+20%/rank).
// ============================================================
class spell_gw_gronns_fury : public AuraScript
{
    PrepareAuraScript(spell_gw_gronns_fury);

    bool _empowered = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ GW_SPELL_GROUND_QUAKE });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        _empowered = Gronnwalker::ConsumeMaxWrath(GetTarget());
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;

        Unit* victim = caster->GetVictim();
        if (!victim || !victim->IsAlive())
            return;

        // Base smash: ~100% weapon damage + 30% AP.
        float weaponAvg =
            (caster->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             caster->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        float dmg = weaponAvg + caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.30f;

        if (_empowered)
            dmg *= 1.5f;

        // Cataclysm Mastery: +20% per rank.
        dmg *= Gronnwalker::MasteryMul(caster->ToPlayer());

        int32 finalDmg = int32(dmg);
        caster->CastCustomSpell(victim, GW_SPELL_GROUND_QUAKE,
            &finalDmg, nullptr, nullptr, true);

        // Self-heal 10% of damage dealt.
        if (int32 heal = int32(finalDmg * 0.10f))
            caster->ModifyHealth(heal);

        // Build a Wrath stack each smash.
        if (Gronnwalker::InForm(caster))
            caster->CastSpell(caster, GW_SPELL_WRATH_BUFF, true);
    }

    void Register() override
    {
        OnEffectApply += AuraEffectApplyFn(
            spell_gw_gronns_fury::OnApply, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_gw_gronns_fury::HandleTick, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — logout / death cleanup.
// ============================================================
class Gronnwalker_PlayerScript : public PlayerScript
{
public:
    Gronnwalker_PlayerScript() : PlayerScript("Gronnwalker_PlayerScript") { }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sGronnwalkerMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sGronnwalkerMgr->CleanupPlayer(player->GetGUID());
    }
};

void AddSC_gronnwalker_core()
{
    RegisterSpellScript(spell_gw_form);
    RegisterSpellScript(spell_gw_mountainous_wrath);
    RegisterSpellScript(spell_gw_gronn_charge);
    RegisterSpellScript(spell_gw_boulder_toss);
    RegisterSpellScript(spell_gw_seismic_smash);
    RegisterSpellScript(spell_gw_primal_roar);
    RegisterSpellScript(spell_gw_gronns_fury);
    new Gronnwalker_PlayerScript();
}
