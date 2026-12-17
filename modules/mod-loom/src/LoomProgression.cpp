#include "LoomProgression.h"

#include "Chat.h"
#include "CommandScript.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "LoomComm.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "PlayerScript.h"
#include "QueryCallback.h"
#include "ScriptMgr.h"
#include "WorldSession.h"

#include <mutex>
#include <optional>
#include <string>
#include <unordered_map>

namespace
{
constexpr uint32 WalletOpcode = 2951;
constexpr uint32 ModeOpcode = 2952;

std::mutex modeMutex;
std::unordered_map<uint64, Loom::WalletMode> activeModes;

uint32 CharacterId(Player const* player)
{
    return player->GetGUID().GetCounter();
}

CharacterDatabasePreparedStatement* SnapshotStatement(Player const* player)
{
    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_SEL_LOOM_PROGRESS_SNAPSHOT);
    stmt->SetData(0, CharacterId(player));
    stmt->SetData(1, CharacterId(player));
    stmt->SetData(2, player->GetSession()->GetAccountId());
    return stmt;
}

Loom::WalletSnapshot ParseSnapshot(PreparedQueryResult const& result)
{
    Loom::WalletSnapshot snapshot;
    if (!result)
        return snapshot;

    Field* fields = result->Fetch();
    snapshot.mode = !fields[0].IsNull() && fields[0].Get<uint8>() == 1
        ? Loom::WalletMode::Account : Loom::WalletMode::Character;
    uint64 const characterEarned = fields[1].IsNull() ? 0 : fields[1].Get<uint64>();
    uint64 const characterSpent = fields[2].IsNull() ? 0 : fields[2].Get<uint64>();
    uint64 const accountEarned = fields[3].IsNull() ? 0 : fields[3].Get<uint64>();
    uint64 const accountSpent = fields[4].IsNull() ? 0 : fields[4].Get<uint64>();
    snapshot.characterBalance = Loom::AvailableFromTotals(characterEarned, characterSpent);
    snapshot.accountBalance = Loom::AvailableFromTotals(accountEarned, accountSpent);
    return snapshot;
}

std::optional<Loom::DebitRequest> ReadDebitReceipt(std::string const& operationId)
{
    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_SEL_LOOM_PROGRESS_DEBIT);
    stmt->SetData(0, operationId);
    PreparedQueryResult result = CharacterDatabase.Query(stmt);
    if (!result)
        return std::nullopt;

    Field* fields = result->Fetch();
    return Loom::DebitRequest{
        fields[0].Get<uint32>(),
        static_cast<Loom::WalletMode>(fields[1].Get<uint8>()),
        fields[2].Get<uint32>(),
        fields[3].Get<uint64>(),
        operationId,
        fields[4].Get<std::string>()
    };
}

void SendSnapshot(Player* player)
{
    ObjectGuid const guid = player->GetGUID();
    player->GetSession()->GetQueryProcessor().AddCallback(
        CharacterDatabase.AsyncQuery(SnapshotStatement(player)).WithPreparedCallback(
            [guid](PreparedQueryResult result)
            {
                Player* current = ObjectAccessor::FindConnectedPlayer(guid);
                if (!current || !result)
                    return;

                Loom::WalletSnapshot const snapshot = ParseSnapshot(result);
                Loom::Send(current, WalletOpcode,
                    std::to_string(static_cast<uint8>(snapshot.mode)) + "\t" +
                    std::to_string(snapshot.characterBalance) + "\t" +
                    std::to_string(snapshot.accountBalance));
            }));
}

class LoomProgressionPlayer final : public PlayerScript
{
public:
    LoomProgressionPlayer() : PlayerScript("loom_progression_player",
        {PLAYERHOOK_ON_LOGIN, PLAYERHOOK_ON_LOGOUT, PLAYERHOOK_ON_AFTER_GIVE_EXP}) { }

    void OnPlayerLogin(Player* player) override
    {
        Loom::WalletMode const mode = Loom::ReadWallet(player).mode;
        std::lock_guard lock(modeMutex);
        activeModes[player->GetGUID().GetRawValue()] = mode;
    }

