# mod-loom — FULL SERVER ASSEMBLY MANIFEST

_Stand up a CoffingQuest worldserver with **both** the Ascension and Ebonhold
ports (mod-loom v1) from a clean slate. The user wiped `acore_world` and
`acore_characters`, so this starts at base-DB restore._

This is the single checklist for deployment. Files are grouped by **target**
(world DB / characters DB / DBC / config / client). Apply order matters where
noted. Everything in mod-loom is idempotent (`CREATE TABLE IF NOT EXISTS`,
`INSERT IGNORE` / `ON DUPLICATE` / `DELETE`+`INSERT`).

---

## 0. Prerequisites
- **MySQL** running; the AC DB user (e.g. `acore`) can create databases.
- **AzerothCore source** at `C:\azc` with `modules/mod-loom/` present (this module).
- **TDB world dump** available to AC (`data/sql/*TDB*.sql`, auto-downloaded by AC
  or placed manually) — needed because `acore_world` was wiped.
- Worldserver built with mod-loom compiled in (no CMakeLists needed — AC
  auto-globs `src/`). Last build verified clean.

---

## 1. Build the worldserver
```
cmake -S C:\azc -B C:\azc\build -DTOOLS=1 -DSCRIPTS=static -DMODULES=static
cmake --build C:\azc\build --config RelWithDebInfo
```
`-DTOOLS=1` builds `dbimport` (used in step 2).

---

## 2. Restore the base databases (wiped)
AC's `dbimport` recreates and populates `acore_auth`, `acore_world`,
`acore_characters` from `data/sql/base/*` + the TDB world dump, then applies
`data/sql/updates/*` **and module SQL** (mod-loom included) in one pass.

1. Set DB credentials in `configs/dbimport.conf` (copy from `.dist`). Enable
   updates: `Updates.EnableDatabases = 7`, `Updates.AutoSetup = 1`.
2. Run it:
   ```
   C:\azc\build\src\server\apps\dbimport\RelWithDebInfo\dbimport.exe
   ```
3. Confirm 3 DBs exist and `acore_world.version` is populated.

> If `dbimport` already applied mod-loom (it scans `modules/mod-loom/data/sql/`),
> **step 3 is done** — skip to step 4. Use step 3's manual scripts only for a
> deterministic re-apply or if you keep module auto-update off.

---

## 3. Apply mod-loom module SQL

**Option A — AC auto-updater (default).** With `Updates.EnableDatabases` on and
mod-loom registered, the updater applies `modules/mod-loom/data/sql/db-world/**`
and `.../db-characters/**` on each worldserver/dbimport start, tracked by hash in
the `updates` table. Nothing to run manually.
> ⚠ **Load-order caveat (Option A applies files ALPHABETICALLY).** Any file that re-writes a
> `spell_dbc` id already emitted by `mod_loom_custom_spells_world.sql` must sort AFTER "custom" or
> it is clobbered. Audited 2026-06-13: the 6 tree overlays are safe (warbringer/windsaber/vanguard/
> mawsworn/oracle > "custom"; carnage renamed `mod_loom_zz_carnage_world.sql` to sort last), and
> advancement_spells/buff_movement_overrides/class_buffs are disjoint (overlap 0). **RESOLVED
> 2026-06-13: the Ascendance overlay was renamed `mod_loom_ascendance_spells_world.sql` ->
> `mod_loom_custom_zz_ascendance_spells_world.sql` so it sorts AFTER `mod_loom_custom_spells_world.sql`
> on Option A ("custom_zz" > "custom_spells"; the old "ascendance" sorted BEFORE "custom" and its 47
> 227xxx ids were CLOBBERED by custom_spells' "+Stamina" placeholders — this is why Ascendance node
> bonuses never applied).** Now correct on BOTH paths (Option B still sources it after custom).

