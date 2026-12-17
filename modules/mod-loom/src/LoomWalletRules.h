#ifndef MOD_LOOM_WALLET_RULES_H
#define MOD_LOOM_WALLET_RULES_H

#include "CryptoRandom.h"
#include "Define.h"

#include <array>
#include <limits>
#include <optional>
#include <string>
#include <string_view>

namespace Loom
{
enum class WalletMode : uint8
{
    Character = 0,
    Account = 1
};

struct DebitRequest
{
    uint32 actorGuid = 0;
    WalletMode mode = WalletMode::Character;
    uint32 owner = 0;
    uint64 amount = 0;
    std::string operationId;
    std::string purpose;
};

enum class DebitResult : uint8
{
    Spent,
    AlreadyApplied,
    InsufficientFunds,
    Conflict,
    InvalidRequest,
    StorageError
};

inline std::string CreateDebitOperationId()
{
    constexpr char hex[] = "0123456789abcdef";
    std::array<uint8, 16> const bytes = Acore::Crypto::GetRandomBytes<16>();
    std::string id(32, '0');
    for (std::size_t index = 0; index < bytes.size(); ++index)
    {
        id[index * 2] = hex[bytes[index] >> 4];
        id[index * 2 + 1] = hex[bytes[index] & 0x0f];
    }
    return id;
}

inline bool IsValidDebitRequest(DebitRequest const& request)
{
    if (!request.actorGuid || !request.owner || !request.amount || request.amount > std::numeric_limits<uint64>::max() / 10 ||
        request.operationId.size() != 32 || request.purpose.empty() || request.purpose.size() > 64)
        return false;

    for (char ch : request.operationId)
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')))
            return false;

    for (char ch : request.purpose)
        if (!((ch >= 'a' && ch <= 'z') || ch == '.' || ch == '_'))
            return false;

    return (request.mode == WalletMode::Character && request.owner == request.actorGuid) ||
        request.mode == WalletMode::Account;
}

inline DebitResult ClassifyDebitAttempt(bool committed, DebitRequest const& request, std::optional<DebitRequest> const& receipt)
{
    if (!receipt)
        return committed ? DebitResult::InsufficientFunds : DebitResult::StorageError;

    DebitRequest const& previous = *receipt;
    if (previous.actorGuid != request.actorGuid || previous.amount != request.amount ||
        previous.operationId != request.operationId || previous.purpose != request.purpose)
        return DebitResult::Conflict;

    return committed ? DebitResult::Spent : DebitResult::AlreadyApplied;
}

inline std::optional<WalletMode> ParseWalletMode(std::string_view value)
{
    if (value == "character")
        return WalletMode::Character;
    if (value == "account")
        return WalletMode::Account;
    return std::nullopt;
}

inline uint64 AvailableFromTotals(uint64 earnedXp, uint64 spentXp)
{
    uint64 const credited = earnedXp / 10;
    return spentXp <= credited ? credited - spentXp : 0;
}

struct WalletState
{
    uint64 balance = 0;
    uint8 remainder = 0;

    uint64 CreditAward(uint64 awarded)
    {
        uint64 const whole = awarded / 10;
        uint8 const fraction = awarded % 10;
        uint8 const combined = remainder + fraction;
        uint64 const credit = whole + (combined / 10);
        if (credit > std::numeric_limits<uint64>::max() - balance)
            return 0;

        balance += credit;
        remainder = combined % 10;
        return credit;
    }

    bool TryDebit(uint64 cost)
    {
        if (!cost || cost > balance)
            return false;

        balance -= cost;
        return true;
    }
};
}

#endif
