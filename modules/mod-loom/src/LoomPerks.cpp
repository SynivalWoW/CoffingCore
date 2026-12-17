#include "LoomPerkCatalog.h"
#include "LoomPerks.h"

#include "DatabaseEnv.h"
#include "Creature.h"
#include "GameObject.h"
#include "LootMgr.h"
#include "Map.h"
#include "MiscScript.h"
#include "ObjectMgr.h"
#include "Random.h"
#include "LoomCarrionRules.h"
#include "LoomComm.h"
#include "LoomFieldScholarRules.h"
#include "LoomProgression.h"
#include "Player.h"
#include "PlayerScript.h"
#include "ScriptMgr.h"

#include <charconv>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>

namespace
{
constexpr uint32 CatalogOpcode = 2953;
constexpr uint32 UpgradeOpcode = 2954;
constexpr uint32 UpgradeResultOpcode = 2955;
constexpr uint16 BoundHeartId = 2001;
constexpr uint16 FieldScholarId = 5002;
constexpr uint16 CarrionId = 5016;

std::mutex rankMutex;
std::unordered_map<uint64, uint8> boundHeartRanks;
std::unordered_map<uint64, uint8> fieldScholarRanks;
std::unordered_map<uint64, uint8> carrionRanks;

uint32 CharacterId(Player const* player)
{
    return player->GetGUID().GetCounter();
}

std::optional<uint8> ReadBoundHeartRank(Player const* player)
{
    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_SEL_LOOM_BOUND_HEART_RANK);
    stmt->SetData(0, CharacterId(player));
    PreparedQueryResult result = CharacterDatabase.Query(stmt);
    if (!result)
        return std::nullopt;

    uint64 const count = result->Fetch()[0].Get<uint64>();
    if (count > Loom::FindPerk(BoundHeartId)->maxRank)
        return std::nullopt;
    return static_cast<uint8>(count);
}

std::optional<std::unordered_map<uint16, uint8>> ReadRanks(Player const* player)
{
    std::unordered_map<uint16, uint8> ranks;
    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_SEL_LOOM_PERK_RANKS);
    stmt->SetData(0, CharacterId(player));
    PreparedQueryResult result = CharacterDatabase.Query(stmt);
    if (!result)
        return std::nullopt;

    do
    {
        Field* fields = result->Fetch();
        std::string const purpose = fields[0].Get<std::string>();
        if (purpose.empty())
            continue;
        uint64 const count = fields[1].Get<uint64>();
        for (Loom::PerkDefinition const& perk : Loom::GetPerkCatalog())
        {
            if (purpose == perk.receiptPurpose)
            {
                ranks.emplace(perk.id, static_cast<uint8>(std::min<uint64>(count, perk.maxRank)));
                break;
            }
        }
    } while (result->NextRow());
    return ranks;
}

uint8 RankOf(std::unordered_map<uint16, uint8> const& ranks, uint16 id)
{
    auto const found = ranks.find(id);
    return found == ranks.end() ? 0 : found->second;
}

void RememberBoundHeart(Player* player, uint8 rank)
{
    {
        std::lock_guard lock(rankMutex);
        boundHeartRanks[player->GetGUID().GetRawValue()] = rank;
    }
    player->UpdateMaxHealth();
}

void RememberFieldScholar(Player const* player, uint8 rank)
{
    std::lock_guard lock(rankMutex);
    fieldScholarRanks[player->GetGUID().GetRawValue()] = rank;
}

uint8 FieldScholarRank(Player const* player)
{
    std::lock_guard lock(rankMutex);
    auto const found = fieldScholarRanks.find(player->GetGUID().GetRawValue());
    return found == fieldScholarRanks.end() ? 0 : found->second;
}

bool IsFieldScholarObjective(uint8 source)
{
    return source == XPSOURCE_QUEST || source == XPSOURCE_QUEST_DF || source == XPSOURCE_EXPLORE;
}

std::optional<uint8> ReadPerkRank(Player const* player, uint16 id)
{
    std::optional<std::unordered_map<uint16, uint8>> const ranks = ReadRanks(player);
    if (!ranks)
        return std::nullopt;
    return RankOf(*ranks, id);
}

uint8 CarrionRank(Player* player)
{
    uint64 const guid = player->GetGUID().GetRawValue();
    {
        std::lock_guard lock(rankMutex);
        auto const found = carrionRanks.find(guid);
        if (found != carrionRanks.end())
            return found->second;
    }

    // A fast logout/login can race the login hook. Re-read the receipt once on
    // demand instead of silently treating the perk as unowned for the session.
    uint8 const rank = ReadPerkRank(player, CarrionId).value_or(0);
    std::lock_guard lock(rankMutex);
    carrionRanks[guid] = rank;
    return rank;
}

