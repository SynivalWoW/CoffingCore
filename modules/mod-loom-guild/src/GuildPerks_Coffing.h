/*
 * mod-guild-levels — CoffingQuest-themed perk gates (by guild level).
 *
 * Drops alongside GuildPerks.h and follows the same model: pure, header-only
 * level-gated functions the enforcement hooks call. No client trust, no data
 * tables — perks unlock automatically at a guild level (Cataclysm-style).
 *
 * These slot into the 1-25 ladder in the gaps the stock Cataclysm perks leave.
 * Each perk's enforcement point lives in the system it themes (see the design
 * notes); the gate here is the single source of truth for "is it active".
 *
 * NOTE: perks that theme a still-in-development system (Manastorm, Mystic
 * Enchants, Vanity, Advancement) are forward-declared here; their hook lands
 * when that system goes live. Perks on systems that already ship (production,
 * expeditions, treasury) are enforceable now.
 */

#ifndef MOD_GUILD_LEVELS_COFFING_PERKS_H_
#define MOD_GUILD_LEVELS_COFFING_PERKS_H_

#include "Define.h"

namespace CoffingPerks
{
// ---- L3  Industrious Halls — stronghold production rate (village production) ----
inline bool  HasIndustriousHalls(uint8 lvl)        { return lvl >= 3; }
inline float ProductionRateMultiplier(uint8 lvl)   { return HasIndustriousHalls(lvl) ? 1.10f : 1.0f; }

// ---- L7  Stormwardens — reduced Manastorm affix damage taken (Manastorm) ----
inline bool  HasStormwardens(uint8 lvl)            { return lvl >= 7; }
inline float ManastormAffixDamageMultiplier(uint8 lvl) { return HasStormwardens(lvl) ? 0.90f : 1.0f; }

// ---- L9  Attuned Forge — cheaper Mystic Catalyst tier-ups (Mystic Enchants) ----
inline bool  HasAttunedForge(uint8 lvl)            { return lvl >= 9; }
inline float MysticCatalystCostMultiplier(uint8 lvl) { return HasAttunedForge(lvl) ? 0.85f : 1.0f; }

// ---- L11 Resonant Bloodline — increased Echo drop rate in Manastorm (Echoes) ----
inline bool  HasResonantBloodline(uint8 lvl)       { return lvl >= 11; }
inline float EchoDropMultiplier(uint8 lvl)         { return HasResonantBloodline(lvl) ? 1.15f : 1.0f; }

// ---- L12 Tempest Tithe — % of members' Manastorm currency also feeds treasury ----
//      (the standout: routes Manastorm income into the shared stronghold economy)
inline bool  HasTempestTithe(uint8 lvl)            { return lvl >= 12; }
inline float TempestTithePct(uint8 lvl)            { return HasTempestTithe(lvl) ? 0.10f : 0.0f; }

// ---- L13 Shared Codex — cheaper Ability/Talent Essence (Advancement panel) ----
inline bool  HasSharedCodex(uint8 lvl)             { return lvl >= 13; }
inline float EssenceCostMultiplier(uint8 lvl)      { return HasSharedCodex(lvl) ? 0.90f : 1.0f; }

// ---- L17 Veteran Expeditioners — +success chance on expeditions (flat % points) ----
inline bool  HasVeteranExpeditioners(uint8 lvl)    { return lvl >= 17; }
inline uint8 ExpeditionSuccessBonus(uint8 lvl)     { return HasVeteranExpeditioners(lvl) ? 10 : 0; }

// ---- L19 Guild Collectors — chance a member's Vanity unlock shares guild-wide ----
inline bool  HasGuildCollectors(uint8 lvl)         { return lvl >= 19; }
inline uint8 GuildCollectorShareChance(uint8 lvl)  { return HasGuildCollectors(lvl) ? 25 : 0; }

// ---- L21 War Chest — daily Coins stipend into the treasury, scaling with level ----
inline bool   HasWarChest(uint8 lvl)               { return lvl >= 21; }
inline uint32 WarChestDailyStipend(uint8 lvl)      { return HasWarChest(lvl) ? uint32(lvl) * 50u : 0u; }

// ---- L23 Echo Surge — members begin Manastorm runs with one random common Echo ----
inline bool HasEchoSurge(uint8 lvl)                { return lvl >= 23; }

// ---- L24 Master Enchanters — chance a Catalyst tier-up grants +2 instead of +1 ----
inline bool  HasMasterEnchanters(uint8 lvl)        { return lvl >= 24; }
inline uint8 MasterEnchanterDoubleChance(uint8 lvl){ return HasMasterEnchanters(lvl) ? 10 : 0; }

} // namespace CoffingPerks

#endif // MOD_GUILD_LEVELS_COFFING_PERKS_H_
