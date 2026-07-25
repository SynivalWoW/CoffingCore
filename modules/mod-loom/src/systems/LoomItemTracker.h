#ifndef MOD_LOOM_ITEM_TRACKER_H
#define MOD_LOOM_ITEM_TRACKER_H

#include "Define.h"

// Item Tracker — account-wide item wishlist + on-loot alert (LoomPanel client; wire CS 67-68 / SS 115).
void AddSC_loom_item_tracker();

// Exported for sibling systems (e.g. a loot filter that should never sell/destroy a tracked item).
bool LoomItemTracker_IsTracked(uint32 accountId, uint32 entry);

#endif
