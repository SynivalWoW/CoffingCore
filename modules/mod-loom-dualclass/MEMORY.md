# Memory: Loom Dual-Class

Durable ledger for `mod-loom-dualclass` and its core projection. Read this before changing
pairing, projection, purchases or secondary progression.

Worktree: `C:\Users\skulb\.codex\worktrees\loom-torment-duality\azerothcore-wotlk-coa`,
branch `fix/loom-dual-class-reconciliation` at base `e4d91c3285`; the pair-stat save fix is
`acc472014f`, with the remaining reconciliation and docs commits on the same branch.
Build tree: `C:\CoAC\Source Code\azerothcore-wotlk-coa`, base `e4d91c3285` with working-tree edits
mirroring the branch, the compile authority built into `C:\CoAC\Build`. `modules/*` is tracked in
both trees.

Cross-references: `.agents/docs/systems/ascension-duality.md` (spell 129243 anatomy) and
`docs/superpowers/plans/2026-12-07-dual-class-live-verification.md` (live procedure). The untracked
scratch files `memory.md` (loot module) and `findings.md` (project-wide reconciliation) are not part
of this branch.

---

## 0. Source of truth

| Layer | Location | Authority |
|---|---|---|
| Pairing, selection wire (2963–2965) | `modules/mod-loom-dualclass/src/LoomDualClass.cpp` | Runtime |
| Catalog and purchase policy | `LoomSecondaryCatalog*`, `LoomSecondaryPurchasePolicy.h` | Runtime |
| Reviewed rank fingerprint | `LoomReviewedSecondary.cpp` + `LoomReviewedSecondaryData.h` | Runtime |
| Duality spell shape | `.agents/docs/systems/ascension-duality.md` | Reference; installed DBC wins |
| Projection contract | `src/server/game/Entities/Player/DualityProjection.h` | Compile-time |
| Projection lifecycle | `Player::SetDualityProjection` / `UpdateDualityProjection` | Runtime |
| Cost conversion | `Spell::ResolveCastCost` | Runtime |
| Ledger schema | `rev_20261126_01_loom_secondary_purchases.sql` | Migration |

The untracked 2026-12-06 plan claimed the core projection and resource adapter were delivered. They
were not in this checkout. On 2026-12-07 the plan was reconciled against source and the P0 gaps were
implemented here. The plan's earlier rows describe the upstream export, not this tree.

