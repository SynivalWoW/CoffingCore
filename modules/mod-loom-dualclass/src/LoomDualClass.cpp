#include "LoomDualClass.h"
#include "LoomDualClassRules.h"
#include "LoomPairBuff.h"
#include "LoomSecondaryTalents.h"
#include "LoomSecondaryPurchases.h"
#include "LoomSecondaryOwnership.h"

#include "Config.h"
#include "DBCStores.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "LoomComm.h"
#include "Map.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "PlayerScript.h"
#include "QueryResult.h"
#include "SpellMgr.h"
#include "SpellInfo.h"
#include "ScriptMgr.h"
#include "SpellScriptLoader.h"
#include "Timer.h"
#include "World.h"
#include "WorldSession.h"

#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>

using namespace Loom::DualClass;

void AddSC_loom_secondary_talents();
void AddSC_loom_secondary_board();
void AddSC_loom_hero_constellation();

namespace
{
constexpr uint32 SnapshotOpcode = 2963;
constexpr uint32 SelectOpcode = 2964;
constexpr uint32 ResultOpcode = 2965;
constexpr uint32 MinWriteIntervalMs = 1000;
static_assert(CLASS_WARRIOR == 1 && CLASS_SPIRIT_MAGE == LastClass && MAX_CLASSES == LastClass + 1);

struct SessionSelection
{
    std::optional<Selection> selection;
    std::optional<uint32> lastWriteAttempt;
    std::optional<uint32> lastInspect;
};

std::mutex selectionMutex;
std::unordered_map<uint64, SessionSelection> activeSelections;

bool IsAvailableSecondary(Player const& player, uint32 classId)
{
    if (!classId)
        return true;
    if (!IsValidPair(player.getClass(), classId) || !player.GetSession())
        return false;

    uint32 const disabled = sWorld->getIntConfig(CONFIG_CHARACTER_CREATING_DISABLED_CLASSMASK);
    if (disabled & (uint32(1) << (classId - 1)))
        return false;

    ChrClassesEntry const* classEntry = sChrClassesStore.LookupEntry(classId);
    return classEntry && classEntry->expansion <= player.GetSession()->Expansion();
}

uint32 UsableSecondary(Player const& player, Selection const& selection)
{
    uint32 const classId = ActiveSecondaryClass(player.getClass(), selection);
    return IsAvailableSecondary(player, classId) ? classId : 0;
}

std::optional<Selection> ReadSelection(Player const& player)
{
    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_SEL_LOOM_DUAL_CLASS);
    stmt->SetData(0, player.GetGUID().GetCounter());
    PreparedQueryResult const result = CharacterDatabase.Query(stmt);
    if (!result)
        return std::nullopt;

    Field const* fields = result->Fetch();
    if (fields[0].IsNull())
        return Selection{player.getClass(), 0, 0};

    Selection const selection{fields[0].Get<uint8>(), fields[1].Get<uint8>(), fields[2].Get<uint32>()};
    if (!IsValidPair(selection.primaryClass, selection.secondaryClass) || !selection.revision)
        return std::nullopt;
    return selection;
}

std::optional<Selection> CachedSelection(Player const& player)
{
    std::lock_guard lock(selectionMutex);
    auto const found = activeSelections.find(player.GetGUID().GetRawValue());
    return found == activeSelections.end() ? std::nullopt : found->second.selection;
}

std::optional<Selection> RefreshSelection(Player const& player)
{
    auto const selection = ReadSelection(player);
    if (!selection)
        LOG_ERROR("module.loom", "Unable to load Loom dual-class selection for {}", player.GetGUID().ToString());

    std::lock_guard lock(selectionMutex);
    activeSelections[player.GetGUID().GetRawValue()].selection = selection;
    return selection;
}

