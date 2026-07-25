/*
 * CoffingQuest — mod-voidbrute
 * Core mechanic scripts for the Void Brute 4th talent tree (Warlock).
 *
 * Scripts in this file:
 *   1. spell_vb_form            — Void Form (apply/remove cleanup hook)
 *   2. spell_vb_void_surge      — Void Surge core passive (Dread builder, T3)
 *   3. spell_vb_void_smash      — Void Smash active (Shadow strike + Dread spend)
 *   4. spell_vb_void_brand      — Void Brand active (applies Shadow DoT debuff)
 *   5. spell_vb_void_brand_dot  — Void Brand DoT (Virulent Brand spread on tick)
 *   6. spell_vb_dread_drain     — Dread Drain active (channel: damage + self-heal)
 *   7. spell_vb_corrupting_howl — Corrupting Howl active (PBAoE Shadow + Dread)
 *   + VoidBrute_PlayerScript    — login/logout/death state cleanup
 */

#include "VoidBrute.h"

// ============================================================
//  1. Void Form (228001) — On apply, nothing special (DBC drives the
//     shapeshift + mana-keep flag).  On remove (form cancel/death),
//     drop the Dread bar and clear transient Mgr state.
// ============================================================
class spell_vb_form : public AuraScript
{
    PrepareAuraScript(spell_vb_form);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(VB_SPELL_DREAD_STACK);
        if (Player* p = target->ToPlayer())
            sVoidBruteMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_vb_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Void Surge (228003) — Core passive (tier 3).  Procs on Shadow
//     spell damage and on melee strikes while in Void Form, adding a
//     Dread stack.  Creeping Dread R2 lets it also fire on periodic
//     (DoT) Shadow ticks; that extra proc flag is set in DBC and the
//     CheckProc below simply accepts whatever the engine forwards
//     once the player has the talent.
//
//     DBC ProcFlags for this spell: PROC_FLAG_DONE_SPELL_MELEE_DMG_CLASS
//     (0x4) | PROC_FLAG_DONE_MELEE_AUTO_ATTACK (0x4? — set by orchestrator)
//     | PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS_NEG (0x4000).
// ============================================================
class spell_vb_void_surge : public AuraScript
{
    PrepareAuraScript(spell_vb_void_surge);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_DREAD_STACK });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActor();
        if (!actor || !VoidBrute::InForm(actor))
            return false;

        DamageInfo* dmg = eventInfo.GetDamageInfo();
        // Auto-attacks have no SpellInfo; accept them as melee builders.
        SpellInfo const* s = eventInfo.GetSpellInfo();
        if (!s)
            return dmg != nullptr;  // melee auto-attack

        // Periodic (DoT) ticks only build Dread with Creeping Dread.
        bool isPeriodic = (eventInfo.GetTypeMask() &
            (PROC_FLAG_DONE_PERIODIC | PROC_FLAG_TAKEN_PERIODIC)) != 0;
        if (isPeriodic)
        {
            Unit* owner = GetTarget();
            // 228131 = Creeping Dread R1 base id (R2 == VB_SPELL_CREEPING_DREAD_R2)
            return owner && (owner->HasAura(VB_SPELL_CREEPING_DREAD_R2) ||
                             owner->HasAura(VB_SPELL_CREEPING_DREAD_R2 - 1));
        }

        // Direct Shadow magic or melee — always builds.
        if (s->GetSchoolMask() & SPELL_SCHOOL_MASK_SHADOW)
            return true;
        // Melee weapon class spells (Void Smash etc.)
        return s->DmgClass == SPELL_DAMAGE_CLASS_MELEE;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        VoidBrute::AddDread(caster, 1);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_vb_void_surge::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_vb_void_surge::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Void Smash (228002) — Active.  Shadow weapon strike.  DBC drives
