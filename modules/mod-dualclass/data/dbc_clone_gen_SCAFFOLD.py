"""
mod-dualclass — dbc_clone_gen.py

SCAFFOLD, NOT A FINISHED TOOL. This is the next phase, explicitly not
completed in this delivery — it requires your actual Spell.dbc /
spell_template export pipeline (the one already built for your 4th
talent trees) to produce real, compileable clone entries. Wiring this
against your specific toolbox path was out of scope for the initial
module build; this file documents exactly what it needs to do so you
(or a follow-up session) can finish it against your real DBC tooling.

WHAT THIS MUST DO, PHASE BY PHASE:

1. SPELL GRANT CLONES (120 total, dualclass_spell_grants)
   For each row in dualclass_spell_grants:
     a. Look up source_spell_id in your extracted Spell.dbc / spell_template
        to pull base effect data (damage coefficients, effect types,
        icon, cast time, cooldown, range, etc.)
     b. REWRITE resource cost: the donor class's native resource
        (Runic Power, Energy, Focus, Rage, Mana) must be converted to
        a cost in the RECEIVING player's resource. This is NOT a fixed
        global ratio — it must be computed PER (secondary_class,
        eventual primary_class) pairing, because "1 Rune-equivalent"
        does not cost the same mana for a Mage as it does Rage for a
        Warrior at comparable power budgets. Recommend: derive from
        existing itemized DPS/HPS-per-resource-point tables you already
        maintain for your 4th talent trees, if those exist; otherwise
        this needs manual balance passes per combo, not a formula.
     c. Assign a new spell_id in your CUSTOM ID RANGE (confirm the
        range you reserve for CoffingQuest custom spells — do NOT
        guess a range here, pull it from your existing custom spell ID
        allocation ledger to avoid collision with prior clones like
        mod-synival-paragon or the 4th talent trees).
     d. Write the new row to spell_dbc (or your CSV pipeline's
        intermediate format) AND to spell_template / spell.dbc export
        depending on which your build pipeline consumes.
     e. UPDATE dualclass_spell_grants.cloned_spell_id with the new ID.

2. COMBO BUFF CLONES (90 total, dualclass_combo_buffs)
   For each row in dualclass_combo_buffs:
     a. Create a new aura-only spell: SPELL_AURA type matching the
        archetype (e.g. STAT_PCT -> SPELL_AURA_MOD_STAT with a %
        modifier via SPELL_AURA_MOD_PERCENT_STAT, not flat MOD_STAT).
     b. Duration: per the runtime design in DualClassProximity.cpp,
        this must be SHORT + refreshed every tick, NOT infinite (-1).
        Recommended duration = (DualClass.ProximityTickMs / 1000) + 5
        seconds buffer, e.g. 8000ms at the default 3000ms tick. If you
        change the tick interval in conf, this generation pass must be
        re-run to match, or buffs will flicker (duration < tick gap) or
        feel non-permanent (duration far exceeds tick gap, visible
        decay countdown despite constant refresh).
     c. Assign new spell_id (same custom range caveat as above).
     d. UPDATE dualclass_combo_buffs.spell_id with the new ID.
     e. Once BOTH buffs in a combo have real spell_id values, write the
        actual spell_group / spell_group_stack_rules rows using
        spell_group_id as the group key and
        SPELL_GROUP_STACK_RULE_EXCLUSIVE_FROM_SAME_CASTER as the rule —
        see dualclass_spell_groups.sql (generated in step 3 below).

3. NATIVE spell_group / spell_group_stack_rules SQL
   Once buff spell IDs exist, generate:
     INSERT INTO spell_group (id, name) VALUES (<spell_group_id>, '<ComboName> Buff Group');
     INSERT INTO spell_group_spell (group_id, spell_id) VALUES (<spell_group_id>, <buffA_spell_id>), (<spell_group_id>, <buffB_spell_id>);
     INSERT INTO spell_group_stack_rules (group_id, stack_rule) VALUES (<spell_group_id>, 2); -- SPELL_GROUP_STACK_RULE_EXCLUSIVE_FROM_SAME_CASTER = 2, VERIFY against your build's SharedDefines.h enum before using this literal

4. CharTitles.dbc ENTRIES (45 total, one per combo)
   For each row in dualclass_combo_names:
     a. Add a new CharTitles.dbc row: name pattern should read naturally
        as "the <ComboName>" or "<ComboName>" depending on your
        existing title grammar convention — VERIFY against how your
        other custom titles are phrased before generating all 45, so
        they read consistently (this file does not assume which
        convention CoffingQuest uses).
     b. Requires client-side patch distribution (same MPQ pipeline as
        the GlueXML patch) since CharTitles.dbc is a client file.
     c. UPDATE dualclass_combo_names.title_id with the new bit_index /
        row ID once assigned.

THIS SCRIPT INTENTIONALLY DOES NOT HARDCODE:
  - Your custom spell ID range (must come from your allocation ledger)
  - Resource conversion ratios (requires balance data you maintain)
  - CharTitles.dbc bit_index assignment mechanics (depends on your DBC
    editing tool — Keira3, WDBX, or your Python retroport tool)

Run this only after filling in the CONFIG section below against your
actual toolbox paths and ID ranges.
"""

import sys

# ============================================================
# CONFIG — MUST BE FILLED IN BEFORE RUNNING. Placeholder values
# below will cause the script to refuse to run (see main() guard).
# ============================================================

CUSTOM_SPELL_ID_RANGE_START = None  # e.g. 60000 -- PULL FROM YOUR ALLOCATION LEDGER, DO NOT GUESS
CUSTOM_SPELL_ID_RANGE_END = None
SPELL_DBC_EXPORT_PATH = None        # path to your existing 4th-talent-tree DBC gen tool's input/output format
CHARTITLES_DBC_PATH = None          # path to extracted CharTitles.dbc for editing

WORLD_DB_HOST = "127.0.0.1"
WORLD_DB_NAME = "acore_world"       # confirmed live target per project preferences
WORLD_DB_USER = None                # fill in
WORLD_DB_PASS = None                # fill in


def main():
    missing = [name for name, val in [
        ("CUSTOM_SPELL_ID_RANGE_START", CUSTOM_SPELL_ID_RANGE_START),
        ("CUSTOM_SPELL_ID_RANGE_END", CUSTOM_SPELL_ID_RANGE_END),
        ("SPELL_DBC_EXPORT_PATH", SPELL_DBC_EXPORT_PATH),
        ("CHARTITLES_DBC_PATH", CHARTITLES_DBC_PATH),
        ("WORLD_DB_USER", WORLD_DB_USER),
        ("WORLD_DB_PASS", WORLD_DB_PASS),
    ] if val is None]

    if missing:
        print("REFUSING TO RUN — the following CONFIG values are unset:")
        for name in missing:
            print(f"  - {name}")
        print("\nThis script is a scaffold. Fill in CONFIG against your actual")
        print("toolbox before running. See module docstring for what each")
        print("phase (spell clones, buff clones, spell_group SQL, CharTitles)")
        print("needs to produce.")
        sys.exit(1)

    print("Config populated — proceeding is not yet implemented.")
    print("This scaffold defines the contract; implement phases 1-4")
    print("against your specific DBC/CSV pipeline (the one used for the")
    print("4th talent trees) before this produces usable output.")


if __name__ == "__main__":
    main()
