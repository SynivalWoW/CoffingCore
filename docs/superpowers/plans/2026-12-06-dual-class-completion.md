# Dual-Class completion plan (2026-12-06)

## 2026-12-07 source-of-truth reconciliation

The worktree was seven commits behind the build tree and carried an uncompiled P0 variant that
learned the Duality passives as temporary spells. It also added `Player::HasPermanentActiveSpell` to
distinguish a projected temporary spell from a native one. That variant is retired: the worktree was
archived and fast-forwarded to `e4d91c3285`; the reconciled work is committed on
`fix/loom-dual-class-reconciliation` (pair-stat save fix `acc472014f`), and the build tree carries
the matching working-tree edits.

The authoritative implementation is the build tree's aura-only lifecycle:

- `src/server/game/Entities/Player/DualityProjection.h` holds the spell set and the five-input
  `Decide` contract. `modules/mod-loom-dualclass/tests/duality_projection.cpp` is its standalone
  headless specification.
- `Player::SetDualityProjection` sends learn/unlearn packets for the three passives and toggles the
  projection; it does not store them in the spell map. `Player::UpdateDualityProjection` runs at most
  once per second, refreshes the secondary spell set, and applies/removes the Duality auras.
  `HasStoredActiveSpell` is therefore sufficient; `HasPermanentActiveSpell` is not in either tree.
- `Aura::MarkDualityProjection` marks auras applied by the projection. `Aura::CanBeSaved` refuses
  them and refuses `820054`/`820056`/`820057`/`954699` while their `129243` parent is projected;
  `954699` remains saveable when `129244` Fortitude also supplies it.
- `Player::SetSecondarySpellProjection` is consumed by `LoomDualClass`; purchased passives are applied
  through the native `addSpell` path and reconciled through `UpdateSecondaryPassive`.
- `Spell::ResolveCastCost` converts a projected spell's cost to the caster's primary resource. Rune
  costs use the documented 8% base mana / 166 tenths (16.6) rage / 15 energy / 12 focus / 15 runic
  power per rune. Other types preserve the cost as a fraction of the paid pool; projected mana
  percentages use `CalcPowerCost(..., projectedBasePool)` against the secondary class's base mana.
  `m_secondaryPayment` carries the paid type through `CheckPower`, `TakePower` and the power-left
  flags.
- `rev_20261126_01_loom_secondary_purchases.sql` restores the ledger the operation-id alter
  assumed. The alter is now information-schema-guarded, so a fresh database that already carries
  both keys applies it without a duplicate-column failure.

Live verification is not claimed. The 992-pair procedure is
`docs/superpowers/plans/2026-12-07-dual-class-live-verification.md`; no worldserver was started.

Durable module state: `modules/mod-loom-dualclass/MEMORY.md`.

## Delivered

> Historical upstream export, not the current tree. The rows below include `129380`–`129382`
> passive SQL rows (no current source learns them), `ApplyPairStat`, `.loomdiag` and a then-current
> 78,458-byte client patch. See `MEMORY.md` §10 for the live-tree state.

- **Endless Paragon refusal fixed at the source.** `Loom::IsValidDebitRequest` accepted only
  `[a-z._]` in receipt purposes while every endless purpose carries rank digits
  (`loomtree.as.bc.e1`). `TryDebit` returned `InvalidRequest` before any row was written.
  Digits are now legal, covered by `LoomWalletRules.AcceptsEndlessRankPurposesWithDigits`.
- **Debit replay binding fixed.** `CHAR_UPD_LOOM_PROGRESS_DEBIT` bound `last_debit_id<>?` to
  the amount; it now binds the operation ID.
- **Live MySQL proof.** A rolled-back transaction on Loril's account (scope 1, owner 5)
  updated the wallet by 300, inserted the `loomtree.as.bc.e1` receipt and generated
  `loom_tree_slot = loomtree.as.bc.e1`. No data was committed.
- **Pair passives implemented end to end.** IDs 129380 (`Duality of the Pair`), 129381
  (`Duality: Might`) and 129382 (`Duality: Grace`) are free in both stores and now exist as
  passive rows in the client `Spell.dbc` (dummy aura 4, icon 2023, English name and
  description on all locales) and as `spell_dbc` rows in
  `data/sql/updates/pending_db_world/rev_20261206_loom_pair_passives.sql`. `LoomDualClass.cpp`
  learns them temporarily whenever a pair exists, removes them when it is cleared and forces
  a stat rebuild. 129400–129402 were rejected because 129400 already exists in the client
  DBC.
- **5% pair bonus implemented.** `LoomParagon.cpp` adds `ApplyPairStat`, applied from
  `OnPlayerAfterUpdateStats`/`OnPlayerAfterUpdateStat` after paragon gear bonuses. It unions
  `PrimaryStatSet` for the native and secondary classes and scales each selected stat by 105%.
  The two hooks are mutually exclusive per update, so the bonus does not compound.