void EnsureHeroSelection(Player& player)
{
    if (player.getClass() == CLASS_HERO)
        return; // Grandfathered Hero-primary rows are never rewritten.
    // A cleared legacy picker row is secondary 0. Repair only that sentinel;
    // other stored choices belong to the explicit migration transaction.
    CharacterDatabase.DirectExecute(
        "UPDATE loom_dual_class SET secondary_class=10, revision=revision+1 "
        "WHERE guid={} AND primary_class={} AND secondary_class=0",
        player.GetGUID().GetCounter(), uint32(player.getClass()));
    CharacterDatabase.DirectExecute(
        "INSERT IGNORE INTO loom_dual_class (guid,primary_class,secondary_class,revision) VALUES ({},{},10,1)",
        player.GetGUID().GetCounter(), uint32(player.getClass()));
}

bool ReserveWrite(Player const& player)
{
    uint32 const now = getMSTime();
    std::lock_guard lock(selectionMutex);
    auto& lastWrite = activeSelections[player.GetGUID().GetRawValue()].lastWriteAttempt;
    if (lastWrite && now - *lastWrite < MinWriteIntervalMs)
        return false;
    lastWrite = now;
    return true;
}

bool CanChangeSelection(Player const& player)
{
    Map const* map = player.FindMap();
    return player.IsInWorld() && player.IsAlive() && !player.IsInCombat() && !player.IsInFlight() &&
        !player.IsBeingTeleported() && !player.InBattleground() && !player.GetVehicle() && !player.duel &&
        map && !map->Instanceable();
}

void SendSnapshot(Player* player, std::optional<Selection> const& selection)
{
    if (!selection || !player->GetSession())
    {
        Loom::Send(player, SnapshotOpcode, "error");
        return;
    }

    std::string body = "1\t" + std::to_string(player->getClass()) + "\t" +
        std::to_string(UsableSecondary(*player, *selection)) + "\t" + std::to_string(selection->revision);
    // The class picker is retired. Hero is the only selectable secondary and
    // its name is composed from the primary class by the client.
    Loom::Send(player, SnapshotOpcode, body);
}

char const* ResultCode(ChangeResult result)
{
    switch (result)
    {
        case ChangeResult::Ok: return "ok";
        case ChangeResult::Stale: return "stale";
        case ChangeResult::Blocked: return "blocked";
        case ChangeResult::Class: return "class";
        case ChangeResult::Unchanged: return "unchanged";
        case ChangeResult::Unavailable: return "unavailable";
    }
    return "unavailable";
}

void SyncWarriorBaseline(Player& player, std::optional<Selection> const& selection)
{
    constexpr uint32 shout = 7006673; // Dedicated mana variant; never remove native Battle Shout.
    auto const* primary = sChrClassesStore.LookupEntry(player.getClass());
    auto const* spell = sSpellMgr->GetSpellInfo(shout);
    if (!spell || spell->PowerType != POWER_MANA || spell->ManaCostPercentage != 10)
        return;
    // Necromancer's ChrClasses display resource is runic power; CoAC also gives it mana.
    if (selection && primary && (primary->powerType == POWER_MANA || player.HasNecromancerManaPool(POWER_MANA)) &&
        SecondaryGrantEligible(UsableSecondary(player, *selection), CLASS_WARRIOR, 0, 0))
    {
        if (!player.HasSpell(shout))
            player.learnSpell(shout, true);
    }
    else
    {
        player.removeSpell(shout, SPEC_MASK_ALL, true);
        player.RemoveAurasDueToSpell(shout, player.GetGUID());
    }
}

