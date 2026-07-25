/*
 * CoffingQuest — mod-huntmaster
 * Improved Pack Leader R3 — Triple Pet system.
 *
 * Three components:
 *   1. spell_hm_imp_pack_leader_r3 — AuraScript that summons
 *      2 extra pets from stable on apply, despawns on remove.
 *   2. npc_hm_extra_pet — CreatureAI for the summoned pets
 *      (follow owner, attack owner's target).
 *   3. Huntmaster_PlayerScript — Cleanup on logout.
 *
 * Requires creature_template entry for NPC 800100.
 * INSERT INTO creature_template (entry, name, subname,
 *   modelid1, minlevel, maxlevel, faction, unit_class,
 *   BaseAttackTime, unit_flags, ScriptName)
 * VALUES (800100, 'Huntmaster Companion', 'Pack Pet',
 *   1, 80, 80, 35, 1, 2000, 0, 'npc_hm_extra_pet');
 */

#include "Huntmaster.h"
#include "PetDefines.h"

// ============================================================
//  1. Improved Pack Leader R3 (202213) — Triple Pet
//     On final rank apply: summon 2 additional pets from
//     stable.  On remove: despawn them.
// ============================================================
class spell_hm_imp_pack_leader_r3 : public AuraScript
{
    PrepareAuraScript(spell_hm_imp_pack_leader_r3);

    void OnApply(AuraEffect const* /*aurEff*/,
                 AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        // Must have main pet active
        Pet* mainPet = player->GetPet();
        if (!mainPet)
            return;

        ObjectGuid playerGuid = player->GetGUID();

        // Already have extra pets? Skip.
        if (!sHuntmasterMgr->GetExtraPets(
                playerGuid).empty())
            return;

        // Summon 2 extra pets near the player
        // Position offsets so they don't stack
        float x = player->GetPositionX();
        float y = player->GetPositionY();
        float z = player->GetPositionZ();
        float o = player->GetOrientation();

        struct PetOffset
        {
            float dx, dy;
        };
        PetOffset offsets[2] = {
            { -2.0f, -2.0f },
            {  2.0f, -2.0f }
        };

        for (int i = 0; i < 2; ++i)
        {
            if (Creature* summon =
                    player->SummonCreature(
                        NPC_HM_EXTRA_PET,
                        x + offsets[i].dx,
                        y + offsets[i].dy,
                        z, o,
                        TEMPSUMMON_MANUAL_DESPAWN))
            {
                // Scale stats from main pet
                summon->SetLevel(mainPet->GetLevel());

                // Set HP to 70% of main pet's
                uint32 hp = static_cast<uint32>(
                    mainPet->GetMaxHealth() * 0.7f);
                summon->SetMaxHealth(hp);
                summon->SetHealth(hp);

                // Set damage proportional to main pet
                float minDmg =
                    mainPet->GetFloatValue(
                        UNIT_FIELD_MINDAMAGE) * 0.7f;
                float maxDmg =
                    mainPet->GetFloatValue(
                        UNIT_FIELD_MAXDAMAGE) * 0.7f;
                summon->SetFloatValue(
                    UNIT_FIELD_MINDAMAGE, minDmg);
                summon->SetFloatValue(
                    UNIT_FIELD_MAXDAMAGE, maxDmg);

                // Copy display from main pet
                summon->SetDisplayId(
                    mainPet->GetDisplayId());
                summon->SetNativeDisplayId(
                    mainPet->GetNativeDisplayId());

                // Set faction to match hunter pets
                summon->SetFaction(
                    mainPet->GetFaction());

                // Follow the player
                summon->GetMotionMaster()->
                    MoveFollow(player, 3.0f + i * 2.0f,
                               M_PI / 4.0f
                               * (i == 0 ? 3 : 5));

                // Register in manager
                sHuntmasterMgr->AddExtraPet(
                    playerGuid, summon->GetGUID());
            }
        }
    }

    void OnRemove(AuraEffect const* /*aurEff*/,
                  AuraEffectHandleModes /*mode*/)
    {
        Unit* owner = GetUnitOwner();
        if (!owner)
            return;
        Player* player = owner->ToPlayer();
        if (!player)
            return;

        DespawnExtraPets(player);
    }

