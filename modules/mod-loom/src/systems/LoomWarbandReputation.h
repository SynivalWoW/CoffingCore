/*
 * mod-loom — LoomWarbandReputation.h
 *
 * Warbands Phase 6/7: account-wide reputation mirror. Phase 6 ships custom-CQ-
 * faction sync only (mod_loom_warband_tracked_factions.is_custom = 1); stock
 * Blizzard factions (is_custom = 0) are a deliberately separate, PTR-verified
 * follow-up phase per COFFINGQUEST_WARBANDS_PLAN.md §3.4 — do not add is_custom
 * = 0 rows to the tracked-factions table until that phase's own verification
 * pass is complete.
 */
#ifndef MOD_LOOM_WARBAND_REPUTATION_H
#define MOD_LOOM_WARBAND_REPUTATION_H

void AddSC_loom_warband_reputation();

#endif // MOD_LOOM_WARBAND_REPUTATION_H