bool HasDualityContract()
{
    auto const* parent = sSpellMgr->GetSpellInfo(129243);
    auto const* force = sSpellMgr->GetSpellInfo(129245);
    auto const* flurry = sSpellMgr->GetSpellInfo(129246);
    if (!parent || !force || !flurry || !parent->IsPassive() || !force->IsPassive() || !flurry->IsPassive() ||
        !parent->Effects[0].IsAura(SPELL_AURA_LINKED) || parent->Effects[0].TriggerSpell != 820054 ||
        !parent->Effects[1].IsAura(SPELL_AURA_LINKED) || parent->Effects[1].TriggerSpell != 954699 ||
        !parent->Effects[2].IsAura(SPELL_AURA_DUMMY) || !parent->Effects[2].Amplitude ||
        !force->Effects[0].IsAura(SPELL_AURA_MOD_DAMAGE_PERCENT_DONE) ||
        !flurry->Effects[0].IsAura(SPELL_AURA_MOD_MELEE_RANGED_HASTE) ||
        !flurry->Effects[1].IsAura(SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK) ||
        force->EquippedItemClass != ITEM_CLASS_WEAPON || force->EquippedItemSubClassMask != 0x1562 ||
        flurry->EquippedItemClass != ITEM_CLASS_WEAPON || flurry->EquippedItemSubClassMask != 0xA091)
        return false;
    for (uint32 helper : {820054u, 954699u, 820056u, 820057u})
        if (!sSpellMgr->GetSpellInfo(helper))
            return false;
    uint32 const script = sObjectMgr->GetScriptId("aura_wildcard_path_of_duality");
    if (!script || !ScriptRegistry<SpellScriptLoader>::GetScriptById(script))
        return false;
    auto const bounds = sObjectMgr->GetSpellScriptsBounds(129243);
    for (auto itr = bounds.first; itr != bounds.second; ++itr)
        if (itr->second == script)
            return true;
    return false;
}

SecondaryChangedHandler secondaryChangedHandler = nullptr;

void SyncSecondary(Player& player, std::optional<Selection> const& selection, bool applyBuff = true)
{
    // The player field is the active secondary, not the stored selection. A
    // disabled or out-of-expansion class must read as absent to every equip
    // hook and to the set refresh, not only to the snapshot UI.
    uint32 const usableSecondary = selection ? UsableSecondary(player, *selection) : 0;
    player.SetSecondaryClass(static_cast<uint8>(usableSecondary));
    if (selection)
        Loom::DualClass::RefreshSecondaryTalentSpec(&player);
    SyncWarriorBaseline(player, selection);
    bool const eligible = usableSecondary != 0;
    bool const enabled = eligible && HasDualityContract();
    if (eligible && !enabled)
        LOG_ERROR("module.loom", "Duality disabled: passive records, weapon overrides or validated Path binding unavailable");
    player.SetDualityProjection(enabled);
    Loom::DualClass::RefreshPurchasedSpells(&player);
    Loom::DualClass::RefreshSetBonuses(player, static_cast<uint8>(usableSecondary));
    Loom::PairBuff::Refresh(&player, applyBuff);
    if (secondaryChangedHandler)
        secondaryChangedHandler(&player);
}

void HandleSelection(Player* player, std::string const& body)
{
    auto const request = ParseSelectionRequest(body);
    if (!request)
    {
        Loom::Send(player, ResultOpcode, "malformed");
        return;
    }

    auto selection = CachedSelection(*player);
    if (!selection)
    {
        Loom::Send(player, ResultOpcode, "unavailable");
        SendSnapshot(player, selection);
        return;
    }

    uint8 const primary = player->getClass();
    if (request->secondaryClass != CLASS_HERO)
    {
        Loom::Send(player, ResultOpcode, "class");
        SendSnapshot(player, selection);
        return;
    }
    auto const policy = CheckSelectionChange(*selection, *request, primary,
        CanChangeSelection(*player), IsAvailableSecondary(*player, request->secondaryClass));
    if (policy != ChangeResult::Ok)
    {
        Loom::Send(player, ResultOpcode, ResultCode(policy));
        SendSnapshot(player, selection);
        return;
    }
    if (!ReserveWrite(*player))
    {
        Loom::Send(player, ResultOpcode, "throttled");
        SendSnapshot(player, selection);
        return;
    }

    uint32 const guid = player->GetGUID().GetCounter();
    uint8 const secondary = static_cast<uint8>(request->secondaryClass);
    if (selection->revision == 0)
    {
        CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_DUAL_CLASS);
        stmt->SetData(0, guid);
        stmt->SetData(1, primary);
        stmt->SetData(2, secondary);
        CharacterDatabase.DirectExecute(stmt);
    }
    else
    {
        CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_UPD_LOOM_DUAL_CLASS);
        stmt->SetData(0, primary);
        stmt->SetData(1, secondary);
        stmt->SetData(2, guid);
        stmt->SetData(3, selection->revision);
        CharacterDatabase.DirectExecute(stmt);
    }

    selection = RefreshSelection(*player);
    SyncSecondary(*player, selection);
    char const* result = "unavailable";
    if (selection && selection->revision != request->expectedRevision)
        result = selection->primaryClass == primary && selection->secondaryClass == secondary &&
            selection->revision == request->expectedRevision + 1 ? "ok" : "stale";
    Loom::Send(player, ResultOpcode, result);
    SendSnapshot(player, selection);
    // Push the block after the snapshot: the client validates a specialization
    // snapshot against the pairing it has already decoded.
    if (std::string_view(result) == "ok")
        Loom::DualClass::SendSecondaryTalentSnapshot(player);
}

