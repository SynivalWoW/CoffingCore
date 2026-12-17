#include "Config.h"
#include "CellImpl.h"
#include "DBCStores.h"
#include "GameObject.h"
#include "GridNotifiersImpl.h"
#include "LoomGatherPolicy.h"
#include "Spell.h"
#include "SpellMgr.h"
#include "Creature.h"
#include "EventProcessor.h"
#include "Group.h"
#include "GroupReference.h"
#include "Map.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "PlayerScript.h"
#include "WorldScript.h"

#ifdef MOD_LOOM_LOOT_BRIDGE
#include "LoomComm.h"
#endif

#include <atomic>
#include <algorithm>
#include <string>

namespace
{
std::string const AutoLootSetting = "core.loom_loot";
std::atomic<bool> autoLootAvailable{false};
std::atomic<uint32> corpseScanRadius{20};
std::atomic<uint32> gatherRadius{25};

static_assert(LOCKTYPE_HERBALISM == 2 && LOCKTYPE_MINING == 3 && LOCKTYPE_OPEN == 5);

uint32 GetGatherSpell(Player* player, GameObject* go)
{
    if (go->GetGoType() != GAMEOBJECT_TYPE_CHEST || !go->isSpawned() || go->getLootState() != GO_READY ||
        !go->GetGOInfo()->GetLootId() || !go->IsLootAllowedFor(player) ||
        (go->GetOwnerGUID() && go->GetOwnerGUID() != player->GetGUID()) ||
        go->HasGameObjectFlag(GO_FLAG_IN_USE) || go->HasGameObjectFlag(GO_FLAG_NOT_SELECTABLE) ||
        go->HasGameObjectFlag(GO_FLAG_INTERACT_COND) || !player->CanSeeOrDetect(go) ||
        go->GetGOInfo()->IconName == "Point" ||
        !player->IsWithinLOSInMap(go))
        return 0;
    if (uint32 quest = go->GetGOInfo()->chest.questId)
        if (player->GetQuestStatus(quest) != QUEST_STATUS_INCOMPLETE)
            return 0;
    uint32 const lockId = go->GetGOInfo()->GetLockId();
    if (!lockId)
        return go->HasGameObjectFlag(GO_FLAG_LOCKED) ? 0 : 3365;
    if (LockEntry const* lock = sLockStore.LookupEntry(lockId))
        for (unsigned i = 0; i < MAX_LOCK_CASE; ++i)
        {
            if (lock->Type[i] != LOCK_KEY_SKILL)
                continue;
            // Profession abilities (Herb Gathering, Mining, Skinning) are granted by the
            // skill line and do not appear in character_spell, so gate on HasSkill and the
            // skill value; HasSpell rejected every node and profession on this realm.
            uint32 const action = lock->Index[i];
            SkillType const skill = action == LOCKTYPE_PICKLOCK ? SKILL_LOCKPICKING
                : action == LOCKTYPE_HERBALISM ? SKILL_HERBALISM : SKILL_MINING;
            uint32 const spell = LoomGatherSpell(action, player->HasSkill(skill), player->GetSkillValue(skill), lock->Skill[i]);
            if (spell)
                return spell;
        }
    return 0;
}

bool SkinCorpse(Player* player, Creature* corpse, float radius)
{
    if (radius <= 0 || !player->IsAlive() || player->IsMounted() ||
        player->HasPlayerFlag(PLAYER_FLAGS_NO_PLAY_TIME) || player->IsNonMeleeSpellCast(true) ||
        !player->HasSkill(SKILL_SKINNING) ||
        corpse->IsAlive() || corpse->IsPet() || corpse->GetCreatureType() != CREATURE_TYPE_BEAST ||
        !corpse->HasUnitFlag(UNIT_FLAG_SKINNABLE) || !corpse->loot.isLooted() ||
        corpse->GetCreatureTemplate()->GetRequiredLootSkill() != SKILL_SKINNING ||
        !player->IsWithinDistInMap(corpse, radius) || !player->CanSeeOrDetect(corpse) ||
        !player->IsWithinLOSInMap(corpse))
        return false;

    // Loot release clears the solo recipient on some paths, so an empty
    // recipient is still this player's corpse. A group corpse is only
    // skinnable by a member of the tap group.
    if (corpse->GetLootRecipientGroupGUID())
    {
        if (!player->GetGroup() ||
            player->GetGroup()->GetGUID().GetCounter() != corpse->GetLootRecipientGroupGUID())
            return false;
    }
    else if (!corpse->GetLootRecipientGUID().IsEmpty() &&
        corpse->GetLootRecipientGUID() != player->GetGUID())
        return false;

    SpellInfo const* spell = sSpellMgr->GetSpellInfo(8613);
    if (!spell || (player->IsInCombat() && !spell->CanBeUsedInCombat()))
        return false;
    SpellCastTargets targets;
    targets.automaticGather = radius;
    targets.SetUnitTarget(corpse);
    return player->CastSpell(targets, spell, nullptr, TRIGGERED_NONE) == SPELL_CAST_OK;
}

bool GatherNearby(Player* player, float radius, std::list<Creature*> const& corpses)
{
    if (radius <= 0)
        return false;
    // Skinning is not gated on combat: the kill hook starts it the moment the
    // auto-loot releases the corpse, even while other mobs are still engaged.
    for (Creature* corpse : corpses)
        if (SkinCorpse(player, corpse, radius))
            return true;
    if (player->IsInCombat() || player->IsMounted() ||
        player->HasPlayerFlag(PLAYER_FLAGS_NO_PLAY_TIME) || player->IsNonMeleeSpellCast(true))
        return false;
    std::list<GameObject*> objects;
    Acore::GameObjectInRangeCheck check(player->GetPositionX(), player->GetPositionY(), player->GetPositionZ(), radius);
    Acore::GameObjectListSearcher<Acore::GameObjectInRangeCheck> searcher(player, objects, check);
    Cell::VisitObjects(player, searcher, radius);
    for (GameObject* go : objects)
        if (uint32 id = GetGatherSpell(player, go))
        {
            // Plain opening (chests and lockless containers) is looted directly.
            // Casting the Opening spell only added its animation, and a spell
            // admission failure opened the container without collecting it.
            if (id == 3365)
            {
                if (uint32 trapEntry = go->GetGOInfo()->chest.linkedTrapId)
                    go->TriggeringLinkedGameObject(trapEntry, player);
                player->SendLoot(go->GetGUID(), LOOT_SKINNING, radius);
                return true;
            }
            if (SpellInfo const* spell = sSpellMgr->GetSpellInfo(id))
            {
                SpellCastTargets targets;
                targets.automaticGather = radius;
                targets.SetGOTarget(go);
                if (player->CastSpell(targets, spell, nullptr, TRIGGERED_NONE) == SPELL_CAST_OK)
                    return true;
            }
        }
    return false;
}

bool WantsAutoLoot(Player const* player)
{
    PlayerSettingVector const* settings = player->FindPlayerSettings(AutoLootSetting);
    return !settings || settings->empty() || settings->front().value == 1;
}

#ifdef MOD_LOOM_LOOT_BRIDGE
constexpr uint32 SnapshotOpcode = 2966;
constexpr uint32 PreferenceOpcode = 2967;

void SendSnapshot(Player* player)
{
    if (!autoLootAvailable.load(std::memory_order_relaxed))
        Loom::Send(player, SnapshotOpcode, "disabled");
    else
        Loom::Send(player, SnapshotOpcode, WantsAutoLoot(player) ? "1\t1" : "1\t0");
}
#endif

class LootConfigScript final : public WorldScript
{
public:
    LootConfigScript() : WorldScript("loom_loot_config", { WORLDHOOK_ON_AFTER_CONFIG_LOAD }) { }