    static void DespawnExtraPets(Player* player)
    {
        if (!player)
            return;

        ObjectGuid playerGuid = player->GetGUID();
        auto petGuids =
            sHuntmasterMgr->GetExtraPets(playerGuid);

        for (auto const& guid : petGuids)
        {
            if (Creature* pet =
                    ObjectAccessor::GetCreature(
                        *player, guid))
            {
                pet->DespawnOrUnsummon();
            }
        }

        sHuntmasterMgr->RemoveExtraPets(playerGuid);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_hm_imp_pack_leader_r3::OnApply,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_hm_imp_pack_leader_r3::OnRemove,
            EFFECT_0, SPELL_AURA_DUMMY,
            AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. npc_hm_extra_pet — CreatureAI
//     Simple follow/attack AI for summoned pack pets.
//     Follows the npc_pet_hunter_snake_trap pattern.
// ============================================================
struct npc_hm_extra_pet : public ScriptedAI
{
    npc_hm_extra_pet(Creature* creature)
        : ScriptedAI(creature), _checkTimer(1000) { }

    uint32 _checkTimer;

    void InitializeAI() override
    {
        ScriptedAI::InitializeAI();

        // Don't drop loot or give XP
        me->SetLootRecipient(nullptr);
        me->SetFlag(UNIT_FIELD_FLAGS,
                     UNIT_FLAG_IMMUNE_TO_NPC);
    }

    void JustEngagedWith(Unit* /*who*/) override { }

    void MoveInLineOfSight(Unit* /*who*/) override { }

    void UpdateAI(uint32 diff) override
    {
        _checkTimer -= diff;
        if (_checkTimer > 0)
            return;
        _checkTimer = 1500; // Check every 1.5s

        Unit* owner = me->GetOwner();
        if (!owner)
        {
            me->DespawnOrUnsummon();
            return;
        }

        Player* player = owner->ToPlayer();
        if (!player || !player->IsAlive())
        {
            me->DespawnOrUnsummon();
            return;
        }

        // If owner has a target, attack it
        if (Unit* ownerTarget =
                player->GetSelectedUnit())
        {
            if (ownerTarget->IsAlive()
                && player->IsInCombat()
                && ownerTarget->IsHostileTo(player))
            {
                if (me->GetVictim()
                    != ownerTarget)
                {
                    me->AttackStop();
                    me->GetMotionMaster()->Clear();
                    AttackStart(ownerTarget);
                }
            }
        }
        else if (!me->IsInCombat())
        {
            // Return to follow mode
            if (!me->HasUnitState(
                    UNIT_STATE_FOLLOW))
            {
                me->GetMotionMaster()->MoveFollow(
                    player, 4.0f,
                    me->GetFollowAngle());
            }
        }

        DoMeleeAttackIfReady();
    }

    void JustDied(Unit* /*killer*/) override
    {
        // Remove self from manager
        if (Unit* owner = me->GetOwner())
        {
            // Don't remove from map here — just let
            // it be cleaned up naturally
        }
    }
};

// ============================================================
//  3. Huntmaster_PlayerScript — Cleanup on logout
//     Ensures extra pets and manager state are cleaned up
//     when the player logs out.
// ============================================================
class Huntmaster_PlayerScript : public PlayerScript
{
public:
    Huntmaster_PlayerScript()
        : PlayerScript("Huntmaster_PlayerScript",
          {
              PLAYERHOOK_ON_LOGOUT
          })
    {
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;

        ObjectGuid guid = player->GetGUID();

        // Despawn any extra pets
        auto petGuids =
            sHuntmasterMgr->GetExtraPets(guid);
        for (auto const& petGuid : petGuids)
        {
            if (Creature* pet =
                    ObjectAccessor::GetCreature(
                        *player, petGuid))
                pet->DespawnOrUnsummon();
        }

        // Full cleanup
        sHuntmasterMgr->CleanupPlayer(guid);
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_huntmaster_triple_pet()
{
    RegisterSpellScript(spell_hm_imp_pack_leader_r3);
    RegisterCreatureAI(npc_hm_extra_pet);
    new Huntmaster_PlayerScript();
}