class LoomDualClassPlayer final : public PlayerScript
{
public:
    LoomDualClassPlayer() : PlayerScript("loom_dual_class_player",
        {PLAYERHOOK_ON_LOGIN, PLAYERHOOK_ON_UPDATE, PLAYERHOOK_ON_BEFORE_LOGOUT, PLAYERHOOK_ON_LOGOUT, PLAYERHOOK_ON_DELETE_FROM_DB,
         PLAYERHOOK_CAN_APPLY_EQUIP_SPELL, PLAYERHOOK_CAN_REMOVE_EQUIP_SPELL}) { }

    void OnPlayerLogin(Player* player) override
    {
        EnsureHeroSelection(*player);
        SyncSecondary(*player, RefreshSelection(*player));
    }

    void OnPlayerUpdate(Player* player, uint32 diff) override
    {
        if (diff)
        {
            player->UpdateDualityProjection(diff);

            // The client validates runic-power costs against its local power bar.
            // With Death Knight as the secondary class the server pays projected
            // spells from the primary resource, so keep the supplementary bar full
            // enough to let the client issue the cast. Native Death Knights and
            // primary classes that really use runic power are left untouched.
            if (player->GetSecondaryClass() == CLASS_DEATH_KNIGHT &&
                player->getClass() != CLASS_DEATH_KNIGHT &&
                player->getPowerType() != POWER_RUNIC_POWER)
            {
                constexpr uint32 FullRunicPower = 1000;
                if (player->GetMaxPower(POWER_RUNIC_POWER) != FullRunicPower)
                    player->SetMaxPower(POWER_RUNIC_POWER, FullRunicPower);
                if (player->GetPower(POWER_RUNIC_POWER) != FullRunicPower)
                    player->SetPower(POWER_RUNIC_POWER, FullRunicPower);
            }
        }
    }

    bool OnPlayerCanApplyEquipSpell(Player* player, SpellInfo const* spellInfo, Item* item, bool apply, bool /*formChange*/,
        uint32 setid) override
    {
        // Item-set bonuses pass a null item. All other equip spells keep their
        // native ownership and must not be filtered by the set policy.
        if (!apply || item || !spellInfo)
            return true;
        return CanApplySetSpellForSet(*player, *spellInfo, player->GetSecondaryClass(), setid);
    }

    bool OnPlayerCanRemoveEquipSpell(Player* player, SpellInfo const* spellInfo, Item* item, bool formChange,
        uint32 setid) override
    {
        // A shared spell may still be granted by another equipped set. Keep it
        // when this set is removed; the last granting set will remove it.
        if (formChange || item || !spellInfo)
            return true;
        return CanRemoveSetSpell(*player, *spellInfo, player->GetSecondaryClass(), setid);
    }

    void OnPlayerBeforeLogout(Player* player) override
    {
        player->SetSecondarySpellProjection({});
        player->SetDualityProjection(false);
        player->SetSecondaryClass(0);
    }

