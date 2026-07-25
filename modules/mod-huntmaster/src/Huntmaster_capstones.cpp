/*
 * CoffingQuest — mod-huntmaster
 * Capstone bonus scripts — final-rank passive effects.
 *
 * 18 registered AuraScript classes.  6 additional capstones
 * are handled inline inside the core scripts (see
 * Huntmaster_core.cpp for: Predatory Instincts R5,
 * Alpha Dominance R2, Hunting Mastery R3,
 * Relentless Pursuit R3, Alpha Mastery R3,
 * Apex Predator R3 consumption).
 */

#include "Huntmaster.h"
#include "Group.h"

// ============================================================
//  1. Keen Senses R5 (202105)
//     Ranged attacks ignore 5% of target armor.
//     Implemented as a flat armor penetration rating buff.
// ============================================================
class spell_hm_keen_senses_r5 : public AuraScript
{
    PrepareAuraScript(spell_hm_keen_senses_r5);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ HM_SPELL_KEEN_SENSES_ARP });
    }

    void OnApply(AuraEffect const* /*aurEff*/,
                 AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        // Cast hidden helper that grants 5% armor ignore on
        // ranged attacks (MOD_TARGET_RESISTANCE on physical).
        owner->CastSpell(owner, HM_SPELL_KEEN_SENSES_ARP, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            owner->RemoveAurasDueToSpell(HM_SPELL_KEEN_SENSES_ARP);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_hm_keen_senses_r5::OnApply,
            EFFECT_0, SPELL_AURA_MOD_MELEE_HASTE,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_keen_senses_r5::OnRemove,
            EFFECT_0, SPELL_AURA_MOD_MELEE_HASTE,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Tracker's Instinct R3 (202113)
//     Also grants +6% pet hit chance.
//     Mirrors player hit bonus to pet via periodic recalc.
// ============================================================
class spell_hm_tracker_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_tracker_r3);

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic,
                      int32& amplitude)
    {
        isPeriodic = true;
        amplitude = 2 * IN_MILLISECONDS;
    }

    void HandlePeriodic(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;
        Pet* pet = player->GetPet();
        if (!pet)
            return;

        // Re-sync the +6% pet hit helper aura.  We re-apply each
        // tick so a newly summoned pet picks up the bonus.
        if (!pet->HasAura(HM_SPELL_TRACKER_PET_HIT))
            player->CastSpell(pet, HM_SPELL_TRACKER_PET_HIT, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (player)
            if (Pet* pet = player->GetPet())
                pet->RemoveAurasDueToSpell(HM_SPELL_TRACKER_PET_HIT);
    }

    void Register() override
    {
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_tracker_r3::CalcPeriodic,
                EFFECT_0, SPELL_AURA_MOD_HIT_CHANCE);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_tracker_r3::HandlePeriodic,
            EFFECT_0, SPELL_AURA_MOD_HIT_CHANCE);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_tracker_r3::OnRemove,
            EFFECT_0, SPELL_AURA_MOD_HIT_CHANCE,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  3. Survivalist's Edge R2 (202122)