//     the base NORMALIZED_WEAPON_DMG effect.  Script logic:
//       * If the Dread bar is full (5): consume it, double the hit, and
//         detonate a Shadow burst (228071) around the target.
//       * Malevolence R3: each Dread stack adds +2/4/6% damage (read at
//         hit time, before any consume).
//       * Dread Harvest R2: a maxed Void Smash also heals the Warlock.
//       * Shadow Weaving R3: chance to reset Void Brand's cooldown.
// ============================================================
class spell_vb_void_smash : public SpellScript
{
    PrepareSpellScript(spell_vb_void_smash);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_ERUPTION_DAMAGE, VB_SPELL_DREAD_DRAIN_HEAL });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Only apply the spender logic to the primary (explicit) target.
        if (target != GetExplTargetUnit())
            return;

        Player* player = caster->ToPlayer();

        // --- Malevolence R1-3: +2/4/6% per Dread stack (before consume) ---
        // Ranks are distinct spell ids (228151..228153); the rank == which id
        // is present.  Each rank's EFFECT_0 BasePoints stores its per-stack %.
        uint8 dread = VoidBrute::GetDread(caster);
        if (dread > 0 && player)
        {
            if (uint8 rank = VoidBrute::RankOf(player, VB_SPELL_MALEVOLENCE_R3, 3))
            {
                int32 perStack = rank * 2;          // R1=2, R2=4, R3=6
                int32 bonusPct = perStack * dread;
                SetHitDamage(GetHitDamage() + CalculatePct(GetHitDamage(), bonusPct));
            }
        }

        // --- Full-bar spender: consume 5 Dread, double + detonate ---
        if (VoidBrute::ConsumeMax(caster))
        {
            SetHitDamage(static_cast<int32>(GetHitDamage() * VoidBruteConst::SMASH_EMPOWER_MUL));
            caster->CastSpell(target, VB_SPELL_ERUPTION_DAMAGE, true);

            // Dread Harvest R1-2: heal 5/10% of max health on a full spend.
            if (player)
            {
                if (uint8 rank = VoidBrute::RankOf(player, VB_SPELL_DREAD_HARVEST_R2, 2))
                {
                    int32 healPct = rank * 5;       // R1=5, R2=10
                    int32 heal = CalculatePct(int32(player->GetMaxHealth()), healPct);
                    if (heal > 0)
                        player->CastCustomSpell(player, VB_SPELL_DREAD_DRAIN_HEAL,
                            &heal, nullptr, nullptr, true);
                }
            }
        }

        // --- Shadow Weaving R1-3: 10/20/30% chance to reset Void Brand CD ---
        if (player)
        {
            if (uint8 rank = VoidBrute::RankOf(player, VB_SPELL_SHADOW_WEAVING_R3, 3))
            {
                if (roll_chance_i(rank * 10))
                    player->RemoveSpellCooldown(VB_SPELL_VOID_BRAND, true);
            }
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_vb_void_smash::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  4. Void Brand (228004) — Active.  Applies the Void Brand DoT
//     (228072) to the target.  Virulent Brand R3 amplifies the DoT
//     base points by +10/20/30% (passed via bp); the orchestrator's
//     DBC DoT already carries the base tick, we scale through bp0.
// ============================================================
class spell_vb_void_brand : public SpellScript
{
    PrepareSpellScript(spell_vb_void_brand);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_VOID_BRAND_DOT });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();

        // Base tick value scales from spell power (Shadow).
        int32 tick = static_cast<int32>(
            caster->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_SHADOW) * 0.20f);
        if (tick < 1)
            tick = static_cast<int32>(
                caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.06f);

        // --- Virulent Brand R1-3: +10/20/30% DoT strength ---
        if (player)
            if (uint8 rank = VoidBrute::RankOf(player, VB_SPELL_VIRULENT_BRAND_R3, 3))
                tick += CalculatePct(tick, rank * 10);

        caster->CastCustomSpell(target, VB_SPELL_VOID_BRAND_DOT,
            &tick, nullptr, nullptr, true);

        // Building a brand also feeds the Dread engine once.
        if (VoidBrute::InForm(caster))
            VoidBrute::AddDread(caster, 1);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_vb_void_brand::HandleHit,
            EFFECT_0, SPELL_EFFECT_DUMMY);
    }
};

// ============================================================
//  5. Void Brand DoT (228072) — periodic Shadow.  With Virulent Brand
//     R3 learned, each tick has a chance to spread the brand to a
//     nearby unbranded enemy (one jump per tick, 8yd).
// ============================================================
class spell_vb_void_brand_dot : public AuraScript
{
    PrepareAuraScript(spell_vb_void_brand_dot);

    void HandleTick(AuraEffect const* aurEff)
    {
        Unit* caster = GetCaster();
        Unit* target = GetTarget();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();
        if (!player)
            return;

        Aura* vb = player->GetAura(VB_SPELL_VIRULENT_BRAND_R3);
        if (!vb)
            return;  // spread is the R3 capstone of this line only

        // 15% chance per tick to jump to a fresh target.
        if (!roll_chance_i(15))
            return;

        std::list<Unit*> nearby;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(target, caster, 8.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(target, nearby, check);
        Cell::VisitObjects(target, searcher, 8.0f);

        for (Unit* t : nearby)
        {
            if (t == target || !t->IsAlive())
                continue;
            if (t->HasAura(VB_SPELL_VOID_BRAND_DOT, caster->GetGUID()))
                continue;
            int32 tick = aurEff->GetAmount();
            caster->CastCustomSpell(t, VB_SPELL_VOID_BRAND_DOT,
                &tick, nullptr, nullptr, true);
            break;  // one jump per tick
        }
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_vb_void_brand_dot::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DAMAGE);
    }
};

// ============================================================
//  6. Dread Drain (228005) — Active channel.  DBC carries the channel
//     (PERIODIC_DUMMY, ~3s, 1s ticks).  Each tick deals Shadow damage
//     to the channel target and heals the Warlock for 50% of it.
//     Spending a full Dread bar at cast empowers every tick (+50%).
//     Relentless Void R3 gives a chance to refund a Dread stack on tick.
// ============================================================
class spell_vb_dread_drain : public SpellScript
{
    PrepareSpellScript(spell_vb_dread_drain);

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;
        // Snapshot empower: consume a full bar to supercharge the channel.
        bool emp = VoidBrute::ConsumeMax(caster);
        sVoidBruteMgr->SetDrainEmpowered(player->GetGUID(), emp);
    }

    void Register() override
    {
        OnCast += SpellCastFn(spell_vb_dread_drain::HandleCast);
    }
};

