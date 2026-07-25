# Staged CoA (Conquest of Azeroth) content — from the Ascension PTR

Mined 2026-06-01 from `C:\Ascension\Launcher\resources\ascension-ptr` (PTR DBCs
extracted to `C:\MPQ Editor\Ascension_Extracted\PTR_DBFilesClient`). These are the
**FULL** catalogs — they reference Ascension custom spells CoffingQuest does not
have yet, so they are **staged** (not auto-loaded) until those spells are ported.

The **stock** halves are already LIVE (auto-applied, no port needed):
- `data/sql/db-world/base/mod_loom_advancement_grid_world.sql` — **3,029** castable nodes
- `data/sql/db-world/base/mod_loom_enchants_world.sql` — **250** castable mystic enchants

## What's staged here
| File | Contents |
|------|----------|
| `mod_loom_advancement_grid_FULL_world.sql` | **11,988** CoA advancement nodes (16,477 spell rows) |
| `mod_loom_enchants_FULL_world.sql` | **6,110** mystic enchants |
| `spells_to_port.txt` | 9,572 advancement spell ids not on CoffingQuest |
| `affix_spells.txt` | 7 M+ affix proc spell ids (Sanguine/Raging/Necrotic etc.) |
| `spells_to_port_ALL.txt` | **15,397** combined spell ids to port |
| `coa_spell_manifest.csv` | id,name,icon for every spell to port (from PTR Spell.dbc) |

## To enable the full CoA content (the spell-import step)
The PTR `Spell.dbc` is **standard 3.3.5 layout (234 fields)**, so its custom spells
port directly. Use the **Retroport toolkit** (`Retroport Program\`, already installed)
pointed at the PTR DBCs:

1. **Client `Spell.dbc`** — merge the `spells_to_port_ALL.txt` records from
   `PTR_DBFilesClient/Spell.dbc` into CoffingQuest's `DBC Files/Spell.dbc`
   (+ matching `SpellIcon.dbc` rows). Repack into the client patch MPQ.
2. **Server `spell_dbc`** — generate AC `spell_dbc` INSERTs for the same ids
   (Retroport handles the 234-field DBC → AC column reduction). Apply to world DB.
3. **Then** apply the `*_FULL_world.sql` files (drop them into
   `data/sql/db-world/base/`) — the full grid + enchants now resolve.

> Why staged and not hand-merged here: a 15,397-spell binary `Spell.dbc` merge +
> `spell_dbc` schema-reduction is exactly the Retroport toolkit's job; hand-rolling
> it risks corrupting records. The manifest + id lists are the toolkit's inputs.

## M+ affix procs (Sanguine / Raging / Necrotic)
`affix_spells.txt` holds the 7 CoA affix spell ids. Once ported (step 1-2), wire
them in `LoomMythicPlus.cpp` (the scaling affixes Fortified/Tyrannical/Bolstering
are already live; the procs were left documented pending these spells).

## Regeneration
- Grids: `Ascension_Extracted/_gen_grid_ptr.py`
- Enchants/affixes/manifest: `Ascension_Extracted/_gen_enchants_ptr.py`
- PTR DBC extract: `Ascension_Extracted/_extract_ptr_dbc.py`