    void OnPlayerLogout(Player* player) override
    {
        std::lock_guard lock(modeMutex);
        activeModes.erase(player->GetGUID().GetRawValue());
    }

    void OnPlayerAfterGiveXP(Player* player, uint64 awarded, uint8 /*xpSource*/) override
    {
        Loom::CreditAward(player, awarded);
    }
};

class LoomProgressionCommands final : public CommandScript
{
public:
    LoomProgressionCommands() : CommandScript("loom_progression_commands") { }

    Acore::ChatCommands::ChatCommandTable GetCommands() const override
    {
        static Acore::ChatCommands::ChatCommandTable const commands =
        {
            { "loomwallet", HandleWallet, SEC_PLAYER, Acore::ChatCommands::Console::No },
            { "loomaddxp", HandleAddXP, SEC_GAMEMASTER, Acore::ChatCommands::Console::No },
            { "loommode", HandleMode, SEC_PLAYER, Acore::ChatCommands::Console::No },
        };
        return commands;
    }

    static bool HandleAddXP(ChatHandler* handler, uint32 amount)
    {
        Player* player = handler->GetPlayer();
        if (!player || !amount || amount > 1000000)
            return false;

        PreparedQueryResult wallet = CharacterDatabase.Query(SnapshotStatement(player));
        if (!wallet)
        {
            handler->SendSysMessage("Cannot read Loom wallet; no grant attempted.");
            return true;
        }

        auto const mode = ParseSnapshot(wallet).mode;
        auto* credit = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_GM_WALLET_CREDIT);
        credit->SetData(0, static_cast<uint8>(mode));
        credit->SetData(1, mode == Loom::WalletMode::Character ? CharacterId(player) : player->GetSession()->GetAccountId());
        credit->SetData(2, uint64(amount) * 10);
        auto transaction = CharacterDatabase.BeginTransaction();
        transaction->Append(credit);
        auto* hero = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_HERO_AWARD);
        hero->SetData(0, CharacterId(player));
        hero->SetData(1, uint64(amount) * 10);
        transaction->Append(hero);
        if (!CharacterDatabase.AsyncCommitTransaction(transaction).m_future.get())
        {
            handler->SendSysMessage("Loom XP grant failed.");
            return true;
        }

        handler->PSendSysMessage("Granted {} spendable Loom Threads to your {} wallet and this character's Hero progress.",
            amount, mode == Loom::WalletMode::Character ? "character" : "account");
        SendSnapshot(player);
        return true;
    }

    static bool HandleWallet(ChatHandler* handler)
    {
        Player* player = handler->GetPlayer();
        if (!player)
            return false;

        Loom::WalletSnapshot const snapshot = Loom::ReadWallet(player);
        handler->PSendSysMessage("Loom Threads: {} wallet selected; character {}, account {}.",
            snapshot.mode == Loom::WalletMode::Character ? "character" : "account",
            snapshot.characterBalance, snapshot.accountBalance);
        if (std::optional<Loom::WalletTotals> const hero = Loom::ReadHeroTotals(player))
            handler->PSendSysMessage("Hero progress: {} lifetime Loom XP, {} Hero Threads.",
                hero->earnedXp, Loom::AvailableFromTotals(hero->earnedXp, hero->spentXp));
        else
            handler->SendSysMessage("Hero progress is unavailable.");
        return true;
    }

    static bool HandleMode(ChatHandler* handler, std::string modeName)
    {
        Player* player = handler->GetPlayer();
        if (!player)
            return false;

        std::optional<Loom::WalletMode> mode = Loom::ParseWalletMode(modeName);
        if (!mode)
            return false;

        if (!Loom::SetWalletMode(player, *mode))
        {
            handler->SendSysMessage("Loom wallet mode could not be saved.");
            return true;
        }

        return HandleWallet(handler);
    }
};
}