- **Paragon content expanded to 51 paragon nodes per class (68 Druid), 75 total (92 Druid).**
  Slots 1–32 keep their original meaning; slots 33–92 add nodes across the four boards and
  three ascendance wings. All gates are on the 10-level ladder (`10/20/30/40/50/60`). Appended
  nodes are themed by class wing in `Name()` (for example `Iron Vanguard: Deep Warden`).
- **Client patch rebuilt** with ANSI paths for this StormLib build and the then-current
  78,458-byte `LoomHub.lua`, bounded at `selected*100+92`. Members and SHA256s are verified;
  `Patch-ZZZZSyn1.20261203.mpq` and `Patch-ZZZZSyn1.bound64.mpq` preserve earlier builds.
- **GM diagnostic.** `.loomdiag` (`SEC_GAMEMASTER`) reports the pair passives, one line per
  union primary stat with `pre`, `post`, `expected`, delta and computed percentage, contiguous
  endless receipts with rank/bonus/next cost, board usage and the wallet. `CachedProgress`
  records the first value read before scaling, the value read back after, and the hop count;
  the pair secondary is stored separately from the capped rank-set secondary so a capped
  secondary cannot produce a false failure.
- **Secondary Advancement Lua fixture runs headlessly** through
  `modules/mod-loom/client/tests/test_loom_secondary_advancement.py`, proving the catalog page,
  row point costs, stale-receipt rejection and the `2975` purchase wire. It is **green** after
  the 2026-12-07 harness repair (loads `LoomBoardWire`, current 2974/2975 shapes); the historical
  delivery claims below are not current evidence.

## Deployment steps

1. Apply `rev_20261116_03_loom_dual_class.sql`, `rev_20261124_01_loom_secondary_talents.sql`,
   `rev_20261126_01_loom_secondary_purchases.sql`, `rev_20261203_01_loom_secondary_progress.sql`
   and `rev_20261204_02_loom_secondary_purchase_operation.sql` to the character database. The base
   purchase migration must run before the operation-id alter; the alter is idempotent if both keys
   already exist.
2. Apply `rev_20261204_01_loom_threads_rename.sql`, `rev_20261204_03_loom_duality_contract.sql`,
   `rev_20261204_04_loom_pair_buffs.sql` and `rev_20261206_loom_pair_passives.sql` to the world
   database before the next server start; `LOAD_DBC` merges the passive rows into `sSpellStore`.
3. Rebuild and restart `worldserver`; the spell patch rows are prepared at startup from the
   registered IDs.
4. Ship `Patch-ZZZZSyn1.mpq`; it now contains both the passive rows and the 92-bound addon.
   A stale addon would reject node IDs above its bound.
5. Log in with a paired character and confirm the three passives in the General tab, the stat
   sheet delta and one purchased cast with its converted resource delta.

## Deployment status (2026-12-06)

**Superseded 2026-12-07:** the PID and listener below are historical. No `8085` listener exists, and
no worldserver was started for the reconciliation or the checklist. Treat the deployed image as an
older build, not the current source.

- `rev_20261206_loom_pair_passives.sql` is applied to `acore_world`; the updater recorded hash
  `700E07F49A6EDF0E79DE96D69446C55641A1FED0`. The file now uses `REPLACE INTO` so a manual
  import followed by the auto-updater cannot collide on the primary key.
- The hardened binary is deployed to `C:/CoAC/Build/bin/RelWithDebInfo/worldserver.exe`
  (SHA256 `ce8e2661…`) and running as PID 22092; it listens on 8085 and logged
  `WORLD: World Initialized In 0 Minutes 34 Seconds` in `logs/loom-diag-final3.log`. Earlier
  images are preserved: `worldserver.exe.prediag` (`a0872fe6…`), `.preproof` (`a79d5281…`),
  `.prefloor` (`8fda4a24…`), `.preaudit2` (`671903cf…`), `.preaudit3` (`f9e0a357…`) and
  `.prepassive`. The deployed image contains the `loomdiag`, `5% floor exact` and capped-board
  failure strings; its live output still needs a logged-in character.
- Board geometry against the actual 684x410 canvas: 17-node boards use 28 px buttons at
  4.07 px per unit; the closest node centers are 43.8 px apart, so they do not overlap.
  Ascendance boards keep 42 px buttons and are at least 83.9 px apart.
- Client-only checks still pending: spellbook entries, the 5% sheet delta, one real endless
  purchase, and a rendered board. These require a logged-in client session.

## Verification (2026-12-07)

