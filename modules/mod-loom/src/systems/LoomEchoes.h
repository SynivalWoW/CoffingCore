/*
 * mod-loom — LoomEchoes.h
 *
 * Project Ebonhold "Shattered Reflections" — the roguelike perk system. As you level (each level
 * = one pick), you are offered three reflection cards and choose one; reflections are stacking
 * passive auras drawn from the world `mod_loom_echoes` catalog (generated from the
 * client PerkDatabase). Reflections are run-scoped (wiped when the character resets to
 * level 1, e.g. on Prestige) EXCEPT reflections "locked" into permanent slots, which
 * persist across runs. The number of permanent slots = character_loom_embers
 * .max_permanent, unlocked by Rune Ember milestones (owned by LoomEconomy).
 *
 * Speaks the AAM0x9 transport (LoomComm) to the ProjectEbonhold perks client:
 *   CS 16 choice req | 17 select | 18 granted req | 27 reroll | 30 lock | 31 unlock
 *      203 banish | 207 freeze | 204/205 dev add/remove stack | 315 unlearn
 *   SS 16 choice | 1000 select-result | 18 granted | 103 banish-replacement
 *      104 freeze-result | 206 dev-status | 515 unlearn-result
 */
#ifndef MOD_LOOM_ECHOES_H
#define MOD_LOOM_ECHOES_H

void AddSC_loom_echoes();

#endif // MOD_LOOM_ECHOES_H