void RefreshPerkEffect(Player* player, uint16 id, uint8 rank)
{
    if (id == BoundHeartId)
        RememberBoundHeart(player, rank);
    else if (id == FieldScholarId)
        RememberFieldScholar(player, rank);
    else if (id == CarrionId)
    {
        std::lock_guard lock(rankMutex);
        carrionRanks[player->GetGUID().GetRawValue()] = rank;
    }
}

void SendCatalog(Player* player)
{
    std::optional<std::unordered_map<uint16, uint8>> const ranks = ReadRanks(player);
    if (!ranks)
    {
        Loom::Send(player, CatalogOpcode, "error");
        return;
    }
    Loom::WalletSnapshot const wallet = Loom::ReadWallet(player);
    uint64 const balance = wallet.mode == Loom::WalletMode::Account
        ? wallet.accountBalance : wallet.characterBalance;

    std::string payload = "2\t" + std::to_string(static_cast<uint8>(wallet.mode)) +
        "\t" + std::to_string(balance);
    for (Loom::PerkDefinition const& perk : Loom::GetPerkCatalog())
    {
        uint8 const rank = RankOf(*ranks, perk.id);
        std::optional<uint64> const cost = Loom::NextRankCost(perk, rank);
        payload += "\n" + std::to_string(perk.id) + "\t" +
            std::to_string(static_cast<uint8>(perk.category)) + "\t" +
            std::string(perk.name) + "\t" + std::string(perk.description) + "\t" +
            std::string(perk.icon) + "\t" + std::to_string(rank) + "\t" +
            std::to_string(perk.maxRank) + "\t" + std::to_string(cost.value_or(0)) + "\t" +
            (perk.purchasable ? "1" : "0") + "\t" + std::string(perk.capstoneName) + "\t" +
            std::string(perk.capstoneDescription);
    }
    Loom::Send(player, CatalogOpcode, payload);
}

void SendResult(Player* player, std::string_view result)
{
    Loom::Send(player, UpgradeResultOpcode, std::string(result));
    SendCatalog(player);
}

void HandleUpgrade(Player* player, std::string const& body)
{
    std::size_t const separator = body.find('\t');
    if (separator == std::string::npos || separator == 0 || body.find('\t', separator + 1) != std::string::npos)
        return;

    uint16 id = 0;
    std::string_view const token(body.data(), separator);
    auto const parsed = std::from_chars(token.data(), token.data() + token.size(), id);
    if (parsed.ec != std::errc{} || parsed.ptr != token.data() + token.size())
        return;

    Loom::PerkDefinition const* perk = Loom::FindPerk(id);
    if (!perk || !perk->purchasable)
    {
        SendResult(player, "unavailable");
        return;
    }

    std::string const operationId = body.substr(separator + 1);
    if (Loom::HasDebitReceipt(player, operationId, std::string(perk->receiptPurpose)))
    {
        if (std::optional<uint8> const rank = ReadPerkRank(player, id))
        {
            RefreshPerkEffect(player, id, *rank);
            SendResult(player, "ok");
        }
        else
            SendResult(player, "pending");
        return;
    }

    std::optional<uint8> const rank = ReadPerkRank(player, id);
    if (!rank)
    {
        SendResult(player, "error");
        return;
    }
    std::optional<uint64> const cost = Loom::NextRankCost(*perk, *rank);
    if (!cost)
    {
        SendResult(player, "capped");
        return;
    }

    Loom::DebitResult const result = Loom::TryDebit(player, *cost, operationId,
        std::string(perk->receiptPurpose));
    if (result == Loom::DebitResult::Spent || result == Loom::DebitResult::AlreadyApplied)
    {
        if (std::optional<uint8> const updated = ReadPerkRank(player, id))
        {
            RefreshPerkEffect(player, id, *updated);
            SendResult(player, "ok");
        }
        else
            SendResult(player, "pending");
    }
    else if (result == Loom::DebitResult::InsufficientFunds)
        SendResult(player, "funds");
    else
        SendResult(player, "error");
}

class LoomCarrionLoot final : public MiscScript
{
public:
    LoomCarrionLoot() : MiscScript("loom_carrion_loot", {MISCHOOK_ON_AFTER_LOOT_TEMPLATE_PROCESS}) { }

