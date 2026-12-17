# Progress Log

## Session: 2026-11-28 — Full project scope

### Actions taken

1. Read the two attached documents: `README.md` (recovery-bundle manifest) and `MILESTONE-LEDGER.md` (systems covered, runtime facts, recovery priority).
2. Enumerated `C:\Users\skulb\Documents\Codex\2026-08-02\sc\exports\loom-chat-backup-2026-11-28`:
   - `skills/` 141 files, `memory/` 4, `workspace/` 169, `active-checkout/` 22,026.
3. Read every design/research/plan/spec document in `workspace/` and confirmed the same set (plus one newer plan) in `active-checkout/working-tree/docs/superpowers/`.
4. Read all four module READMEs and the key rule headers (`LoomWire.h`, `LoomPerkCatalog.h`, `LoomTormentRules.h`, `LoomWalletRules.h`, `LoomCheckpointRules.h`, `LoomComm.h`, `loom_loader.cpp`, `mod-loom.cmake`).
5. Extracted the full opcode registry from the worktree sources (2950–2973) and cross-checked each against its owning module.
6. Read `memory/loom-memory-registry.md` and the 2026-11-05 rollout summary for the decision trail and user preferences.
7. Ran a recursive diff of `active-checkout/modules/` against the worktree's `modules/` for all three shared modules.
8. Parsed `active-checkout.diff` into a per-file added/removed line table (28 files).
9. Verified `mod-loom-paragon` appears **zero** times in `working-tree-manifest.txt` although both mod-loom READMEs describe Paragon and Ascendance.
10. Confirmed the worktree state: branch `loom-torment-duality`, HEAD `d112e41678`, 17 dirty files, 400 insertions / 49 deletions.

### Findings summary

- Loom is four static CoAC modules over one addon transport: `mod-loom` (3,061 C++ lines + 3,897 Lua), `mod-loom-dualclass` (871), `mod-loom-loot` (143), `mod-loom-paragon` (781).
- The CoAC rebuild uses a single 24-opcode band (2950–2973) on the `AAM0x9` prefix, not the ~200-opcode legacy CoffingCore registry documented in the 2026-08-09 inventory.
- Implemented and wired: transport, wallet, 62-entry perk catalog (2 effects live), Paragon/Ascendance boards, dual-class pairing + naming + projection, secondary spec selection, universal creature auto-loot, Torment preview + outdoor respawn tier.
- Designed only: attunement 2%, affixes/heroic tags, builds, Last Vigil, Stronghold, resource bank, gathering/skinning/container pickup, Torment II–X.
- Suspended: checkpoint discovery and travel (loader comment; catalog retained).
- Divergence: the export and the worktree each contain work the other lacks. Export-only: `MapMgr` world-layer routing, movement/loot handler edits, spell pipeline edits, secondary Advancement purchases. Worktree-only: the whole `mod-loom-paragon` module and newer aura/experience-cap edits.

### Tests / verification

- No build, test suite or server run was performed. This was a read-only scoping pass; the repository rule and the user's own record both defer compilation and in-game validation to the user.
- Verification consisted of structural comparison: directory listings, file counts, recursive diffs, opcode greps and manifest cross-checks.

### Open items for the next session

1. Decide the reconciliation direction between the export snapshot and `loom-torment-duality`.
2. Recover or re-copy `mod-loom-paragon` into any checkout restored from the export.
3. Finish Torment Task 2 (`MapMgr` world-layer allocation) in the worktree if the export's version is adopted.
4. Re-run `graphify update` after any source change (standing user preference).

---

## Session: 2026-11-28 — Reconciliation and Torment world-layer port

### Actions taken

1. Extracted every core hunk the export carries for the 11 files this branch lacked, and verified each absence
   against the branch with `git status` plus file content.
2. Corrected one earlier assumption: `AscensionWildcardCremation.cpp` already has the export's `true` at line 86,
   so it is not an outstanding edit.
3. Split the five `Spells/*` export files by reading their hunks: three are the secondary-class resource adapter
   (`ResolveCastCost`, `m_secondaryPayment`, `CalcProjectedBasePool`) and three are auto-gather plumbing
   (`automaticGather`, `SendLoot`, chest/skinning guards).
4. Ported the world-layer routing by hand into `Map.h`, `Map.cpp`, `MapMgr.h`, `MapMgr.cpp` and the companion
   `Object::SetZoneScript` guard. `active-checkout.diff` was not applied.
5. Discovered a latent bug: `Map::WriteWorldTierRespawn` and the four `CHAR_*_LOOM_WORLD_RESPAWN` statements and
   migration all existed, but no caller reached them, so Torment kills were writing native respawn rows. The
   ported respawn branches are what make the table real.
6. Cleared two pre-existing comment-policy violations that were the only source-stage failures.
7. Installed nothing for Graphify — 0.9.113 was already present — and inspected the workspace graph, then built
   fresh per-module graphs for the four real CoAC modules.

### Test results

- `python -B tools/verify_all.py --stages source --base HEAD` → **PASSED**, 5 suites, exit 0, 3.7 s.
  First run failed only `check_comments.py` on two files that were not part of the port.
- **Not compiled.** No `g++`, `clang++` or `cl` on PATH and no configured CMake build in the worktree. This is a
  reportable limitation, not a pass.

### Files changed