**Option B — manual, deterministic.** Run the ordered apply scripts (this folder):
```
mysql -u acore -p acore_world      < C:\azc\modules\mod-loom\assembly\apply_world.sql
mysql -u acore -p acore_characters < C:\azc\modules\mod-loom\assembly\apply_characters.sql
```
`apply_world.sql` issues **70** `SOURCE` lines: **69** from `data/sql/db-world/base/` **plus 1**
(+1 spell_proc fix + Flame +6 CoA aspects/hub on 2026-06-13: 59 -> 66; +1 NPC Creator Phase 1 on 2026-06-14: 66 -> 67;
+1 form-ability overrides (FIX #3) + 2 reconciled CoA-aspect lines on 2026-06-14 bug-batch integrate: 67 -> 70)
Ascendance `spell_script_names` bind from `mod-ascendance/sql/`. (Was "28" before 2026-06-13; the
count had drifted as spell-override overlays were added — currency_tokens, advancement_spells,
mystic_enchant_spells, class_buffs, the four `echo_*` files, and the 6 Wave-1 Worldsoul tree
overlays — without updating this manifest. Then +6 on 2026-06-13 for the 6 NEW-tab Wave-2 trees,
42 -> 48. Then +9 on 2026-06-13 for the 9 NEW-tab Wave-3 trees, 49 -> 58. Then +1 on 2026-06-13 for
`mod_loom_zz_spell_proc_world.sql` — the custom-proc spell_proc gate fix, 58 -> 59.) **3 base files are intentionally NOT sourced** on Option B:
`mod_loom_aaa_spell_dbc_schema_world.sql` (schema widener — only the Option-A path needs it, where it
sorts first; the base `spell_dbc` schema is already widened), `mod_loom_ascension_items_world.sql`
(deliberately excluded — see §1b-ASC), and `mod_loom_emporium_world.sql` (emporium catalog — add a
SOURCE line if Option B must stand it up). `apply_characters.sql` sources the **21** characters files. Run **after** the base TDB
import — `mod_loom_items_world.sql` edits `item_template` and sub-queries stock
display IDs that must already exist.

---

## 4. Deploy DBCs (server + client)
The merged CoA spell data lives at `C:\MPQ Editor\Patch-CQ-CoA\DBFilesClient\`
(see its `DEPLOY.md`): `Spell.dbc` (64,529 records) + `SpellIcon.dbc`.
- **Server:** copy `DBFilesClient\*` into `C:\azc\data\dbc\` (worldserver reads
  Spell.dbc for the advancement/enchant catalogs; until present it simply skips
  not-yet-defined spells — no crash).
- **Client:** the same DBCs must go into the client patch MPQ (step 6) so client
  and server agree.

---

## 5. Deploy config
Copy and tune the module config:
```
copy C:\azc\modules\mod-loom\conf\mod_loom.conf.dist  <server>\configs\modules\mod_loom.conf
```
All subsystems default ON. Key knobs: `Loom.Hardcore.Tier{2..5}Prestige`
(2/5/7/10), `Loom.Prestige.TokenItem` (90004), `Loom.Mplus.KeystoneItem`
(700000), `Loom.Embers.*`, the per-system `Loom.*.Enable` toggles.

---

## 6. Package the client patch MPQ
Build a late-loading `patch-enUS-?.MPQ` (see `client/PATCH_BUILD.md`) containing:
1. **`modules/mod-loom/client/Interface/AddOns/*`** — the complete **22-addon ship
   tree** (now consolidated: `ProjectEbonhold` Ebonhold front-end + `!LoomAscensionShim`
   + the `Ascension_*` UIs + resources + `XanAscTweaks`). See `client/CLIENT_ADDONS.md`.
   The two front-ends share the AAM0x9 prefix on disjoint opcode ranges (Ebonhold
   <2000, Ascension 2000+) and coexist cleanly. (`Loom` skillTree reskin is parked
   in `client/_optional/` — not shipped; ProjectEbonhold owns skillTree.)
2. **Merged DBCs** from step 4 (`DBFilesClient\*`).
3. **Noa's GlueXML** ("Retail UI Interface") + the curated art slice
   (`C:\MPQ Editor\Patch-CQ3\Interface\{Icons,Glues}`).
These are independent trees (no file overlaps); add with subfolders into the MPQ.

---

## 7. First boot + verification
1. Start worldserver. In the log, confirm each subsystem prints `ENABLED`:
   `mod-loom: Rune Ember economy ENABLED`, `... checkpoints — 159 defined`,
   `... shop ENABLED`, `... void storage ENABLED (10 tabs)`, `... objectives
   ENABLED`, `... prestige ENABLED (HC1=2p HC2=5p HC3=7p; HC4=dungeons-on-HC3)`,
   `... hardcore-4 gate — N dungeons required` (on first kill/HC4 check),
   `... saved items (knowledgeBase) ENABLED`, plus advancement / enchants /
   mythicplus / builds / challenges / manastorm / skilltree / collections.
2. Create a **level-3 GM account** (`.account create` + `.account set gmlevel`)
   for admin + the website SOAP bridge.
3. Smoke tests: `.loom prestige status`, equip/transmog, open shop & buy with DP,
   pick an objective, enter a zone → checkpoints unlock, set hardcore tier
   (should gate on prestige), `.loom hardcore grant <char>`.

---

## Appendix A — File inventory

### World DB SQL — `data/sql/db-world/base/` (57 sourced)
Listed in `apply_world.sql` SOURCE order (the order-of-truth). **66** base files are sourced, **plus 1**
from outside this dir (`mod-ascendance/sql/ascendance_spell_scripts.sql`) = **67** SOURCE lines total.
The table below itemises the original catalog set (1–27) + the 6 Wave-1 Worldsoul tree overlays (28–33)
+ the 6 NEW-tab Wave-2 Worldsoul trees (34–39) + the 9 NEW-tab Wave-3 Worldsoul trees (40–48).

> **NEW-tab load-order rule (Wave-2 trees 34–39, Wave-3 trees 40–48).** Unlike the Wave-1 overlays (which only rewrite
> `spell_dbc` ids), each Wave-2 tree is a brand-new tab that self-authors its own SERVER skilltree rows
> (`mod_loom_skilltree_nodes/_node_ranks/_links`, node-ids 9006018–9006137). Those rows MUST load
> **after** `mod_loom_worldsoul_trees_world.sql` (#8), whose `DELETE FROM mod_loom_skilltree_nodes WHERE
> node_id >= 9000000` would otherwise wipe them. Two independent safeguards both hold: **Option A**
> (auto-updater filename-sort) — all 6 use the `zz_` filename prefix so they sort after `worldsoul`;
> **Option B** (`apply_world.sql`) — all 6 `SOURCE` lines are placed immediately after the worldsoul
> block (after #10 `..._links.sql`). Their spell bands are net-new (217/218/211/215/233/235xxx), so
> placement vs `mod_loom_custom_spells_world.sql` does not matter. The 9 Wave-3 trees (40–48) follow the
> SAME rule: net-new bands (206/207/208/209/212/213/214/216/219xxx), node-ids 9006138–9006315, `zz_`
> prefix, SOURCEd immediately after the Wave-2 zz_ block + the oracle-form grant. Each Wave-3 tree's
> Driver-2 pool meter is bootstrapped on learn by a passive carrier's Effect=64 TRIGGER_SPELL → the
> meter aura (Necrolyte 206210→206090, Shadowblade 208003→208091, Spiritwalker 209003→209090 +
> feed_mask=1, Runebinder 207003→207090, Stormbreaker 212030→212900).
EIGHT further spell-override overlays added in earlier sessions are SOURCEd after
`mod_loom_custom_spells_world.sql` but are not yet itemised row-by-row here (tracked for a later
reconciliation): `mod_loom_currency_tokens_world.sql`, `mod_loom_advancement_spells_world.sql`,
`mod_loom_mystic_enchant_spells_world.sql`, `mod_loom_class_buffs_world.sql`,
`mod_loom_echo_descriptions_world.sql`, `mod_loom_echo_effects_world.sql`,
`mod_loom_echo_trigger_names_world.sql`, `mod_loom_echo_effect_scripts.sql`.
| # | File | Provides |
|---|------|----------|
| 1 | `mod_loom_items_world.sql` | **item_template**: currencies (1278048/1278049/97884/97885/97886/1297307 Coins/1297308 Soul-Shards), Mythic Keystone **700000**, Token of Prestige **90004** |
| 2 | `mod_loom_custom_items_world.sql` | custom item CATALOG snapshot (298 rows): heirloom variants 90xxx (incl. IG-7 starter chests 90043/90053), Berserker sets 13xxxx, Eternal Flask 200000 — disjoint from anniversary/craft ids |
| 3 | `mod_loom_phase3_anniversary_items_world.sql` | **R2-3** 20th-Anniversary armor + Legion-artifact-weapon transmog item_template (132 rows, ids 120978–225159) + "Wardrobe Collector" vendor NPC **990001**; wardrobe auto-catalogues the 122 displayids at startup (GENERATED by `out/gen_anniversary_items_world.py`) |
| 4 | `mod_loom_advancement_world.sql` | advancement catalog (live CoA nodes) |
| 5 | `mod_loom_advancement_world_dedup.sql` | dedup/merge transform — collapses duplicate import waves per spec, extends kept talent chains with Ascension extra ranks, flags `is_talent` (GENERATED by `out/gen_advancement_dedup.py`; re-run after any advancement re-import) |
| 6 | `mod_loom_advancement_bespoke_world.sql` | **R2-12** registers the 14 compiled bespoke "4th tree" modules as Advancement categories **95–108** (after WitchKnight 94) on the Talents tab; runs after the dedup |
| 7 | `mod_loom_skilltree_world.sql` | Paragon skill-tree nodes |
| 8 | `mod_loom_worldsoul_trees_world.sql` | Worldsoul custom tree node definitions |
| 9 | `mod_loom_worldsoul_trees_world_forms.sql` | Worldsoul form-node spell grants (Windsaber/Carnage forms etc.) |
| 10 | `mod_loom_worldsoul_trees_world_links.sql` | Worldsoul node link/prerequisite graph |
| 11 | `mod_loom_coa_world.sql` | Character Advancement (CoA) catalog |
| 12 | `mod_loom_echoes_world.sql` | **Shattered Reflections** (roguelike perk) catalog |
| 13 | `mod_loom_mystic_enchants_world.sql` | mystic enchant catalog |
| 13a | `mod_loom_mystic_enchants_quality_world.sql` | **FIX 3** Mystic Enchant tier-chip QUALITY backfill — re-derives `quality` (Legendary/Epic/Rare/Uncommon/Common) per enchant from Project Ascension's PTR `MysticEnchant.dbc` rarity weight (the catalog shipped every row as `Common`). Idempotent UPDATEs keyed by spell_id; runs after the catalog. Dist: Legendary 43 / Epic 135 / Rare 326 / Uncommon 574 / Common 5032 (GENERATED by `out/gen_mystic_enchant_quality.py`) |
| 14 | `mod_loom_challenges_world.sql` | challenge modes |
| 15 | `mod_loom_mplus_world.sql` | M+ keystone config |
| 16 | `mod_loom_mplus_dungeons_world.sql` | M+ dungeon roster |
| 17 | `mod_loom_checkpoints_world.sql` | checkpoint network (game_tele coords) |
| 18 | `mod_loom_shop_world.sql` | shop catalog (`mod_loom_shop`) |
| 19 | `mod_loom_illusions_world.sql` | weapon-enchant illusions catalog |
| 20 | `mod_loom_companions_world.sql` | companions catalog |
| 21 | `mod_loom_fixes_world.sql` | miscellaneous data fixes |
| 22 | `mod_loom_commands_world.sql` | custom command definitions |
| 23 | `mod_loom_custom_spells_world.sql` | **spell_dbc**: custom spells (incl. druid form-apex 240001/241001) + R2-21 effect-accurate descriptions; 234-col DELETE+INSERT |
| 24 | `mod_loom_custom_zz_ascendance_spells_world.sql` | **R2-11 spell_dbc** Ascendance (mod-ascendance) effects: overrides 47 mis-authored node-rank rows with real scripted shapes + injects 17 helper/base/triggered ids; loads after custom_spells to win. **Renamed 2026-06-13 from `mod_loom_ascendance_spells_world.sql`** so it sorts after "custom" on the Option-A filename-sort path too (was clobbered before — Ascendance bonuses didn't apply). (GENERATED by `out/gen_ascendance_spells.py`) |
| 25 | `mod_loom_buff_movement_overrides_world.sql` | **spell_dbc** balance overrides layered on top: IG-8/9 nerf, IG-10 cast-on-move, Auto Shot ammo-free (cleared `USES_RANGED_SLOT`). **2026-06-14 bug-batch:** also repairs the corrupt Immolate `SpellIconID` 8004→31 (icon 8004 has no `SpellIcon.dbc` entry, so all 10 Immolate ranks rendered the last-used icon) via the `ICON_FIX` map in `out/gen_buff_movement_overrides.py` |
| 25a | `mod_loom_form_ability_overrides_world.sql` | **FIX #3 (2026-06-14 bug-batch) NEW** — makes the stock druid Cat/Bear kit (174 rows, `SpellClassSet==7` only) usable in the custom forms Windsaber(100)/Carnage(101)/DireCarnage(102) by ORing the form's effective stance bit into `ShapeshiftMask` (Cat\|=0x8, Bear\|=0x10\|0x20). 234-col DELETE+INSERT; **MUST load AFTER `mod_loom_buff_movement_overrides_world.sql`** so its `ShapeshiftMask` wins on the one overlapping id 49376 (Feral Charge - Cat) while preserving IG-10's movement change. Client tooltips handled by a `ShapeshiftMask`-only field-merge (`FORM_ABILITY_SQL`) in `out/build_client_spelldbc.py`. GENERATED by `out/gen_form_ability_overrides.py` |
| 26 | `mod_loom_coa_spell_scripts.sql` | **spell_script_names** binds (after the spells they bind exist) |
| 27 | `mod_loom_addspell_cleanup_world.sql` | prunes ghost starting-spell grants (vanilla-era ids absent from the 3.3.5 store) that spam `Player::addSpell` warnings — pairs with the characters-side cleanup |
| 28 | `mod_loom_warbringer_world.sql` | **Worldsoul tree 520 Warbringer** (Warrior) — 234-col spell_dbc overlay + `mod_loom_echo_effects` specs + `spell_script_names` + trigger_names; overrides custom_spells 220xxx placeholders (47 ids). Loads after custom (§3b-TREES). GENERATED by `out/gen_warbringer_spells.py` |
| 29 | `mod_loom_windsaber_world.sql` | **tree 500 Windsaber** (Druid) — 240xxx (78 overlap); preserves form apex 240001. `out/gen_windsaber_spells.py` |
| 30 | `mod_loom_vanguard_world.sql` | **tree 503 Vanguard** (Warrior, no-form defensive) — 203xxx (47). `out/gen_vanguard_spells.py` |
| 31 | `mod_loom_mawsworn_world.sql` | **tree 525 Mawsworn** (DK) — 225xxx (47); tab label renamed Reaper→Mawsworn in `WorldsoulTreesDatabase.lua`. `out/gen_mawsworn_spells.py` |
| 32 | `mod_loom_oracle_world.sql` | **tree 524 Oracle** (Priest, Light/Foresight half) — 224xxx (46). `out/gen_oracle_spells.py` |
| 33 | `mod_loom_zz_carnage_world.sql` | **tree 501 Carnage** (Druid) — 241xxx (83); **`zz_` prefix forces load AFTER custom_spells** on Option A (defeats "car"<"cus"); preserves form apex 241001. `out/gen_carnage_spells.py` |
| 34 | `mod_loom_zz_trapper_world.sql` | **NEW tab 517 Trapper** (Rogue, bit 8) — band 217xxx, nodes 9006018–9006036. NEW tab: server skilltree nodes/ranks/links + spell payloads (spell_dbc/echo_effects/spell_script_names/trigger_names); **`zz_` prefix loads after worldsoul_trees** (survives the node_id≥9000000 DELETE). `out/gen_trapper_spells.py` |
| 35 | `mod_loom_zz_soulkeeper_world.sql` | **NEW tab 518 Soulkeeper** (Shaman, bit 64) — band 218xxx, nodes 9006038–9006055. NEW tab: server skilltree nodes/ranks/links + spell payloads; **`zz_` prefix loads after worldsoul_trees**. `out/gen_soulkeeper_spells.py` |
| 36 | `mod_loom_zz_wildwarden_world.sql` | **NEW tab 511 Wildwarden** (Hunter, bit 4) — band 211xxx, nodes 9006058–9006072. NEW tab: server skilltree nodes/ranks/links + spell payloads; **`zz_` prefix loads after worldsoul_trees**. `out/gen_wildwarden_spells.py` |
| 37 | `mod_loom_zz_demonstalker_world.sql` | **NEW tab 515 Demonstalker** (Warlock, bit 256) — band 215xxx, nodes 9006078–9006096. NEW tab: server skilltree nodes/ranks/links + spell payloads; **`zz_` prefix loads after worldsoul_trees**. `out/gen_demonstalker_spells.py` |
| 38 | `mod_loom_zz_gronnwalker_world.sql` | **NEW tab 533 Gronnwalker** (Warrior, bit 1) — band 233xxx, nodes 9006098–9006117. NEW tab: server skilltree nodes/ranks/links + spell payloads; **`zz_` prefix loads after worldsoul_trees**. `out/gen_gronnwalker_spells.py` |
| 39 | `mod_loom_zz_shadow_world.sql` | **NEW tab 534 Shadow** (Priest, bit 16) — band 235xxx, nodes 9006118–9006134. NEW tab: server skilltree nodes/ranks/links + spell payloads; **`zz_` prefix loads after worldsoul_trees**. `out/gen_shadow_spells.py` |
| 40 | `mod_loom_zz_stormbreaker_world.sql` | **NEW tab 512 Stormbreaker** (Warrior, bit 1) — band 212xxx, nodes 9006138–9006157. Wave-3 NEW tab; D1/D2 mechanics (Maelstrom Rage Driver-2 pool, meter 212900 bootstrapped by 212030 TRIGGER_SPELL). `out/gen_stormbreaker_spells.py` |
| 41 | `mod_loom_zz_inquisitor_world.sql` | **NEW tab 513 Inquisitor** (Paladin, bit 2) — band 213xxx, nodes 9006158–9006177. Wave-3 NEW tab; D1/D2 mechanics (Mark of Damnation Driver-1 mark/consume). `out/gen_inquisitor_spells.py` |
| 42 | `mod_loom_zz_astromancer_world.sql` | **NEW tab 514 Astromancer** (Mage, bit 128) — band 214xxx, nodes 9006178–9006197. Wave-3 NEW tab; D1/D2 mechanics (Star Charge Driver-2 pool, PROC-fed meter 214090). `out/gen_astromancer_spells.py` |
| 43 | `mod_loom_zz_lifebinder_world.sql` | **NEW tab 516 Lifebinder** (Priest, bit 16) — band 216xxx, nodes 9006198–9006217. Wave-3 NEW tab; D1/D2 mechanics (Sapwell Driver-2 HoT pool, meter 216090 bootstrapped by 216003 TRIGGER_SPELL). `out/gen_lifebinder_spells.py` |
| 44 | `mod_loom_zz_necrolyte_world.sql` | **NEW tab 506 Necrolyte** (Warlock, bit 256) — band 206xxx, nodes 9006218–9006236. Wave-3 NEW tab; D1/D2 mechanics (Soul Marrow Driver-2 pool, meter 206090 bootstrapped by CORE 206210 TRIGGER_SPELL). `out/gen_necrolyte_spells.py` |
| 45 | `mod_loom_zz_shadowblade_world.sql` | **NEW tab 508 Shadowblade** (Rogue, bit 8) — band 208xxx, nodes 9006238–9006255. Wave-3 NEW tab; D1/D2 mechanics (Soul Charges Driver-2 pool, meter 208091 bootstrapped by CORE 208003 TRIGGER_SPELL). `out/gen_shadowblade_spells.py` |
| 46 | `mod_loom_zz_spiritwalker_world.sql` | **NEW tab 509 Spiritwalker** (Shaman, bit 64) — band 209xxx, nodes 9006258–9006276. Wave-3 NEW tab; D1/D2 mechanics (Ancestral Pact Driver-2 pool, meter 209090 bootstrapped by CORE 209003 TRIGGER_SPELL + feed_mask=1). `out/gen_spiritwalker_spells.py` |
| 47 | `mod_loom_zz_doombringer_world.sql` | **NEW tab 519 Doombringer** (Death Knight, bit 32) — band 219xxx, nodes 9006278–9006297. Wave-3 NEW tab; D1/D2 mechanics (Doom mark Driver-1 + Runic Power). `out/gen_doombringer_spells.py` |
| 48 | `mod_loom_zz_runebinder_world.sql` | **NEW tab 507 Runebinder** (Death Knight, bit 32) — band 207xxx, nodes 9006298–9006315. Wave-3 NEW tab; D1/D2 mechanics (Bound Soul Driver-2 pool, meter 207090 bootstrapped by CORE 207003 TRIGGER_SPELL). `out/gen_runebinder_spells.py` |
| 49 | `mod_loom_zz_spell_proc_world.sql` | **PROC GATE FIX** — `spell_proc` rows for every mod-loom CUSTOM proc spell (327 ids: echo kind==0 ECHO_PROC + talent-tree/Ascendance proc passives). This core's `Aura::GetProcEffectMask` returns 0 (no proc) unless a `spell_proc` row exists, BEFORE any AuraScript CheckProc, and `LoadSpellProcs` reads only this table (no DBC synthesis); mod-loom had none, so every custom proc silently never fired (e.g. `.aura 220002`). Each row mirrors the spell's DBC ProcTypeMask as ProcFlags (Chance=100/HitMask=0/Cooldown=0), deferring real gating to the echo engine / CheckProc. SCOPE = mod-loom-authored proc files only (NOT the verbatim Ascension advancement/mystic ports nor stock-buff overrides, which have their own/base rows). spell_proc loads at startup → RESTART worldserver. GENERATED by `out/gen_echo_spell_proc.py` (idempotent DELETE+INSERT). Sourced §4d (after the script binds). |
| 50 | `mod_loom_npc_creator_world.sql` | **In-game NPC Creator (Phase 1)** — `loom_custom_npc` store (entry PK in the reserved **610000–619999** band; name/race/gender/skin/face/hairStyle/hairColor/facialHair/base_display/scale). One row per stored-appearance mirror-image NPC; the module runtime-registers a `creature_template` per row at startup and `.npccreate <race> <gender>` inserts here. Standalone table, no catalog deps; idempotent CREATE TABLE IF NOT EXISTS. Sourced §2e (after `mod_loom_commands_world.sql`). |
| — | `mod-ascendance/sql/ascendance_spell_scripts.sql` | *(outside base/; sourced by apply_world.sql §4b)* Ascendance C++ SpellScript/AuraScript `spell_script_names` binds — 22 scripts, 58 spell_id rows |

### Characters DB SQL — `data/sql/db-characters/base/` (21)
Listed in `apply_characters.sql` SOURCE order. All 21 files on disk are sourced exactly
once. Account-wide tables are `account_loom_*` (e.g. `account_loom_realm_bank`,
`account_loom_appearances`); per-character tables are `character_loom_*`.
| # | File | Provides |
|---|------|----------|
| 1 | `mod_loom_advancement_characters.sql` | per-char advancement picks (`character_loom_advancement`) |
| 2 | `mod_loom_advancement_dedup_characters.sql` | dedup pick migration — re-homes learned duplicate entry ids onto kept ids (GENERATED; pairs with the world-side dedup) |
| 3 | `mod_loom_builds_characters.sql` | saved talent/build snapshots |
| 4 | `mod_loom_challenges_characters.sql` | per-char challenge progress |
| 5 | `mod_loom_checkpoints_characters.sql` | unlocked checkpoint state |
| 6 | `mod_loom_coa_characters.sql` | Character Advancement (CoA) per-char state |
| 7 | `mod_loom_collections_characters.sql` | wardrobe collections (`account_loom_appearances`/`_illusions`, `character_loom_transmog`/`_illusion`) |
| 8 | `mod_loom_echoes_characters.sql` | **Shattered Reflections** (roguelike perk) per-char grants |
| 9 | `mod_loom_economy_characters.sql` | currency/economy ledger |
| 10 | `mod_loom_hardcore_characters.sql` | hardcore tier state |
| 11 | `mod_loom_manastorm_characters.sql` | Manastorm loadouts/state |
| 12 | `mod_loom_misc_characters.sql` | miscellaneous per-char tables |
| 13 | `mod_loom_mplus_characters.sql` | M+ per-char keystone/score state |
| 14 | `mod_loom_mystic_enchants_characters.sql` | mystic enchant per-char applied state |
| 15 | `mod_loom_objectives_characters.sql` | objectives board per-char picks |
| 16 | `mod_loom_prestige_characters.sql` | prestige level/state |
| 17 | `mod_loom_realm_bank_characters.sql` | **R2-15** account-wide Realm Bank vault (`account_loom_realm_bank`, account-keyed; 5 shared tabs) |
| 18 | `mod_loom_shop_characters.sql` | shop purchase history / DP ledger |
| 19 | `mod_loom_skilltree_characters.sql` | Paragon/Worldsoul skill-tree allocations |
| 20 | `mod_loom_voidstorage_characters.sql` | per-character Void Storage vault (`loom_void_storage`, guid-keyed; 5 Personal tabs) |
| 21 | `mod_loom_addspell_cleanup_characters.sql` | prunes orphaned learned spells that spam `Player::addSpell` (pairs with the world-side cleanup); runs LAST |

### DBC — `C:\MPQ Editor\Patch-CQ-CoA\DBFilesClient\`
`Spell.dbc`, `SpellIcon.dbc` (+ its `DEPLOY.md`). → server `data/dbc/` **and** client patch.

### Config — `conf/mod_loom.conf.dist` → `mod_loom.conf`

### Client — `client/Interface/AddOns/` (22, ProjectEbonhold now bundled — see `client/CLIENT_ADDONS.md`)

### C++ systems (compiled into worldserver, `src/` + `src/systems/`)
Foundation: LoomComm, LoomEconomy. Ebonhold: SkillTree, PlayerRun, Perks,
Torment, Checkpoint, **SavedItems**, Extraction, Manastorm, Shop, VoidStorage,
Objectives, **Prestige**. Ascension: Collections, Advancement, SkillCards,
Enchants, MythicPlus, Builds, Challenges.

---

## Appendix B — Custom server-defined IDs
- **Items** (item_template, in `mod_loom_items_world.sql`): 1278048 Ability
  Essence · 1278049 Talent Essence · 97884 Untarnished Mystic Scroll · 97885
  Mystic Enchant Booster · 97886 Skill Card Booster · 1297307 Coins of the Loom ·
  1297308 Loom-infused Bolts · **700000 Mythic Keystone** · **90004 Token of Prestige**.
- **Opcodes** (AAM0x9): Ebonhold <2000, Ascension 2000+. Mirrors `projectebonhold.lua`.

---

## Known gaps / follow-ups (before "fully functional")
1. ~~ProjectEbonhold client addon not bundled~~ **RESOLVED** — copied into
   `client/Interface/AddOns/ProjectEbonhold`; the bundle is now the complete
   22-addon ship tree (see `client/CLIENT_ADDONS.md`). The partial `Loom`
   skillTree reskin was parked in `client/_optional/` to avoid a duplicate
   skill-tree UI. (Re-skinning ProjectEbonhold's skillTree to CoffingQuest is
   optional cosmetic polish.)
2. **Currency item grant/consume wiring** (optional) — advancement/enchants/
   skillcards/manastorm still track virtual counters; switch to AddItem/
   DestroyItemCount on the listed items so stock `GetItemCount` bars read true.
   Edits are spelled out in `mod_loom_items_world.sql`.
3. **CoA Spell.dbc deploy** gates the full advancement/enchant catalogs — until
   the merged DBC is on the server, not-yet-defined spells are skipped (no crash).
4. **Item icons** use stock display IDs (valid with zero client patching); repoint
   to custom art via ItemDisplayInfo.dbc later if desired.
5. **Prestige UI** is command-driven (`.loom prestige`); wiring the bundled
   `PrestigeMode.lua` gossip NPC (178081) to it is optional polish.
