#ifndef MOD_LOOM_LOOT_RULES_H
#define MOD_LOOM_LOOT_RULES_H

#include "Define.h"

class Player;

// Per-character Loot Filter RULE ENGINE (the Synastria per-rule "Lootfilter" editor —
// distinct from LoomLootFilter.cpp's account-wide category DISPOSITION engine).
// First-match-wins ordered rules gate the AUTO-LOOT path only; manual looting is
// never affected. Wire CS 73 / SS 120. See LoomLootRules.cpp.
void AddSC_loom_loot_rules();

// The auto-loot predicate. Called by mod-loom-loot's auto-loot/auto-skin drains for
// every candidate item BEFORE it is stored. Returns true = loot it (also on any
// doubt: disabled engine, no rules, unknown item). Returns false = leave the item
// (a "Don't loot" rule matched first).
bool LoomLootRules_ShouldAutoLoot(Player* player, uint32 itemEntry);

#endif // MOD_LOOM_LOOT_RULES_H
