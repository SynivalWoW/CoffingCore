# mod-dualclass

CoffingQuest custom AzerothCore 3.3.5a module. Grants a player a
secondary class's signature abilities and a toggleable, proximity-based
combo buff, with a lore-based dual-class display name shown in-game and
(via client patch) at character select.

## What's actually finished vs. what needs your follow-up

**Finished, compile-ready (pending one verification flag, see below):**
- Full DB schema (world + characters)
- 45 collision-free combo names, 120 signature abilities, 90 combo buffs — all reference data generated and INSERT-ready
- `DualClassMgr` — assignment state, grant ledger, combo lookup
- `DualClassProximity` — 500yd/3s-tick scan, Option A (first-source-wins) ownership
- GM/player command interface (`.dualclass set/remove/list/toggle`)
- Login/logout/level-up hooks, config file, module loader
- Tier 1 (forced CharTitles.dbc title) and Tier 2 (UnitClass shadow + GlueXML character-select patch) display layers

**NOT finished — explicitly scaffolded, not faked:**
- `data/dbc_clone_gen_SCAFFOLD.py` — the actual DBC/spell clone generation pass. Every `cloned_spell_id` and buff `spell_id` in the SQL data files is `0` on purpose. This requires your custom spell ID allocation range, your resource-conversion balance data, and your CharTitles.dbc title-grammar convention — none of which I have or should guess. See the docstring in that file for the exact 4-phase contract it needs to fulfill.
- Until that pass runs and updates `cloned_spell_id`/`spell_id`/`title_id` in the DB, `DualClassMgr`'s loaders will log errors and skip any row with `0`, so the module will load safely but grant nothing — it fails closed, not open.

## One low-confidence component, flagged not hidden

`DualClassAddonComm.cpp` intercepts a client whisper body of `"REQUEST_STATE"` via `PlayerScript::OnPlayerChat` as the addon-comm bridge for Tier 2. I don't have high confidence this is the correct hook on your exact AC branch for `CHAT_MSG_ADDON` traffic — some branches expose a dedicated addon-message hook, others require raw opcode registration. **Verify against your actual `ScriptMgr.h` before compiling this file specifically.** Everything else in the module was checked against confirmed AC conventions (verified the loader/`AddSC_`/`OnBeforeConfigLoad` pattern against the official create-a-module doc mid-build rather than assuming).

## Install order

1. Drop `mod-dualclass/` into your `modules/` directory.
2. SQL AUTO-APPLIES at worldserver/dbimport startup (moved into data/sql/db-*/base/ 2026-07-02; ordering prefixes keep schema -> data -> zz-generated).
3. Run `sql/world/dualclass_combo_names_data.sql`, `dualclass_spell_grants_data.sql`, `dualclass_combo_buffs_data.sql` against `acore_world`.
4. Run `sql/characters/dualclass_characters_schema.sql` against `acore_characters`.
5. Copy `conf/mod-dualclass.conf.dist` → your worldserver conf dir as `mod-dualclass.conf`, adjust if needed.
6. **Run the DBC clone generation pass** (currently scaffolded, not implemented — see above) to populate all `0` placeholder spell/title IDs.
7. Rebuild worldserver — `CollectSourceFiles` auto-discovers everything in `src/`, no CMakeLists.txt needed or provided.
8. Distribute `data/CoffingQuest_DualClass.lua` + `.toc` as a client addon, and `data/CharacterSelect_DualClass_Patch.lua` via your existing patch-MPQ pipeline, through whatever launcher/distribution channel CoffingQuest already uses (not automated by this module).

## Runtime behavior notes worth knowing

- **"Permanent" buff duration is implemented as short-duration + tick-refresh (~8s at default 3000ms tick), not literal infinite duration.** This was a deliberate tradeoff to make range-based falloff work without a full-map strip pass every 3 seconds. Reads as permanent to the player; expires naturally within one missed tick if the source leaves range or disconnects. Flagged during the build — tell me if you wanted forced-strip-on-leave instead.
- Buff exclusivity: same caster's Buff A/B are mutually exclusive via native `spell_group_stack_rules` (matches Battle Shout/Commanding Shout behavior). Two different casters with the *same* buff (necessarily the same combo) resolve via Option A first-source-wins. Two different casters with *different* buffs both apply — no conflict, this was never mutually exclusive to begin with.
- `DualClass.Enable = 0` in conf fully disables reference data loading and the proximity tick — a real killswitch, not cosmetic.
