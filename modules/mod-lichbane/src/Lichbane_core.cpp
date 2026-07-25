/*
 * CoffingQuest — mod-lichbane
 * Core mechanic scripts for the Lichbane (Warlich) 4th talent tree.
 *
 * 4 active abilities + core passive + capstone (8 registered scripts):
 *   1. spell_lb_form           — Warlich Form (Rime/Mgr cleanup on exit)
 *   2. spell_lb_rime_conduit   — CORE PASSIVE: builds Rime on Frost/Shadow dmg
 *   3. spell_lb_frost_lance    — ACTIVE #1: frost nuke; empowered -> Frost Nova
 *   4. spell_lb_shadow_reaper  — ACTIVE #2: shadow execute; empowered -> +dmg vs low hp
 *   5. spell_lb_bone_armor     — ACTIVE #3: charge-based absorb; empowered -> +charges
 *   5b.spell_lb_bone_shield_buff — Bone Shield charge-consume helper
 *   5c.spell_lb_howling_blast  — ACTIVE #4: frost AoE; empowered -> shatter burst
 *   6. spell_lb_soul_reaper    — CAPSTONE: channelled shadow apocalypse
 *
 * Empowered-Rime Mastery (tier 6, talent 226181-226183) layers
 * -10% CD / +20% effect per rank onto the empowered bonuses below.
 */

#include "Lichbane.h"
#include "ObjectAccessor.h"
#include "SharedDefines.h"

// Helper: Empowered Rime Mastery effect multiplier (1.0 .. 1.6) from the
// caster's ranks of talent 226181-226183 (+20% effect per rank).
static float LB_MasteryEffectMul(Unit* c)
{
    if (!c)
        return 1.0f;
    // rank = spell-id offset; the per-rank talent markers never stack,
    // so stack amount is always 1 and cannot encode the rank
    for (uint32 id = LB_SPELL_EMPOWERED_RIME_R3; id >= LB_EMPOWERED_RIME_R1; --id)
        if (c->HasAura(id))
            return 1.0f + 0.20f * float(id - LB_EMPOWERED_RIME_R1 + 1);
    return 1.0f;
}

