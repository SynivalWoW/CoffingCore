#ifndef MOD_LOOM_PERKS_H
#define MOD_LOOM_PERKS_H

#include "Define.h"
#include <optional>

class Player;

namespace Loom
{
// A missing rank is distinct from a database read failure.
std::optional<uint8> GetPurchasedPerkRank(Player const* player, uint16 perkId);
}

#endif