namespace Loom
{
WalletSnapshot ReadWallet(Player const* player)
{
    return ParseSnapshot(CharacterDatabase.Query(SnapshotStatement(player)));
}

std::optional<WalletTotals> ReadHeroTotals(Player const* player)
{
    WalletTotals totals;
    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_SEL_LOOM_HERO_PROGRESS);
    stmt->SetData(0, CharacterId(player));
    PreparedQueryResult result = CharacterDatabase.Query(stmt);
    if (!result)
        return std::nullopt;
    Field* fields = result->Fetch();
    totals.earnedXp = fields[0].IsNull() ? 0 : fields[0].Get<uint64>();
    totals.spentXp = fields[1].IsNull() ? 0 : fields[1].Get<uint64>();
    return totals;
}

void CreditAward(Player* player, uint64 awarded)
{
    if (!player || !player->GetSession() || !awarded)
        return;

    WalletMode mode = WalletMode::Character;
    {
        std::lock_guard lock(modeMutex);
        auto const found = activeModes.find(player->GetGUID().GetRawValue());
        if (found != activeModes.end())
            mode = found->second;
    }

    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_PROGRESS_AWARD);
    stmt->SetData(0, static_cast<uint8>(mode));
    stmt->SetData(1, mode == WalletMode::Character ? CharacterId(player) : player->GetSession()->GetAccountId());
    stmt->SetData(2, awarded);

    // Hero progression accrues in every wallet mode, so account mode cannot
    // move a character's Hero level or Hero Threads. One transaction keeps
    // both ledgers aligned when either insert fails.
    CharacterDatabasePreparedStatement* hero = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_HERO_AWARD);
    hero->SetData(0, CharacterId(player));
    hero->SetData(1, awarded);
    auto transaction = CharacterDatabase.BeginTransaction();
    transaction->Append(stmt);
    transaction->Append(hero);
    player->GetSession()->AddTransactionCallback(
        CharacterDatabase.AsyncCommitTransaction(transaction)).AfterComplete(
        [guid = player->GetGUID().GetCounter(), awarded](bool success)
        {
            if (!success)
                LOG_ERROR("sql.sql", "Loom progression award failed for guid {} ({} XP)", guid, awarded);
        });

    ChatHandler(player->GetSession()).PSendSysMessage(
        "Loom progression: {} awarded XP recorded toward Hero progress and 10% toward your {} wallet.",
        awarded, mode == WalletMode::Character ? "character" : "account");
}

bool SetWalletMode(Player* player, WalletMode mode)
{
    if (!player || !player->GetSession())
        return false;

    CharacterDatabasePreparedStatement* stmt = CharacterDatabase.GetPreparedStatement(CHAR_REP_LOOM_PROGRESS_MODE);
    stmt->SetData(0, CharacterId(player));
    stmt->SetData(1, static_cast<uint8>(mode));
    CharacterDatabase.DirectExecute(stmt);
    if (ReadWallet(player).mode != mode)
        return false;

    std::lock_guard lock(modeMutex);
    activeModes[player->GetGUID().GetRawValue()] = mode;
    return true;
}

