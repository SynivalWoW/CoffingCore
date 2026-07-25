-- Ascension_CharacterAdvancement English strings. Ascension normally ships these; the port never
-- included a Locales file, so the UI showed raw keys (RESET_BUILD, CHOOSE_A_PRIMARY_STAT, ...). Each is
-- guarded with `or` so any already-defined WoW/addon global keeps its value and only the missing ones
-- get an English default. Loaded FIRST by the .toc so the UI resolves them.

RESET_BUILD              = RESET_BUILD              or "Reset Build"
SHARE_BUILD              = SHARE_BUILD              or "Share Build"
IMPORT_BUILD             = IMPORT_BUILD             or "Import Build"
CHOOSE_A_PRIMARY_STAT    = CHOOSE_A_PRIMARY_STAT    or "Choose a Primary Stat"
PRIMARY_STAT             = PRIMARY_STAT             or "Primary Stat"
SAVE_CHANGES             = SAVE_CHANGES             or "Save Changes"
RESET_ALL_TALENTS        = RESET_ALL_TALENTS        or "Reset All Talents"
UNSPENT_TALENT_POINTS    = UNSPENT_TALENT_POINTS    or "Unspent Points"
LOCK_SPELL               = LOCK_SPELL               or "Lock Spell"
UNLOCK_SPELL             = UNLOCK_SPELL             or "Unlock Spell"
HIDE_RARITIES            = HIDE_RARITIES            or "Hide Rarities"
SHOW_RARITIES            = SHOW_RARITIES            or "Show Rarities"
SHOW_POSSIBLE_SWAPS      = SHOW_POSSIBLE_SWAPS      or "Show Possible Swaps"
ENTER_SPEC_NAME_HELP     = ENTER_SPEC_NAME_HELP     or "Enter a name for this spec"
ADD_CORE                 = ADD_CORE                 or "Add Core"
ADD_EMPOWERING           = ADD_EMPOWERING           or "Add Empowering"
ADD_OPTIMAL              = ADD_OPTIMAL              or "Add Optimal"
ADD_SYNERGISTIC          = ADD_SYNERGISTIC          or "Add Synergistic"
CA_ABILITY_MASTERIES     = CA_ABILITY_MASTERIES     or "Ability Masteries"
CA_ABILITY_MASTERIES_DESC= CA_ABILITY_MASTERIES_DESC or "Upgrade your learned abilities."
CA_TRAITS_TITLE          = CA_TRAITS_TITLE          or "Traits"
CA_TRAITS_DESC           = CA_TRAITS_DESC           or "Passive traits for your build."
CA_MARK_FOR_SWAP         = CA_MARK_FOR_SWAP         or "Mark for Swap"
CA_SWAP_BLUE             = CA_SWAP_BLUE             or "Swap"
CA_BROWSER_ADD_SUGGESTION_OVERRIDE    = CA_BROWSER_ADD_SUGGESTION_OVERRIDE    or "Add Suggestion"
CA_BROWSER_REMOVE_SUGGESTION_OVERRIDE = CA_BROWSER_REMOVE_SUGGESTION_OVERRIDE or "Remove Suggestion"
CA_CLEAR_ALL_SUGGESTION_OVERRIDES     = CA_CLEAR_ALL_SUGGESTION_OVERRIDES     or "Clear All Suggestions"
CA_POINTS_GLOBAL_STRING  = CA_POINTS_GLOBAL_STRING  or "Points"
CA_GATE_TOOLTIP_FORMAT_GLOBAL = CA_GATE_TOOLTIP_FORMAT_GLOBAL or "Requires %d points spent."
CA_GATE_TOOLTIP_FORMAT_LOCAL  = CA_GATE_TOOLTIP_FORMAT_LOCAL  or "Requires %d points spent in this tab."
CA_LEARN_SPELLS_UP_TO_LEVEL   = CA_LEARN_SPELLS_UP_TO_LEVEL   or "Learn spells up to level %d"
CA_TALENTS_GRANT_UP_TO_LEVEL  = CA_TALENTS_GRANT_UP_TO_LEVEL  or "Grants talents up to level %d"
CA_TALENTS_UNLOCK_AT_LEVEL    = CA_TALENTS_UNLOCK_AT_LEVEL    or "Unlocks at level %d"
MY_SPECS_TAB_TITLE       = MY_SPECS_TAB_TITLE       or "My Specs"
MY_SPELLS_TAB_TITLE      = MY_SPELLS_TAB_TITLE      or "My Spells"
S_ABILITIES              = S_ABILITIES              or "Abilities"
S_TALENTS                = S_TALENTS                or "Talents"
SPELL_BROWSER_TAB        = SPELL_BROWSER_TAB        or "Spells"
TALENT_BROWSER_TAB       = TALENT_BROWSER_TAB       or "Talents"
SUMMARY_SPEC_TAB         = SUMMARY_SPEC_TAB         or "Summary"
MASTERY_TAB              = MASTERY_TAB              or "Masteries"
BROWSER_TAB              = BROWSER_TAB              or "Browser"
TALENT_ESSENCE           = TALENT_ESSENCE           or "Transcendent Essence"
SPELL_RANK_FIND_TRAINER  = SPELL_RANK_FIND_TRAINER  or "Find a trainer to learn this rank."
SPELL_RANK_AVAILABLE     = SPELL_RANK_AVAILABLE     or "Available"

-- The class tabs the Character Advancement UI iterates (undefined in the port; Ascension ships it).
-- Strings MUST match the `class` values streamed from the server (mod_loom_advancement_entries.class):
-- "DeathKnight" (no space), "Mage", etc. Order mirrors the reference tab row.
CHARACTER_ADVANCEMENT_CLASS_ORDER = CHARACTER_ADVANCEMENT_CLASS_ORDER or {
    "DeathKnight", "Druid", "Hunter", "Mage", "Paladin",
    "Priest", "Rogue", "Shaman", "Warlock", "Warrior", "Monk",
}
