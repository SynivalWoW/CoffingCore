/*
 * mod-loom — LoomWarbands.h
 *
 * Warbands — the account-wide progression umbrella (WoW: The War Within
 * inspired). Phase 1 scope: the shared-gold ledger (account_loom_warband_gold)
 * and the Realm Bank tab-purchase gate (account_loom_warband_bank_tabs). Later
 * phases (Currency/Reputation/XP-bonus) extend this same file — see
 * COFFINGQUEST_WARBANDS_PLAN.md for the full build order.
 *
 * The Bank tab of the client panel is a thin aggregation over THREE existing
 * opcode bands, not a new storage system of its own:
 *   - Vault / Resource Bank      CS 60-63 / SS 110-111 (LoomResourceBank.cpp, unchanged)
 *   - Realm Bank                 CS 50-55 / SS 105-107 (LoomRealmBank.cpp) +
 *                                 CS 2033 deposit (Warbands Phase 1 addition)
 *   - Warband gold + tab unlocks CS 2026-2029 / SS 2036 (this file)
 */
#ifndef MOD_LOOM_WARBANDS_H
#define MOD_LOOM_WARBANDS_H

#include "Define.h"

// Shared with LoomRealmBank.cpp's tab-access gate — how many of the 5 Realm
// tabs this account has purchased. 0/no-row accounts default to 1 (free tab).
uint32 LoomWarbands_TabsUnlocked(uint32 accountId);

// Shared with LoomWarbandsCacheExporter.cpp — Phase 4's XP mentor alt-count
// (in-memory cache, recomputed live from `characters` on a miss; see
// CachedAltCount()/RecomputeAltCount() in this file).
uint32 LoomWarbands_GetCachedAltCount(uint32 accountId);

// Shared with LoomWarbandsCacheExporter.cpp — the copper cost of the NEXT tab
// an account with `tabsUnlocked` already purchased would pay (see NextTabCost()
// in this file; single source of truth for the cost curve).
uint64 LoomWarbands_GetNextTabCost(uint32 tabsUnlocked);

// Shared with LoomWarbandsCacheExporter.cpp — the XP mentor bonus percent for
// a given alt count (see MentorBonusPct() in this file).
uint32 LoomWarbands_GetMentorBonusPct(uint32 altCount);

void AddSC_loom_warbands();

#endif // MOD_LOOM_WARBANDS_H
