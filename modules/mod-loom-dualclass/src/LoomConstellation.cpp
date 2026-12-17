#include "LoomConstellation.h"
#include "LoomConstellationPolicy.h"
#include "LoomConstellationWire.h"
#include "LoomDualClass.h"
#include "LoomComm.h"
#include "LoomProgression.h"
#include "LoomSecondaryCatalog.h"
#include "LoomSecondaryPurchaseContext.h"
#include "LoomSecondaryPurchaseSQL.h"
#include "LoomSecondaryPurchases.h"
#include "DatabaseEnv.h"
#include "Map.h"
#include "Player.h"
#include "QueryResult.h"
#include "StringFormat.h"
#include "Timer.h"

#include <array>
#include <charconv>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_map>

namespace
{
using namespace Loom;
using namespace Loom::Constellation;

constexpr uint32 StateOpcode = 2978;
constexpr uint32 MinSnapshotIntervalMs = 150;

std::mutex stateMutex;
std::unordered_map<uint64, uint32> lastSnapshot;

bool CanChange(Player const& player)
{
    Map const* map = player.FindMap();
    return player.IsInWorld() && player.IsAlive() && !player.IsInCombat() && !player.IsInFlight() &&
        !player.IsBeingTeleported() && !player.InBattleground() && !player.GetVehicle() && !player.duel &&
        map && !map->Instanceable() && player.GetLevel() >= 10;
}

struct Request
{
    U32 Revision{};
    U32 Nonce{};
    U32 Hash{};
};

std::optional<Request> ParseRequest(std::string_view body)
{
    if (body.empty())
        return std::nullopt;
    std::array<U32, 3> fields{};
    for (U32& field : fields)
    {
        auto end = body.find('\t');
        auto token = body.substr(0, end);
        if (token.empty())
            return std::nullopt;
        auto [ptr, ec] = std::from_chars(token.data(), token.data() + token.size(), field);
        if (ec != std::errc{} || ptr != token.data() + token.size())
            return std::nullopt;
        if (end == body.npos)
            body = {};
        else
            body.remove_prefix(end + 1);
    }
    if (!fields[0] || !fields[1] || !fields[2] || !body.empty())
        return std::nullopt;
    return Request{fields[0], fields[1], fields[2]};
}

std::string_view Error(char const* status, U32 nonce)
{
    static thread_local std::string reply;
    reply = std::string(status) + "\t" + std::to_string(nonce);
    return reply;
}

bool ReserveSnapshot(Player const& player)
{
    uint32 const now = getMSTime();
    std::lock_guard lock(stateMutex);
    if (lastSnapshot.size() > 20000)
        lastSnapshot.clear();
    auto& last = lastSnapshot[player.GetGUID().GetRawValue()];
    if (last && now - last < MinSnapshotIntervalMs)
        return false;
    last = now;
    return true;
}

void SendState(Player* player, Request const& request)
{
    if (!ReserveSnapshot(*player))
    {
        Loom::Send(player, StateOpcode, std::string(Error("busy", request.Nonce)));
        return;
    }
    auto context = DualClass::GetPurchaseContext(player);
    if (!context || context->Secondary != SecondaryCatalog::HeroClass ||
        player->getClass() == SecondaryCatalog::HeroClass || context->DualRevision != request.Revision)
    {
        Loom::Send(player, StateOpcode, std::string(Error("stale", request.Nonce)));
        return;
    }
    if (request.Hash != CatalogHash)
    {
        Loom::Send(player, StateOpcode, std::string(Error("stale", request.Nonce)));
        return;
    }
    auto ledger = SecondaryPurchases::LoadLedger(player, SecondaryCatalog::HeroClass);
    if (!ledger)
    {
        Loom::Send(player, StateOpcode, std::string(Error("unavailable", request.Nonce)));
        return;
    }
    std::optional<Loom::WalletTotals> const hero = Loom::ReadHeroTotals(player);
    if (!hero)
    {
        Loom::Send(player, StateOpcode, std::string(Error("unavailable", request.Nonce)));
        return;
    }
    U32 const heroLevel = HeroLevel(hero->earnedXp);
    std::uint64_t const threads = Loom::AvailableFromTotals(hero->earnedXp, hero->spentXp);
    bool const canChange = CanChange(*player);

    ConstellationWire::State state;
    state.CatalogHash = CatalogHash;
    state.Revision = context->DualRevision;
    state.HeroLevel = heroLevel;
    state.Xp = hero->earnedXp;
    state.Threads = threads;
    state.Rows.reserve(NodeCount);
    for (Node const& node : Nodes)
    {
        bool const owned = HasNode(*ledger, node.Source, node.Entry, node.Rank, node.Spell);
        // The manifest pins the exact catalog rank and spell. Runtime
        // projection still validates level, power type and spell identity.
        bool const projectable = DualClass::CanProjectSecondarySpell(*player, node.Spell);
        ConstellationWire::Row row;
        row.NodeId = node.Id;
        row.Rank = owned ? 1 : 0;
        row.State = std::string(NodeState(node, *ledger, heroLevel, threads, projectable, canChange));
        row.Cost = node.Cost;
        state.Rows.push_back(std::move(row));
    }
    if (!ConstellationWire::Fits(state, request.Nonce))
    {
        Loom::Send(player, StateOpcode, std::string(Error("unavailable", request.Nonce)));
        return;
    }
    Loom::Send(player, StateOpcode, ConstellationWire::Encode(state, request.Nonce));
}
}