    void OnAfterConfigLoad(bool) override
    {
        autoLootAvailable.store(sConfigMgr->GetOption<bool>("LoomLoot.Enable", true), std::memory_order_relaxed);
        corpseScanRadius.store(std::min(sConfigMgr->GetOption<uint32>("LoomLoot.CorpseScanRadius", 20), 100u));
        gatherRadius.store(std::min(sConfigMgr->GetOption<uint32>("LoomLoot.GatherRadius", 25), 100u));
    }
};

class LootPlayerScript final : public PlayerScript
{
public:
    LootPlayerScript() : PlayerScript("loom_creature_auto_loot", { PLAYERHOOK_ON_CREATURE_KILL, PLAYERHOOK_ON_UPDATE }) { }

    void OnPlayerUpdate(Player* player, uint32 diff) override
    {
        if (player->loomLootScanTimer > diff) { player->loomLootScanTimer -= diff; return; }
        player->loomLootScanTimer = 1000;
        if (!autoLootAvailable.load(std::memory_order_relaxed) || !player->IsInWorld() ||
            !player->IsAlive() || player->IsBeingTeleported() || player->IsInFlight() ||
            player->GetLootGUID() || !WantsAutoLoot(player))
            return;
        std::list<Creature*> corpses;
        uint32 const radius = corpseScanRadius.load();
        uint32 const gather = gatherRadius.load();
        if (!radius && !gather)
            return;
        player->GetDeadCreatureListInGrid(corpses, float(std::max(radius, gather)), true);
        for (Creature* corpse : corpses)
            if (radius && player->IsWithinDistInMap(corpse, float(radius)))
                player->AutoLootOwnedCreature(corpse);
        GatherNearby(player, float(gather), corpses);
    }