class spell_vb_dread_drain_aura : public AuraScript
{
    PrepareAuraScript(spell_vb_dread_drain_aura);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_DREAD_DRAIN_HEAL, VB_SPELL_DREAD_STACK });
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;
        Unit* target = GetTarget();
        if (!target || !target->IsAlive() || target == caster)
            return;

        bool emp = sVoidBruteMgr->IsDrainEmpowered(player->GetGUID());

        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * VoidBruteConst::DRAIN_TICK_AP);
        int32 sp = static_cast<int32>(
            caster->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_SHADOW) * 0.20f);
        dmg += sp;
        if (emp)
            dmg += CalculatePct(dmg, 50);
        if (dmg < 1)
            dmg = 1;

        Unit::DealDamage(caster, target, dmg, nullptr, SPELL_DIRECT_DAMAGE,
            SPELL_SCHOOL_MASK_SHADOW, GetSpellInfo(), false);

        int32 heal = CalculatePct(dmg, int32(VoidBruteConst::DRAIN_HEAL_PCT));
        if (heal > 0)
            caster->CastCustomSpell(caster, VB_SPELL_DREAD_DRAIN_HEAL,
                &heal, nullptr, nullptr, true);

        // Relentless Void R1-3: 10/20/30% chance to refund a Dread stack.
        if (uint8 rank = VoidBrute::RankOf(player, VB_SPELL_RELENTLESS_VOID_R3, 3))
            if (roll_chance_i(rank * 10))
                VoidBrute::AddDread(caster, 1);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            if (Player* p = owner->ToPlayer())
                sVoidBruteMgr->SetDrainEmpowered(p->GetGUID(), false);
    }

    void Register() override
    {
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_vb_dread_drain_aura::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_vb_dread_drain_aura::OnRemove,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  7. Corrupting Howl (228006) — Active PBAoE.  DBC carries a small
//     base SCHOOL_DAMAGE; the script deals the real AoE Shadow burst
//     to all enemies in 8yd and builds 1 Dread per cast.  Engulfing
//     Dread R2 applies a damage-taken amp debuff (228076) to everyone
//     it hits (10/20%).
// ============================================================
class spell_vb_corrupting_howl : public SpellScript
{
    PrepareSpellScript(spell_vb_corrupting_howl);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ VB_SPELL_ENGULFING_DREAD });
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target || !target->IsAlive())
            return;

        Player* player = caster->ToPlayer();

        int32 dmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.25f);
        int32 sp = static_cast<int32>(
            caster->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_SHADOW) * 0.30f);
        dmg += sp;
        if (dmg < 1)
            dmg = 1;
        // The DBC effect is SCHOOL_DAMAGE on a Shadow spell, so this lands
        // as Shadow with full spell-damage modifiers applied.
        SetHitDamage(dmg);

        // --- Engulfing Dread R1-2: damage-taken amp on each victim ---
        if (player)
        {
            if (uint8 rank = VoidBrute::RankOf(player, VB_SPELL_ENGULFING_DREAD_R2, 2))
            {
                int32 amp = rank * 10;  // R1=10, R2=20
                caster->CastCustomSpell(target, VB_SPELL_ENGULFING_DREAD,
                    &amp, &amp, nullptr, true);
            }
        }
    }

    void HandleAfterCast()
    {
        Unit* caster = GetCaster();
        if (caster && VoidBrute::InForm(caster))
            VoidBrute::AddDread(caster, 1);
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_vb_corrupting_howl::HandleHit,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
        AfterCast += SpellCastFn(spell_vb_corrupting_howl::HandleAfterCast);
    }
};

// ============================================================
//  PlayerScript — transient-state cleanup on login/logout/death.
// ============================================================
class VoidBrute_PlayerScript : public PlayerScript
{
public:
    VoidBrute_PlayerScript() : PlayerScript("VoidBrute_PlayerScript") { }

    void OnPlayerLogin(Player* player) override
    {
        // Ensure no stale Dread bar survives a relog inside the form.
        if (player && !VoidBrute::InForm(player))
            player->RemoveAurasDueToSpell(VB_SPELL_DREAD_STACK);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sVoidBruteMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sVoidBruteMgr->CleanupPlayer(player->GetGUID());
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_voidbrute_core()
{
    RegisterSpellScript(spell_vb_form);
    RegisterSpellScript(spell_vb_void_surge);
    RegisterSpellScript(spell_vb_void_smash);
    RegisterSpellScript(spell_vb_void_brand);
    RegisterSpellScript(spell_vb_void_brand_dot);
    RegisterSpellScript(spell_vb_dread_drain);
    RegisterSpellScript(spell_vb_dread_drain_aura);
    RegisterSpellScript(spell_vb_corrupting_howl);
    new VoidBrute_PlayerScript();
}
