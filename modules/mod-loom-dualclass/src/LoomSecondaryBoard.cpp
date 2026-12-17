#include "LoomSecondaryBoardGraph.h"
#include "LoomSecondaryCatalog.h"
#include "LoomSecondaryTalents.h"
#include "LoomSecondaryPurchaseContext.h"
#include "LoomSecondaryPurchases.h"
#include "LoomDualClass.h"
#include "LoomComm.h"
#include "LoomProgression.h"
#include "DBCStores.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Map.h"
#include "Player.h"
#include "SpellInfo.h"
#include "QueryResult.h"
#include "SpellMgr.h"
#include "Timer.h"

#include <algorithm>
#include <charconv>
#include <cstring>
#include <fstream>
#include <functional>
#include <set>
#include <utility>
#include <vector>
#include <mutex>
#include <optional>
#include <unordered_map>

namespace
{
using namespace Loom;
using namespace Loom::SecondaryBoard;

constexpr uint32 BoardOpcode = 2977;
constexpr uint32 MaxRows = 100;
constexpr std::size_t DescBytes = 180;
constexpr std::size_t DescriptionField = 170; // Spell.dbc 3.3.5 field index

std::mutex boardMutex;
std::unordered_map<uint64, uint32> lastSnapshot;
std::unordered_map<uint64, uint32> lastError;

// Spell.dbc is a 209 MB client table the core keeps no description store for.
// The record data stays on disk; a compact id->row index is built once so a
// future patch that reorders or appends records cannot silently return the
// wrong description.
class SpellPresentation
{
public:
    static SpellPresentation& Get()
    {
        static SpellPresentation instance;
        return instance;
    }

    [[nodiscard]] std::string Description(uint32 spell)
    {
        if (!Open()) return {};
        uint32 const row = Find(spell);
        if (row == UINT32_MAX) return {};
        std::array<char, 4> id{};
        if (!Read(row, 0, id.data(), id.size()) || Decode(id.data()) != spell) return {};
        std::array<char, 4> offset{};
        if (!Read(row, DescriptionField * 4, offset.data(), offset.size())) return {};
        return ReadString(Decode(offset.data()));
    }

    [[nodiscard]] std::string Icon(uint32 iconId)
    {
        if (!iconId || !OpenIcons()) return "INV_Misc_QuestionMark";
        auto found = _icons.find(iconId);
        if (found == _icons.end()) return "INV_Misc_QuestionMark";
        std::string name = ReadIconString(found->second);
        return name.empty() ? "INV_Misc_QuestionMark" : name;
    }

private:
    bool Open()
    {
        if (_tried) return _spell.is_open() && _rows && _recordSize > 684;
        _tried = true;
        _spell.open(GetClientDBCPath("Spell.dbc"), std::ios::binary);
        if (!_spell) return false;
        std::array<unsigned char, 20> header{};
        _spell.read(reinterpret_cast<char*>(header.data()), header.size());
        if (_spell.gcount() != std::streamsize(header.size()) || std::memcmp(header.data(), "WDBC", 4))
            return false;
        _rows = Decode(header.data() + 4);
        _recordSize = Decode(header.data() + 12);
        _stringStart = 20ull + uint64(_rows) * _recordSize;
        if (!_rows || _recordSize <= 684)
            return false;
        constexpr uint32 RecordsPerBlock = 4096;
        _index.clear();
        _index.reserve(_rows);
        std::vector<char> block(std::size_t(RecordsPerBlock) * _recordSize);
        for (uint32 base = 0; base < _rows; base += RecordsPerBlock)
        {
            uint32 const count = std::min(RecordsPerBlock, _rows - base);
            uint64 const offset = 20ull + uint64(base) * _recordSize;
            _spell.clear();
            _spell.seekg(std::streamoff(offset));
            _spell.read(block.data(), std::streamsize(count) * _recordSize);
            if (_spell.gcount() != std::streamsize(count) * _recordSize)
            {
                _index.clear();
                return false;
            }
            for (uint32 row = 0; row < count; ++row)
                _index.emplace_back(Decode(block.data() + std::size_t(row) * _recordSize), base + row);
        }
        std::sort(_index.begin(), _index.end());
        return true;
    }