    void OnPlayerLogout(Player* player) override
    {
        std::lock_guard lock(selectionMutex);
        activeSelections.erase(player->GetGUID().GetRawValue());
    }

    void OnPlayerDeleteFromDB(CharacterDatabaseTransaction transaction, uint32 guid) override
    {
        CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_DEL_LOOM_DUAL_CLASS);
        stmt->SetData(0, guid);
        transaction->Append(stmt);
        CharacterDatabasePreparedStatement* hero = CharacterDatabase.GetPreparedStatement(CHAR_DEL_LOOM_HERO_PROGRESS);
        hero->SetData(0, guid);
        transaction->Append(hero);
    }
};
}

void Loom::DualClass::SetSecondaryChangedHandler(SecondaryChangedHandler handler)
{
    secondaryChangedHandler = handler;
}

std::optional<uint8> Loom::DualClass::GetSecondaryClass(Player const* player)
{
    if (!player)
        return std::nullopt;
    auto const selection = CachedSelection(*player);
    uint32 const classId = selection ? UsableSecondary(*player, *selection) : 0;
    return classId ? std::optional<uint8>(static_cast<uint8>(classId)) : std::nullopt;
}

bool Loom::DualClass::IsUsableSecondary(Player const& player, uint32 classId)
{
    return classId && IsAvailableSecondary(player, classId);
}

void Loom::DualClass::RefreshPurchasedSpells(Player* player)
{
    if (!player) return;
    std::set<uint32> spells;
    auto grants=Loom::SecondaryPurchases::LoadActiveGrants(player);
    if (grants)
        for (auto const& grant:*grants)
        {
            // Receipts always retain the authored advancement ID. Only the
            // inherited cast uses the isolated cooldown; never clone native ownership.
            if (grant.Spell == 1102136 && !player->HasSpell(1102136))
                spells.insert(9402136);
            else
                spells.insert(grant.Spell);
        }
    uint32 const preview = sConfigMgr->GetOption<uint32>("Loom.Secondary.PreviewRuneSpell", 0);
    auto secondary = GetSecondaryClass(player);
    if (preview && player->GetSession() && player->GetSession()->GetSecurity() >= SEC_GAMEMASTER &&
        secondary && *secondary == CLASS_DEATH_KNIGHT)
    {
        auto const* info = sSpellMgr->GetSpellInfo(preview);
        if (info && info->PowerType == POWER_RUNE && CanProjectSecondarySpell(*player, preview))
            spells.insert(preview);
    }
    player->SetSecondarySpellProjection(std::move(spells));
}

void Addmod_loom_dualclassScripts()
{
    AddSC_loom_secondary_board();
    AddSC_loom_hero_constellation();
    Loom::RegisterHandler(2971, [](Player* viewer, std::string const& body)
    {
        if (!body.empty()) return;
        {
            std::lock_guard lock(selectionMutex);
            auto& last = activeSelections[viewer->GetGUID().GetRawValue()].lastInspect;
            uint32 const now = getMSTime();
            if (last && now - *last < 250) return;
            last = now;
        }
        Player* target = viewer->GetSelectedPlayer();
        if (!target || !viewer->HaveAtClient(target) || !viewer->CanSeeOrDetect(target)) return;
        auto selection = CachedSelection(*target);
        if (!selection) return;
        Loom::Send(viewer, 2971, std::to_string(target->GetGUID().GetCounter()) + "\t" +
            std::to_string(target->getClass()) + "\t" + std::to_string(UsableSecondary(*target, *selection)));
    });
    Loom::RegisterHandler(SnapshotOpcode, [](Player* player, std::string const& body)
    {
        if (body.empty())
            SendSnapshot(player, CachedSelection(*player));
    });
    Loom::RegisterHandler(SelectOpcode, HandleSelection);
    AddSC_loom_pair_buff();
    new LoomDualClassPlayer();
}
