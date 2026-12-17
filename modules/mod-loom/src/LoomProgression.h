#ifndef MOD_LOOM_PROGRESSION_H
#define MOD_LOOM_PROGRESSION_H

#include "LoomWalletRules.h"

#include <optional>
#include <string>
#include <string_view>

class Player;

namespace Loom
{
struct WalletSnapshot
{
    WalletMode mode = WalletMode::Character;
    uint64 characterBalance = 0;
    uint64 accountBalance = 0;
};

struct WalletTotals
{
    WalletMode mode = WalletMode::Character;
    uint64 earnedXp = 0;
    uint64 spentXp = 0;
};

WalletSnapshot ReadWallet(Player const* player);
std::optional<WalletTotals> ReadHeroTotals(Player const* player);
void CreditAward(Player* player, uint64 awarded);
bool SetWalletMode(Player* player, WalletMode mode);
DebitResult TryDebit(Player* player, uint64 amount, std::string const& operationId, std::string const& purpose);
DebitResult TryDebitHero(Player* player, uint64 amount, std::string const& operationId, std::string const& purpose,
    std::string_view extraSql = {});
bool HasDebitReceipt(Player const* player, std::string const& operationId, std::string const& purpose);
}

void AddSC_loom_progression();

#endif