// ============================================================
//  1. Warlich Form (226001) — on apply, frost/shadow visual;
//     on remove, drop Rime stacks + clear per-player Mgr state.
// ============================================================
class spell_lb_form : public AuraScript
{
    PrepareAuraScript(spell_lb_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        // Leaving Warlich Form: dump Rime stacks, the Eternal-Frost haste
        // mirror, and all per-player Mgr state so nothing lingers.
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(LB_SPELL_RIME_STACK);
        target->RemoveAurasDueToSpell(LB_SPELL_ETERNAL_FROST_HASTE);

        if (Player* p = target->ToPlayer())
            sLichbaneMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_lb_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Rime Conduit (226003) — CORE PASSIVE.  Whenever the DK deals
//     Frost or Shadow spell damage while in Warlich Form, add a Rime
//     stack (max 5).  DBC: ProcFlags = PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS
//     (take spell magic damage done), AuraName EFFECT_0 = DUMMY.
// ============================================================
class spell_lb_rime_conduit : public AuraScript
{
    PrepareAuraScript(spell_lb_rime_conduit);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_RIME_STACK });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !Lichbane::InForm(actor))
            return false;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        // Only Frost or Shadow schools feed Rime.
        return (d->GetSchoolMask() &
                (SPELL_SCHOOL_MASK_FROST | SPELL_SCHOOL_MASK_SHADOW)) != 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Lichbane::AddStack(GetTarget());
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_lb_rime_conduit::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_lb_rime_conduit::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Frost Lance (226002) — ACTIVE nuke.  DBC drives the base
//     SCHOOL_DAMAGE (Frost) on EFFECT_0.  Script:
//       * builds a Rime stack on hit (so the spammed nuke ramps Rime),
//       * if Rime is full -> SHATTER: double the hit + Frost Nova AoE,
//         scaled by Empowered-Rime Mastery (+20% effect / rank).
// ============================================================
class spell_lb_frost_lance : public SpellScript
{
    PrepareSpellScript(spell_lb_frost_lance);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_FROST_NOVA, LB_SPELL_RIME_STACK });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Only the primary target governs the shatter decision.
        if (target != GetExplTargetUnit())
            return;

        if (Lichbane::ConsumeMax(caster))
        {
            float mul = LB_MasteryEffectMul(caster);            // 1.0..1.6
            // SHATTER: double the lance, scaled by Empowered-Rime Mastery.
            SetHitDamage(int32(GetHitDamage() * 2.0f * mul));

            // Frost Nova shatter burst around the target.
            int32 burst = int32(caster->SpellBaseDamageBonusDone(
                                    SPELL_SCHOOL_MASK_FROST) * 0.50f * mul);
            if (burst < 1)
                burst = 1;
            caster->CastCustomSpell(target, LB_SPELL_FROST_NOVA,
                &burst, nullptr, nullptr, true);
        }
        else
        {
            // Non-empowered cast still feeds Rime.
            Lichbane::AddStack(caster);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_lb_frost_lance::HandleHit,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  4. Shadow Reaper (226005) — ACTIVE execute (Shadow school).
//     DBC drives base SCHOOL_DAMAGE on EFFECT_0.  Script:
//       * +100% damage vs targets below 35% hp (execute),
//       * if Rime full -> SHATTER: ignores the hp gate AND adds a flat
//         shadow detonation, both scaled by Empowered-Rime Mastery.
// ============================================================
class spell_lb_shadow_reaper : public SpellScript
{
    PrepareSpellScript(spell_lb_shadow_reaper);

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        float mul = LB_MasteryEffectMul(caster);
        bool shatter = Lichbane::ConsumeMax(caster);

        bool executeWindow = target->HealthBelowPct(35);
        if (executeWindow || shatter)
        {
            // Execute bonus: +100% base, scaled up by Mastery when shattered.
            float bonus = shatter ? (1.0f * mul) : 1.0f;
            SetHitDamage(int32(GetHitDamage() * (1.0f + bonus)));
        }

        if (shatter)
        {
            // Flat shadow detonation on top.
            int32 det = int32(caster->SpellBaseDamageBonusDone(
                                  SPELL_SCHOOL_MASK_SHADOW) * 0.75f * mul);
            if (det > 0)
                Unit::DealDamage(caster, target, det, nullptr,
                    SPELL_DIRECT_DAMAGE, SPELL_SCHOOL_MASK_SHADOW,
                    GetSpellInfo(), false);
        }
        else
        {
            Lichbane::AddStack(caster);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_lb_shadow_reaper::HandleHit,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  5. Bone Armor (226006) — ACTIVE self-shield.  Applies the
//     charge-based absorb buff (226071).  Each charge soaks a hit;
//     Bone Shield Mastery (226172-226173) adds charges, and a Rime
//     shatter grants +2 bonus charges.  Empowered-Rime Mastery scales
//     the per-charge absorb value.
// ============================================================
class spell_lb_bone_armor : public SpellScript
{
    PrepareSpellScript(spell_lb_bone_armor);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_BONE_SHIELD_BUFF });
    }

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        float mul = LB_MasteryEffectMul(caster);

        // Base 3 charges; +1 per rank of Bone Shield Mastery; +2 if shatter.
        // rank = spell-id offset (per-rank markers never stack)
        uint8 charges = 3;
        for (uint32 id = LB_SPELL_BONE_MASTERY_R3; id >= LB_BONE_MASTERY_R1; --id)
            if (caster->HasAura(id))
            {
                charges += uint8(id - LB_BONE_MASTERY_R1 + 1);
                break;
            }

        if (Lichbane::ConsumeMax(caster))
            charges += 2;

        // Per-charge absorb = 8% of max health, scaled by Mastery.
        int32 perCharge = int32(player->GetMaxHealth() * 0.08f * mul);
        if (perCharge < 1)
            perCharge = 1;

        // bp0 = per-charge absorb, applied as SCHOOL_ABSORB on the buff.
        int32 bp0 = perCharge;
        caster->CastCustomSpell(caster, LB_SPELL_BONE_SHIELD_BUFF,
            &bp0, nullptr, nullptr, true);

        if (Aura* shield = caster->GetAura(LB_SPELL_BONE_SHIELD_BUFF))
        {
            shield->SetStackAmount(charges);
            shield->RefreshDuration();
        }
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_lb_bone_armor::HandleCast);
    }
};

