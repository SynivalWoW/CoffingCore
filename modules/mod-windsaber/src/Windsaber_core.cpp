/*
 * CoffingQuest — mod-windsaber
 * Core mechanic scripts for the Windsaber 4th talent tree.
 *
 * 9 scripts:
 *   1. spell_ws_form                  — Windsaber Form (visual + cleanup hook)
 *   2. spell_ws_windstrike            — Windstrike (Savage Gusts chain, Relentless Gale reset)
 *   3. spell_ws_gale_force            — Gale Force passive proc (stack handler)
 *   4. spell_ws_gale_force_buff       — Gale Force buff (empower marker on 5 stacks)
 *   5. spell_ws_zephyr_rush           — Zephyr Rush (dash + AoE Nature)
 *   6. spell_ws_windfury_claws        — Windfury Claws imbue (2 extra attacks/proc)
 *   7. spell_ws_elemental_convergence — Elemental Convergence channel
 *   8. spell_ws_vortex                — Vortex (AoE pull + DoT)
 *   9. spell_ws_storm_surge           — Storm Surge capstone (periodic strikes + Windfury)
 */

#include "Windsaber.h"

// ============================================================
//  1. Windsaber Form (200001) — Apply Starfall visual on apply
//     and clean up WindsaberMgr state on remove (form cancel).
// ============================================================
class spell_ws_form : public AuraScript
{
    PrepareAuraScript(spell_ws_form);

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        // Visual flourish: Blizzard's Starfall State visual (65630)
        target->CastSpell(target, WS_SPELL_STARFALL_VISUAL, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(WS_SPELL_STARFALL_VISUAL);
        target->RemoveAurasDueToSpell(WS_SPELL_GALE_FORCE_BUFF);

        if (Player* p = target->ToPlayer())
            sWindsaberMgr->CleanupPlayer(p->GetGUID());
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_ws_form::OnApply, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_ws_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Windstrike (200002) — Savage Gusts chain + Relentless Gale
//     reset chance + Primal Tempest bonus crit + Shredding Gale
//     armor debuff on crit.  DBC handles base 150% weapon damage.
// ============================================================
class spell_ws_windstrike : public SpellScript
{
    PrepareSpellScript(spell_ws_windstrike);

    bool _isChainRecast = false;

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();
        if (!player)
            return;

        ObjectGuid guid = player->GetGUID();

        // Shredding Gale's armor sunder on crit is implemented via
        // a proper proc-based AuraScript (spell_ws_shredding_gale)
        // on the talent passive itself — see Windsaber_capstones.cpp.

        // --- Savage Gusts: R1 50% double-strike at 50% dmg ---
        if (!_isChainRecast && player->HasAura(WS_SPELL_SAVAGE_GUSTS_R2 - 1))
        {
            if (roll_chance_i(50))
            {
                // GetHitDamage() is pre-mitigation at this hook, so the
                // pipeline applies armor/absorb exactly once
                int32 half = GetHitDamage() / 2;
                Windsaber::DealScriptDamage(player, target, half,
                    SPELL_SCHOOL_MASK_NORMAL, GetSpellInfo());
            }
        }

        // --- Savage Gusts R2: 50% chance to recast Windstrike,
        //     chain at 25% diminishing.  Cap chain depth at 3. ---
        if (!_isChainRecast && player->HasAura(WS_SPELL_SAVAGE_GUSTS_R2))
        {
            uint8 depth = sWindsaberMgr->GetChainDepth(guid);
            int32 chance = depth == 0 ? 50 : 25;
            if (depth < 3 && roll_chance_i(chance))
            {
                sWindsaberMgr->SetChainDepth(guid, depth + 1);
                player->CastSpell(target, WS_SPELL_WINDSTRIKE, true);
            }
            else
            {
                sWindsaberMgr->SetChainDepth(guid, 0);
            }
        }

        // --- Relentless Gale: 10/20/30% chance to reset Windstrike CD
        //     (rank = spell-id offset; the markers never stack) ---
        if (uint32 rank = Windsaber::TalentRank(player,
                WS_RELENTLESS_GALE_R1, WS_SPELL_RELENTLESS_GALE_R3))
        {
            if (roll_chance_i(int32(rank) * 10))
                player->RemoveSpellCooldown(WS_SPELL_WINDSTRIKE, true);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ws_windstrike::HandleHit,
            EFFECT_0, SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  3. Gale Force (200003) — Passive proc handler.
//     Adds a stack of 200004 buff on melee hit (10% chance).
//     Wind Walker R2 grants stacks on killing blows
//     (handled inside PlayerScript hook below).
// ============================================================
class spell_ws_gale_force : public AuraScript
{
    PrepareAuraScript(spell_ws_gale_force);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ WS_SPELL_GALE_FORCE_BUFF });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;

        Aura* buff = caster->GetAura(WS_SPELL_GALE_FORCE_BUFF);
        if (buff)
        {
            uint8 stacks = buff->GetStackAmount();
            // Maelstrom Prowess reduces required cap by 1/2
            // (rank = spell-id offset; the markers never stack)
            uint8 cap = 5;
            cap -= uint8(Windsaber::TalentRank(caster,
                WS_MAELSTROM_PROWESS_R1, WS_SPELL_MAELSTROM_PROWESS_R2));

            if (stacks < cap)
                buff->SetStackAmount(stacks + 1);
            buff->RefreshDuration();

            // Reached cap → flag empower
            if (buff->GetStackAmount() >= cap)
                sWindsaberMgr->SetGaleEmpower(caster->GetGUID(), true);
        }
        else
        {
            caster->CastSpell(caster, WS_SPELL_GALE_FORCE_BUFF, true);
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ws_gale_force::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  4. Gale Force buff (200004) — On removal (consumed by a
//     Nature ability), grant Cyclone Fury melee-crit window
//     and reset empower flag.
// ============================================================
class spell_ws_gale_force_buff : public AuraScript
{
    PrepareAuraScript(spell_ws_gale_force_buff);

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes mode)
    {
        if (mode != AURA_EFFECT_HANDLE_REAL)
            return;
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;

        // Only "consumed" if cleared by script, not natural expiry.
        // We use a simple heuristic: if the empower flag was set,
        // this is a consumption.  Reset it either way.
        ObjectGuid guid = owner->GetGUID();
        bool wasEmpowered = sWindsaberMgr->HasGaleEmpower(guid);
        sWindsaberMgr->SetGaleEmpower(guid, false);

        if (wasEmpowered)
        {
            // Cyclone Fury: 3 melee attacks gain +10/20/30% crit
            // (rank = spell-id offset; the markers never stack)
            if (uint32 rank = Windsaber::TalentRank(owner,
                    WS_CYCLONE_FURY_R1, WS_SPELL_CYCLONE_FURY_R3))
            {
                sWindsaberMgr->SetCycloneCharges(guid, 3);
                int32 bp0 = int32(rank) * 10;
                owner->CastCustomSpell(owner,
                    WS_SPELL_CYCLONE_FURY_BUFF,
                    &bp0, nullptr, nullptr, true);
            }
        }
    }

    void Register() override
    {
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_ws_gale_force_buff::OnRemove,
            EFFECT_0, SPELL_AURA_MOD_DAMAGE_PERCENT_DONE,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  5. Zephyr Rush (200005) — Dash + AoE Nature damage.
//     DBC drives the CHARGE effect; we add Storm's Embrace heal
//     and Primal Tempest crit bonus to the damage effect.
// ============================================================
class spell_ws_zephyr_rush : public SpellScript
{
    PrepareSpellScript(spell_ws_zephyr_rush);

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // --- Primal Tempest: +10/20% bonus crit on Zephyr Rush
        //     (rank = spell-id offset; the markers never stack) ---
        if (uint32 rank = Windsaber::TalentRank(player,
                WS_PRIMAL_TEMPEST_R1, WS_SPELL_PRIMAL_TEMPEST_R2))
        {
            if (roll_chance_i(int32(rank) * 10))
            {
                int32 dmg = GetHitDamage();
                SetHitDamage(dmg * 2);
            }
        }

        // --- Storm's Embrace: heal for 5/10/15% of Nature damage
        //     (rank = spell-id offset; the markers never stack) ---
        if (uint32 rank = Windsaber::TalentRank(player,
                WS_STORMS_EMBRACE_R1, WS_SPELL_STORMS_EMBRACE_R3))
        {
            int32 healAmt = CalculatePct(GetHitDamage(), int32(rank) * 5);
            if (healAmt > 0)
                player->CastCustomSpell(player, 18790, &healAmt,
                    nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_ws_zephyr_rush::HandleDamage,
            EFFECT_1, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  6. Windfury Claws (200006) — Imbue.  DBC has PROC_TRIGGER_SPELL
//     → 200060.  We override to fire 200060 TWICE per proc and add
//     Stormcaller's Wrath damage bonus.  Typhoon Slash R5 buffs
//     proc chance via that capstone script.
// ============================================================
class spell_ws_windfury_claws : public AuraScript
{
    PrepareAuraScript(spell_ws_windfury_claws);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ WS_SPELL_WINDFURY_ATTACK });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // --- Stormcaller's Wrath: +4/8/12/16/20% bonus damage
        //     (rank = spell-id offset; the markers never stack) ---
        int32 bonusPct = int32(Windsaber::TalentRank(player,
            WS_STORMCALLER_R1, WS_SPELL_STORMCALLER_R5)) * 4;

        // Fire two extra weapon attacks with +250 AP for the duration
        for (int i = 0; i < 2; ++i)
        {
            int32 bp0 = 250;        // EFFECT_1 of 200060: +AP
            int32 bp1 = bonusPct;   // EFFECT_2 (script-read): bonus pct
            player->CastCustomSpell(target, WS_SPELL_WINDFURY_ATTACK,
                nullptr, &bp0, &bp1, true);
        }
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ws_windfury_claws::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  7. Elemental Convergence (200007) — 4s channel, 1s ticks.
//     If Gale Force empowered: instant tick + consume buff.
// ============================================================
class spell_ws_elemental_convergence : public SpellScript
{
    PrepareSpellScript(spell_ws_elemental_convergence);

    void HandleCast()
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;
        ObjectGuid guid = player->GetGUID();

        if (sWindsaberMgr->HasGaleEmpower(guid))
        {
            // Empowered: instant cast, no mana, +20% damage handled
            // in the aura damage hook below.
            player->RemoveAurasDueToSpell(WS_SPELL_GALE_FORCE_BUFF);
        }
    }

    void Register() override
    {
        AfterCast += SpellCastFn(spell_ws_elemental_convergence::HandleCast);
    }
};

class spell_ws_elemental_convergence_aura : public AuraScript
{
    PrepareAuraScript(spell_ws_elemental_convergence_aura);

    bool _empowered = false;

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        // Snapshot empower at cast (the spell-script consumed the buff;
        // we just remember whether to apply the +20% here)
        _empowered = !owner->HasAura(WS_SPELL_GALE_FORCE_BUFF)
                     && sWindsaberMgr->HasGaleEmpower(owner->GetGUID());
    }

    void HandleTick(AuraEffect const* aurEff)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;

        // Iterate enemies in 10yd, deal Nature damage scaled from SP
        float radius = 10.0f;
        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(caster, caster, radius);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, radius);

        int32 baseDmg = static_cast<int32>(
            caster->GetTotalAttackPowerValue(BASE_ATTACK) * 0.4f);
        if (_empowered)
            baseDmg = static_cast<int32>(baseDmg * 1.2f);

        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            Windsaber::DealScriptDamage(caster, t, baseDmg,
                SPELL_SCHOOL_MASK_NATURE, GetSpellInfo());
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_ws_elemental_convergence_aura::OnApply,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ws_elemental_convergence_aura::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  8. Vortex (200008) — Create a vortex at target location.
//     DBC drops a script-side effect at target location;
//     we cast the helper pull aura on enemies in 10yd.
// ============================================================
class spell_ws_vortex : public SpellScript
{
    PrepareSpellScript(spell_ws_vortex);

    void HandleDummy(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        if (!caster)
            return;
        WorldLocation const* dest = GetExplTargetDest();
        if (!dest)
            return;

        float x = dest->GetPositionX();
        float y = dest->GetPositionY();
        float z = dest->GetPositionZ();

        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(caster, caster, 10.0f);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
            searcher(caster, targets, check);
        Cell::VisitObjects(caster, searcher, 10.0f);

        for (Unit* t : targets)
        {
            if (!t->IsAlive())
                continue;
            // Pull each enemy toward the center over 3s
            t->GetMotionMaster()->MoveCharge(x, y, z, 3.0f);
            // Tick Nature damage over 3s via helper aura
            caster->CastSpell(t, WS_SPELL_VORTEX_PULL, true);
        }
    }

    void Register() override
    {
        OnEffectHit += SpellEffectFn(
            spell_ws_vortex::HandleDummy,
            EFFECT_0, SPELL_EFFECT_DUMMY);
    }
};

// ============================================================
//  9. Storm Surge (200009) — Capstone.  6 strikes over 3s,
//     each auto-procs Windfury Claws.  Tempest Mastery R3
//     extends to ~10 strikes/~4.8s/84s CD (handled at cast).
//     Eye of the Hurricane R2 applies -15/30% damage taken
//     for the duration.  Storm Charged R3 has a chance per
//     hit to grant Gale Force stacks.
// ============================================================
class spell_ws_storm_surge : public AuraScript
{
    PrepareAuraScript(spell_ws_storm_surge);

    ObjectGuid _targetGuid;

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        ObjectGuid guid = player->GetGUID();
        sWindsaberMgr->SetStormSurgeActive(guid, true);

        if (Unit* sel = player->GetSelectedUnit())
            _targetGuid = sel->GetGUID();

        // Eye of the Hurricane: -15/30% damage taken
        // (rank = spell-id offset; the markers never stack)
        if (uint32 rank = Windsaber::TalentRank(player,
                WS_EYE_HURRICANE_R1, WS_SPELL_EYE_HURRICANE_R2))
        {
            int32 bp0 = -15 * int32(rank);
            player->CastCustomSpell(player, WS_SPELL_EYE_HURRICANE_DR,
                &bp0, nullptr, nullptr, true);
        }
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
        {
            owner->RemoveAurasDueToSpell(WS_SPELL_EYE_HURRICANE_DR);
            sWindsaberMgr->SetStormSurgeActive(owner->GetGUID(), false);
        }
    }

    void HandleTick(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        Unit* target = ObjectAccessor::GetUnit(*player, _targetGuid);
        if (!target || !target->IsAlive())
            return;

        // 75% weapon damage + Nature
        float weaponAvg =
            (player->GetWeaponDamageRange(BASE_ATTACK, MINDAMAGE) +
             player->GetWeaponDamageRange(BASE_ATTACK, MAXDAMAGE)) / 2.0f;
        int32 phys  = static_cast<int32>(weaponAvg * 0.75f);
        int32 nature = static_cast<int32>(
            player->GetTotalAttackPowerValue(BASE_ATTACK) * 0.15f);

        Windsaber::DealScriptDamage(player, target, phys,
            SPELL_SCHOOL_MASK_NORMAL, GetSpellInfo());
        Windsaber::DealScriptDamage(player, target, nature,
            SPELL_SCHOOL_MASK_NATURE, GetSpellInfo());

        // Auto-proc Windfury Claws if imbued
        if (player->HasAura(WS_SPELL_WINDFURY_CLAWS))
        {
            int32 bp0 = 250;
            // Stormcaller rank = spell-id offset; the markers never stack
            int32 bonus = int32(Windsaber::TalentRank(player,
                WS_STORMCALLER_R1, WS_SPELL_STORMCALLER_R5)) * 4;
            for (int i = 0; i < 2; ++i)
                player->CastCustomSpell(target, WS_SPELL_WINDFURY_ATTACK,
                    nullptr, &bp0, &bonus, true);
        }

        // Storm Charged: 10/20/30% chance per hit → Gale Force stack
        // (rank = spell-id offset; the markers never stack)
        if (uint32 rank = Windsaber::TalentRank(player,
                WS_STORM_CHARGED_R1, WS_SPELL_STORM_CHARGED_R3))
        {
            if (roll_chance_i(int32(rank) * 10))
            {
                if (Aura* gf = player->GetAura(WS_SPELL_GALE_FORCE_BUFF))
                {
                    if (gf->GetStackAmount() < 5)
                        gf->SetStackAmount(gf->GetStackAmount() + 1);
                    gf->RefreshDuration();
                }
                else
                {
                    player->CastSpell(player, WS_SPELL_GALE_FORCE_BUFF, true);
                }
            }
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_ws_storm_surge::OnApply,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_ws_storm_surge::OnRemove,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_ws_storm_surge::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  PlayerScript — handles Wind Walker R2 killing-blow grant and
//  Cyclone Fury melee-attack consumption.
// ============================================================
class Windsaber_PlayerScript : public PlayerScript
{
public:
    Windsaber_PlayerScript() : PlayerScript("Windsaber_PlayerScript") { }

    void OnPlayerPVPKill(Player* killer, Player* /*victim*/) override
    {
        HandleWindWalker(killer);
    }

    void OnPlayerCreatureKill(Player* killer, Creature* victim) override
    {
        // Only XP-yielding kills count
        if (!killer || !victim)
            return;
        if (killer->isHonorOrXPTarget(victim))
            HandleWindWalker(killer);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sWindsaberMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sWindsaberMgr->CleanupPlayer(player->GetGUID());
    }

private:
    void HandleWindWalker(Player* p)
    {
        if (!p || !p->HasAura(WS_SPELL_FORM))
            return;

        // Wind Walker: R1 grants 3 stacks, R2 grants 5
        // (rank = spell-id offset; the markers never stack)
        uint32 wwRank = Windsaber::TalentRank(p,
            WS_WIND_WALKER_R1, WS_SPELL_WIND_WALKER_R2);
        if (!wwRank)
            return;
        uint8 grant = wwRank == 1 ? 3 : 5;

        Aura* gf = p->GetAura(WS_SPELL_GALE_FORCE_BUFF);
        if (gf)
        {
            uint8 cur = gf->GetStackAmount();
            // Maelstrom Prowess cap reduction: rank = spell-id offset
            uint8 cap = 5;
            cap -= uint8(Windsaber::TalentRank(p,
                WS_MAELSTROM_PROWESS_R1, WS_SPELL_MAELSTROM_PROWESS_R2));
            uint8 newStacks = std::min<uint8>(cap, cur + grant);
            gf->SetStackAmount(newStacks);
            gf->RefreshDuration();
            if (newStacks >= cap)
                sWindsaberMgr->SetGaleEmpower(p->GetGUID(), true);
        }
        else
        {
            p->CastSpell(p, WS_SPELL_GALE_FORCE_BUFF, true);
            if (Aura* nb = p->GetAura(WS_SPELL_GALE_FORCE_BUFF))
            {
                nb->SetStackAmount(grant);
                nb->RefreshDuration();
            }
        }
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_windsaber_core()
{
    RegisterSpellScript(spell_ws_form);
    RegisterSpellScript(spell_ws_windstrike);
    RegisterSpellScript(spell_ws_gale_force);
    RegisterSpellScript(spell_ws_gale_force_buff);
    RegisterSpellScript(spell_ws_zephyr_rush);
    RegisterSpellScript(spell_ws_windfury_claws);
    RegisterSpellScript(spell_ws_elemental_convergence);
    RegisterSpellScript(spell_ws_elemental_convergence_aura);
    RegisterSpellScript(spell_ws_vortex);
    RegisterSpellScript(spell_ws_storm_surge);
    new Windsaber_PlayerScript();
}
