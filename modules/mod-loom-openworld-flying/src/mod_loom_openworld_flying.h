/*
 * mod-loom-openworld-flying — Skies of Azeroth
 *
 * Enables flying mounts in the two classic continents — Eastern Kingdoms
 * (map 0) and Kalimdor (map 1) — gated behind a learnable passive marker
 * spell, the "Skies of Azeroth" certificate. This is the Azeroth analogue of
 * Cold Weather Flying (spell 54197), which gates Northrend (map 571) flight.
 *
 * Outland (map 530) and Northrend (map 571) keep their stock behaviour and are
 * never touched by this module.
 *
 * Shared constants live here so the SQL author and the C++ stay in lock-step.
 */

#ifndef MOD_LOOM_OPENWORLD_FLYING_H
#define MOD_LOOM_OPENWORLD_FLYING_H

#include "Define.h"

namespace LoomOpenWorldFlying
{
    // ── Identity constants (must match data/sql/db-world/base/*.sql) ──────────
    //
    // Marker spell — a learnable, hidden passive (SPELL_EFFECT_APPLY_AURA /
    // SPELL_AURA_DUMMY). Owning it (HasSpell) is what unlocks Azeroth flight.
    // Relocated 2026-06-24 to 600350: 600300 COLLIDED with mod-loom-loot's
    // "Imbue Affix (Tier 1)" (affix block 600300-600304), so the Certificate was
    // teaching the affix spell instead of the flight marker. 600350 is verified free.
    // Pairs with the FIXED spell_dbc/item SQL (out/flying_dbc_stage/CORRECTED_module).
    constexpr uint32 SPELL_SKIES_OF_AZEROTH = 600350;

    // Certificate of Azeroth Flight — the teaching tome (item_template 600300).
    // Documented here for cross-reference; the C++ does not need the item id.
    constexpr uint32 ITEM_CERTIFICATE_OF_AZEROTH_FLIGHT = 600300;

    // The two classic continents this module unlocks. (Prefixed AZ_ to avoid a
    // clash with the core's global MAP_EASTERN_KINGDOMS / MAP_KALIMDOR enum.)
    constexpr uint32 AZ_MAP_EASTERN_KINGDOMS = 0;
    constexpr uint32 AZ_MAP_KALIMDOR         = 1;
}

#endif // MOD_LOOM_OPENWORLD_FLYING_H