// ============================================================
//  5b. Bone Shield buff (226071) — consumes a charge each time the
//      wearer takes damage.  When charges hit 0 the aura drops.
//      DBC: EFFECT_0 = SCHOOL_ABSORB (per-charge bp0 from caster).
// ============================================================
class spell_lb_bone_shield_buff : public AuraScript
{
    PrepareAuraScript(spell_lb_bone_shield_buff);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        Unit* owner = GetTarget();
        if (!owner)
            return;
        Aura* self = GetAura();
        if (!self)
            return;
        uint8 charges = self->GetStackAmount();
        if (charges <= 1)
        {
            owner->RemoveAurasDueToSpell(LB_SPELL_BONE_SHIELD_BUFF);
            return;
        }
        self->SetStackAmount(charges - 1);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_lb_bone_shield_buff::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_lb_bone_shield_buff::HandleProc,
            EFFECT_0, SPELL_AURA_SCHOOL_ABSORB);
    }
};

// ============================================================
//  5c. Howling Blast (226007) — ACTIVE #4.  Frost AoE.  DBC drives
//      SCHOOL_DAMAGE (Frost) on area enemies (EFFECT_0).  Script:
//        * builds a single Rime stack on cast (once, on the primary),
//        * if Rime is full -> SHATTER: +100% damage to EVERY target hit
//          and a Frost Nova burst on the primary, scaled by Mastery.
//      Empowered state is snapshotted on the first handled target so the
//      multi-target hit applies the shatter uniformly.
// ============================================================
class spell_lb_howling_blast : public SpellScript
{
    PrepareSpellScript(spell_lb_howling_blast);

    bool _shatter = false;
    bool _decided = false;

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_FROST_NOVA, LB_SPELL_RIME_STACK });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Decide shatter exactly once (the AoE consumes a single full
        // Rime bar, applying the bonus to every target this cast hits).
        if (!_decided)
        {
            _decided = true;
            _shatter = Lichbane::ConsumeMax(caster);
            if (!_shatter)
                Lichbane::AddStack(caster);   // non-empowered cast feeds Rime
        }

        if (_shatter)
        {
            float mul = LB_MasteryEffectMul(caster);
            SetHitDamage(int32(GetHitDamage() * 2.0f * mul));

            // Frost Nova burst only on the explicit/primary target.
            if (target == GetExplTargetUnit())
            {
                int32 burst = int32(caster->SpellBaseDamageBonusDone(
                                        SPELL_SCHOOL_MASK_FROST) * 0.50f * mul);
                if (burst < 1)
                    burst = 1;
                caster->CastCustomSpell(target, LB_SPELL_FROST_NOVA,
                    &burst, nullptr, nullptr, true);
            }
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_lb_howling_blast::HandleHit,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  6. Soul Reaper / Apocalypse (226009) — CAPSTONE.  A 4s channel
//     (PERIODIC_DUMMY, 1s ticks).  Each tick detonates a shadow nova
//     on the snapshot target and pulses Rime.  If Rime was full at
//     cast it is shattered for a +50% per-tick bonus.  Empowered-Rime
//     Mastery scales tick damage AND (via DBC modifiers) the cooldown.
// ============================================================
class spell_lb_soul_reaper : public AuraScript
{
    PrepareAuraScript(spell_lb_soul_reaper);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ LB_SPELL_SOUL_REAPER_TICK });
    }

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        ObjectGuid guid = player->GetGUID();
        sLichbaneMgr->SetReaperEmpowered(guid, Lichbane::ConsumeMax(owner));

        if (Unit* sel = player->GetSelectedUnit())
            sLichbaneMgr->SetReaperTarget(guid, sel->GetGUID());
        else if (Unit* v = player->GetVictim())
            sLichbaneMgr->SetReaperTarget(guid, v->GetGUID());
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            if (Player* p = owner->ToPlayer())
            {
                sLichbaneMgr->SetReaperTarget(p->GetGUID(), ObjectGuid::Empty);
                sLichbaneMgr->SetReaperEmpowered(p->GetGUID(), false);
            }
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;
        ObjectGuid guid = player->GetGUID();

        Unit* target = ObjectAccessor::GetUnit(*player,
            sLichbaneMgr->GetReaperTarget(guid));
        if (!target || !target->IsAlive())
            return;

        float mul = LB_MasteryEffectMul(caster);
        if (sLichbaneMgr->IsReaperEmpowered(guid))
            mul *= 1.5f;

        int32 dmg = int32(caster->SpellBaseDamageBonusDone(
                              SPELL_SCHOOL_MASK_SHADOW) * 0.40f * mul);
        if (dmg < 1)
            dmg = 1;
        caster->CastCustomSpell(target, LB_SPELL_SOUL_REAPER_TICK,
            &dmg, nullptr, nullptr, true);

        // Each tick also pulses a Rime stack so the rotation continues.
        Lichbane::AddStack(caster);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_lb_soul_reaper::OnApply, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_lb_soul_reaper::OnRemove, EFFECT_0,
            SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_lb_soul_reaper::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — Soul Harvest (kill heal) + Mgr cleanup hooks.
