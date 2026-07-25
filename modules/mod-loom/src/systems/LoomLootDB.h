#ifndef MOD_LOOM_LOOT_DB_H
#define MOD_LOOM_LOOT_DB_H

// Loot Database — live "where does this item drop" search (server query over item_template +
// creature_loot_template; LoomPanel client). See LoomLootDB.cpp (wire CS 66 / SS 114).
void AddSC_loom_loot_db();

#endif