    void OnAfterLootTemplateProcess(Loot* loot, LootTemplate const*, LootStore const& store,
        Player* owner, bool personal, bool, uint16) override
    {
        bool const creatureStore = &store == &LootTemplates_Creature;
        bool const skinningStore = &store == &LootTemplates_Skinning;
        bool const gameObjectStore = &store == &LootTemplates_Gameobject;
        // Skinning fills its loot with personal=true; that is not the same as
        // personal loot and must still receive Carrion's extra leather.
        if (!owner || !loot || (personal && !skinningStore) || owner->GetGroup() ||
            (!creatureStore && !skinningStore && !gameObjectStore))
            return;

        uint8 const rank = CarrionRank(owner);
        if (!rank)
            return;

        Creature* creatureSource = nullptr;
        if (creatureStore || skinningStore)
        {
            creatureSource = owner->GetMap()->GetCreature(loot->sourceWorldObjectGUID);
            if (!creatureSource || &creatureSource->loot != loot)
                return;
            if (creatureStore &&
                (creatureSource->GetLootRecipientGUID() != owner->GetGUID() ||
                 creatureSource->GetLootRecipientGroupGUID() ||
                 creatureSource->IsSharedQuestTarget()))
                return;
        }
        else
        {
            GameObject* gameObjectSource = owner->GetMap()->GetGameObject(loot->sourceWorldObjectGUID);
            if (!gameObjectSource || &gameObjectSource->loot != loot)
                return;
        }

        auto const* questItems = creatureSource
            ? sObjectMgr->GetCreatureQuestItemList(creatureSource->GetEntry()) : nullptr;
        for (LootItem& item : loot->items)
        {
            if (!item.count || item.is_looted || item.is_blocked || item.freeforall || item.needs_quest
                || item.follow_loot_rules || !item.conditions.empty() || !item.rollWinnerGUID.IsEmpty()
                || (questItems && std::find(questItems->begin(), questItems->end(), item.itemid) != questItems->end()))
                continue;
            auto const* proto = sObjectMgr->GetItemTemplate(item.itemid);
            if (!proto || proto->Stackable <= 1 || proto->MaxCount > 0 || proto->ItemLimitCategory
                || proto->StartQuest || proto->Bonding == BIND_QUEST_ITEM || proto->Class == ITEM_CLASS_QUEST
                || (proto->Flags & ITEM_FLAG_UNIQUE_EQUIPPABLE))
                continue;
            item.count = Loom::CarrionCount(item.count, rank, proto->GetMaxStackSize(),
                (unsigned(item.count) * rank) % 10 ? urand(0, 9) : 0);
        }
    }
};

class LoomPerkPlayer final : public PlayerScript
{
public:
    LoomPerkPlayer() : PlayerScript("loom_perk_player",
        {PLAYERHOOK_ON_LOGIN, PLAYERHOOK_ON_LOGOUT, PLAYERHOOK_ON_AFTER_UPDATE_MAX_HEALTH,
         PLAYERHOOK_ON_BEFORE_AWARD_OBJECTIVE_EXP, PLAYERHOOK_ON_CAPPED_OBJECTIVE_EXP}) { }

    void OnPlayerLogin(Player* player) override
    {
        if (std::optional<uint8> const rank = ReadBoundHeartRank(player))
            RememberBoundHeart(player, *rank);
        if (auto const ranks = ReadRanks(player))
        {
            RememberFieldScholar(player, RankOf(*ranks, FieldScholarId));
            RefreshPerkEffect(player, CarrionId, RankOf(*ranks, CarrionId));
        }
    }

    void OnPlayerLogout(Player* player) override
    {
        std::lock_guard lock(rankMutex);
        boundHeartRanks.erase(player->GetGUID().GetRawValue());
        fieldScholarRanks.erase(player->GetGUID().GetRawValue());
        carrionRanks.erase(player->GetGUID().GetRawValue());
    }

    void OnPlayerAfterUpdateMaxHealth(Player* player, float& value) override
    {
        std::lock_guard lock(rankMutex);
        auto const found = boundHeartRanks.find(player->GetGUID().GetRawValue());
        if (found != boundHeartRanks.end() && found->second)
            value = Loom::BoundHeartMaxHealth(value, found->second);
    }

    void OnPlayerBeforeAwardObjectiveXP(Player* player, uint32& amount, uint8 source) override
    {
        if (IsFieldScholarObjective(source))
            amount = Loom::FieldScholarObjectiveXP(amount, FieldScholarRank(player));
    }

    void OnPlayerCappedObjectiveXP(Player* player, uint32 amount, uint8 source) override
    {
        if (IsFieldScholarObjective(source))
            Loom::CreditAward(player, Loom::FieldScholarCappedCredit(amount, FieldScholarRank(player)));
    }
};
}

std::optional<uint8> Loom::GetPurchasedPerkRank(Player const* player, uint16 perkId)
{
    if (!FindPerk(perkId))
        return std::nullopt;
    return ReadPerkRank(player, perkId);
}

void AddSC_loom_perks()
{
    Loom::RegisterHandler(CatalogOpcode, [](Player* player, std::string const& body)
    {
        if (body.empty())
            SendCatalog(player);
    });
    Loom::RegisterHandler(UpgradeOpcode, HandleUpgrade);
    new LoomPerkPlayer();
    new LoomCarrionLoot();
}