The build tree is the compile authority. On 2026-12-07 the worktree was seven commits behind and
carried an uncompiled temporary-spell variant. That variant is archived at
`..\pre-reconcile-20261207\`; the worktree was fast-forwarded to `e4d91c3285`, and the reconciled work
is committed on `fix/loom-dual-class-reconciliation`; the build tree carries the same working-tree
edits. The build tree's lifecycle is aura-only:
`SetDualityProjection` only sends learn packets, so `HasStoredActiveSpell` stays false for a projected
passive. The deployed binary and PID recorded in that untracked plan are stale; as of 2026-12-07 there
is no listener on `8085`. No worldserver was started for this pass.

---

## 1. Duality projection (closed 2026-12-07)

`DualityProjection::Spells = {129243, 129245, 129246}`. Helpers `820054`, `820056`, `820057`,
`954699` arrive through the parent's linked effects and the wildcard script; they are not projected
directly.

`Decide(enabled, usable, native, present, ours)` is the whole policy:

| State | Result |
|---|---|
| native | `None`, and an aura previously marked ours is unmarked |
| enabled, usable, absent | `Apply` |
| disabled or unusable, present and ours | `Remove` |
| present but not ours | `None` |

`Player::SetDualityProjection` sends learn/unlearn packets for the three passives, toggles
`m_dualityProjection`, resets the one-second timer and reconciles immediately. It does **not** add
them to the spell map: the build tree's lifecycle is aura-only. Native stored spells and
active-spec talents are never touched. The retired worktree variant that learned them as temporary spells needed
`Player::HasPermanentActiveSpell`; it is archived with the pre-reconcile patch and is not part of
either tree. If the lifecycle ever starts storing them temporarily, add that check first —
`HasStoredActiveSpell` includes `PLAYERSPELL_TEMPORARY` and would mark an owned aura as native.

`Player::UpdateDualityProjection` runs at most once per second (`diff == 0` forces a pass), refreshes
the secondary spell set, then applies/removes the Duality auras. Applied auras are marked with
`Aura::MarkDualityProjection(true)`.

`Aura::CanBeSaved` refuses:

- any aura marked as a Duality projection;
- `820054`, `820056`, `820057` and `954699` while the player's `129243` aura is a marked
  projection and the aura is still solely supplied by Duality.

`954699` stays saveable when `129244` (Path of Fortitude) is also present, because Fortitude then
supplies it independently. `AuraEffect::HandleAuraLinked` already carries the matching
shared-parent rule.

The same predicate refuses the whole pair-stat block (`129247..129277`). That aura is applied
outside the Duality mark; without the range check it is neither passive nor marked and would
serialize. The boundary is covered by `LoomPairStatMask.ReservedBlockIsTheOnlySaveRefusedPairRange`.
`LoomPairStatAuraTest.PairStatAuraSaveRefusalStopsAtTheReservedBlock` constructs a real `UnitAura`
through `Aura::Create` for every id in `129247..129277` and asserts `CanBeSaved()` is false; the
`129278` control asserts the same aura shape stays saveable immediately outside the block.

---

## 2. Secondary spell and cost projection (closed 2026-12-07)

`LoomSecondaryPurchases::LoadActiveGrants` validates each retained receipt against the catalog and
`Loom::DualClass::CanProjectSecondarySpell`, then keeps the highest rank per `(source, entry)`.
`RefreshPurchasedSpells` maps those grants into the player's projection set. Spell `1102136` is
replaced by `9402136` when the native copy is not owned, so the inherited cast keeps its isolated
cooldown.

`Player::SetSecondarySpellProjection` stores the set, sends learn/unlearn packets for entries the
player does not natively own, and reconciles each entry through `UpdateSecondaryPassive`. Projected
passives are auras marked `MarkSecondaryProjection(true)`, removed only while the set still owns
them. Native stored spells and talents always win.

Passive grants are applied by the native `addSpell` path (`CastSpell(this, spellId, true)`), so the
projection does not add them twice. `Spell::ResolveCastCost` skips passives, triggered casts and
zero-cost spells: a projected spell must not turn a free or triggered cast into a resource debit.

`Spell::ResolveCastCost` runs in `Spell::prepare` for spells in the projection set:

| Declared cost | Paid from primary resource |
|---|---|
| `POWER_RUNE` + `RuneCostID` | 8% base mana, 166 tenths (16.6) rage, 15 energy, 12 focus or 15 runic power **per rune** |
| `POWER_MANA` percentage | Recalculated against the secondary class's base mana, then scaled to the paid pool |
| Any other power type | Same fraction of the paid pool as it would take from its native pool |

`m_secondaryPayment` carries the paid power type through `CheckPower`, `TakePower` and the
power-left cast flags. `CalcPowerCost(..., projectedBasePool)` exists only for the projected
percentage-of-mana case. A caster whose display power is `POWER_RUNE` pays `POWER_RUNIC_POWER`.

Native spells (not in the projection set), health costs, item casts and a declared type equal to the
paid type are untouched.

---

## 3. Purchase ledger

`loom_secondary_purchase` is append-only. The receipt is the grant.

| Key | Purpose |
|---|---|
| `PRIMARY (guid, secondary_class, sequence_id)` | Ordered receipt; concurrent workers cannot spend the same sequence |
| `UNIQUE (guid, secondary_class, source_class, entry_id, rank_no)` | Replaying an owned rank is a no-op |
| `UNIQUE (operation_id)` | Request-level idempotency |
| `FK guid -> loom_dual_class` `ON DELETE CASCADE` | Character deletion removes the ledger |

`AppendRank` is a guarded `INSERT ... SELECT` against `loom_dual_class` and
`loom_secondary_talent_spec`; a stale pair revision or spec revision inserts nothing. `Buy` then
reads the exact receipt back before replying `ok`.

The base migration `rev_20261126_01_loom_secondary_purchases.sql` now creates the full table,
including `operation_id`, `created_at` and both unique keys. The upgrade
`rev_20261204_02_loom_secondary_purchase_operation.sql` is information-schema-guarded: it adds the
missing operation column/key and `created_at`, then swaps the old build-scoped
`uq_loom_secondary_owned_rank` for the build-independent `uq_loom_secondary_purchase_rank` when the
data is already unique. Duplicate ranks are left untouched for manual reconciliation. The file
replays as a no-op on a database created by the base. Both were synced to the build tree 2026-12-07.

---

## 4. Active contract gates

`HasDualityContract()` in `LoomDualClass.cpp` accepts the projection only when all hold:

1. `129243`, `129245`, `129246` exist and are passive.
2. `129243` effect 1 links `820054`; effect 2 links `954699`; effect 3 is a dummy with non-zero
   amplitude.
3. `129245` applies `SPELL_AURA_MOD_DAMAGE_PERCENT_DONE`.
4. `129246` applies `SPELL_AURA_MOD_MELEE_RANGED_HASTE` and
   `SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK`.
5. `129245` carries `ITEM_CLASS_WEAPON` + mask `0x1562`; `129246` carries mask `0xA091`.
6. `820054`, `954699`, `820056`, `820057` exist.
7. `aura_wildcard_path_of_duality` is registered and bound to `129243`.

Failure logs `Duality disabled: passive records, weapon overrides or validated Path binding
unavailable` and leaves the projection off.

---

## 5. Verification status

Executed 2026-12-07 against the build-tree mirror of `fix/loom-dual-class-reconciliation` (base
`e4d91c3285`):

| Check | Result |
|---|---|
| `MSBuild AzerothCore.slnx -t:"game;modules;unit_tests" -p:Configuration=RelWithDebInfo` | Exit 0 after rebuilding `LoomPairStatAuraTest.cpp` and relinking; `game.lib`, `modules.lib`, `unit_tests.exe` present; 3 pre-existing `WorldMock.h` C4068 warnings |
| `unit_tests.exe --gtest_filter="DualityProjection.*:LoomDualClassRules.*:LoomSecondaryTalentPolicy.*:LoomSecondaryCatalog.*:LoomSecondaryPurchases.*"` | 12/12 passed across 5 suites |
| `tests/secondary_purchase_mysql.py` (build-tree and worktree copies) | Passed after the SQL codestyle rewrite: concurrent buy, rank replay, stale class/spec, retention, cascade, replayed guarded operation migration, 13-column upgrade key swap, `created_at` backfill, duplicate-rank retention, both-key convergence, cross-build replay rejection, operation-id binding |
| `codestyle-sql.py --files rev_20261204_02_loom_secondary_purchase_operation.sql` | Passed 2026-12-07 after rewriting the guards as `SELECT IF(EXISTS(...)) INTO @var` with backticked `information_schema` identifiers |
| Worktree/build-tree reconciliation (2026-12-07) | Worktree reset to `e4d91c3285`; source parity checked; eleven tracked edits mirrored; no worldserver start |
| Pair-stat save refusal + direct aura test (2026-12-07) | `Aura::CanBeSaved` refuses `129247..129277`; `Aura::Create` test asserts false for every reserved id and true at `129278`; rebuild exit 0; `LoomPairStatMask*`/`LoomPairStatAuraTest`/`LoomPairNames`/`DualityProjection` 10/10 |
| Standalone power fixture (2026-12-07) | MSVC fixture passed: 166-tenths rage rate and the 964/104 conversions |
| `modules/mod-loom/client/tests/test_loom_hub_wire.py` | Passed 2026-12-07 after loading `LoomBoardWire`, switching the fixture to a v2 snapshot and using in-range node IDs |
| `modules/mod-loom/client/tests/test_loom_secondary_advancement.py` | Passed 2026-12-07 after loading `LoomBoardWire` and updating the 2974/2975 wire shapes |
| `tools/verify_all.py --stages source --base e4d91c3285` | PASSED 2026-12-07: 3 passed / 0 failed; report `.cache/verify-all/20261207-175835/report.json` |
| Build / worldserver / in-game | Compiled only. No worldserver start, no client session, no cast or resource debit |

The disposable schema used `mysqld --initialize-insecure` in a temp datadir over a named pipe; no
service database was touched. Do not claim a live cast, resource delta or saved-aura behavior from
source inspection.

---

## 6. Invariants

- The primary class byte stays native. Never rewrite `UNIT_FIELD_BYTES_0`.
- Server is authoritative; Lua renders only.
- Projected spells and auras are temporary and must never be serialized. Native ownership wins.
- One receipt per grant, replay-safe by rank and operation id.
- `DualityProjection::Spells` and `MarkDualityProjection` move together with the parent and both
  weapon spells.
- SQL is additive in `pending_db_*`, never a `base/` edit.
- `modules/` is tracked in both trees: verify module state with `git status` and the file content.

---

## 7. Next

1. Live: execute `docs/superpowers/plans/2026-12-07-dual-class-live-verification.md` against the
   992-pair matrix. Tiers: identity 992, functional ring 32, Hero 62, four overrides, native Wildcard,
   selection wire/context, rune conversion, purchases. No worldserver was started by this pass.
2. Apply the five character migrations to the real character database, base before the operation
   alter; the alter is replay-safe.
3. Add `Player::HasPermanentActiveSpell` only if the projection ever starts learning the passives
   as temporary spells; the build tree's aura-only lifecycle does not need it today.

---

## 8. Single-source rule (2026-12-07)

The worktree carries the committed candidate on `fix/loom-dual-class-reconciliation` (base
`e4d91c3285`); the build tree is the compile-authority checkout at the same base with the matching
working-tree edits. The branch is the reviewable record; the build tree is the binary proof. The
former ignored `modules/*` copy is gone: the module is tracked in both trees.

1. Make every code, SQL, fixture and ledger change in the build tree first. Build and test there.
2. Mirror the accepted file to the worktree and commit it on the branch; never edit the worktree
   independently. A worktree-only file is either archived or promoted to the build tree, not left as
   a second truth.
3. Keep `modules/mod-loom-dualclass/tests/` byte-identical. Run the fixture in both trees; a fixture
   that exists in only one tree is a false green.
4. SQL migrations land in both trees. The base purchase migration runs before the operation alter;
   the worldserver is stopped for either character migration.
5. Build `game`, `modules` and `unit_tests` from `C:\CoAC\Build` in `RelWithDebInfo`; do not start
   `worldserver` unless asked.
6. The pre-reconcile archive is outside the repository at
   `C:\Users\skulb\.codex\worktrees\loom-torment-duality\pre-reconcile-20261207\`; it holds the
   retired temporary-spell patch, the unrelated loot/XP edits and the orphan paragon diagnostic
   fragments. It is evidence, not source.

---

## 9. Live verification matrix (2026-12-07)

`docs/superpowers/plans/2026-12-07-dual-class-live-verification.md` is the procedure;
`docs/superpowers/plans/2026-12-07-dual-class-live-verification-matrix.csv` holds 992 ordered pairs
(32 classes, primary != secondary) with expected names and ring/Hero/override flags. The generator
`modules/mod-loom-dualclass/tests/generate_live_matrix.py` parses `LoomPairNames.cpp` and
`SharedDefines.h`; it prints `992 ordered pairs, 992 unique names`, `ring=32 hero=62 overrides=4`.
The checklist is pending: no worldserver was started and no live result exists.

---

## 10. Known drift (2026-12-07)

- `.loomdiag` exists in the deployed 2026-12-06 image but not in the current source; a rebuild from
  the candidate branch drops it. Do not gate live acceptance on the command.
- `129380`/`129381`/`129382` exist as `spell_dbc` rows in the untracked
  `rev_20261206_loom_pair_passives.sql` but no current source learns them. The shipped 5% pair effect
  is the `129247..129277` aura. The plan's "pair passives implemented end to end" row describes the
  upstream export, not this tree. The SQL is historical scratch, not a deployment or acceptance
  dependency; do not apply it for this checklist.
- Documentation drift fixed: per rune the code pays 166 tenths (16.6) rage, 15 energy, 12 focus or
  15 runic power. README, this ledger, the untracked 2026-12-06 plan and the standalone fixture
  previously said 20/200 rage and 150/120/150 for the other pools.