    bool OpenIcons()
    {
        if (_iconsTried) return !_icons.empty();
        _iconsTried = true;
        std::ifstream file(GetClientDBCPath("SpellIcon.dbc"), std::ios::binary);
        if (!file) return false;
        std::array<unsigned char, 20> header{};
        file.read(reinterpret_cast<char*>(header.data()), header.size());
        if (file.gcount() != std::streamsize(header.size()) || std::memcmp(header.data(), "WDBC", 4))
            return false;
        uint32 const rows = Decode(header.data() + 4);
        uint32 const fields = Decode(header.data() + 8);
        uint32 const size = Decode(header.data() + 12);
        uint32 const strings = Decode(header.data() + 16);
        if (!rows || fields < 2 || size < 8) return false;
        std::vector<char> data(std::size_t(rows) * size + strings);
        file.seekg(20);
        file.read(data.data(), std::streamsize(data.size()));
        if (file.gcount() != std::streamsize(data.size())) return false;
        _iconStrings.assign(data.begin() + std::ptrdiff_t(rows) * size, data.end());
        for (uint32 row = 0; row < rows; ++row)
        {
            char const* record = data.data() + std::size_t(row) * size;
            _icons.emplace(Decode(record), Decode(record + 4));
        }
        return !_icons.empty();
    }

    bool Read(uint32 row, uint64 offset, char* out, std::size_t bytes)
    {
        _spell.clear();
        _spell.seekg(std::streamoff(20ull + uint64(row) * _recordSize + offset));
        _spell.read(out, std::streamsize(bytes));
        return _spell.gcount() == std::streamsize(bytes);
    }

    uint32 Find(uint32 spell)
    {
        auto const found = std::lower_bound(_index.begin(), _index.end(), spell,
            [](std::pair<uint32, uint32> const& entry, uint32 value) { return entry.first < value; });
        return found != _index.end() && found->first == spell ? found->second : UINT32_MAX;
    }

    std::string ReadString(uint32 offset)
    {
        if (offset >= 0x7FFFFFFF) return {};
        std::string value;
        char chunk[128];
        uint64 position = _stringStart + offset;
        while (value.size() < 4096)
        {
            _spell.clear();
            _spell.seekg(std::streamoff(position));
            _spell.read(chunk, sizeof(chunk));
            std::streamsize got = _spell.gcount();
            if (got <= 0) break;
            auto end = std::find(chunk, chunk + got, '\0');
            value.append(chunk, std::size_t(end - chunk));
            if (end != chunk + got) break;
            position += std::size_t(got);
        }
        return value;
    }

    std::string ReadIconString(uint32 offset)
    {
        if (offset >= _iconStrings.size()) return {};
        auto begin = _iconStrings.begin() + offset;
        auto end = std::find(begin, _iconStrings.end(), '\0');
        return std::string(begin, end);
    }

    static uint32 Decode(void const* data)
    {
        uint32 value;
        std::memcpy(&value, data, sizeof(value));
        return value;
    }

