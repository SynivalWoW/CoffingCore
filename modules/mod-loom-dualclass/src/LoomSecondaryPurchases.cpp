#include "LoomSecondaryPurchases.h"
#include "LoomConstellation.h"
#include "LoomSecondaryPurchaseSQL.h"
#include "LoomSecondaryPurchaseContext.h"
#include "LoomSecondaryOwnership.h"
#include "LoomComm.h"
#include "LoomProgression.h"
#include "LoomDualClass.h"
#include "DatabaseEnv.h"
#include "Map.h"
#include "Player.h"
#include "QueryResult.h"

namespace Loom::SecondaryPurchases
{
std::optional<Ledger> LoadLedger(Player const* player, U32 secondary)
{
    if (!player || !secondary || secondary > 32) return {};
    // The left join returns one sentinel for an empty ledger. A failed query,
    // missing parent or changed secondary must not be interpreted as zero spend.
    auto rows = CharacterDatabase.Query(
        "SELECT p.sequence_id,p.build_id,p.source_class,p.entry_id,p.rank_no,p.spell_id,"
        "p.tab_id,p.choice_group,p.tp_cost,p.ae_cost,p.te_cost FROM loom_dual_class d "
        "LEFT JOIN loom_secondary_purchase p ON p.guid=d.guid AND p.secondary_class=d.secondary_class "
        "WHERE d.guid={} AND d.primary_class={} AND d.secondary_class={} ORDER BY p.sequence_id",
        player->GetGUID().GetCounter(), U32(player->getClass()), secondary);
    if (!rows || !rows->GetRowCount()) return {};
    Ledger result;
    do
    {
        auto f = rows->Fetch();
        if (f[0].IsNull()) break;
        if (f[0].Get<U32>() != result.size() + 1) return {};
        result.push_back({f[1].Get<U32>(), f[2].Get<uint8>(), f[3].Get<U32>(), f[4].Get<uint8>(),
            f[5].Get<U32>(), f[6].Get<U32>(), f[7].Get<U32>(),
            {f[8].Get<U32>(), f[9].Get<U32>(), f[10].Get<U32>()}});
    } while (rows->NextRow());
    return result;
}

bool IsBoardLocked(Player const& player)
{
    // Runes are a cooldown pair, not a pooled primary: the rune bridge cannot
    // express a converted cost for a rune-powered main, so the board, the
    // catalog preview and the purchase endpoint must agree on the refusal.
    return player.getPowerType() == POWER_RUNE;
}

std::optional<std::vector<Grant>> LoadActiveGrants(Player const* player)
{
    if (!player) return {};
    // An absent pairing is not a database error. The caller can clear the overlay.
    if (!DualClass::GetSecondaryClass(player)) return std::vector<Grant>{};
    auto ctx = DualClass::GetPurchaseContext(player);
    if (!ctx) return {};
    auto rows = LoadLedger(player, ctx->Secondary);
    if (!rows) return {};
    std::map<std::pair<U32,U32>,Grant> highest;
    Ledger accepted;
    auto const& catalog = SecondaryCatalog::GetCatalog();
    for (Allocation const& row : *rows)
    {
        if (row.Build && row.Build != ctx->Spec) continue;
        if (!DualClass::IsActiveOwner(player->getClass(), ctx->Secondary, row.Source)) continue;
        if (ctx->Secondary == SecondaryCatalog::HeroClass && !row.Build &&
            Constellation::IsManifestGrant(row.Source, row.Entry, row.Rank, row.Spell) &&
            DualClass::CanProjectSecondarySpell(*player, row.Spell))
        {
            accepted.push_back(row);
            highest[{row.Source,row.Entry}] = {row.Source,row.Entry,row.Rank,row.Spell};
            continue;
        }
        Request r{ctx->DualRevision,ctx->SpecRevision,ctx->Secondary,row.Source,row.Entry,row.Rank,{}};
        auto decision = Check(catalog, *ctx, r, accepted, IsReviewedRank);
        if (decision.Status != "ok" || decision.Spell != row.Spell || decision.Build != row.Build ||
            decision.Tab != row.Tab || decision.Group != row.Group ||
            decision.Cost.TP != row.Cost.TP || decision.Cost.AE != row.Cost.AE || decision.Cost.TE != row.Cost.TE ||
            !DualClass::CanProjectSecondarySpell(*player, row.Spell)) continue;
        accepted.push_back(row);
        highest[{row.Source,row.Entry}] = {row.Source,row.Entry,row.Rank,row.Spell};
    }
    std::vector<Grant> grants;
    for (auto const& item : highest) grants.push_back(item.second);
    return grants;
}

namespace
{
std::string_view Buy(Player* player, Request const& request)
{
    // Hero-primary rows are grandfathered. They cannot buy through either the
    // old secondary catalog or the shared Hero constellation.
    if (player->getClass() == SecondaryCatalog::HeroClass)
        return "locked";
    if (request.Secondary == SecondaryCatalog::HeroClass)
        return Constellation::Buy(player, request);
    if (!DualClass::ReserveSecondaryPurchase(*player)) return "throttled";
    auto map = player->FindMap();
    if (!player->IsInWorld() || !player->IsAlive() || player->IsInCombat() || player->IsInFlight() ||
        player->IsBeingTeleported() || player->InBattleground() || player->GetVehicle() ||
        player->duel || !map || map->Instanceable() || player->GetLevel() < 10) return "blocked";
    auto ctx = DualClass::GetPurchaseContext(player);
    if (!ctx || ctx->Secondary != request.Secondary || ctx->DualRevision != request.DualRevision ||
        ctx->SpecRevision != request.SpecRevision) return "stale";
    auto const guid = player->GetGUID().GetCounter();
    // Bind the wallet operation to its purchase receipt. A replayed operation
    // id from another entry, rank or class is refused instead of granting a
    // rank against an old debit.
    auto prior = CharacterDatabase.Query(
        "SELECT secondary_class,entry_id,rank_no,spell_id FROM loom_secondary_purchase "
        "WHERE operation_id={} AND guid={}", request.Operation, guid);
    if (prior && prior->GetRowCount())
    {
        auto f = prior->Fetch();
        return f[0].Get<uint8>() == ctx->Secondary && f[1].Get<U32>() == request.Entry &&
            f[2].Get<uint8>() == request.Rank ? "ok" : "stale";
    }
    // The board marks every unowned rune-cost node locked; enforce the same
    // rule here so a stale or hand-built 2975 request cannot buy one.
    if (IsBoardLocked(*player)) return "locked";
    auto rows = LoadLedger(player, ctx->Secondary);
    if (!rows || rows->size() >= UINT32_MAX) return "unavailable";
    auto const& catalog = SecondaryCatalog::GetCatalog();
    auto const decision = Check(catalog, *ctx, request, *rows,
        [&](U32 owner, U32 entry, U32 rank, U32 spell) {
            return IsReviewedRank(owner, entry, rank, spell) && DualClass::CanProjectSecondarySpell(*player, spell);
        });
    if (decision.Status != "ok") return decision.Status;
    auto const rank = catalog.FindRank(request.Source, request.Entry, request.Rank);
    if (!rank) return "locked";
    // Charge first so InsufficientFunds is a clean refusal. The operation id
    // makes a retry after a failed rank insert classify as AlreadyApplied
    // instead of taking a second payment; Check returns owned if the insert
    // actually committed before the reply was lost.
    Loom::DebitResult const debit = Loom::TryDebit(player, ThreadCost(*rank.Node),
        request.Operation, "secondary.purchase");
    if (debit == Loom::DebitResult::InsufficientFunds) return "funds";
    if (debit == Loom::DebitResult::Conflict) return "stale";
    if (debit != Loom::DebitResult::Spent && debit != Loom::DebitResult::AlreadyApplied)
        return "unavailable";
    auto const seq = U32(rows->size() + 1);
    CharacterDatabase.DirectExecute(AppendRank, seq, decision.Build, request.Source, request.Entry, request.Rank,
        decision.Spell, decision.Tab, decision.Group, decision.Cost.TP, decision.Cost.AE, decision.Cost.TE,
        request.Operation, guid, U32(player->getClass()), ctx->Secondary, ctx->DualRevision, ctx->Spec,
        ctx->SpecRevision);
    // DirectExecute has no affected-row return; inspect the exact immutable
    // receipt rather than reporting an optimistic success on a lost race.
    auto receipt = CharacterDatabase.Query(
        "SELECT build_id,source_class,entry_id,rank_no,spell_id FROM loom_secondary_purchase "
        "WHERE guid={} AND secondary_class={} AND sequence_id={}", guid, ctx->Secondary, seq);
    if (!receipt || !receipt->GetRowCount()) return "unavailable";
    auto f = receipt->Fetch();
    if (f[0].Get<U32>() != decision.Build || f[1].Get<uint8>() != request.Source ||
        f[2].Get<U32>() != request.Entry || f[3].Get<uint8>() != request.Rank ||
        f[4].Get<U32>() != decision.Spell) return "stale";
    return "ok";
}
}
}

void AddSC_loom_secondary_purchases()
{
    using namespace Loom::SecondaryPurchases;
    Loom::RegisterHandler(2975, [](Player* player, std::string const& body)
    {
        auto request = Parse(body);
        if (!request) return;
        auto status = Buy(player, *request);
        if (status == "ok" || status == "owned")
            Loom::DualClass::RefreshPurchasedSpells(player);
        Loom::Send(player, 2975, body + "\t" + std::string(status));
    });
}