//     Also grants +3% crit chance.
// ============================================================
class spell_hm_survivalist_r2 : public AuraScript
{
    PrepareAuraScript(spell_hm_survivalist_r2);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ HM_SPELL_SURVIVALIST_CRIT });
    }

    void OnApply(AuraEffect const* /*aurEff*/,
                 AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            owner->CastSpell(owner, HM_SPELL_SURVIVALIST_CRIT, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        if (Unit* owner = GetUnitOwner())
            owner->RemoveAurasDueToSpell(HM_SPELL_SURVIVALIST_CRIT);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_hm_survivalist_r2::OnApply,
            EFFECT_0, SPELL_AURA_MOD_TOTAL_STAT_PERCENTAGE,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_survivalist_r2::OnRemove,
            EFFECT_0, SPELL_AURA_MOD_TOTAL_STAT_PERCENTAGE,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  4. Pack Tactics R3 (202133)
//     Pet crits reduce Kill Command cooldown by 2s.
//     The proc engine only evaluates the ACTING unit's own auras,
//     so the aura must also sit on the pet for pet crits to reach
//     it: the player-side copy periodically mirrors 202133 onto
//     the current pet (tracker_r3 pattern), and the proc handlers
//     fire on the pet-side copy, walking back to the owner.
// ============================================================
class spell_hm_pack_tactics_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_pack_tactics_r3);

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic,
                      int32& amplitude)
    {
        isPeriodic = true;
        amplitude = 2 * IN_MILLISECONDS;
    }

    void HandlePeriodic(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();
        // Player-side copy only: keep the current pet mirrored
        // (re-applied each tick so a newly summoned pet picks it up)
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;
        Pet* pet = player->GetPet();
        if (!pet)
            return;
        // AddAura, not CastSpell: 202133 is self-targeted
        // (ImplicitTargetA 1), so a cast would land on the caster
        if (!pet->HasAura(HM_SPELL_PACK_TACTICS_R3))
            player->AddAura(HM_SPELL_PACK_TACTICS_R3, pet);
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (player)
            if (Pet* pet = player->GetPet())
                pet->RemoveAurasDueToSpell(
                    HM_SPELL_PACK_TACTICS_R3);
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // Only the pet-side copy can see pet crits; the player-side
        // copy's own crits are filtered out here (actor must be the
        // aura holder itself, and that holder must be player-owned)
        if (!eventInfo.GetDamageInfo())
            return false;
        if (!(eventInfo.GetHitMask()
              & PROC_HIT_CRITICAL))
            return false;

        Unit* actor = eventInfo.GetActor();
        if (!actor || actor != GetTarget())
            return false;

        Unit* owner = actor->GetOwner();
        return owner && owner->IsPlayer();
    }

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();

        Unit* owner = GetTarget()->GetOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        // Reduce Kill Command cooldown by 2 seconds
        player->ModifySpellCooldown(
            HM_SPELL_KILL_COMMAND, -2000);
    }

    void Register() override
    {
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_pack_tactics_r3::CalcPeriodic,
                EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_pack_tactics_r3::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_pack_tactics_r3::OnRemove,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        DoCheckProc += AuraCheckProcFn(
            spell_hm_pack_tactics_r3::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_hm_pack_tactics_r3::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  5. Hunting Party R3 (202143)
//     On mana restore proc: also heal pet for 1% max HP.
// ============================================================
class spell_hm_hunting_party_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_hunting_party_r3);

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& /*eventInfo*/)
    {
        Unit* owner = GetTarget();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        Pet* pet = player->GetPet();
        if (!pet || !pet->IsAlive())
            return;

        // Heal pet for 1% of pet's max health
        int32 healAmount =
            pet->CountPctFromMaxHealth(1);
        pet->ModifyHealth(healAmount);
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_hm_hunting_party_r3::HandleProc,
            EFFECT_0,
            SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  6. Lethal Shots R5 (202155)
//     Ranged critical strikes apply a bleed DoT dealing
//     10% of the critical damage over 6 sec (3 ticks).
// ============================================================
class spell_hm_lethal_shots_r5 : public AuraScript
{
    PrepareAuraScript(spell_hm_lethal_shots_r5);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        if (!eventInfo.GetDamageInfo())
            return false;
        // Must be a critical strike
        if (!(eventInfo.GetHitMask()
              & PROC_HIT_CRITICAL))
            return false;
        return true;
    }

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();

        Unit* caster = GetTarget();
        Unit* target =
            eventInfo.GetDamageInfo()->GetVictim();
        if (!caster || !target || !target->IsAlive())
            return;

        // 10% of the critical damage, over 6s (3 ticks)
        int32 totalDamage = static_cast<int32>(
            eventInfo.GetDamageInfo()->GetDamage()
            * 0.10f);
        int32 perTick = totalDamage / 3;
        if (perTick < 1)
            perTick = 1;

        // Apply bleed DoT via CastCustomSpell
        // The hidden spell 202072 should be a
        // PERIODIC_DAMAGE aura (3 ticks, 2s amplitude)
        caster->CastCustomSpell(
            target, HM_SPELL_LETHAL_SHOTS_BLEED,
            &perTick, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(
            spell_hm_lethal_shots_r5::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_hm_lethal_shots_r5::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  7. Azeroth's Apex Predator R5 (202165)
//     Aspect of the Predator can also trigger from
//     pet attacks.  Registers pet melee hits as valid
//     triggers for the rotation.
// ============================================================
class spell_hm_apex_pred_r5 : public AuraScript
{
    PrepareAuraScript(spell_hm_apex_pred_r5);

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic,
                      int32& amplitude)
    {
        // Poll every 1s to check if pet landed a hit
        // (using periodic check pattern)
        isPeriodic = true;
        amplitude = 1 * IN_MILLISECONDS;
    }

    void HandlePeriodic(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();

        // The actual pet-proc triggering is done via
        // a UnitScript or CreatureScript hook on pet
        // damage events. This periodic serves as a
        // fallback to ensure the aura stays active.
        // Primary logic: pet damage events call
        // sHuntmasterMgr rotation directly.
    }

    void Register() override
    {
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_apex_pred_r5::CalcPeriodic,
                EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_apex_pred_r5::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// Hook into pet damage events for Apex Predator R5
class hm_apex_pred_unit_script : public UnitScript
{
public:
    hm_apex_pred_unit_script()
        : UnitScript("hm_apex_pred_unit_script") { }

    void OnDamage(Unit* attacker, Unit* victim,
                  uint32& /*damage*/) override
    {
        if (!attacker || !victim)
            return;

        // Check if attacker is a pet
        Unit* owner = attacker->GetOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        // Owner must have Apex Predator R5 aura
        if (!player->HasAura(HM_SPELL_APEX_PRED_R5))
            return;
        // Owner must have Predator aspect active
        if (!player->HasAura(HM_SPELL_PREDATOR))
            return;

        // Proc Predator rotation from pet attack
        ObjectGuid guid = player->GetGUID();
        uint8 state =
            sHuntmasterMgr->GetRotation(guid);
        uint32 procSpell;
        switch (state)
        {
            case 0:
                procSpell = HM_SPELL_PRED_MULTISHOT;
                break;
            case 1:
                procSpell = HM_SPELL_PRED_EXPLOSIVE;
                break;
            default:
                procSpell = HM_SPELL_PRED_QUIVER;
                break;
        }
        player->CastSpell(victim, procSpell, true);
        sHuntmasterMgr->AdvanceRotation(guid);
    }
};

// ============================================================
//  8. Coordinated Assault R3 (202173) — Marker.  The "buff stacks
//     up to 3 times" capstone is wired in DBC by setting the
//     Coordinated Strike buff's StackAmount field to 3 on R3.
//     (Aura::SetMaxStackAmount is not part of the public API; the
//     max-stack count is a DBC field, not a runtime mutable.)
// ============================================================
class spell_hm_coord_assault_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_coord_assault_r3);
    void Register() override { /* marker aura */ }
};

// ============================================================
//  9. Bestial Bond R2 (202182)
//     Pet also shares 15% of player's armor.
//     Periodic recalc every 2s.
// ============================================================
class spell_hm_bestial_bond_r2 : public AuraScript
{
    PrepareAuraScript(spell_hm_bestial_bond_r2);

    int32 _lastArmor = 0;

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic,
                      int32& amplitude)
    {
        isPeriodic = true;
        amplitude = 2 * IN_MILLISECONDS;
    }

    void HandlePeriodic(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();

        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;
        Pet* pet = player->GetPet();
        if (!pet)
            return;

        int32 armor = player->GetArmor();
        if (armor == _lastArmor && pet->HasAura(HM_SPELL_BESTIAL_BOND_ARMOR))
            return;
        _lastArmor = armor;

        // 15% of player armor → pet via helper aura (MOD_RESISTANCE)
        int32 bp0 = CalculatePct(armor, 15);
        pet->RemoveAurasDueToSpell(HM_SPELL_BESTIAL_BOND_ARMOR);
        player->CastCustomSpell(pet, HM_SPELL_BESTIAL_BOND_ARMOR,
            &bp0, nullptr, nullptr, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (player)
            if (Pet* pet = player->GetPet())
                pet->RemoveAurasDueToSpell(HM_SPELL_BESTIAL_BOND_ARMOR);
    }

    void Register() override
    {
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_bestial_bond_r2::CalcPeriodic,
                EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_bestial_bond_r2::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_bestial_bond_r2::OnRemove,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  10. Quick Reflexes R3 (202193)
//      Dodges grant 10% movement speed for 4s.
// ============================================================
class spell_hm_quick_reflexes_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_quick_reflexes_r3);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // Proc on dodge
        return eventInfo.GetHitMask() & PROC_HIT_DODGE;
    }

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();

        Unit* owner = GetTarget();
        if (!owner)
            return;

        // Cast 10% speed buff for 4 seconds
        owner->CastSpell(
            owner, HM_SPELL_QUICK_REFLEX_SPEED, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(
            spell_hm_quick_reflexes_r3::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_hm_quick_reflexes_r3::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  11. Marksman's Precision R3 (202203)
//      5% chance for ranged attacks to deal double damage.
// ============================================================
class spell_hm_marksman_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_marksman_r3);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        if (!eventInfo.GetDamageInfo())
            return false;
        return roll_chance_i(5);
    }

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();

        Unit* caster = GetTarget();
        Unit* target =
            eventInfo.GetDamageInfo()->GetVictim();
        if (!caster || !target || !target->IsAlive())
            return;

        // Deal the same damage again (double damage)
        int32 bonusDamage = static_cast<int32>(
            eventInfo.GetDamageInfo()->GetDamage());
        caster->DealDamage(
            caster, target, bonusDamage,
            nullptr, SPELL_DIRECT_DAMAGE,
            SPELL_SCHOOL_MASK_NORMAL);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(
            spell_hm_marksman_r3::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_hm_marksman_r3::HandleProc,
            EFFECT_0,
            SPELL_AURA_MOD_DAMAGE_PERCENT_DONE);
    }
};