| File | Change |
|---|---|
| `src/server/game/Maps/Map.h` | `+8/−1` — `IsTormentWorldLayer()` |
| `src/server/game/Maps/Map.cpp` | `+89/−3` — tier grid guard and tier respawn save/remove/load/delete |
| `src/server/game/Maps/MapMgr.h` | `+15` — public prepare, registry members, `DoForAllMaps*` coverage |
| `src/server/game/Maps/MapMgr.cpp` | `+74` — allocate, find, snapshot, `FindMap` hook, `Update`, `UnloadAll` |
| `src/server/game/Entities/Object/Object.cpp` | `+7` — skip outdoor zone controller on a layer |
| `src/server/coa/AscensionCharacterSelection.cpp` | `−1` — removed banned comment |
| `apps/coa-tests/loom_torment_respawns/test_storage.py` | `−1` — removed banned docstring |
| `findings.md`, `progress.md`, `task_plan.md` | reconciliation record |

### Graphify

`graphify 0.9.113` at `~/.local/bin/graphify` (already installed). Workspace graph at `sc/graphify-out`:
8,751 nodes, 13,049 edges, 190 files — reference AzerothCore plus the **legacy** CoffingCore module, with no
CoAC Loom nodes. Built fresh: mod-loom 667/1,202/34, dualclass 148/299/9, loot 30/43/5, paragon 135/262/9,
written to each module's gitignored `graphify-out/`.

## Session: 2026-11-28 — Lock review, ALL_BUILD, consolidation

- Reviewed the `MapMgr` locking in `C:\CoAC\Source Code\azerothcore-wotlk-coa`: order is
  prepare → registry and `Lock` → registry, with the registry mutex as a leaf; a layer is published only at
  `emplace`, so no half-built map is reachable through `MapMgr`.
- Simplified: dropped the duplicate `InitVisibilityDistance()` call, replaced four hand-written registry lock
  blocks with `FindTormentLayer()`, removed `mutable` from `_tormentPrepareMutex`, and made `UnloadAll` take
  the prepare mutex so an in-flight build cannot repopulate the registry after teardown.
- `cmake --build C:\CoAC\Build --config RelWithDebInfo --target ALL_BUILD` → exit 0, `worldserver.exe`
  relinked; `authserver.exe` already current.
- Consolidated: `findings.md`, `progress.md` and `task_plan.md` now live in the main tree. The Codex worktree
  is the backup for module work only, refreshed from the main tree's `modules/` with `robocopy /E`.
- Build-environment facts worth keeping: `--parallel 1` (because `/MP` is on for every target), and
  `-Dgtest_force_shared_crt=ON` plus `BOOST_ALL_NO_LIB` if the test target is ever enabled.

## Session: 2026-11-30 — Auto-gather/auto-loot completion and Graphify refresh

- Diagnosed the three reported failures: higher-rank mining was gated on `HasSpell(2575)`; lock 57
  (type 0) had no handler so ordinary chests never opened; the herb "range reduction" was the native
  3 s cast plus movement interruption, not `LoomLoot.GatherRadius` (unchanged at 25).
- Fixed rank resolution (`KnownGatherSpell`), lock classification (keys/picklocks manual, type-0 and
  Opening locks direct-loot), and probe execution (`automaticGather` zeroes cast time and bypasses
  movement guards while preserving native skill/tool/lock checks).
- Codestyle passed on all touched C++; Debug `game`/`modules` compiled clean; RelWithDebInfo
  `game`/`modules`/`worldserver` built and linked with zero errors. Debug `worldserver` link is
  blocked only by the missing Boost `-gd` program_options library.
- Recorded the durable ledger in `memory.md` and refreshed the Graphify module graphs:
  `mod-loom-loot` 46 nodes / 78 edges / 7 communities; `mod-loom` 725 / 1,272 / 57.
- Runtime verification remains unavailable in this worktree (no DBCs, database, or worldserver
  config); the live checklist is in `memory.md` §6.

## Session: 2026-12-07 — Dual-Class P0 reconciliation

- Reconciled the 2026-12-06 plan against source. The plan claimed a core `DualityProjection`,
  a consumed secondary spell projection and a resource adapter; this checkout had none of them.
  `Player::UpdateDualityProjection` only accumulated elapsed time, `CalcPowerCost` had no projected
  pool, and the base purchase migration was missing while the operation-id alter referenced it.
- Added `src/server/game/Entities/Player/DualityProjection.h` (spell set, helpers, native-first
  `Decide`) and implemented `SetDualityProjection`/`UpdateDualityProjection`/`HasDualityProjection`.
  A projected aura is marked through `Aura::MarkDualityProjection`; `CanBeSaved` refuses marked
  auras and the helper set while the marked `129243` parent supplies them. `954699` stays saveable
  when `129244` also supplies it.
- `Player::SetSecondarySpellProjection` now has a consumer: purchased ranks are temporary spells,
  tracked for exact revocation; native spells and talents always win.
- Added `Spell::ResolveCastCost` plus `m_secondaryPayment` and
  `CalcPowerCost(..., projectedBasePool)`. Rune costs use 8% base mana / 200 rage / 150 energy /
  120 focus / 150 runic power per rune; other types preserve the cost as a fraction of the paid
  pool. `CheckPower`, `TakePower` and the power-left flags use the paid type.
- Restored `rev_20261126_01_loom_secondary_purchases.sql` and made the operation-id alter
  information-schema-guarded so it is safe on a fresh database. All 14 inserted columns and both
  unique keys match `LoomSecondaryPurchaseSQL.h`.
- Durable ledger: `modules/mod-loom-dualclass/MEMORY.md`. Codestyle passed on every touched C++;
  the Lua fixture passed; the source stage ran 44 passed / 5 failed, all five known Windows host
  artifacts. No build, worldserver start or in-game cast was performed.
