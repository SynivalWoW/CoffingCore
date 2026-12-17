#ifndef LOOM_SECONDARY_PROGRESS_H
#define LOOM_SECONDARY_PROGRESS_H

#include "Define.h"
#include "LoomSecondaryProgressRules.h"

#include <optional>

class Player;

namespace Loom::SecondaryProgress
{
// The secondary class has its own stored level and XP bar. It is not the
// character's native level: a dual-class character can be 80/63, and Paragon
// stays locked until both tracks reach CONFIG_MAX_PLAYER_LEVEL. Snapshot and
// the shared 2968 body rules live in LoomSecondaryProgressRules.h.

std::optional<Snapshot> Read(Player const* player, uint8 classId);
bool Ensure(Player* player, uint8 classId);
bool IsMaxLevel(Player const* player, uint8 classId);
bool Award(Player* player, uint64 amount);
void Send(Player* player, uint8 classId);
void Flush(Player const* player);
void Forget(Player const* player);
}

void AddSC_loom_secondary_progress();

#endif
