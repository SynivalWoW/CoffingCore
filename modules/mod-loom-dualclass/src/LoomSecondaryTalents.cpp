#include "LoomSecondaryTalents.h"
#include "LoomSecondaryTalentPolicy.h"
#include "LoomSecondaryCatalog.h"
#include "LoomSecondaryPurchaseContext.h"
#include "LoomSecondaryPurchases.h"
#include "LoomDualClass.h"
#include "LoomPairBuff.h"
#include "LoomComm.h"
#include "LoomProgression.h"
#include "AreaDefines.h"
#include "AscensionCoATalentData.h"
#include "ClientDBC.h"
#include "DatabaseEnv.h"
#include "DBCStores.h"
#include "Map.h"
#include "Player.h"
#include "PlayerScript.h"
#include "QueryResult.h"
#include "Timer.h"
#include "World.h"

#include <map>
#include <mutex>
#include <set>
#include <unordered_map>

namespace
{
using namespace Loom::SecondaryTalents;
constexpr uint32 Snapshot = 2972, Select = 2973;
using Catalog = std::map<uint32, std::map<uint32, std::string>>;

Catalog const& Specs()
{
    // First call after data directories and the world have been initialized.
    static Catalog const catalog = []
    {
        Catalog rows;
        ClientDBC classes, specs;
        if (!classes.Load(GetClientDBCPath("ChrClasses.dbc"), 56) ||
            !specs.Load(GetClientDBCPath("ChrSpecs.dbc"), 30))
            return rows;
        std::map<std::string_view, uint32> owners;
        std::set<uint32> classIds, specIds;
        for (uint32 i = 0; i < classes.GetRecordCount(); ++i)
        {
            auto r = classes.GetRecord(i);
            auto token = r.GetString(55);
            uint32 const id = r.GetUInt32(0);
            if (!id || id > 32 || token.empty() || !classIds.insert(id).second ||
                !owners.emplace(token, id).second)
                return Catalog{};
        }
        for (uint32 i = 0; i < specs.GetRecordCount(); ++i)
        {
            auto r = specs.GetRecord(i);
            auto owner = owners.find(r.GetString(1));
            std::string label(r.GetString(29));
            if (owner == owners.end() || !r.GetUInt32(0) || label.empty() ||
                !specIds.insert(r.GetUInt32(0)).second)
                return Catalog{};
            for (char& c : label)
                if (c == '\t' || c == '\r' || c == '\n') c = ' ';
            if (!rows[owner->second].emplace(r.GetUInt32(0), std::move(label)).second)
                return Catalog{};
        }
        return rows;
    }();
    return catalog;
}

struct Runtime
{
    std::optional<State> state;
    std::optional<uint32> readTime, writeTime;
    std::optional<uint32> pageTime;
};
std::mutex cacheMutex;
std::unordered_map<uint64, Runtime> sessions;

Loom::DualClass::SecondaryTalentSpecChangedHandler secondaryTalentSpecChanged = nullptr;

bool Reserve(Player const& player, bool write)
{
    std::lock_guard lock(cacheMutex);
    auto& runtime = sessions[player.GetGUID().GetRawValue()];
    auto& last = write ? runtime.writeTime : runtime.readTime;
    uint32 now = getMSTime();
    if (last && now - *last < (write ? 1000u : 500u)) return false;
    last = now;
    return true;
}

std::optional<State> Load(Player const& player)
{
    auto secondary = Loom::DualClass::GetSecondaryClass(&player);
    if (!secondary) return State{};
    auto result = CharacterDatabase.Query(
        "SELECT d.revision,COALESCE(s.revision,0),COALESCE(s.spec_id,0) FROM loom_dual_class d "
        "LEFT JOIN loom_secondary_talent_spec s ON s.guid=d.guid AND s.secondary_class=d.secondary_class "
        "WHERE d.guid={} AND d.primary_class={} AND d.secondary_class={}",
        player.GetGUID().GetCounter(), uint32(player.getClass()), uint32(*secondary));
    if (!result) return {};
    auto f = result->Fetch();
    return State{*secondary, f[0].Get<uint32>(), f[1].Get<uint32>(), f[2].Get<uint32>()};
}

std::optional<State> Refresh(Player const& player)
{
    auto s = Load(player);
    std::lock_guard lock(cacheMutex);
    sessions[player.GetGUID().GetRawValue()].state = s;
    return s;
}

bool Budget(Player const& player, uint32 cls, uint32& tp, uint32& ae, uint32& te)
{
    if (cls >= 1 && cls <= 11)
    {
        // Wildcard-mode rows for Hero; unflagged class rows for ordinary secondaries.
        // Values are cumulative entitlements, never credits to the primary wallet.
        static auto const budgets = []
        {
            std::map<uint32, HeroBudgetTable> table;
            ClientDBC dbc;
            if (dbc.Load(GetClientDBCPath("CharacterAdvancementEssence.dbc"), 9))
                for (uint32 i = 0; i < dbc.GetRecordCount(); ++i)
                {
                    auto r = dbc.GetRecord(i);
                    uint32 const owner = r.GetUInt32(2);
                    if (IsSecondaryEssenceRow(owner, r.GetUInt32(3), r.GetUInt32(4), r.GetUInt32(5), r.GetUInt32(6)))
                        table[owner].Add(r.GetUInt32(1), r.GetUInt32(7), r.GetUInt32(8));
                }
            return table;
        }();
        auto owner = budgets.find(cls);
        if (owner == budgets.end()) return false;
        auto budget = owner->second.At(player.GetLevel());
        if (!budget) return false;
        ae = budget->ability;
        te = budget->talent;
        tp = NativePoints(cls, player.GetLevel(), player.GetMapId() == MAP_EBON_HOLD, sWorld->getRate(RATE_TALENT));
        return true;
    }
    if (cls >= 12)
        return AscensionCompatData::GetCoATalentBudget(uint8(cls), player.GetLevel(), ae, te);
    return false;
}

void SendTalentSnapshot(Player* player, std::optional<State> const& s)
{
    uint32 tp = 0, ae = 0, te = 0;
    if (!s || (s->secondary && Specs().empty()))
    {
        Loom::Send(player, Snapshot, "error");
        return;
    }
    if (s->secondary)
    {
        uint32 budgetTp = 0, budgetAe = 0, budgetTe = 0;
        if (Budget(*player, s->secondary, budgetTp, budgetAe, budgetTe))
        {
            tp = budgetTp;
            ae = budgetAe;
            te = budgetTe;
        }
    }
    auto found = Specs().find(s->secondary);
    uint32 const active = found != Specs().end() && found->second.count(s->spec) ? s->spec : 0;
    std::string body = "1";
    for (uint32 field : {s->secondary, s->dual, s->revision, active, tp, ae, te})
        body += "\t" + std::to_string(field);
    if (found != Specs().end() && s->secondary != 10)
        for (auto const& [id, name] : found->second)
            body += "\n" + std::to_string(id) + "\t" + name;
    Loom::Send(player, Snapshot, body);
}

bool CanChange(Player const& p)
{
    auto map = p.FindMap();
    return p.IsInWorld() && p.IsAlive() && !p.IsInCombat() && !p.IsInFlight() &&
        !p.IsBeingTeleported() && !p.InBattleground() && !p.GetVehicle() && !p.duel && map && !map->Instanceable();
}

void Choose(Player* p, std::string const& body)
{
    auto r = Parse(body);
    if (!r) { Loom::Send(p, Select, "malformed"); return; }
    if (!Reserve(*p, true)) { Loom::Send(p, Select, "throttled"); return; }
    auto s = Refresh(*p);
    uint32 tp = 0, ae = 0, te = 0;
    auto owner = Specs().find(r->secondary);
    std::string_view status = !s ? "unavailable" : Check(*s, *r, CanChange(*p),
        r->secondary != 10 && owner != Specs().end() && owner->second.count(r->spec) &&
        p->GetLevel() >= 10 && Budget(*p, r->secondary, tp, ae, te));
    if (status == "ok")
    {
        // Both generations are checked by the write itself. No client text enters SQL.
        auto guid = p->GetGUID().GetCounter();
        uint32 primary = p->getClass();
        if (!r->revision)
            CharacterDatabase.DirectExecute(
                "INSERT IGNORE INTO loom_secondary_talent_spec (guid,secondary_class,spec_id,revision) "
                "SELECT guid,secondary_class,{},1 FROM loom_dual_class WHERE guid={} AND primary_class={} "
                "AND secondary_class={} AND revision={}", r->spec, guid, primary, r->secondary, r->dual);
        else
            CharacterDatabase.DirectExecute(
                "UPDATE loom_secondary_talent_spec s JOIN loom_dual_class d ON s.guid=d.guid "
                "AND s.secondary_class=d.secondary_class SET s.spec_id={},s.revision=s.revision+1 "
                "WHERE d.guid={} AND d.primary_class={} AND d.secondary_class={} AND d.revision={} AND s.revision={}",
                r->spec, guid, primary, r->secondary, r->dual, r->revision);
        s = Refresh(*p);
        status = !s || (s->dual == r->dual && s->revision == r->revision) ? "unavailable" :
            s->secondary == r->secondary && s->dual == r->dual && s->revision == r->revision + 1 &&
            s->spec == r->spec ? "ok" : "stale";
    }
    if (status == "ok" || status == "stale") Loom::DualClass::RefreshPurchasedSpells(p);
    if (status == "ok")
    {
        Loom::PairBuff::Refresh(p, true);
        if (secondaryTalentSpecChanged)
            secondaryTalentSpecChanged(p);
    }
    Loom::Send(p, Select, std::string(status));
    SendTalentSnapshot(p, s);
}

void SendCatalogPage(Player* p, std::string_view request)
{
    // revision, secondary, source class, talent(1)/spell(0), zero-based page,
    // nonce, an optional ChrSpecs filter (0 keeps every specialization), and the
    // selected Loom Threads wallet balance.
    std::array<uint32, 7> fields{};
    size_t parsed = 0;
    while (!request.empty() && parsed < fields.size())
    {
        auto end = request.find('\t');
        auto token = request.substr(0, end);
        if (token.empty()) return;
        auto [ptr, ec] = std::from_chars(token.data(), token.data()+token.size(), fields[parsed]);
        if (ec != std::errc{} || ptr != token.data()+token.size()) return;
        ++parsed;
        if (end == request.npos) break;
        request.remove_prefix(end+1);
    }
    if (parsed < 6) return;
    auto [revision, secondary, source, kind, page, nonce, spec] = fields;
    if (!revision || !secondary || !Loom::SecondaryCatalog::IsSourceClass(source) ||
        (source != secondary && secondary != CLASS_HERO) || kind > 1 || page > 1024 || spec > 1000) return;
    {
        std::lock_guard lock(cacheMutex);
        auto i = sessions.find(p->GetGUID().GetRawValue());
        if (i == sessions.end() || !i->second.state || i->second.state->dual != revision ||
            i->second.state->secondary != secondary) return;
        auto& last = i->second.pageTime;
        auto now = getMSTime();
        if (last && now - *last < 150) { Loom::Send(p, 2974, "busy\t"+std::to_string(nonce)); return; }
        last = now;
    }
    namespace Purch = Loom::SecondaryPurchases;
    auto ctx = Loom::DualClass::GetPurchaseContext(p);
    auto rows = Purch::LoadLedger(p, secondary);
    if (!rows || !ctx || ctx->DualRevision != revision || ctx->Secondary != secondary)
    { Loom::Send(p, 2974, "unavailable\t"+std::to_string(nonce)); return; }
    auto const& catalog = Loom::SecondaryCatalog::GetCatalog();
    auto const& entries = catalog.Entries();
    auto const wallet = Loom::ReadWallet(p);
    uint64 const balance = wallet.mode == Loom::WalletMode::Account
        ? wallet.accountBalance : wallet.characterBalance;
    Purch::Spending spent;
    for (auto const& row : *rows)
        if (!row.Build || row.Build == ctx->Spec) spent.Add(row.Cost);
    uint32 count = 0;
    std::string lines;
    for (auto it = entries.lower_bound({source, 0}); it != entries.end() && it->first.first == source; ++it)
    {
        auto const& entry = it->second;
        if (uint32(entry.Talent) != kind) continue;
        if (spec && entry.SpecId && entry.SpecId != spec) continue;
        if (count++ / 10 != page) continue;
        uint32 owned=0, maximum=0;
        for (auto const& row : *rows)
            if ((!row.Build || row.Build == ctx->Spec) && row.Source == source && row.Entry == entry.EntryId)
                owned = std::max(owned,row.Rank);
        for (uint32 spell : entry.RankSpells) { if (!spell) break; ++maximum; }
        std::string status = "locked";
        if (entry.Reason == Loom::SecondaryCatalog::LockReason::None && maximum && owned <= maximum)
        {
            if (owned == maximum) status="owned";
            else if (Purch::IsBoardLocked(*p)) status="locked";
            else if (secondary != CLASS_HERO && entry.SpecId && entry.SpecId != ctx->Spec) status="spec";
            else if (!Purch::IsReviewedRank(source,entry.EntryId,owned+1,entry.RankSpells[owned])) status="review";
            else
            {
                auto check = Purch::Check(catalog,*ctx,{revision,ctx->SpecRevision,secondary,source,entry.EntryId,owned+1,{}},
                    *rows,[&](uint32 c,uint32 e,uint32 r,uint32 s) {
                        return Purch::IsReviewedRank(c,e,r,s) && Loom::DualClass::CanProjectSecondarySpell(*p,s);
                    });
                status = check.Status;
                if (status=="ok" && Purch::ThreadCost(entry) > balance) status = "funds";
                else if (status=="ok") status = CanChange(*p) && p->GetLevel()>=10 ? "ready" : "blocked";
            }
        }
        uint32 spell = maximum ? entry.RankSpells[std::min(owned,maximum-1)] : 0;
        lines += "\n" + std::to_string(entry.SpecId) + "\t" + std::to_string(entry.EntryId) + "\t" +
            std::to_string(spell) + "\t" + std::to_string(entry.RequiredLevel) + "\t" +
            std::to_string(entry.AECost) + "\t" + std::to_string(entry.TECost) + "\t" +
            std::to_string(owned) + "\t" + std::to_string(maximum) + "\t" + status + "\t" +
            std::to_string(Purch::ThreadCost(entry));
    }
    std::string body = "1";
    auto remaining=[](uint32 cap,std::uint64_t used){return used >= cap ? 0u : cap-uint32(used);};
    for (auto v : {revision,secondary,source,kind,page,count,ctx->SpecRevision,
        remaining(ctx->Cap.TP,spent.TP),remaining(ctx->Cap.AE,spent.AE),remaining(ctx->Cap.TE,spent.TE),nonce})
        body += "\t" + std::to_string(v);
    body += "\t" + std::to_string(balance);
    Loom::Send(p, 2974, body + lines);
}

class SecondaryTalentSessions final : public PlayerScript
{
public:
    SecondaryTalentSessions() : PlayerScript("loom_secondary_talent_sessions", {PLAYERHOOK_ON_LOGOUT}) {}
    void OnPlayerLogout(Player* p) override
    {
        std::lock_guard lock(cacheMutex);
        sessions.erase(p->GetGUID().GetRawValue());
    }
};
}