    void OnPlayerCreatureKill(Player* killer, Creature* killed) override
    {
        if (!autoLootAvailable.load(std::memory_order_relaxed) || !killed->GetGUID().IsCreatureOrVehicle())
            return;

        Map const* map = killed->FindMap();
        if (!map)
            return;

        if (killed->GetLootRecipientGroupGUID())
        {
            if (Group* group = killed->GetLootRecipientGroup())
                for (GroupReference* member = group->GetFirstMember(); member; member = member->next())
                    if (Player* candidate = member->GetSource(); candidate && candidate->FindMap() == map)
                        if (candidate == killer || candidate->IsAtGroupRewardDistance(killed))
                            QueuePickup(candidate, killed, map);
        }
        else if (killed->GetLootRecipientGUID() == killer->GetGUID())
            QueuePickup(killer, killed, map);
    }

private:
    static void QueuePickup(Player* candidate, Creature const* corpse, Map const* map)
    {
        if (!WantsAutoLoot(candidate) || !candidate->InSamePhase(corpse))
            return;

        // Allow CoA's remaining death hooks to finalize the corpse before reading its native loot view.
        candidate->m_Events.AddEventAtOffset([playerGuid = candidate->GetGUID(), corpseGuid = corpse->GetGUID(),
            mapId = map->GetId(), instanceId = map->GetInstanceId()]
        {
            if (!autoLootAvailable.load(std::memory_order_relaxed))
                return;
            Player* player = ObjectAccessor::FindPlayer(playerGuid);
            if (!player || !WantsAutoLoot(player))
                return;
            Map* currentMap = player->FindMap();
            if (!currentMap || currentMap->GetId() != mapId || currentMap->GetInstanceId() != instanceId)
                return;
            Creature* killed = currentMap->GetCreature(corpseGuid);
            player->AutoLootOwnedCreature(killed);
            if (killed)
                SkinCorpse(player, killed, float(gatherRadius.load()));
        }, Milliseconds(1));
    }
};
}

void Addmod_loom_lootScripts()
{
    new LootConfigScript();
    new LootPlayerScript();
#ifdef MOD_LOOM_LOOT_BRIDGE
    Loom::RegisterHandler(SnapshotOpcode, [](Player* player, std::string const& body)
    {
        if (body.empty())
            SendSnapshot(player);
    });
    Loom::RegisterHandler(PreferenceOpcode, [](Player* player, std::string const& body)
    {
        if (body != "0" && body != "1")
            return;
        if (autoLootAvailable.load(std::memory_order_relaxed))
            player->UpdatePlayerSetting(AutoLootSetting, 0, body == "1" ? 1u : 0u);
        SendSnapshot(player);
    });
#endif
}
