/*
 * mod-loom — LoomObjectives.h
 *
 * Project Ebonhold "Run Objectives" — the Objectives Board proposal/select/track
 * loop plus the Unstuck service. Three kill-N-creatures proposal cards are rolled
 * from level-appropriate creature spawns in the player's current zone; selection
 * arrives as a 0-BASED index into the ordered proposal list (so the order is
 * persisted per slot 0..2); kill progress is tracked on creature kills; completion
 * pays Rune Embers (Loom::Economy::Grant) + gold. Reroll charges the client's
 * gold formula: level^2*15 + level*100 copper.
 *
 * Speaks the AAM0x9 transport (LoomComm) to the Loom objectives client:
 *   CS 200 proposals req | 201 select (0-based index) | 206 reroll
 *      202 unstuck (REQUEST_UNLOCK_PLAYER)
 *   SS 101 proposals | 102 current objective ("" = none) | 900 player-is-blocked
 */
#ifndef MOD_LOOM_OBJECTIVES_H
#define MOD_LOOM_OBJECTIVES_H

void AddSC_loom_objectives();

#endif // MOD_LOOM_OBJECTIVES_H
