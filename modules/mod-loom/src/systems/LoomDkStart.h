#ifndef MOD_LOOM_DK_START_H
#define MOD_LOOM_DK_START_H

// Death Knight level-1 start — relocates a new DK to its RACE's normal level-1 newbie zone
// (C++ first-login teleport, no playercreateinfo rewrite), sets level 1, grants 4 Runecloth Bags, and equips
// the no-XP heirloom-scaling DK set (95xxx). Runs once per character. Gated by Loom.DkStart.Enable.
// See COFFINGQUEST_DK_STARTZONE_PLAN.md.
void AddSC_loom_dkstart();

#endif