//  (Soul Harvest is in core because it keys off creature/PvP kills.)
// ============================================================
class Lichbane_PlayerScript : public PlayerScript
{
public:
    Lichbane_PlayerScript() : PlayerScript("Lichbane_PlayerScript") { }

    void OnPlayerPVPKill(Player* killer, Player* /*victim*/) override
    {
        HandleSoulHarvest(killer);
    }

    void OnPlayerCreatureKill(Player* killer, Creature* victim) override
    {
        if (!killer || !victim)
            return;
        if (killer->isHonorOrXPTarget(victim))
            HandleSoulHarvest(killer);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sLichbaneMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sLichbaneMgr->CleanupPlayer(player->GetGUID());
    }

private:
    // Soul Harvest (226151-226153): killing blows in Warlich Form heal you
    // for 3/6/9% of max health and grant a Rime stack.
    void HandleSoulHarvest(Player* p)
    {
        if (!p || !Lichbane::InForm(p))
            return;

        // rank = spell-id offset; the per-rank talent markers never stack,
        // so stack amount cannot encode the rank
        uint32 rank = 0;
        for (uint32 id = LB_SPELL_SOUL_HARVEST_R3; id >= LB_SOUL_HARVEST_R1 && !rank; --id)
            if (p->HasAura(id))
                rank = id - LB_SOUL_HARVEST_R1 + 1;
        if (!rank)
            return;

        int32 pct = int32(rank) * 3;                     // 3/6/9%
        int32 heal = int32(p->GetMaxHealth() * pct / 100);
        if (heal > 0)
            p->CastCustomSpell(p, LB_SPELL_SOUL_HARVEST_HEAL,
                &heal, nullptr, nullptr, true);

        Lichbane::AddStack(p);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_lichbane_core()
{
    RegisterSpellScript(spell_lb_form);
    RegisterSpellScript(spell_lb_rime_conduit);
    RegisterSpellScript(spell_lb_frost_lance);
    RegisterSpellScript(spell_lb_shadow_reaper);
    RegisterSpellScript(spell_lb_bone_armor);
    RegisterSpellScript(spell_lb_bone_shield_buff);
    RegisterSpellScript(spell_lb_howling_blast);
    RegisterSpellScript(spell_lb_soul_reaper);
    new Lichbane_PlayerScript();
}