void Loom::DualClass::SetSecondaryTalentSpecChangedHandler(SecondaryTalentSpecChangedHandler handler)
{
    secondaryTalentSpecChanged = handler;
}

void Loom::DualClass::RefreshSecondaryTalentSpec(Player* player)
{
    if (player) Refresh(*player);
}

void Loom::DualClass::SendSecondaryTalentSnapshot(Player* player)
{
    if (player) SendTalentSnapshot(player, Refresh(*player));
}

std::optional<Loom::SecondaryPurchases::Context> Loom::DualClass::BuildPurchaseContext(Player const& p,
    SecondaryTalents::State const& s)
{
    if (!s.secondary) return {};
    uint32 const secondary = IsUsableSecondary(p, s.secondary) ? s.secondary : 0;
    if (!secondary) return {};
    uint32 tp = 0, ae = 0, te = 0;
    if (!Budget(p, secondary, tp, ae, te)) return {};
    // Hero is a fixed shared progression, not a secondary specialization. A
    // migrated spec receipt may remain for audit, but purchases use revision 0
    // and the constellation gates instead.
    if (secondary == CLASS_HERO)
        return SecondaryPurchases::Context{secondary,s.dual,0,0,p.GetLevel(),{tp,ae,te}};
    if (s.spec && (!Specs().contains(secondary) || !Specs().at(secondary).contains(s.spec))) return {};
    return SecondaryPurchases::Context{secondary,s.dual,s.revision,s.spec,p.GetLevel(),{tp,ae,te}};
}

