#pragma once

#include "LoomSecondaryPurchasePolicy.h"

#include <cstdint>
#include <string_view>

class Player;

namespace Loom::Constellation
{
using U32 = std::uint32_t;
// Handles a 2975 purchase while the stored secondary is Hero. The caller owns
// the 2975 reply and the purchased-spell refresh.
std::string_view Buy(Player* player, SecondaryPurchases::Request const& request);
bool IsManifestGrant(U32 source, U32 entry, U32 rank, U32 spell);
void AddSC_loom_hero_constellation();
}
