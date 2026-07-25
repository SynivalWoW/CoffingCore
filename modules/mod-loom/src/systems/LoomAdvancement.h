/*
 * mod-loom — LoomAdvancement.h
 *
 * Character Advancement — the Ascension classless ability grid. The world DB
 * holds the catalog (mod_loom_advancement_categories / _qualities / _entries /
 * _entry_spells); each character buys entry ranks with Ability Essence
 * (1278048) and Talent Essence (1278049) — items flagged as 3.3.5a currency
 * tokens (CurrencyTypes 901/902), so they live in the Currency tab not the bags
 * — granted per level. Learning a rank teaches that rank's spell and unteaches
 * the previous rank's spell.
 * Entries can be locked to protect them from unlearn / mass-respec.
 *
 * Speaks the AAM0x9 transport (LoomComm) to !LoomAscensionShim/advancement.lua:
 *   CS 2100 catalog req | 2101 known req | 2102 learn | 2103 unlearn
 *      2104 lock "<entry>,<1|0>" | 2105 inspect "<name>" | 2106 apply build
 *   SS 2100 catalog | 2101 known | 2102 action result | 2105 inspect
 */
#ifndef MOD_LOOM_ADVANCEMENT_H
#define MOD_LOOM_ADVANCEMENT_H

void AddSC_loom_advancement();

#endif // MOD_LOOM_ADVANCEMENT_H
