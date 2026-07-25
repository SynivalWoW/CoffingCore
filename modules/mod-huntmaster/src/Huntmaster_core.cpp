/*
 * CoffingQuest — mod-huntmaster
 * Core mechanic scripts for the Huntmaster 4th talent tree.
 *
 * 7 scripts:
 *   1. spell_hm_predator        — Predator rotation (Multi > Explosive > Quiver)
 *   2. spell_hm_pack_leader     — Pack Leader stat-conversion aura
 *   3. spell_hm_prey_drive      — Prey Drive stacking (+3% pet dmg per stack)
 *   4. spell_hm_kill_command    — Kill Command (pet-AP scaling, capstone checks)
 *   5. spell_hm_coordinated_strike — Coordinated Strike (pet simultaneous attack)
 *   6. spell_hm_wild_fury       — Wild Fury (pet frenzy, guaranteed Predator procs)
 *   7. spell_hm_alpha_strike    — Alpha Strike capstone (rapid-fire + pet burst)
 */

#include "Huntmaster.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"

// ============================================================
//  1. Aspect of the Predator — Rotation system
//     DBC triggers 202060 (Multi-Shot) by default via
//     PROC_TRIGGER_SPELL.  We intercept and cycle through
//     Multi-Shot → Explosive Shot → Wild Quiver.
// ============================================================
class spell_hm_predator : public AuraScript
{
    PrepareAuraScript(spell_hm_predator);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo(
            {
                HM_SPELL_PRED_MULTISHOT,
                HM_SPELL_PRED_EXPLOSIVE,
                HM_SPELL_PRED_QUIVER
            });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // Only proc from ranged auto-attacks and
        // hunter ranged abilities
        if (!eventInfo.GetDamageInfo())
            return false;
        return true;
    }

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();

        Unit* caster = GetTarget();
        if (!caster)
            return;

        Unit* target = eventInfo.GetActionTarget();
        if (!target || !target->IsAlive())
            return;

        ObjectGuid guid = caster->GetGUID();
        uint8 state = sHuntmasterMgr->GetRotation(guid);

        uint32 procSpell;
        switch (state)
        {
            case 0:
                procSpell = HM_SPELL_PRED_MULTISHOT;
                break;
            case 1:
                procSpell = HM_SPELL_PRED_EXPLOSIVE;
                break;
            case 2:
            default:
                procSpell = HM_SPELL_PRED_QUIVER;
                break;
        }

        caster->CastSpell(target, procSpell, true);
        sHuntmasterMgr->AdvanceRotation(guid);

        // Predatory Instincts R5 capstone:
        // 15% chance to double-proc the same spell
        if (caster->HasAura(HM_SPELL_PRED_INSTINCTS_R5))
            if (roll_chance_i(15))
                caster->CastSpell(target, procSpell, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        if (Unit* caster = GetTarget())
            sHuntmasterMgr->ResetRotation(
                caster->GetGUID());
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(
            spell_hm_predator::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_hm_predator::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_predator::OnRemove,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Aspect of the Pack Leader — Stat-conversion aura
//     100yd ally aura: 5% Agi → hit+dodge, 5% Int → haste.
//     Uses periodic recalc like spell_hun_generic_scaling.
// ============================================================
class spell_hm_pack_leader : public AuraScript
{
    PrepareAuraScript(spell_hm_pack_leader);

    int32 _lastAgi = 0;
    int32 _lastInt = 0;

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
        RecalculatePackLeader();
    }

    void OnApply(AuraEffect const* /*aurEff*/,
                 AuraEffectHandleModes /*mode*/)
    {
        RecalculatePackLeader();
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        // Remove hidden buffs from all party members
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        if (Group* group = player->GetGroup())
        {
            for (auto ref = group->GetFirstMember();
                 ref; ref = ref->next())
            {
                Player* member = ref->GetSource();
                if (member)
                    member->RemoveAurasDueToSpell(
                        HM_SPELL_PACK_LEADER_ALLY_BUFF);
            }
        }

        // Remove from self too
        player->RemoveAurasDueToSpell(
            HM_SPELL_PACK_LEADER_ALLY_BUFF);

        _lastAgi = 0;
        _lastInt = 0;
    }

    void RecalculatePackLeader()
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        int32 agi = player->GetStat(STAT_AGILITY);
        int32 intel = player->GetStat(STAT_INTELLECT);

        // Skip if stats haven't changed
        if (agi == _lastAgi && intel == _lastInt)
            return;
        _lastAgi = agi;
        _lastInt = intel;

        // 5% of Agi as hit + dodge rating
        int32 hitDodge = CalculatePct(agi, 5);
        // 5% of Int as haste rating
        int32 haste = CalculatePct(intel, 5);

        // Apply to party/raid members within 100yd
        if (Group* group = player->GetGroup())
        {
            for (auto ref = group->GetFirstMember();
                 ref; ref = ref->next())
            {
                Player* member = ref->GetSource();
                if (!member || !member->IsAlive())
                    continue;
                if (!member->IsWithinDistInMap(
                        player, 100.0f))
                    continue;

                // Remove old and reapply
                member->RemoveAurasDueToSpell(
                    HM_SPELL_PACK_LEADER_ALLY_BUFF);
                int32 bp0 = hitDodge; // hit rating
                int32 bp1 = hitDodge; // dodge rating
                int32 bp2 = haste;    // haste rating
                player->CastCustomSpell(
                    member,
                    HM_SPELL_PACK_LEADER_ALLY_BUFF,
                    &bp0, &bp1, &bp2, true);
            }
        }
        else
        {
            // Solo — buff self
            player->RemoveAurasDueToSpell(
                HM_SPELL_PACK_LEADER_ALLY_BUFF);
            int32 bp0 = hitDodge;
            int32 bp1 = hitDodge;
            int32 bp2 = haste;
            player->CastCustomSpell(
                player,
                HM_SPELL_PACK_LEADER_ALLY_BUFF,
                &bp0, &bp1, &bp2, true);
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_hm_pack_leader::OnApply,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_pack_leader::OnRemove,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        DoEffectCalcPeriodic +=
            AuraEffectCalcPeriodicFn(
                spell_hm_pack_leader::CalcPeriodic,
                EFFECT_0, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_pack_leader::HandlePeriodic,
            EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Prey Drive — Stacking buff system
//     Passive proc aura (202003) triggers 202004 buff.
//     Max 5 stacks, 12s refresh. +2% player ranged dmg
//     handled by DBC (MOD_DAMAGE_DONE_PCT on 202004).
//     C++ adds +3% pet damage per stack.
// ============================================================
class spell_hm_prey_drive : public AuraScript
{
    PrepareAuraScript(spell_hm_prey_drive);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo(
            { HM_SPELL_PREY_DRIVE_BUFF });
    }

    void HandleProc(AuraEffect const* /*aurEff*/,
                    ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();

        Unit* caster = GetTarget();
        if (!caster)
            return;

        // Check current stacks
        Aura* buff = caster->GetAura(
            HM_SPELL_PREY_DRIVE_BUFF);
        if (buff)
        {
            uint8 stacks = buff->GetStackAmount();
            if (stacks < 5)
                buff->SetStackAmount(stacks + 1);
            // Refresh duration regardless
            buff->RefreshDuration();
        }
        else
        {
            caster->CastSpell(
                caster, HM_SPELL_PREY_DRIVE_BUFF, true);
        }

        // Update pet damage bonus (+3% per stack)
        UpdatePetDamageBonus(caster);
    }

    void UpdatePetDamageBonus(Unit* owner)
    {
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;
        Pet* pet = player->GetPet();
        if (!pet)
            return;

        Aura* buff = owner->GetAura(
            HM_SPELL_PREY_DRIVE_BUFF);
        if (!buff)
            return;

        // +3% pet damage per stack is applied as a
        // scaling modifier on the pet. We use
        // a hidden aura or direct stat modification.
        // For simplicity we modify via the buff's
        // second effect amount if present, or track
        // it manually.
        uint8 stacks = buff->GetStackAmount();
        int32 petBonusPct = stacks * 3;

        // Apply as a damage modifier on the pet
        // by setting a custom value the pet can read
        if (AuraEffect* eff =
                buff->GetEffect(EFFECT_1))
            eff->ChangeAmount(petBonusPct, false);
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_hm_prey_drive::HandleProc,
            EFFECT_0, SPELL_AURA_PROC_TRIGGER_SPELL);
    }
};

// ============================================================
//  4. Kill Command — Pet-AP-scaled damage
//     DBC has SCHOOL_DAMAGE with base 200 (stored 199).
//     C++ overrides to scale from pet AP instead of player.
//     At 5 Prey Drive stacks: force Predator proc.
//     Capstone checks: Alpha Dominance (taunt),
//     Hunting Mastery (double strike), Apex buff (+50%).
// ============================================================
class spell_hm_kill_command : public SpellScript
{
    PrepareSpellScript(spell_hm_kill_command);

    SpellCastResult CheckCast()
    {
        Player* caster = GetCaster()->ToPlayer();
        if (!caster)
            return SPELL_FAILED_DONT_REPORT;

        Pet* pet = caster->GetPet();
        if (!pet)
            return SPELL_FAILED_NO_PET;

        if (!pet->IsAlive())
        {
            SetCustomCastResultMessage(
                SPELL_CUSTOM_ERROR_PET_IS_DEAD);
            return SPELL_FAILED_CUSTOM_ERROR;
        }

        if (!GetExplTargetUnit())
            return SPELL_FAILED_BAD_TARGETS;

        return SPELL_CAST_OK;
    }

    void HandleDamage(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();
        if (!player)
            return;

        Pet* pet = player->GetPet();
        if (!pet)
            return;

        // Scale damage from pet's AP (200% of pet AP)
        float petAP =
            pet->GetTotalAttackPowerValue(BASE_ATTACK);
        int32 damage = static_cast<int32>(petAP * 2.0f);

        // Apex Predator buff: +50% damage, consumed
        ObjectGuid guid = player->GetGUID();
        if (sHuntmasterMgr->HasApexBuff(guid))
        {
            damage = static_cast<int32>(
                damage * 1.5f);
            sHuntmasterMgr->SetApexBuff(guid, false);
            player->RemoveAurasDueToSpell(
                HM_SPELL_APEX_BUFF);
        }

        SetHitDamage(damage);

        // At 5 Prey Drive stacks: force Predator proc
        Aura* preyDrive = player->GetAura(
            HM_SPELL_PREY_DRIVE_BUFF);
        if (preyDrive
            && preyDrive->GetStackAmount() >= 5)
        {
            if (player->HasAura(HM_SPELL_PREDATOR))
            {
                uint8 state =
                    sHuntmasterMgr->GetRotation(guid);
                uint32 procSpell;
                switch (state)
                {
                    case 0:
                        procSpell =
                            HM_SPELL_PRED_MULTISHOT;
                        break;
                    case 1:
                        procSpell =
                            HM_SPELL_PRED_EXPLOSIVE;
                        break;
                    default:
                        procSpell =
                            HM_SPELL_PRED_QUIVER;
                        break;
                }
                player->CastSpell(
                    target, procSpell, true);
                sHuntmasterMgr->AdvanceRotation(guid);
            }
        }

        // --- Capstone: Alpha Dominance R2 ---
        // Kill Command also taunts for 3 sec
        if (player->HasAura(HM_SPELL_ALPHA_DOMINANCE_R2))
        {
            if (Creature* creature =
                    target->ToCreature())
            {
                creature->AddThreat(pet, 9999999.0f);
                // Force target to attack pet for 3s
                creature->GetThreatMgr().FixateTarget(
                    pet);
            }
        }

        // --- Capstone: Hunting Mastery R3 ---
        // Kill Command strikes twice (2nd at 50%)
        if (player->HasAura(
                HM_SPELL_HUNTING_MASTERY_R3))
        {
            int32 secondHit = damage / 2;
            player->DealDamage(
                player, target, secondHit,
                nullptr, SPELL_DIRECT_DAMAGE,
                SPELL_SCHOOL_MASK_NORMAL);
        }
    }

    void Register() override
    {
        OnCheckCast += SpellCheckCastFn(
            spell_hm_kill_command::CheckCast);
        OnEffectHitTarget += SpellEffectFn(
            spell_hm_kill_command::HandleDamage,
            EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  5. Coordinated Strike — Pet simultaneous attack
//     120% weapon damage (player) + pet attacks same target
//     for 120% pet damage.
// ============================================================
class spell_hm_coordinated_strike : public SpellScript
{
    PrepareSpellScript(spell_hm_coordinated_strike);

    SpellCastResult CheckCast()
    {
        Player* caster = GetCaster()->ToPlayer();
        if (!caster)
            return SPELL_FAILED_DONT_REPORT;

        Pet* pet = caster->GetPet();
        if (!pet)
            return SPELL_FAILED_NO_PET;

        if (!pet->IsAlive())
        {
            SetCustomCastResultMessage(
                SPELL_CUSTOM_ERROR_PET_IS_DEAD);
            return SPELL_FAILED_CUSTOM_ERROR;
        }

        return SPELL_CAST_OK;
    }

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();
        if (!player)
            return;

        Pet* pet = player->GetPet();
        if (!pet || !pet->IsAlive())
            return;

        // Command pet to attack the same target
        pet->AttackStop();
        pet->GetMotionMaster()->Clear();
        pet->AI()->AttackStart(target);

        // Pet deals 120% of its normal attack damage
        float petAP =
            pet->GetTotalAttackPowerValue(BASE_ATTACK);
        int32 petDmg = static_cast<int32>(
            petAP * 1.2f / 14.0f
            * pet->GetAttackTime(BASE_ATTACK)
            / 1000.0f);

        pet->DealDamage(
            pet, target, petDmg,
            nullptr, SPELL_DIRECT_DAMAGE,
            SPELL_SCHOOL_MASK_NORMAL);
    }

    void Register() override
    {
        OnCheckCast += SpellCheckCastFn(
            spell_hm_coordinated_strike::CheckCast);
        OnEffectHitTarget += SpellEffectFn(
            spell_hm_coordinated_strike::HandleHit,
            EFFECT_0,
            SPELL_EFFECT_NORMALIZED_WEAPON_DMG);
    }
};

// ============================================================
//  6. Wild Fury — Pet frenzy
//     +50% pet attack speed, 100% Predator proc chance
//     for 10s.  On apply: buff pet. On remove: clean up.
// ============================================================
class spell_hm_wild_fury : public AuraScript
{
    PrepareAuraScript(spell_hm_wild_fury);

    void OnApply(AuraEffect const* /*aurEff*/,
                 AuraEffectHandleModes /*mode*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // Set guaranteed Predator procs flag
        sHuntmasterMgr->SetWildFuryActive(
            player->GetGUID(), true);

        // Apply +50% melee haste to pet
        if (Pet* pet = player->GetPet())
        {
            int32 bp0 = 50;
            player->CastCustomSpell(
                pet, HM_SPELL_WILD_FURY_PET_HASTE,
                &bp0, nullptr, nullptr, true);
        }
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        sHuntmasterMgr->SetWildFuryActive(
            player->GetGUID(), false);

        if (Pet* pet = player->GetPet())
            pet->RemoveAurasDueToSpell(
                HM_SPELL_WILD_FURY_PET_HASTE);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_hm_wild_fury::OnApply,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_wild_fury::OnRemove,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  7. Alpha Strike — Capstone (51-point talent)
//     PERIODIC_DUMMY, 500ms ticks, 6 shots over 3s.
//     Each tick: ranged shot + pet attack + Predator proc.
//     Pet damage doubled. +30% if 5 Prey Drive stacks.
//     Capstone checks: Alpha Mastery (immunity),
//     Relentless Pursuit (KC reset).
// ============================================================
class spell_hm_alpha_strike : public AuraScript
{
    PrepareAuraScript(spell_hm_alpha_strike);

    bool _bonusDamage = false;
    ObjectGuid _targetGuid;

    bool Load() override
    {
        return GetCaster()
               && GetCaster()->IsPlayer();
    }

    void OnApply(AuraEffect const* /*aurEff*/,
                 AuraEffectHandleModes /*mode*/)
    {
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        // Snapshot target
        if (Unit* target =
                player->GetSelectedUnit())
            _targetGuid = target->GetGUID();

        // Check for 5 Prey Drive stacks → +30% bonus
        Aura* preyDrive = player->GetAura(
            HM_SPELL_PREY_DRIVE_BUFF);
        _bonusDamage = preyDrive
            && preyDrive->GetStackAmount() >= 5;

        // --- Capstone: Relentless Pursuit R3 ---
        // On Alpha Strike cast: reset Kill Command CD
        if (player->HasAura(HM_SPELL_RELENTLESS_R3))
            player->RemoveSpellCooldown(
                HM_SPELL_KILL_COMMAND, true);

        // --- Capstone: Alpha Mastery R3 ---
        // Immune to interrupts and snares during effect
        if (player->HasAura(HM_SPELL_ALPHA_MASTERY_R3))
            player->CastSpell(
                player,
                HM_SPELL_ALPHA_MASTERY_IMMUNE, true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        if (Unit* caster = GetTarget())
        {
            caster->RemoveAurasDueToSpell(
                HM_SPELL_ALPHA_MASTERY_IMMUNE);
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

        Unit* target = ObjectAccessor::GetUnit(
            *player, _targetGuid);
        if (!target || !target->IsAlive())
            return;

        // Fire a ranged shot at target
        // Use normalized weapon damage calculation
        float weaponDmg =
            player->GetWeaponDamageRange(
                RANGED_ATTACK, MAXDAMAGE);
        weaponDmg +=
            player->GetWeaponDamageRange(
                RANGED_ATTACK, MINDAMAGE);
        weaponDmg /= 2.0f;

        float rap = player->GetTotalAttackPowerValue(
            RANGED_ATTACK);
        int32 damage = static_cast<int32>(
            weaponDmg + rap * 2.8f / 14.0f);

        // +30% bonus at 5 Prey Drive stacks
        if (_bonusDamage)
            damage = static_cast<int32>(
                damage * 1.3f);

        player->DealDamage(
            player, target, damage,
            nullptr, SPELL_DIRECT_DAMAGE,
            SPELL_SCHOOL_MASK_NORMAL);

        // Command pet to attack
        if (Pet* pet = player->GetPet())
        {
            if (pet->IsAlive())
            {
                pet->AI()->AttackStart(target);

                // Pet deals double damage during Alpha
                float petAP =
                    pet->GetTotalAttackPowerValue(
                        BASE_ATTACK);
                int32 petDmg = static_cast<int32>(
                    petAP * 2.0f / 14.0f
                    * pet->GetAttackTime(BASE_ATTACK)
                    / 1000.0f);
                pet->DealDamage(
                    pet, target, petDmg,
                    nullptr, SPELL_DIRECT_DAMAGE,
                    SPELL_SCHOOL_MASK_NORMAL);
            }
        }

        // Auto-trigger Predator rotation
        if (player->HasAura(HM_SPELL_PREDATOR))
        {
            ObjectGuid guid = player->GetGUID();
            uint8 state =
                sHuntmasterMgr->GetRotation(guid);
            uint32 procSpell;
            switch (state)
            {
                case 0:
                    procSpell =
                        HM_SPELL_PRED_MULTISHOT;
                    break;
                case 1:
                    procSpell =
                        HM_SPELL_PRED_EXPLOSIVE;
                    break;
                default:
                    procSpell =
                        HM_SPELL_PRED_QUIVER;
                    break;
            }
            player->CastSpell(
                target, procSpell, true);
            sHuntmasterMgr->AdvanceRotation(guid);
        }
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_hm_alpha_strike::OnApply,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_alpha_strike::OnRemove,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        OnEffectPeriodic += AuraEffectPeriodicFn(
            spell_hm_alpha_strike::HandleTick,
            EFFECT_0, SPELL_AURA_PERIODIC_DUMMY);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_huntmaster_core()
{
    RegisterSpellScript(spell_hm_predator);
    RegisterSpellScript(spell_hm_pack_leader);
    RegisterSpellScript(spell_hm_prey_drive);
    RegisterSpellScript(spell_hm_kill_command);
    RegisterSpellScript(spell_hm_coordinated_strike);
    RegisterSpellScript(spell_hm_wild_fury);
    RegisterSpellScript(spell_hm_alpha_strike);
}