    std::ifstream _spell;
    std::vector<std::pair<uint32, uint32>> _index;
    std::unordered_map<uint32, uint32> _icons;
    std::vector<char> _iconStrings;
    uint32 _rows = 0, _recordSize = 0;
    uint64 _stringStart = 0;
    bool _tried = false, _iconsTried = false;
};

struct Request
{
    uint32 Revision, Secondary, Source, Spec, Nonce;
};

std::optional<Request> ParseRequest(std::string_view body)
{
    std::array<uint32, 5> fields{};
    std::size_t parsed = 0;
    while (!body.empty() && parsed < fields.size())
    {
        auto end = body.find('\t');
        auto token = body.substr(0, end);
        if (token.empty()) return {};
        auto [ptr, ec] = std::from_chars(token.data(), token.data() + token.size(), fields[parsed]);
        if (ec != std::errc{} || ptr != token.data() + token.size()) return {};
        ++parsed;
        if (end == body.npos) break;
        body.remove_prefix(end + 1);
    }
    if (parsed != fields.size()) return {};
    Request r{fields[0], fields[1], fields[2], fields[3], fields[4]};
    if (!r.Revision || !r.Secondary || r.Secondary > 32 || !SecondaryCatalog::IsSourceClass(r.Source) ||
        (r.Secondary != SecondaryCatalog::HeroClass && r.Secondary != r.Source))
        return {};
    // 0 selects the shared lane; every other value is a ChrSpecs id the 2972
    // snapshot advertised. An unknown id yields an empty lane, never a reroute.
    if (r.Spec > 1000) return {};
    return r;
}

std::string LaneState(Player* player, SecondaryPurchases::Context const& ctx,
    SecondaryCatalog::Entry const& entry, SecondaryPurchases::Ledger const& rows,
    uint32 owned, uint32 maximum, uint64 balance)
{
    if (entry.Reason != SecondaryCatalog::LockReason::None || !maximum) return "locked";
    if (owned >= maximum) return "owned";
    // Runes are a cooldown pair, not a pooled primary: the rune bridge cannot
    // express a converted cost for a Death Knight main, so every unowned node
    // is explicitly locked rather than advertised as castable and failing.
    if (SecondaryPurchases::IsBoardLocked(*player)) return "locked";
    if (ctx.Secondary != SecondaryCatalog::HeroClass && entry.SpecId && entry.SpecId != ctx.Spec)
        return "spec";
    if (!SecondaryPurchases::IsReviewedRank(entry.ClassId, entry.EntryId, owned + 1, entry.RankSpells[owned]))
        return "review";
    auto const decision = SecondaryPurchases::Check(SecondaryCatalog::GetCatalog(), ctx,
        {ctx.DualRevision, ctx.SpecRevision, ctx.Secondary, entry.ClassId, entry.EntryId, owned + 1, {}},
        rows, [&](uint32 owner, uint32 id, uint32 rank, uint32 spell) {
            return SecondaryPurchases::IsReviewedRank(owner, id, rank, spell) &&
                DualClass::CanProjectSecondarySpell(*player, spell);
        });
    if (decision.Status != "ok") return std::string(decision.Status);
    if (SecondaryPurchases::ThreadCost(entry) > balance) return "funds";
    Map const* map = player->FindMap();
    bool const canChange = player->IsInWorld() && player->IsAlive() && !player->IsInCombat() &&
        !player->IsInFlight() && !player->IsBeingTeleported() && !player->InBattleground() &&
        !player->GetVehicle() && !player->duel && map && !map->Instanceable();
    return canChange && player->GetLevel() >= 10 ? "ready" : "blocked";
}

void SendBoard(Player* player, Request const& request)
{
    {
        std::lock_guard lock(boardMutex);
        uint32 const now = getMSTime();
        if (lastSnapshot.size() > 20000)
        {
            lastSnapshot.clear();
            lastError.clear();
        }
        auto& last = lastSnapshot[player->GetGUID().GetRawValue()];
        if (last && now - last < 150)
        {
            auto& errors = lastError[player->GetGUID().GetRawValue()];
            if (!errors || now - errors >= 150)
            {
                errors = now;
                Loom::Send(player, BoardOpcode, "busy\t" + std::to_string(request.Nonce));
            }
            return;
        }
        last = now;
    }

    auto ctx = DualClass::GetPurchaseContext(player);
    if (!ctx || ctx->DualRevision != request.Revision || ctx->Secondary != request.Secondary)
    {
        Loom::Send(player, BoardOpcode, "unavailable\t" + std::to_string(request.Nonce));
        return;
    }
    auto ledger = SecondaryPurchases::LoadLedger(player, request.Secondary);
    if (!ledger)
    {
        Loom::Send(player, BoardOpcode, "unavailable\t" + std::to_string(request.Nonce));
        return;
    }

    auto const& catalog = SecondaryCatalog::GetCatalog();
    auto const& entries = catalog.Entries();
    auto const layout = BuildLayout(entries, request.Source);
    auto const wallet = Loom::ReadWallet(player);
    uint64 const balance = wallet.mode == Loom::WalletMode::Account
        ? wallet.accountBalance : wallet.characterBalance;

    Snapshot snapshot;
    snapshot.Revision = request.Revision;
    snapshot.Secondary = request.Secondary;
    snapshot.Source = request.Source;
    snapshot.Spec = request.Spec;
    snapshot.SpecRevision = ctx->SpecRevision;
    snapshot.Balance = balance;

    // The selected lane is shared (SpecId 0) plus the requested specialization.
    // A prerequisite outside the lane is carried in so the client can always
    // draw its edge; nothing outside the source class is reachable.
    std::set<std::pair<uint32, uint32>> selected;
    std::function<void(uint32, uint32)> add = [&](uint32 source, uint32 entryId)
    {
        if (snapshot.Rows.size() >= MaxRows) return;
        auto const found = entries.find({source, entryId});
        if (found == entries.end()) return;
        if (!selected.emplace(source, entryId).second) return;
        SecondaryCatalog::Entry const& entry = found->second;
        for (uint32 required : entry.RequiredEntryIds)
            if (required) add(source, required);
    };
    for (auto it = entries.lower_bound({request.Source, 0});
        it != entries.end() && it->first.first == request.Source; ++it)
    {
        SecondaryCatalog::Entry const& entry = it->second;
        if (entry.SpecId == 0 || (request.Spec && entry.SpecId == request.Spec))
            add(request.Source, entry.EntryId);
    }

    for (auto const& key : selected)
    {
        if (snapshot.Rows.size() >= MaxRows) break;
        SecondaryCatalog::Entry const& entry = entries.at(key);
        uint32 owned = 0, maximum = 0;
        for (auto const& row : *ledger)
            if ((!row.Build || row.Build == ctx->Spec) && row.Source == request.Source &&
                row.Entry == entry.EntryId)
                owned = std::max(owned, row.Rank);
        for (uint32 spell : entry.RankSpells)
        {
            if (!spell) break;
            ++maximum;
        }

        uint32 const display = maximum ? entry.RankSpells[std::min(owned, maximum - 1)] : 0;
        SpellInfo const* info = display ? sSpellMgr->GetSpellInfo(display) : nullptr;
        std::string name = info && info->SpellName[0] ? info->SpellName[0] : "Entry " + std::to_string(entry.EntryId);
        std::string desc = display ? SpellPresentation::Get().Description(display) : std::string{};
        // Locked and unreviewed rows may have no rank spell; the client rejects
        // an empty icon field, so every row carries the question-mark fallback.
        std::string icon = display ? SpellPresentation::Get().Icon(info ? info->SpellIconID : 0)
                                   : std::string("INV_Misc_QuestionMark");
        if (icon.empty()) icon = "INV_Misc_QuestionMark";

        Node node;
        node.Entry = entry.EntryId;
        node.Lane = entry.SpecId ? uint32(Lane::Spec) : uint32(Lane::Shared);
        node.Branch = entry.SpecId;
        node.Rank = owned;
        node.MaxRank = maximum;
        node.Cost = SecondaryPurchases::ThreadCost(entry);
        auto const placed = layout.find(key);
        node.X = placed != layout.end() ? placed->second.Depth : 0;
        node.Y = placed != layout.end() ? placed->second.Row : 0;
        for (std::size_t i = 0; i < node.Parents.size(); ++i)
        {
            uint32 const required = entry.RequiredEntryIds[i];
            node.Parents[i] = required && selected.contains({request.Source, required}) ? required : 0;
        }
        std::string state = LaneState(player, *ctx, entry, *ledger, owned, maximum, balance);
        if (state == "ok") state = "ready";
        else if (state == "rank") state = "requirements";
        static std::set<std::string> const ownedStates = {
            "owned", "spec", "review", "level", "requirements", "points", "funds", "blocked", "ready", "locked"};
        node.State = ownedStates.contains(state) ? state : "locked";
        node.Name = ClampText(name, 96);
        node.Description = ClampText(desc, DescBytes);
        node.Icon = ClampText(icon, 96);
        snapshot.Rows.push_back(std::move(node));
    }

    if (!Fits(snapshot, request.Nonce))
    {
        Loom::Send(player, BoardOpcode, "unavailable\t" + std::to_string(request.Nonce));
        return;
    }
    Loom::Send(player, BoardOpcode, Encode(snapshot, request.Nonce));
}
}

void AddSC_loom_secondary_board()
{
    AddSC_loom_secondary_talents();
    Loom::RegisterHandler(BoardOpcode, [](Player* player, std::string const& body)
    {
        if (auto request = ParseRequest(body))
            SendBoard(player, *request);
    });
}
