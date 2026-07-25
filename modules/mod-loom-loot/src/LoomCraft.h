#ifndef LOOM_CRAFT_H
#define LOOM_CRAFT_H

/*
 * mod-loom-loot — CoffingQuest Crafting Suite (WS5)
 *
 * Self-contained server-side crafting mechanisms. Lives INSIDE mod-loom-loot
 * but touches none of the mod-loom CORE files (LoomComm / LoomPrestige /
 * LoomSkillTree / LoomCoA / loader.cpp). mod-loom-loot is standalone, so this
 * module uses its OWN addon-message prefix ("CQPROF1") with its own
 * ServerScript packet intercept — it never reads another module's headers.
 *
 * Provides:
 *   1. Inventory-action buttons (Disenchant-all / Mill-all / Prospect-all)
 *      driven by the CoffingQuest_Professions client addon over a self-whisper
 *      addon message, plus a fallback gossip NPC (entry 710900).
 *   2. Craft-doubler tome (marker spell): OnPlayerCreateItem doubles output
 *      and 25%-refunds reagents for ALL professions.
 *   (Quality-tier consumables (3) and affix enchants (4) are wired in SQL +
 *    mod-item-upgrade; recipes (5) are SQL data. See the .cpp + data/ + docs.)
 *
 * ----------------------------------------------------------------------------
 * ID NAMESPACING (cross-module collision guard)
 *   Existing reserved (do not reuse):
 *     - mod-loom-loot marker/bypass spells:  60010, 60011
 *     - mod-loom-loot cosmetic passives:     600100 - 600105
 *     - mod-loom-loot acore_string:          51000 - 51019
 *     - mod-flightmaster-whistle item:       70000
 *     - mod-item-upgrade stats (default):    1 .. ~64 (small ints)
 *
 *   CHOSEN for the crafting suite (all clear of the above):
 *     - Spells (recipes / learn / markers / enchant-apply): 610000 - 610999
 *     - Items  (tomes / craftables / consumables):          710000 - 710999
 *     - acore_string:                                       51100 - 51199
 *     - mod_item_upgrade_stats quality-tier rows:           9000  - 9099
 * ----------------------------------------------------------------------------
 */

#include "Define.h"
#include <cstdint>

namespace LoomCraft
{
    // ------------------------------------------------------------------ //
    // Addon transport
    // ------------------------------------------------------------------ //
    // The client addon sends a self-whisper with LANG_ADDON; the addon API
    // packs "<prefix>\t<message>" into the chat body. We match on the prefix
    // token below. Keeping the prefix in the body (rather than relying on the
    // 3.3.5 prefix-registration channel) makes the intercept format-stable.
    static constexpr char const* ADDON_PREFIX = "CQPROF1";

    // Sub-commands the addon may send after the prefix+TAB.
    static constexpr char const* CMD_DISENCHANT_ALL = "DEALL";
    static constexpr char const* CMD_MILL_ALL       = "MILLALL";
    static constexpr char const* CMD_PROSPECT_ALL   = "PROSPECTALL";
    static constexpr char const* CMD_PING           = "PING";

    // ------------------------------------------------------------------ //
    // Skill line IDs (SkillLine.dbc) — professions in scope
    // ------------------------------------------------------------------ //
    enum ProfessionSkills : uint32
    {
        SKILL_ENCHANTING    = 333,
        SKILL_JEWELCRAFTING = 755,
        SKILL_INSCRIPTION   = 773,
        SKILL_BLACKSMITHING = 164,
        SKILL_LEATHERWORKING= 165,
        SKILL_ALCHEMY       = 171,
        SKILL_TAILORING     = 197,
        SKILL_ENGINEERING   = 202
    };

    // ------------------------------------------------------------------ //
    // Marker spell — the Craft-Doubler tome teaches this passive. Presence
    // is checked in OnPlayerCreateItem.
    // ------------------------------------------------------------------ //
    enum MarkerSpells : uint32
    {
        SPELL_CRAFT_DOUBLER = 610001   // "Loom Artisan's Multiplication" passive
    };

    // Craft-doubler behaviour tuning.
    static constexpr uint32 CRAFT_REAGENT_REFUND_CHANCE = 25;  // percent

    // ------------------------------------------------------------------ //
    // Quality-tier consumable -> mod_item_upgrade_stats stat ids.
    // The consumables (item ids 710600 / 710601) carry a CREATE_ITEM-free
    // "use" spell that the LoomCraftItemScript intercepts; on use it asks
    // mod-item-upgrade to apply the matching all-stat percent to the targeted
    // equipped item. The percent is what the suite advertises (+25% / +50%).
    // ------------------------------------------------------------------ //
    static constexpr float QUALITY_TIER_PCT_LOW  = 25.0f;
    static constexpr float QUALITY_TIER_PCT_HIGH = 50.0f;

    // ------------------------------------------------------------------ //
    // Inventory scan bounds helper — shared by the *-all handlers.
    // ------------------------------------------------------------------ //
    // (Implemented in LoomCraft.cpp; declared here for the gossip + script.)

    // Entry point used by loader registration.
    // (Registration itself happens in mod_loom_loot.cpp's AddSC.)
}

// Registration hook (called from AddSC_mod_loom_loot in mod_loom_loot.cpp).
void AddSC_loom_craft();

#endif // LOOM_CRAFT_H
