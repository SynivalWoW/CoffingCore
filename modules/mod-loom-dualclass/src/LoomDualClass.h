#ifndef LOOM_DUAL_CLASS_H
#define LOOM_DUAL_CLASS_H

#include "Define.h"

#include <optional>

class Player;

namespace Loom::DualClass
{
std::optional<uint8> GetSecondaryClass(Player const* player);
bool IsUsableSecondary(Player const& player, uint32 classId);
void RefreshPurchasedSpells(Player* player);

// Optional observer for modules that cache per-class state (Paragon ranks and
// the secondary XP bar). It runs after the stored secondary class changes.
using SecondaryChangedHandler = void (*)(Player*);
void SetSecondaryChangedHandler(SecondaryChangedHandler handler);
bool CanProjectSecondarySpell(Player const& player, uint32 spell);
}

#endif