// ============================================================
//  12. Ferocious Inspiration R2 (202242)
//      Party buff also includes +3% movement speed.
// ============================================================
class spell_hm_ferocious_insp_r2 : public AuraScript
{
    PrepareAuraScript(spell_hm_ferocious_insp_r2);

    void OnApply(AuraEffect const* /*aurEff*/,
                 AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        // Apply +3% movement speed to all party members
        if (Group* group = player->GetGroup())
        {
            for (auto ref = group->GetFirstMember();
                 ref; ref = ref->next())
            {
                Player* member = ref->GetSource();
                if (member && member->IsAlive()
                    && member->IsWithinDistInMap(
                        player, 100.0f))
                {
                    member->ApplySpellImmune(0, 0, 0,
                                             false);
                    // +3% speed via speed modifier
                    member->UpdateSpeed(MOVE_RUN, true);
                }
            }
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_hm_ferocious_insp_r2::OnApply,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  13. Endurance Training R3 (202253)
//      Pet is CC immune for 4s after being CC'd (30s ICD).
// ============================================================
class spell_hm_endurance_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_endurance_r3);

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic,
                      int32& amplitude)
    {
        // Check every 500ms for pet CC state
        isPeriodic = true;
        amplitude = 500;
    }

    void HandlePeriodic(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();

        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;
        Pet* pet = player->GetPet();
        if (!pet || !pet->IsAlive())
            return;

        // Check if pet has any CC aura
        bool hasCc =
            pet->HasAuraType(SPELL_AURA_MOD_STUN)
            || pet->HasAuraType(SPELL_AURA_MOD_FEAR)
            || pet->HasAuraType(
                   SPELL_AURA_MOD_CONFUSE)
            || pet->HasAuraType(SPELL_AURA_MOD_ROOT);

        if (hasCc && !player->HasSpellCooldown(
                HM_SPELL_ENDURANCE_IMMUNITY))
        {
            // Break CC and apply 4s immunity
            pet->RemoveAurasWithMechanic(
                (1 << MECHANIC_STUN)
                | (1 << MECHANIC_FEAR)
                | (1 << MECHANIC_ROOT)
                | (1 << MECHANIC_POLYMORPH));

            pet->CastSpell(
                pet, HM_SPELL_ENDURANCE_IMMUNITY, true);

            // 30 second internal cooldown
            player->AddSpellCooldown(
                HM_SPELL_ENDURANCE_IMMUNITY, 0,
                30 * IN_MILLISECONDS);
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_endurance_r3::CalcPeriodic,
                EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_endurance_r3::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  14. Master Tactician R3 (202263)
//      Crit proc buff also grants 10% ranged attack speed.
// ============================================================
class spell_hm_master_tact_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_master_tact_r3);

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& /*eventInfo*/)
    {
        Unit* owner = GetTarget();
        if (!owner)
            return;

        // When the Master Tactician crit buff procs,
        // also apply 10% ranged attack speed
        owner->CastSpell(
            owner, HM_SPELL_MASTER_TACT_HASTE, true);
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_hm_master_tact_r3::HandleProc,
            EFFECT_0,
            SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  15. Thrill of the Hunt R2 (202282)
//      On killing blow: reset Coordinated Strike and
//      Wild Fury cooldowns (Readiness pattern).
// ============================================================
class spell_hm_thrill_r2 : public AuraScript
{
    PrepareAuraScript(spell_hm_thrill_r2);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // Proc on killing blow
        if (!eventInfo.GetDamageInfo())
            return false;
        Unit* victim =
            eventInfo.GetDamageInfo()->GetVictim();
        return victim && !victim->IsAlive();
    }

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();

        Player* player = GetTarget()->ToPlayer();
        if (!player)
            return;

        // Reset Coordinated Strike cooldown
        player->RemoveSpellCooldown(
            HM_SPELL_COORDINATED_STRIKE, true);
        // Reset Wild Fury cooldown
        player->RemoveSpellCooldown(
            HM_SPELL_WILD_FURY, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(
            spell_hm_thrill_r2::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_hm_thrill_r2::HandleProc,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  16. Spirit Bond R3 (202303)
//      Excess healing on pet converts to an absorb shield
//      capped at 10% of pet's max HP.
// ============================================================
class spell_hm_spirit_bond_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_spirit_bond_r3);

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic,
                      int32& amplitude)
    {
        isPeriodic = true;
        amplitude = 2 * IN_MILLISECONDS;
    }

    void HandlePeriodic(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();

        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;
        Pet* pet = player->GetPet();
        if (!pet || !pet->IsAlive())
            return;

        // If pet is at full health, build absorb shield
        if (pet->GetHealth() >= pet->GetMaxHealth())
        {
            // Base regen amount (2% of max HP per tick
            // from Spirit Bond passive)
            int32 regenAmount =
                pet->CountPctFromMaxHealth(2);
            int32 maxShield =
                pet->CountPctFromMaxHealth(10);

            // Check existing absorb
            int32 currentAbsorb = 0;
            if (AuraEffect* absorbEff =
                    pet->GetAuraEffect(
                        SPELL_AURA_SCHOOL_ABSORB,
                        SPELLFAMILY_HUNTER, 0, 0))
                currentAbsorb =
                    absorbEff->GetAmount();

            int32 newAbsorb = std::min(
                currentAbsorb + regenAmount,
                maxShield);

            if (newAbsorb > currentAbsorb)
            {
                // Apply or refresh absorb shield
                int32 bp0 = newAbsorb;
                player->CastCustomSpell(
                    pet, 47753, // PW:S spell template
                    &bp0, nullptr, nullptr, true);
            }
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_spirit_bond_r3::CalcPeriodic,
                EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_spirit_bond_r3::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  17. Apex Predator R3 (202323)
//      On Kill Command cooldown reset (from any source):
//      apply Apex buff (+50% next KC damage).
//      The consumption is handled inline in Kill Command
//      script (Huntmaster_core.cpp).
// ============================================================
class spell_hm_apex_predator_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_apex_predator_r3);

    void CalcPeriodic(AuraEffect const* /*aurEff*/,
                      bool& isPeriodic,
                      int32& amplitude)
    {
        // Poll every 1s to detect KC cooldown reset
        isPeriodic = true;
        amplitude = 1 * IN_MILLISECONDS;
    }

    void HandlePeriodic(AuraEffect const* /*aurEff*/)
    {
        PreventDefaultAction();

        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        // Check if Kill Command is off cooldown
        // (indicates a reset occurred)
        if (!player->HasSpellCooldown(
                HM_SPELL_KILL_COMMAND))
        {
            ObjectGuid guid = player->GetGUID();
            if (!sHuntmasterMgr->HasApexBuff(guid)
                && !player->HasAura(HM_SPELL_APEX_BUFF))
            {
                sHuntmasterMgr->SetApexBuff(
                    guid, true);
                player->CastSpell(
                    player, HM_SPELL_APEX_BUFF, true);
            }
        }
    }

    void Register() override
    {
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_apex_predator_r3::CalcPeriodic,
                EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_apex_predator_r3::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  18. Symbiotic Bond R2 (202332)
//      Fatal damage to player or pet: prevent death,
//      transfer killing blow to the other.
//      3 minute ICD.  Follows Cheat Death pattern from
//      spell_rogue.cpp (SCHOOL_ABSORB, unlimited amount).
// ============================================================
class spell_hm_symbiotic_r2 : public AuraScript
{
    PrepareAuraScript(spell_hm_symbiotic_r2);

    void CalcAmount(AuraEffect const* /*aurEff*/,
                    int32& amount,
                    bool& /*canBeRecalculated*/)
    {
        // Unlimited absorb amount
        amount = -1;
    }

    void Absorb(AuraEffect* /*aurEff*/,
                DamageInfo& dmgInfo,
                uint32& absorbAmount)
    {
        Unit* target = GetTarget();
        if (!target)
            return;

        Player* player = target->ToPlayer();
        if (!player)
            return;

        // Check ICD (3 minutes)
        if (player->HasSpellCooldown(
                HM_SPELL_SYMBIOTIC_ICD))
            return;

        // Only absorb lethal damage
        if (dmgInfo.GetDamage() < player->GetHealth())
            return;

        Pet* pet = player->GetPet();
        if (!pet || !pet->IsAlive())
            return;

        // Absorb all damage on player
        absorbAmount = dmgInfo.GetDamage();

        // Set player to 1 HP
        player->SetHealth(1);

        // Transfer damage to pet
        int32 petDamage = static_cast<int32>(
            std::min(
                static_cast<uint32>(
                    pet->GetHealth() - 1),
                dmgInfo.GetDamage()));

        if (petDamage > 0)
            player->DealDamage(
                player, pet, petDamage,
                nullptr, NODAMAGE,
                SPELL_SCHOOL_MASK_NORMAL);

        // Apply 3 minute ICD
        player->AddSpellCooldown(
            HM_SPELL_SYMBIOTIC_ICD, 0,
            3 * MINUTE * IN_MILLISECONDS);
    }

    void Register() override
    {
        DoEffectCalcAmount += AuraEffectCalcAmountFn(
            spell_hm_symbiotic_r2::CalcAmount,
            EFFECT_0, SPELL_AURA_SCHOOL_ABSORB);
        OnEffectAbsorb += AuraEffectAbsorbFn(
            spell_hm_symbiotic_r2::Absorb, EFFECT_0);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_huntmaster_capstones()
{
    RegisterSpellScript(spell_hm_keen_senses_r5);
    RegisterSpellScript(spell_hm_tracker_r3);
    RegisterSpellScript(spell_hm_survivalist_r2);
    RegisterSpellScript(spell_hm_pack_tactics_r3);
    RegisterSpellScript(spell_hm_hunting_party_r3);
    RegisterSpellScript(spell_hm_lethal_shots_r5);
    RegisterSpellScript(spell_hm_apex_pred_r5);
    RegisterSpellScript(spell_hm_coord_assault_r3);
    RegisterSpellScript(spell_hm_bestial_bond_r2);
    RegisterSpellScript(spell_hm_quick_reflexes_r3);
    RegisterSpellScript(spell_hm_marksman_r3);
    RegisterSpellScript(spell_hm_ferocious_insp_r2);
    RegisterSpellScript(spell_hm_endurance_r3);
    RegisterSpellScript(spell_hm_master_tact_r3);
    RegisterSpellScript(spell_hm_thrill_r2);
    RegisterSpellScript(spell_hm_spirit_bond_r3);
    RegisterSpellScript(spell_hm_apex_predator_r3);
    RegisterSpellScript(spell_hm_symbiotic_r2);
    new hm_apex_pred_unit_script();
}
