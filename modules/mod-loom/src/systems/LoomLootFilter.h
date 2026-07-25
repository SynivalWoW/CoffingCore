#ifndef MOD_LOOM_LOOT_FILTER_H
#define MOD_LOOM_LOOT_FILTER_H

// Account-wide Auto-Loot + Loot Filter — server-authoritative disposition (keep/destroy/sell/bank)
// applied on OnPlayerLootItem. See LoomLootFilter.cpp (wire CS 64-65 / SS 112-113).
void AddSC_loom_loot_filter();

#endif
