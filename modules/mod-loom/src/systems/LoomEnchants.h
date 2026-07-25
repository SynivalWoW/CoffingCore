/*
 * mod-loom — LoomEnchants.h
 *
 * Project Ascension "Mystic Enchants" — a COLLECTIBLE enchant system that coexists
 * with the bespoke item-affix system (mod-loom-loot). The collection (learned
 * enchants) is ACCOUNT-WIDE; the applied loadout (which enchant in which mystic
 * slot) is PER-CHARACTER. Currencies are REAL items (Untarnished Mystic Scroll
 * 97884, Mystic Extract 97887, Mark of Ascension 97888).
 *
 * Speaks the AAM0x9 transport to the Ascension_EnchantCollection client UI
 * (opcodes 2300-2311; see LoomComm.h). Write path is fully server-simulated via
 * LoomNet opcodes (no spell-script / DBC import). v1 ships a capped "active"
 * catalog (Loom.Enchants.CatalogLimit) because the full PTR catalog (6110 rows)
 * is too large to stream over addon messages at once.
 */
#ifndef MOD_LOOM_ENCHANTS_H
#define MOD_LOOM_ENCHANTS_H

void AddSC_loom_enchants();

#endif // MOD_LOOM_ENCHANTS_H