std::string_view Loom::Constellation::Buy(Player* player, SecondaryPurchases::Request const& request)
{
    if (!DualClass::ReserveSecondaryPurchase(*player))
        return "throttled";
    if (!CanChange(*player))
        return "blocked";
    auto context = DualClass::GetPurchaseContext(player);
    if (player->getClass() == SecondaryCatalog::HeroClass)
        return "stale"; // Hero-primary rows are grandfathered and excluded.
    if (!context || context->Secondary != SecondaryCatalog::HeroClass ||
        context->Secondary != request.Secondary || context->DualRevision != request.DualRevision ||
        request.SpecRevision != 0)
        return "stale";
    Node const* node = FindByTuple(request.Source, request.Entry, request.Rank);
    if (!node || !DualClass::CanProjectSecondarySpell(*player, node->Spell))
        return "locked";

    auto const guid = player->GetGUID().GetCounter();
    auto prior = CharacterDatabase.Query(
        "SELECT secondary_class,source_class,entry_id,rank_no,spell_id FROM loom_secondary_purchase "
        "WHERE operation_id={} AND guid={}", request.Operation, guid);
    if (prior && prior->GetRowCount())
    {
        auto f = prior->Fetch();
        return f[0].Get<uint8>() == SecondaryCatalog::HeroClass &&
            f[1].Get<uint8>() == request.Source && f[2].Get<U32>() == request.Entry &&
            f[3].Get<uint8>() == request.Rank && f[4].Get<U32>() == node->Spell ? "ok" : "stale";
    }

    auto ledger = SecondaryPurchases::LoadLedger(player, SecondaryCatalog::HeroClass);
    if (!ledger || ledger->size() >= UINT32_MAX)
        return "unavailable";
    if (HasNode(*ledger, node->Source, node->Entry, node->Rank, node->Spell))
        return "owned";
    // A legacy rank-key row with another spell would make the insert a no-op
    // after the debit, so refuse it before charging.
    if (HasRankConflict(*ledger, node->Source, node->Entry, node->Rank, node->Spell))
        return "locked";
    if (node->Parent)
    {
        Node const* parent = Find(node->Parent);
        if (!parent || !HasNode(*ledger, parent->Source, parent->Entry, parent->Rank, parent->Spell))
            return "requirements";
    }
    std::optional<Loom::WalletTotals> const hero = Loom::ReadHeroTotals(player);
    if (!hero)
        return "unavailable";
    U32 const heroLevel = HeroLevel(hero->earnedXp);
    if (heroLevel < node->RequiredLevel)
        return "level";
    U32 const sequence = U32(ledger->size() + 1);
    std::string const operation = "'" + request.Operation + "'";
    std::string const purpose = "'" + std::string(SecondaryPurchases::HeroPurchasePurpose) + "'";
    std::string const purchaseSql = Acore::StringFormat(std::string(SecondaryPurchases::AppendHeroRank),
        sequence, 0, request.Source, request.Entry, request.Rank, node->Spell, 0, 0, 0, 0, 0, operation,
        guid, U32(player->getClass()), U32(SecondaryCatalog::HeroClass), context->DualRevision,
        request.Operation, guid, purpose);
    // The rank insert shares the debit transaction and requires its receipt.
    // A duplicate key or failed insert rolls the debit back.
    Loom::DebitResult const debit = Loom::TryDebitHero(player, node->Cost, request.Operation,
        std::string(SecondaryPurchases::HeroPurchasePurpose), purchaseSql);
    if (debit == Loom::DebitResult::InsufficientFunds)
        return "funds";
    if (debit == Loom::DebitResult::Conflict)
        return "stale";
    if (debit != Loom::DebitResult::Spent && debit != Loom::DebitResult::AlreadyApplied)
        return "unavailable";

    auto receipt = CharacterDatabase.Query(
        "SELECT build_id,source_class,entry_id,rank_no,spell_id FROM loom_secondary_purchase "
        "WHERE guid={} AND secondary_class={} AND sequence_id={}", guid,
        U32(SecondaryCatalog::HeroClass), sequence);
    if (!receipt || !receipt->GetRowCount())
        return "unavailable";
    auto f = receipt->Fetch();
    if (f[0].Get<U32>() != 0 || f[1].Get<uint8>() != request.Source ||
        f[2].Get<U32>() != request.Entry || f[3].Get<uint8>() != request.Rank ||
        f[4].Get<U32>() != node->Spell)
        return "stale";
    return "ok";
}

bool Loom::Constellation::IsManifestGrant(U32 source, U32 entry, U32 rank, U32 spell)
{
    return IsManifestRank(source, entry, rank, spell);
}

void AddSC_loom_hero_constellation()
{
    Loom::RegisterHandler(2978, [](Player* player, std::string const& body)
    {
        if (auto request = ParseRequest(body))
            SendState(player, *request);
        else
            Loom::Send(player, 2978, "malformed\t0");
    });
}
