#ifndef LOOM_SECONDARY_PURCHASE_CONTEXT_H
#define LOOM_SECONDARY_PURCHASE_CONTEXT_H
#include "LoomSecondaryPurchasePolicy.h"
#include "LoomSecondaryTalentPolicy.h"
class Player;
namespace Loom::DualClass
{
std::optional<SecondaryPurchases::Context> GetPurchaseContext(Player const*);
std::optional<SecondaryPurchases::Context> BuildPurchaseContext(Player const&, SecondaryTalents::State const&);
bool ReserveSecondaryPurchase(Player const&);
}
#endif
