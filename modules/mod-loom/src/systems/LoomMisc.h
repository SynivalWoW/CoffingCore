/*
 * mod-loom — LoomMisc.h
 *
 * Ebonhold miscellaneous quality-of-life systems for the Loom addon:
 *   (a) Addon version check    — CS 29  -> SS 33 (mismatch ONLY)
 *   (b) GM ticket creation     — CS 320 -> SS 520 ("OK,<id>" / "FAIL,<reason>")
 *   (c) Spec switch / current  — CS 23 / CS 24 -> SS 32 (maps spec index 1..5
 *       onto the skill-tree active loadout; CS 25 reset is owned by LoomSkillTree)
 *   (d) Intensity meter        — CS 22 / CS 32 -> SS 30 "<value>;<reaper>;<cd>"
 *   (e) Action tracker         — CS 600 -> SS 700 "<actionId>,<count>,<nextReset>"
 *       + paid instance reset  — CS 601 -> SS 701 "<code>,<cost>"
 */
#ifndef MOD_LOOM_MISC_H
#define MOD_LOOM_MISC_H

void AddSC_loom_misc();

#endif // MOD_LOOM_MISC_H