DebitResult TryDebit(Player* player, uint64 amount, std::string const& operationId, std::string const& purpose)
{
    if (!player || !player->GetSession())
        return DebitResult::InvalidRequest;

    PreparedQueryResult snapshotResult = CharacterDatabase.Query(SnapshotStatement(player));
    if (!snapshotResult)
        return DebitResult::StorageError;

    WalletMode const mode = ParseSnapshot(snapshotResult).mode;
    DebitRequest const request{
        CharacterId(player),
        mode,
        mode == WalletMode::Character ? CharacterId(player) : player->GetSession()->GetAccountId(),
        amount,
        operationId,
        purpose
    };
    if (!IsValidDebitRequest(request))
        return DebitResult::InvalidRequest;

    if (std::optional<DebitRequest> const receipt = ReadDebitReceipt(operationId))
        return ClassifyDebitAttempt(false, request, receipt);

    CharacterDatabaseTransaction transaction = CharacterDatabase.BeginTransaction();
    CharacterDatabasePreparedStatement* debit = CharacterDatabase.GetPreparedStatement(CHAR_UPD_LOOM_PROGRESS_DEBIT);
    debit->SetData(0, amount);
    debit->SetData(1, operationId);
    debit->SetData(2, static_cast<uint8>(mode));
    debit->SetData(3, request.owner);
    debit->SetData(4, amount);
    transaction->Append(debit);

    CharacterDatabasePreparedStatement* receipt = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_PROGRESS_DEBIT);
    receipt->SetData(0, operationId);
    receipt->SetData(1, request.actorGuid);
    receipt->SetData(2, static_cast<uint8>(mode));
    receipt->SetData(3, request.owner);
    receipt->SetData(4, amount);
    receipt->SetData(5, purpose);
    receipt->SetData(6, static_cast<uint8>(mode));
    receipt->SetData(7, request.owner);
    receipt->SetData(8, operationId);
    transaction->Append(receipt);

    bool const committed = CharacterDatabase.AsyncCommitTransaction(transaction).m_future.get();
    return ClassifyDebitAttempt(committed, request, ReadDebitReceipt(operationId));
}

DebitResult TryDebitHero(Player* player, uint64 amount, std::string const& operationId,
    std::string const& purpose, std::string_view extraSql)
{
    if (!player || !player->GetSession())
        return DebitResult::InvalidRequest;

    // Hero spends always use the character track. The purpose is distinct from
    // a wallet purchase, so a wallet receipt cannot fund a free Hero node.
    DebitRequest const request{
        CharacterId(player),
        WalletMode::Character,
        CharacterId(player),
        amount,
        operationId,
        purpose
    };
    if (!IsValidDebitRequest(request))
        return DebitResult::InvalidRequest;

    if (std::optional<DebitRequest> const receipt = ReadDebitReceipt(operationId))
        return ClassifyDebitAttempt(false, request, receipt);

    CharacterDatabaseTransaction transaction = CharacterDatabase.BeginTransaction();
    CharacterDatabasePreparedStatement* debit = CharacterDatabase.GetPreparedStatement(CHAR_UPD_LOOM_HERO_DEBIT);
    debit->SetData(0, amount);
    debit->SetData(1, operationId);
    debit->SetData(2, request.owner);
    debit->SetData(3, amount);
    transaction->Append(debit);

    CharacterDatabasePreparedStatement* receipt = CharacterDatabase.GetPreparedStatement(CHAR_INS_LOOM_HERO_DEBIT);
    receipt->SetData(0, operationId);
    receipt->SetData(1, request.actorGuid);
    receipt->SetData(2, request.owner);
    receipt->SetData(3, amount);
    receipt->SetData(4, purpose);
    receipt->SetData(5, request.owner);
    receipt->SetData(6, operationId);
    transaction->Append(receipt);
    if (!extraSql.empty())
        transaction->Append(extraSql);

    bool const committed = CharacterDatabase.AsyncCommitTransaction(transaction).m_future.get();
    return ClassifyDebitAttempt(committed, request, ReadDebitReceipt(operationId));
}

bool HasDebitReceipt(Player const* player, std::string const& operationId, std::string const& purpose)
{
    if (!player || operationId.size() != 32)
        return false;

    std::optional<DebitRequest> const receipt = ReadDebitReceipt(operationId);
    return receipt && receipt->actorGuid == CharacterId(player) && receipt->purpose == purpose;
}
}

void AddSC_loom_progression()
{
    Loom::RegisterHandler(WalletOpcode, [](Player* player, std::string const& body)
    {
        if (body.empty())
            SendSnapshot(player);
    });
    Loom::RegisterHandler(ModeOpcode, [](Player* player, std::string const& body)
    {
        std::optional<Loom::WalletMode> mode = Loom::ParseWalletMode(body);
        if (!mode)
            return;

        if (Loom::SetWalletMode(player, *mode))
            SendSnapshot(player);
    });
    new LoomProgressionPlayer();
    new LoomProgressionCommands();
}
