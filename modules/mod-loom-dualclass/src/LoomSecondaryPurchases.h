#pragma once
#include "LoomSecondaryPurchasePolicy.h"
class Player;
namespace Loom::SecondaryPurchases
{
struct Grant { U32 Source, Entry, Rank, Spell; };
bool IsReviewedRank(U32 source, U32 entry, U32 rank, U32 spell);
bool IsBoardLocked(Player const& player);
std::optional<Ledger> LoadLedger(Player const* player, U32 secondary);
std::optional<std::vector<Grant>> LoadActiveGrants(Player const* player);
}
void AddSC_loom_secondary_purchases();