std::optional<Loom::SecondaryPurchases::Context> Loom::DualClass::GetPurchaseContext(Player const* p)
{
    if (!p) return {};
    auto s = Load(*p);
    if (!s) return {};
    return BuildPurchaseContext(*p, *s);
}

bool Loom::DualClass::ReserveSecondaryPurchase(Player const& p) { return Reserve(p, true); }

uint32 Loom::DualClass::GetSecondaryTalentSpec(Player const* p)
{
    auto cls = GetSecondaryClass(p);
    if (!cls || *cls == 10 || p->GetLevel() < 10) return 0;
    auto owner = Specs().find(*cls);
    std::lock_guard lock(cacheMutex);
    auto it = sessions.find(p->GetGUID().GetRawValue());
    if (it == sessions.end() || !it->second.state || it->second.state->secondary != *cls ||
        owner == Specs().end() || !owner->second.count(it->second.state->spec))
        return 0;
    return it->second.state->spec;
}

void AddSC_loom_secondary_talents()
{
    AddSC_loom_secondary_purchases();
    Loom::RegisterHandler(Snapshot, [](Player* p, std::string const& body)
    {
        if (body.empty() && Reserve(*p, false)) SendTalentSnapshot(p, Refresh(*p));
    });
    Loom::RegisterHandler(Select, Choose);
    Loom::RegisterHandler(2974, SendCatalogPage);
    new SecondaryTalentSessions();
}
