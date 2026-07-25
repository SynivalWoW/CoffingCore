/*
 * CoffingQuest — mod-carnage
 * Core mechanic scripts for the Carnage 4th talent tree.
 *
 * 9 scripts:
 *   1. spell_cg_form               — Carnage Form (cleanup hook)
 *   2. spell_cg_rending_claws      — Rending Claws (Bloodbath, Crimson Rend, bleed tracker)
 *   3. spell_cg_bloodlust_frenzy   — Bloodlust Frenzy proc (bleed tick → Frenzy stack)
 *   4. spell_cg_frenzy_buff        — Frenzy buff (per-stack leech)
 *   5. spell_cg_eviscerating_maul  — Eviscerating Maul (bleed bonus, Mortal Wounds, Apex Predator)
 *   6. spell_cg_blood_frenzy       — Blood Frenzy (consume Frenzy stacks, heal, Blood Shield, Blood Gorge)
 *   7. spell_cg_bloodbath          — Bloodbath buff (charge tracker)
 *   8. spell_cg_warlords_command   — Warlord's Command (DBC-driven, this is a presence stub)
 *   9. spell_cg_primal_rampage     — Primal Rampage capstone (periodic strikes + Rending + heal)
 */

#include "Carnage.h"
#include "ObjectAccessor.h"

// ============================================================
//  1. Carnage Form (201001) — Clean up CarnageMgr state when
//     form drops (logout cleanup is handled by PlayerScript).
// ============================================================
class spell_cg_form : public AuraScript
{
    PrepareAuraScript(spell_cg_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(CG_SPELL_FRENZY_BUFF);
        target->RemoveAurasDueToSpell(CG_SPELL_BLOODBATH);
        if (Player* p = target->ToPlayer())
            sCarnageMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_cg_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Rending Claws (201002) — Apply bleed, handle Crimson Rend
//     max-stack expansion, Bloodbath bonus damage + heal-from-
//     bleed, and Taste for Blood crit-vs-bleeding bonus.
// ============================================================
class spell_cg_rending_claws : public SpellScript
{
    PrepareSpellScript(spell_cg_rending_claws);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        int32 dmg = GetHitDamage();

        // Taste for Blood: +10/20% crit chance vs bleeding
        if (target->HasAuraType(SPELL_AURA_PERIODIC_DAMAGE)
            && player->HasAura(CG_SPELL_TASTE_FOR_BLOOD_R2))
        {
            // Approximate by rolling a bonus crit and doubling damage
            Aura* tfb = player->GetAura(CG_SPELL_TASTE_FOR_BLOOD_R2 - 1);
            int32 bonus = (tfb ? tfb->GetStackAmount() : 2) * 10;
            if (roll_chance_i(bonus))
            {
                dmg *= 2;
                SetHitDamage(dmg);
            }
        }

        // Bloodbath: +100% damage on next 3 Rending Claws
        ObjectGuid guid = player->GetGUID();
        uint8 bbCharges = sCarnageMgr->GetBloodbathCharges(guid);
        if (bbCharges > 0)
        {
            SetHitDamage(dmg * 2);
            sCarnageMgr->SetBloodbathCharges(guid, bbCharges - 1);
            if (bbCharges - 1 == 0)
                player->RemoveAurasDueToSpell(CG_SPELL_BLOODBATH);
        }
    }

    void HandleAfterHit()
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // Crimson Rend R1/R2: extend bleed stack cap by 1/2
        if (Aura* cr = player->GetAura(CG_SPELL_CRIMSON_REND_R2)
            ? player->GetAura(CG_SPELL_CRIMSON_REND_R2)
            : player->GetAura(CG_SPELL_CRIMSON_REND_R2 - 1))
        {
            if (Aura* bleed = target->GetAura(CG_SPELL_RENDING_CLAWS,
                                              caster->GetGUID()))
            {
                uint8 newCap = 3 + cr->GetStackAmount();
                uint8 cur = bleed->GetStackAmount();
                if (cur < newCap)
                    bleed->SetStackAmount(cur + 1);
            }
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_cg_rending_claws::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
        AfterHit += SpellHitFn(spell_cg_rending_claws::HandleAfterHit);
    }
};

// AuraScript half — tracks bleed-tick damage for Bloodbath heal.
class spell_cg_rending_claws_aura : public AuraScript
{
    PrepareAuraScript(spell_cg_rending_claws_aura);

