/*
 * mod-loom — LoomPerkEffects.h  (see LoomPerkEffects.cpp)
 *
 * The perk-effect engine: real per-rank C++ mechanics for perks that cannot be a static Spell.dbc aura.
 */
#ifndef MOD_LOOM_PERK_EFFECTS_H
#define MOD_LOOM_PERK_EFFECTS_H

class Player;

// Script entry point (registered from loader.cpp).
void AddSC_loom_perk_effects();

// Re-applies the event-driven perk effects that hold LIVE state (Armor Mastery's stat mods).
// LoomPerks calls this on rank-up / respec because ApplyPerkSpells does not know about these custom
// C++ scripts — so the bonus re-scales (rank-up) or tears down (respec to 0) immediately rather than
// lingering until the next equip / relog.
void LoomPerkEffects_Recompute(Player* player);

// True if the player has any rank of Armor Mastery. Forward hook for the future Attunement
// loot-filter "all armor types attunable" category (no caller in scope today).
bool LoomPerks_HasArmorMastery(Player const* player);

#endif // MOD_LOOM_PERK_EFFECTS_H