- `python apps/codestyle/codestyle-cpp.py --files <all touched C++>` → passed.
- `python -B modules/mod-loom/client/tests/test_loom_secondary_advancement.py` → passed
  2026-12-07 after loading `LoomBoardWire` and updating the 2974/2975 wire shapes.
- `python -B modules/mod-loom/client/tests/test_loom_hub_wire.py` → passed 2026-12-07 with a v2
  snapshot and in-range node IDs.
- `python -B tools/verify_all.py --stages source --base HEAD` → 44 passed, 5 failed. All five are
  the known Windows host artifacts recorded in `memory.md` §5.1: NTFS file modes in
  `test_capture_sql.py` and four conformance suites comparing POSIX separators (`\\` vs `/`) or
  calling `os.killpg`. None reads the changed files. The source stage is **not green**.
- The migration column set was checked against `LoomSecondaryPurchaseSQL.h`; all 14 inserted
  columns and both unique keys are present.
- **Executed 2026-12-07 against the build-tree mirror** (`C:\CoAC\Source Code\azerothcore-wotlk-coa`,
  base `e4d91c3285`): MSBuild `game;modules;unit_tests` in `RelWithDebInfo` exited 0 with 3
  pre-existing `WorldMock.h` C4068 warnings; `unit_tests.exe` ran the `DualityProjection` and four
  dual-class policy suites, 12/12 passed.
- **Pair-stat save refusal (2026-12-07).** `Aura::CanBeSaved` now refuses the whole
  `129247..129277` block; previously the pair aura was neither passive nor marked and could
  serialize. `SpellAuras.cpp` and `LoomPairStatMaskTest.cpp` rebuilt (exit 0); the direct
  `Aura::Create` test covers both boundaries and a `129278` control, and
  `LoomPairStatMask*`/`LoomPairNames`/`DualityProjection` ran 10/10.
- **Standalone board/power fixture (2026-12-07).** `standalone_board_power.cpp` compiled with
  MSVC (`cl /std:c++20`) and ran: `standalone board/power assertions passed`, covering the
  166-tenths rage rate and the 964/104 conversions.
- **Executed 2026-12-07:** `secondary_purchase_mysql.py` on disposable MySQL 8 schemas passed
  concurrent buy, rank replay, stale class/spec, retention, cascade, a replayed guarded operation
  migration, the 13-column upgrade path (including `created_at` backfill, the duplicate-rank
  retention branch and both-key convergence) and operation-id binding. The harness had three defects,
  all fixed: it interpolated `operation_id` unquoted, its argument list was shifted by one (the
  UUID landed in `d.guid`) and it never applied the guarded operation migration.
- The upgrade path was leaking a cross-build rank replay: a 13-column database kept the
  `build_id`-scoped rank key, so the same entry/rank under a different build inserted a second
  receipt. `rev_20261204_02_loom_secondary_purchase_operation.sql` now adds `created_at`, swaps
  that key for the build-independent `uq_loom_secondary_purchase_rank` when the data is already
  unique, and leaves duplicate ranks for manual reconciliation. The fixture builds the old schema,
  applies the alter and asserts both the new key and the rejected replay.
- **No core copy was made:** build-tree commit `a18a57cd90` already implements
  `ResolveCastCost`, `m_secondaryPayment`, `projectedBasePool`, `MarkDualityProjection` and the
  `SetSecondarySpellProjection` consumer in a newer aura-only form. The worktree's temporary-spell
  variant (`HasPermanentActiveSpell`) is not in that tree and must not overwrite it. The two
  purchase migrations and the fixture were synced.
- **Not run:** no `worldserver` start, no client session, no cast, no resource debit. The deployed
  binary and PID in the 2026-12-06 status are stale; no `8085` listener exists.

## Remaining follow-ups

- **17-node board readability.** Geometry does not overlap, but the dense boards have not been
  viewed in a live client. A visual pass may still want a board zoom control.
- **Balance.** Appended nodes reuse existing per-rank values (100/150 bp, prices 100/150), so a
  full board is substantially stronger. Tune `basisPoints` after playtesting.
- **Aura policy.** The passives use a dummy aura for display; the actual 5% is code-driven.
  If the design wants a manually cancellable/recastable buff, that is a separate spell with a
  real aura and cancel handling.
- **Live client verification.** Pending. Execute
  `docs/superpowers/plans/2026-12-07-dual-class-live-verification.md` against the 992-pair matrix.
  The 2026-12-06 PID and listener are historical, and `.loomdiag` is not in the current source. No
  worldserver was started for this pass.
- **GM repair tooling.** `.loomdiag` diagnoses the pair passives, the multiplier and the
  endless receipts, but no command resets ranks or repairs missing passives.

## Literal 50 nodes per board — scope (not implemented)