    void HandleTick(AuraEffect const* aurEff)
    {
        Unit* caster = GetCaster();
        Unit* target = GetTarget();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // If a Bloodbath buff is or was recently active, accumulate
        // bleed damage so Blood Frenzy / Bloodbath self-heal can read it.
        if (player->HasAura(CG_SPELL_BLOODBATH)
            || sCarnageMgr->GetBloodbathCharges(player->GetGUID()) > 0)
        {
            sCarnageMgr->AddBleedDamage(player->GetGUID(),
                target->GetGUID(),
                static_cast<uint32>(aurEff->GetAmount()));
        }
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_cg_rending_claws_aura::HandleTick,
            EFFECT_1, SPELL_AURA_PERIODIC_DAMAGE);
    }
};

// ============================================================
//  3. Bloodlust Frenzy (201003) — Proc on bleed tick → stack
//     201004 Frenzy buff (max 5, 12s, refreshed by every tick).
// ============================================================
class spell_cg_bloodlust_frenzy : public AuraScript
{
    PrepareAuraScript(spell_cg_bloodlust_frenzy);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ CG_SPELL_FRENZY_BUFF });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return false;
        // Only bleeds (periodic physical from our family)
        SpellInfo const* s = d->GetSpellInfo();
        if (!s)
            return false;
        return (d->GetSchoolMask() & SPELL_SCHOOL_MASK_NORMAL)
            && (s->HasAura(SPELL_AURA_PERIODIC_DAMAGE)
                || s->Id == CG_SPELL_RENDING_CLAWS
                || s->Id == CG_SPELL_DEEP_WOUNDS_BLEED);
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        Aura* buff = caster->GetAura(CG_SPELL_FRENZY_BUFF);
        if (buff)
        {
            uint8 stacks = buff->GetStackAmount();
            if (stacks < 5)
                buff->SetStackAmount(stacks + 1);
            buff->RefreshDuration();
        }
        else
        {
            caster->CastSpell(caster, CG_SPELL_FRENZY_BUFF, true);
        }
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_cg_bloodlust_frenzy::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_cg_bloodlust_frenzy::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  4. Frenzy buff (201004) — Per-stack leech on damage done.
//     Stack count also feeds Sanguine Fortitude and Unending Fury.
// ============================================================
class spell_cg_frenzy_buff : public AuraScript
{
    PrepareAuraScript(spell_cg_frenzy_buff);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
    }

    // Apply +1% leech per stack via on-damage hook
    void HandleLeech(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return;

        uint8 stacks = GetAura()->GetStackAmount();
        int32 healAmt = CalculatePct(d->GetDamage(), stacks * 1);
        if (healAmt > 0)
            caster->CastCustomSpell(caster, 18790, &healAmt,
                nullptr, nullptr, true);
    }

    void OnStackChange(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        // Re-sync derived buffs (Unending Fury per-stack DR,
        // Sanguine Fortitude at 5 stacks) — handled in capstone scripts
        // by periodic ticks; this hook is a no-op marker.
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_cg_frenzy_buff::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_cg_frenzy_buff::HandleLeech,
            EFFECT_1, SPELL_AURA_DUMMY);
        AfterEffectApply += AuraEffectApplyFn(
            spell_cg_frenzy_buff::OnStackChange,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_DONE,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  5. Eviscerating Maul (201005) — +50% vs bleeding,
//     Mortal Wounds R1-R3 healing debuff, Apex Predator R3
//     double-damage chance.
// ============================================================
class spell_cg_eviscerating_maul : public SpellScript
{
    PrepareSpellScript(spell_cg_eviscerating_maul);

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        int32 dmg = GetHitDamage();

        // +50% damage if target is bleeding
        if (target->HasAuraType(SPELL_AURA_PERIODIC_DAMAGE))
            dmg = static_cast<int32>(dmg * 1.5f);

        // Apex Predator R3: 10/20/30% chance for double damage
        if (Aura* ap = player->GetAura(CG_SPELL_APEX_PREDATOR_R3)
            ? player->GetAura(CG_SPELL_APEX_PREDATOR_R3)
            : player->GetAura(CG_SPELL_APEX_PREDATOR_R3 - 1)
            ? player->GetAura(CG_SPELL_APEX_PREDATOR_R3 - 1)
            : player->GetAura(CG_SPELL_APEX_PREDATOR_R3 - 2))
        {
            int32 chance = ap->GetStackAmount() * 10;
            if (roll_chance_i(chance))
                dmg *= 2;
        }

        SetHitDamage(dmg);

        // Mortal Wounds R1-R3: apply healing debuff
        if (Aura* mw = player->GetAura(CG_SPELL_MORTAL_WOUNDS_R3)
            ? player->GetAura(CG_SPELL_MORTAL_WOUNDS_R3)
            : player->GetAura(CG_SPELL_MORTAL_WOUNDS_R3 - 1)
            ? player->GetAura(CG_SPELL_MORTAL_WOUNDS_R3 - 1)
            : player->GetAura(CG_SPELL_MORTAL_WOUNDS_R3 - 2))
        {
            int32 reduction = mw->GetStackAmount() * 10; // 10/20/30%
            int32 bp0 = -reduction;
            player->CastCustomSpell(target,
                CG_SPELL_MORTAL_WOUNDS_DEBUFF,
                &bp0, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_cg_eviscerating_maul::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  6. Blood Frenzy (201006) — Consume Frenzy stacks → heal
//     5% max HP per stack.  Blood Shield R3 grants absorb for
//     10/20/30% of healing.  Blood Gorge R2 adds +5/10% max HP
//     buff for 15s.
// ============================================================
class spell_cg_blood_frenzy : public SpellScript
{
    PrepareSpellScript(spell_cg_blood_frenzy);

    void HandleHeal(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        Aura* frenzy = player->GetAura(CG_SPELL_FRENZY_BUFF);
        if (!frenzy)
        {
            SetHitHeal(0);
            return;
        }
        uint8 stacks = frenzy->GetStackAmount();
        int32 healAmt = static_cast<int32>(
            player->GetMaxHealth() * 0.05f * stacks);
        SetHitHeal(healAmt);

        // Blood Shield R1-R3: 10/20/30% of healing → absorb shield
        if (Aura* bs = player->GetAura(CG_SPELL_BLOOD_SHIELD_R3)
            ? player->GetAura(CG_SPELL_BLOOD_SHIELD_R3)
            : player->GetAura(CG_SPELL_BLOOD_SHIELD_R3 - 1)
            ? player->GetAura(CG_SPELL_BLOOD_SHIELD_R3 - 1)
            : player->GetAura(CG_SPELL_BLOOD_SHIELD_R3 - 2))
        {
            int32 absorbPct = bs->GetStackAmount() * 10;
            int32 absorb = CalculatePct(healAmt, absorbPct);
            int32 bp0 = absorb;
            player->CastCustomSpell(player, CG_SPELL_BLOOD_SHIELD_ABSORB,
                &bp0, nullptr, nullptr, true);
        }

        // Blood Gorge R1/R2: +5/10% max HP for 15s
        if (Aura* bg = player->GetAura(CG_SPELL_BLOOD_GORGE_R2)
            ? player->GetAura(CG_SPELL_BLOOD_GORGE_R2)
            : player->GetAura(CG_SPELL_BLOOD_GORGE_R2 - 1))
        {
            int32 hpPct = bg->GetStackAmount() * 5;
            int32 bp0 = hpPct;
            player->CastCustomSpell(player, CG_SPELL_BLOOD_GORGE_HP,
                &bp0, nullptr, nullptr, true);
        }

        // Consume the Frenzy stacks
        player->RemoveAurasDueToSpell(CG_SPELL_FRENZY_BUFF);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_cg_blood_frenzy::HandleHeal,
            EFFECT_0, SPELL_EFFECT_HEAL);
    }
};

// ============================================================
//  7. Bloodbath (201008) — On apply: stash 3 charges in CarnageMgr.
//     On remove: zero charges and grant the heal-from-bleed if any.
// ============================================================
class spell_cg_bloodbath : public AuraScript
{
    PrepareAuraScript(spell_cg_bloodbath);

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        sCarnageMgr->SetBloodbathCharges(owner->GetGUID(), 3);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* p = owner->ToPlayer();
        if (!p)
            return;

        ObjectGuid guid = p->GetGUID();
        sCarnageMgr->SetBloodbathCharges(guid, 0);

        // Heal for 50% of bleed damage dealt during Bloodbath
        // (accumulated by spell_cg_rending_claws_aura tick handler)
        uint32 healTotal = 0;
        // We don't know the victims at this point, so iterate
        // hostile targets in range and sum their accumulated damage.
        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(p, p, 100.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(p, targets, check);
        Cell::VisitObjects(p, searcher, 100.0f);

        for (Unit* t : targets)
            healTotal += sCarnageMgr->ConsumeBleedDamage(guid, t->GetGUID());

        if (healTotal > 0)
        {
            int32 healAmt = static_cast<int32>(healTotal / 2);
            p->CastCustomSpell(p, 18790, &healAmt, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_cg_bloodbath::OnApply, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_cg_bloodbath::OnRemove, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  8. Warlord's Command (201009) — DBC drives the +5% party
//     damage buff directly.  Script presence is to validate
//     IDs and gate cast on Carnage Form (a class-fantasy rule).
// ============================================================
class spell_cg_warlords_command : public SpellScript
{
    PrepareSpellScript(spell_cg_warlords_command);

    SpellCastResult CheckCast()
    {
        Unit* caster = GetCaster();
        if (!caster || !caster->HasAura(CG_SPELL_FORM))
            return SPELL_FAILED_ONLY_SHAPESHIFT;
        return SPELL_CAST_OK;
    }

    void Register() override
    {
        OnCheckCast += SpellCheckCastFn(spell_cg_warlords_command::CheckCast);
    }
};

// ============================================================
//  9. Primal Rampage (201010) — Capstone PERIODIC_DUMMY.
//     6 strikes over 3s (Rampage Mastery extends).  Each strike:
//     100% weapon damage, applies Rending Claws, heals for 15%
//     of damage.  +50% damage if 5 Frenzy stacks at cast.
// ============================================================
class spell_cg_primal_rampage : public AuraScript
{
    PrepareAuraScript(spell_cg_primal_rampage);

    bool _bonusDamage = false;
    ObjectGuid _targetGuid;

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* p = owner->ToPlayer();
        if (!p)
            return;
        if (Unit* sel = p->GetSelectedUnit())
            _targetGuid = sel->GetGUID();
        Aura* frenzy = p->GetAura(CG_SPELL_FRENZY_BUFF);
        _bonusDamage = frenzy && frenzy->GetStackAmount() >= 5;
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* p = caster->ToPlayer();
        if (!p)
            return;

        Unit* target = ObjectAccessor::GetUnit(*p, _targetGuid);
        if (!target || !target->IsAlive())
            return;

        // 100% weapon damage
        float weaponAvg =
            (p->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             p->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        int32 dmg = static_cast<int32>(weaponAvg);
        if (_bonusDamage)
            dmg = static_cast<int32>(dmg * 1.5f);

        Carnage::DealScriptDamage(p, target, dmg,
            SPELL_SCHOOL_MASK_NORMAL, GetSpellInfo());

        // Apply / refresh a Rending Claws stack
        p->CastSpell(target, CG_SPELL_RENDING_CLAWS, true);

        // Heal for 15% of damage dealt
        int32 healAmt = CalculatePct(dmg, 15);
        if (healAmt > 0)
            p->CastCustomSpell(p, 18790, &healAmt, nullptr, nullptr, true);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_cg_primal_rampage::OnApply,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_cg_primal_rampage::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — Rampage Mastery cooldown/duration mod,
//  logout cleanup, Relentless Assault kill hook.
// ============================================================
class Carnage_PlayerScript : public PlayerScript
{
public:
    Carnage_PlayerScript() : PlayerScript("Carnage_PlayerScript") { }

    void OnPlayerLogout(Player* p) override
    {
        if (p) sCarnageMgr->CleanupPlayer(p->GetGUID());
    }

    void OnPlayerJustDied(Player* p) override
    {
        if (p) sCarnageMgr->CleanupPlayer(p->GetGUID());
    }

    void OnPlayerCreatureKill(Player* killer, Creature* victim) override
    {
        HandleRelentless(killer, victim);
    }

    void OnPlayerPVPKill(Player* killer, Player* /*victim*/) override
    {
        HandleRelentless(killer, nullptr);
    }

private:
    void HandleRelentless(Player* killer, Creature* victim)
    {
        if (!killer || !killer->HasAura(CG_SPELL_FORM))
            return;
        if (victim && !killer->isHonorOrXPTarget(victim))
            return;

        Aura* ra = killer->GetAura(CG_SPELL_RELENTLESS_ASSAULT_R2)
            ? killer->GetAura(CG_SPELL_RELENTLESS_ASSAULT_R2)
            : killer->GetAura(CG_SPELL_RELENTLESS_ASSAULT_R2 - 1);
        if (!ra)
            return;

        // Reset Eviscerating Maul CD
        killer->RemoveSpellCooldown(CG_SPELL_EVISCERATING_MAUL, true);

        // +10/20% damage for 15s via helper buff
        int32 pct = ra->GetStackAmount() * 10;
        int32 bp0 = pct;
        killer->CastCustomSpell(killer, CG_SPELL_RELENTLESS_DMG_BUFF,
            &bp0, nullptr, nullptr, true);
    }
};

// Rampage Mastery (201311-201313) — Marker.  -10/20/30% CD and
// +20/40/60% duration on Primal Rampage are wired via DBC:
// two AuraName effects on each rank using SPELL_AURA_ADD_PCT_MODIFIER
// (108), EffectMiscValue = SPELLMOD_COOLDOWN (10) / SPELLMOD_DURATION (8),
// EffectSpellClassMask matched to Primal Rampage.
class spell_cg_rampage_mastery : public AuraScript
{
    PrepareAuraScript(spell_cg_rampage_mastery);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_carnage_core()
{
    RegisterSpellScript(spell_cg_form);
    RegisterSpellScript(spell_cg_rending_claws);
    RegisterSpellScript(spell_cg_rending_claws_aura);
    RegisterSpellScript(spell_cg_bloodlust_frenzy);
    RegisterSpellScript(spell_cg_frenzy_buff);
    RegisterSpellScript(spell_cg_eviscerating_maul);
    RegisterSpellScript(spell_cg_blood_frenzy);
    RegisterSpellScript(spell_cg_bloodbath);
    RegisterSpellScript(spell_cg_warlords_command);
    RegisterSpellScript(spell_cg_primal_rampage);
    RegisterSpellScript(spell_cg_rampage_mastery);
    new Carnage_PlayerScript();
}