The requested target is 50 Paragon nodes on every board. Delivered is 17 Paragon nodes per
board (51 per class, 68 Druid). Closing the gap is a content and wire-format expansion, not a
layout tweak.

| Measure | Delivered | Literal 50/board |
|---|---:|---:|
| Paragon nodes per board | 17 | 50 |
| Paragon nodes per class | 51 | 150 |
| Paragon nodes, Druid | 68 | 200 |
| Ascendance nodes (unchanged, not boards) | 24 | 24 |
| Total `Nodes` entries, non-Druid | 75 | 174 |
| Total `Nodes` entries, Druid | 92 | 224 |
| New node rows to author | 0 | 99 (132 Druid) |

### Wire IDs

`NodeId(classId, slot) = classId * 100 + slot` cannot encode slot 100 or above: class 19
slot 120 and class 20 slot 20 both produce 2020. The graph's `slot` and `parent` are `uint8_t`;
224 entries fit, but the id encoding fails before that ceiling. Required changes:

- Resize `Nodes` to 224 and `Ranks` to 225. Those slots still fit `Node::slot`/`parent` as
  `uint8_t` (max 255), so widening to `uint16_t` is optional headroom, required only if the
  graph may exceed 255.
- Change the id base to `classId * 1000 + slot` (maximum 32,224) in `NodeId`, the `id / 100`
  and `id % 100` split in `HandleBuy`, `SendSnapshot`, and the client's two predicates at
  `LoomHub.lua` lines 175/179 (`selected * 100 + 1 .. selected * 100 + 92`). The client bound
  becomes the node count constant (224), not 92.
- Receipt purposes are unaffected: `SlotCode` is two base-26 letters (676 slots) and
  `loomtree.<class>.<slot>...` stays unique. Existing receipts need no migration because the
  database stores purposes, not wire ids.
- The snapshot body grows from roughly 75-92 rows to 174-224 rows. A worst-case row is about
  342 bytes (5-digit id/parent, 12-byte state, 30-byte name, 213-byte description, 45-byte icon
  path): 224 rows is about 76 KB, above the existing 65,536-byte `LoomWire`/`LoomOutbox` cap.
  Typical rows are about 200 bytes (~45 KB), so the margin is not guaranteed. Measure the
  serialized body once the rows exist; if it crosses, raise both `MaxBodyBytes` constants with
  the client reassembly limit, or split the snapshot per board. `body.reserve(9000)` in
  `SendSnapshot` should rise to 80,000.
- A stale client sends the old id base; the server must be shipped with its matching addon in
  `Patch-ZZZZSyn1.mpq`, so the protocol bump is mandatory in the same patch.

### Client layout

The current 684x410 canvas maps 0-100 to 4.07 px/unit; 17-node boards use 28 px buttons with
gaps of at least 43.8 px. Fifty nodes distributed over the usable 84x70 unit area (an 8x7
lattice) gives about 48 px horizontal and 47 px vertical spacing, so 50 nodes fit at 24 px with
a `nodeSize + 14` ring (38 px); 28 px with the current `+22` ring is 50 px and would touch at
that vertical spacing. The work is:

- Re-author each board's coordinates from the current two-cluster anatomy into a 50-position
  tier/lattice layout while preserving one root, one legendary, one endless and valid parents.
- Lower the dense-node threshold: `nodeSize = #list > 12 and 28 or 42` becomes a three-step
  size (42 / 28 / 24) and the border offset drops from 22 to 14 above 32 nodes.
- The existing wheel zoom (0.55-3.0) and pan already cover readability; no new scroll model is
  needed. Edges reuse `view.edges` and grow to 98 textures per board.
- The board panel and dropdown stay unchanged; only positions and node sizing move.

### Content and tests

- 99 new rows (132 with Druid's fourth board), each with slot, tree, branch, parent, coordinates,
  rank cap, level gate, price, effect, basis points and a themed label. Names are generated per
  class by `Name()`, so the rows are shared across all 32 classes.
- `LoomParagonGraphTest`'s exact-count expectations (75/92, 51/68), `ValidGraph`, and the
  `static_assert` need the new totals; add a per-board count assertion of 50.
- `LoomHub.lua` changes require an MPQ rebuild and SHA256 verification. `Spell.dbc` is untouched.

### Bound

A literal 50/board is roughly 3x the current Paragon content, a wire-id base change and an
addon bound change. It does not change `MaxBoards = 5`, so a character still allocates at most five
boards; the density is a content decision, not a power-ceiling decision.

## Verification commands

```
python -B modules/mod-loom/client/tests/test_loom_secondary_advancement.py
python -B tools/verify_all.py --stages build,unit --base origin/main
```

The `harness` stage reports unrelated conformance failures in this Windows checkout and does
not discover module-local tests in this checkout's configured stages.
