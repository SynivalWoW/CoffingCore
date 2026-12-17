# Findings: CoffingQuest / CoAC "Loom" — full project scope

Evidence gathered 2026-11-28 by read-only inspection of
`C:\Users\skulb\Documents\Codex\2026-08-02\sc\exports\loom-chat-backup-2026-11-28`
and the live worktree `C:\Users\skulb\.codex\worktrees\loom-torment-duality\azerothcore-wotlk-coa`.
Nothing below was compiled, launched or played. Counts are from the checkout state on disk.

---

## 1. What the project is

CoffingQuest is a World of Warcraft 3.3.5a server on the Conquest of Azeroth fork of AzerothCore.
**Loom** is its meta-progression suite: a server-authoritative layer that sits beside — never inside —
AzerothCore's native class, difficulty, talent and loot systems, surfaced through one in-game hub.

The defining architectural choice, repeated in every spec: Loom state is *additive and separate*.

| Loom owns | Native CoAC keeps |
|---|---|
| Loom XP wallet and receipts | Character XP, level and the class byte |
| Perk ranks, Paragon boards, Ascendance wing | Talent trees and specialization spend |
| Secondary class identity and projection | Primary class ID, power type, class spells |
| Torment tier | Dungeon/raid `Difficulty`, saves, resets |
| Auto-loot preference and corpse scan | Loot ownership, rolls, master loot, bag rules |
| Checkpoint discovery | Flight-master taxi service |

The payoff target is a player who can hold two classes at once, buy Loom ranks from a shared wallet,
run a separate outdoor/raid difficulty and have loot collected without a perk — with a rollback path
for every one of them.

---

## 2. Export map

`loom-chat-backup-2026-11-28` (portable recovery bundle, 22,340 files)

| Path | Files | What it actually is |
|---|---:|---|
| `skills/` | 141 | Codex skill definitions: `coding-gods`, `hatch-pet` (image→sprite atlas pipeline), `superpowers/*` (brainstorming, executing-plans, subagent-driven-development, systematic-debugging, TDD, verification-before-completion, writing-plans). Process tooling, not game code. |
| `memory/` | 4 | `loom-memory-registry.md` (2 task groups + user preferences + reusable knowledge), one 15 KB rollout summary, `README.md` pointing at `~/.codex/memories/MEMORY.md`. |
| `workspace/docs/` | 10 | 1 design concept (62 KB), 6 research notes, 2 implementation plans, 1 rebuild spec. |
| `workspace/graphify-out/` | 155 | Graphify AST cache, `graph.json` (9.9 MB), `GRAPH_REPORT.md`, `graph.html`. |
| `active-checkout/modules/` | 251 | Copies of `mod-loom`, `mod-loom-dualclass`, `mod-loom-loot`. |
| `active-checkout/working-tree/` | 21,772 | Partial copy of the source checkout: 28 changed core files plus `data/sql`, `docs`, `graphify-out`. **Not buildable as-is.** |
| `active-checkout/active-checkout.diff` | 1 | 84 KB, 28 files, 782 added / 79 removed lines. The authoritative core-integration record. |
| `active-checkout/git-status.txt` | 1 | 28 modified, 25 untracked paths at export time. |
| `active-checkout/working-tree-manifest.txt` | 1 | 2.6 MB path manifest. |

Both attached documents agree with the tree. `MILESTONE-LEDGER.md` lists seven covered systems and names the
five known open defects; `README.md` states the bundle contains source and test material, not a compiled build.

---

## 3. Modules

Four static modules. Each exposes `Addmod_<name>Scripts()` and contributes test sources via
`ACORE_MODULE_TEST_SOURCES`; each must be linked statically alongside `mod-loom`.

| Module | C++/H lines | Lua lines | Role |
|---|---:|---:|---|
| `mod-loom` | 3,061 | 3,897 | Transport, wallet, perks, checkpoints, Torment policy, hub client |
| `mod-loom-dualclass` | 871 | 0 | Pairing, projection, secondary specs, secondary purchases |
| `mod-loom-loot` | 143 | 0 | Universal open-world creature auto-loot |
| `mod-loom-paragon` | 781 | 0 | Paragon boards and Ascendance wings, all 32 classes |

### `mod-loom`

Sources: `LoomWire.h` (framing/chunking/reassembly), `LoomComm.cpp|h` (handler registry + `Send`),
`LoomProgression.cpp|h` (wallet, mode, GM XP command), `LoomPerks.cpp|h` + `LoomPerkCatalog.h` +
`LoomSharedPerkDefinitions.inc` (catalog and rank purchase), `LoomWalletRules.h` (pure debit policy),
`LoomOutbox.h`, `LoomCheckpointCatalog.cpp|h`, `LoomCheckpointRules.h`, `LoomCheckpointRequest.h`,
`LoomCheckpoints.cpp`, `LoomTormentRules.h`, `LoomFieldScholarRules.h`, `LoomCarrionRules.h` (export only),
`loom_loader.cpp`.

Nine GoogleTest fixtures plus `loom_bridge_test.lua`. `LoomWireTest` and `LoomWalletRulesTest` are the
foundation pair; the rest cover catalog, checkpoints, Torment and Field Scholar.

Client: `LoomBridge.lua|toc`, `LoomHub.lua` (41 KB), `LoomPerks.lua` (15 KB), `LoomCheckpoints.lua`,
`LoomPairNames.lua`, plus patched Blizzard files `CharacterItemSlotButton.lua` and
`GlueXML/CharacterSelect.lua|xml` (58 KB + 64 KB) for pair names on the character sheet and select screen.
`build_loom_patch.py` builds `Patch-ZZZZSyn1.mpq`; `Spell.dbc` (209 MB) is the reference client DBC.

### `mod-loom-dualclass`

Split into a pure-policy layer (`LoomDualClassRules.h`, `LoomSecondaryTalentPolicy.h`,
`LoomSecondaryPurchasePolicy.h`, `LoomSecondaryPurchaseContext.h`) and SQL/runtime
(`LoomDualClass.cpp|h`, `LoomSecondaryTalents.cpp|h`, `LoomSecondaryPurchases.cpp|h`,
`LoomSecondaryPurchaseSQL.h`, `LoomSecondaryCatalog.cpp|h`, `LoomSecondaryCatalogDBC.cpp`,
`LoomReviewedSecondary.cpp`). Five unit tests and two Python probes (`project_fire_blast.py`,
`secondary_purchase_mysql.py`).

### `mod-loom-loot`

One implementation file `LoomLoot.cpp`, one policy header, one conf. Kill hook plus a once-per-second
corpse scan (`LoomLoot.CorpseScanRadius`, default 20 yards, 0 disables).

### `mod-loom-paragon`

`LoomParagon.cpp`, `LoomParagonGraph.h`, `LoomParagonGraphTest.cpp`. **Present only in the worktree** — see §7.

---

## 4. Protocol: `AAM0x9`

Addon-whisper transport. Server frames are `AAM0x9\t<opcode>\t<body>`; client frames are `<opcode>\t<body>`.
`LoomWire::MaxFrameBytes = 255`, slices at 180 bytes, `@`-prefixed body marks a chunked message and the
reassembler bounds position, chunk count and a 30-second expiry.

The CoAC rebuild occupies **one contiguous 24-opcode band**. This is materially different from the legacy
CoffingCore module, whose inventory lists roughly 200 opcodes across 0–2941 (see §11).

| Opcode | Owner | Direction | Purpose |
|---:|---|---|---|
| 2950 | LoomComm | req | Capabilities → `1\|loom_hub\|wallet` |
| 2951 | LoomProgression | req | Wallet state |
| 2952 | LoomProgression | req | Character/account wallet mode |
| 2953 | LoomPerks | req | Perk catalog |
| 2954 | LoomPerks | req | Buy perk rank |
| 2955 | LoomPerks | resp | Rank purchase result |
| 2956 | LoomCheckpoints | req | Checkpoint snapshot |
| 2957 | LoomCheckpoints | req | Travel to checkpoint |
| 2958 | LoomCheckpoints | resp | Travel result |
| 2959 | LoomComm | req | Hub feature flags (probed by handler presence) |
| 2960 | LoomParagon | req | Board snapshot (nodes, ranks, costs) |
| 2961 | LoomParagon | req | Buy node rank |
| 2962 | LoomParagon | resp | Node purchase result |
| 2963 | LoomDualClass | req | Pairing snapshot |
| 2964 | LoomDualClass | req | Select secondary class |
| 2965 | LoomDualClass | resp | Pairing result |
| 2966 | LoomLoot | req | Auto-loot preference |
| 2967 | LoomLoot | req | Set auto-loot preference |
| 2970 | LoomComm | req | Torment tier preview |
| 2971 | LoomDualClass | req | Pair display name for a target |
| 2972 | LoomSecondaryTalents | req | Secondary spec snapshot + budgets |
| 2973 | LoomSecondaryTalents | req | Select secondary spec |

Feature gating is **capability-by-handler-presence**: `2959` only advertises Paragon when 2960+2961 exist,
dual class when 2963+2964 exist, secondary specs when 2972+2973 exist, and loot when 2966+2967 exist.
A missing module therefore disables its hub panel instead of erroring — the right shape for staged rollout.

---

## 5. Subsystem status

| System | Status | Evidence |
|---|---|---|
| Transport, chunking, reassembly | **Implemented** | `LoomWire.h`, `LoomWireTest`, `LoomHubWireTest.lua` |
| Loom XP wallet + receipts | **Implemented** | `LoomWalletRules.h`: 10 % of awarded XP, remainder carry, 32-hex operation ID, conflict/already-applied classification |
| Perk catalog | **Implemented, mostly locked** | 62 entries = 59 shared + legacy Bound Heart + 3 unpurchasable ClassFocused placeholders. Field Scholar and Wayfinder are the only live effects |
| Perk rank purchase | **Implemented** | 2954/2955, receipt-guarded debit, capstone fields in the definition |
| Paragon / Ascendance | **Implemented (first pass)** | 32 classes × 3 boards (4 Druid) + 3 wings; effects limited to max health, NPC damage, NPC mitigation, spell healing; one wing per character/class via generated unique key |
| Dual-class pairing | **Implemented** | 2963–2965, revision-guarded DB write + read-back, suppressed (not deleted) on native class change |
| Pair display names | **Implemented** | `LoomPairNames.lua` + patched CharacterSelect + pre-login delivery; `Spellblade` / `Runebreaker` exemplars |
| Duality projection | **Implemented, fail-closed** | Path of Duality 129243, Unleashed Force 129245, Twin Flurry 129246; disabled when spell data or script binding is missing |
| Secondary specialization | **Implemented** | 2972/2973, `loom_secondary_talent_spec`, read-only budget display, no secondary spend yet |
| Secondary Advancement | **Ported** | `LoomSecondaryCatalog*`, `LoomSecondaryPurchases*`, `2026-11-25-secondary-advancement.md`, `rev_20261126_01` (restored 2026-12-07) |
| Universal creature auto-loot | **Implemented, unverified in game** | Kill hook + 1 Hz corpse scan, native tap/roll/master/inventory rules preserved, per-character opt-out |
| Gathering / skinning / containers | **Designed only** | `mod-loom-loot/README.md` "Remaining integration"; `LoomGatherPolicy.h` exists in the export only |
| Checkpoints | **Suspended** | `loom_loader.cpp` does not register `AddSC_loom_checkpoints`; catalog, rules and 6 migrations retained |
| Torment | **Normal + I only, partial** | `Tier` enum + `Decide()` policy + 1–11 wire mapping; outdoor respawn store `loom_world_respawn`; `MapMgr` layer routing only in the export |
| Attunement 2 % | **Designed only** | Concept §C; needs authoritative baseline stat extraction per slot |
| Affixes / heroic tags | **Designed only** | Concept + README; notes legacy 611xxx IDs collide with native CoAC spells |
| Builds, Last Vigil, Stronghold, resource bank | **Designed only** | Rebuild spec retains them; no CoAC implementation |
| Wardrobe / Vanity / Prestige | **Delegated to native CoAC UI** | `mod-loom/README.md` |

### Perk model in one paragraph

Four shared categories of 15, each normally 20 ranks at one percentage point per rank with an automatic
capstone at 20; Wayfinder is the two-rank exception. Each playable class adds 15 Class perks in three
five-perk themed sets, with 3/5 and 5/5 set bonuses. Primary and secondary catalogs are both effective;
no six-slot cap; proc-created events cannot retrigger. The design targets **540 perks** (60 shared + 32 × 15)
and the stated launch gate is complete 15-per-class coverage for every enabled class.

**Important drift:** `LoomSharedPerkDefinitions.inc` now holds **59** shared definitions, because Wayfinder
was removed as a purchased perk when checkpoint access became universal (`LoomCheckpointRules` no longer
gates on rank). The design document still describes a 60-perk catalog with Wayfinder as rank 1–2. The
catalog, the design doc and the module README disagree; the implementation is the truth, and the design
doc needs a revision note.

---

## 6. Persistence

Fourteen pending migrations across two databases, all additive, all under
`data/sql/updates/pending_db_*` per the repo's SQL rule.

| DB | Migration | Purpose |
|---|---|---|
| characters | `rev_20261106_01_loom_progress_wallet` | Wallet balances |
| characters | `rev_20261107_01_loom_progress_debit` | Debit ledger |
| characters | `rev_20261107_02_loom_wallet_receipt_guard` | Idempotent receipts |
| characters | `rev_20261109_01_loom_checkpoint_discovery` | Per-character discovery |
| characters | `rev_20261116_02_loom_paragon_receipts` | One receipt per rank, one wing root per class |
| characters | `rev_20261116_03_loom_dual_class` | Pairing |
| characters | `rev_20261124_01_loom_secondary_talents` | `loom_secondary_talent_spec`, FK → `loom_dual_class` `ON DELETE CASCADE` |
| characters | `rev_20261124_01_loom_world_respawn` | `loom_world_respawn(map_id, tier, spawn_kind, spawn_id, respawn_time)`, `CHECK (tier = 1)` |
| characters | `rev_20261126_01_loom_secondary_purchases` | Secondary Advancement (restored 2026-12-07) |
| world | `rev_20261106_02_loom_wallet_commands` | GM commands |
| world | `rev_20261109_01` / `_02` | Checkpoint catalog + sources |
| world | `rev_20261110_01` / `_02` | Route inventory + routes |
| world | `rev_20261115_01` | Taxi routes |
| world | `rev_20261122_01_loom_add_xp_command` | `.loomaddxp` registration |

Design decisions encoded here worth protecting: the respawn table deliberately excludes Normal
(`CHECK (tier = 1)`, "Normal continues using the native tables"), and the secondary spec table cascades
from the pairing so character deletion cannot orphan it.

---

## 7. Divergence: export vs. worktree

**Neither snapshot is a superset of the other.** Reconciled by hand on 2026-11-28 (see §7.6).

Worktree before reconciliation: branch `loom-torment-duality`, HEAD `d112e41678`, 17 dirty files, +400 / −49.

### 7.1 Core edits the export has that this branch lacks

Every row below was verified absent from the branch by both `git status` and file content. Deltas are from
`active-checkout.diff`.

| File | Export delta | What it actually implements | Branch state |
|---|---|---|---|
| `Maps/MapMgr.cpp` | +74 | `PrepareTormentWorldMap`, `FindTormentWorldMap`, `SnapshotTormentWorldMaps`, `FindMap` hook, `Update` integration, `UnloadAll` teardown | **Ported** §7.6 |
| `Maps/MapMgr.h` | +12 | public `PrepareTormentWorldMap`; `_tormentRegistryMutex`, `_tormentWorldMaps`, two private helpers; both `DoForAllMaps*` loops | **Ported** §7.6 |
| `Maps/Map.h` | +4/−1 | `IsTormentWorldLayer()` accessor (the enum and member already existed here) | **Ported** §7.6 |
| `Maps/Map.cpp` | +78/−3 | tier-aware `OnCreateMap` grid load and `Save`/`Remove`/`Load`/`Delete` respawn paths | **Ported** §7.6 |
| `Entities/Object/Object.cpp` | +7 | `SetZoneScript` clears the outdoor zone controller on a Torment layer | **Ported** §7.6 |
| `Handlers/MovementHandler.cpp` | +5/−1 | `TakeTormentTransferInstance()`, then `FindMap` + `IsTormentWorldLayer` admission guard in `HandleMoveWorldportAck` | **Missing** — needs the Player transfer API (plan Task 3) |
| `Server/WorldSession.h` | +2/−1 | `DoLootRelease(lguid, automaticGather)`, `CollectLootMoney(automaticGather)` | **Missing** — auto-gather |
| `Handlers/LootHandler.cpp` | +11/−5 | `automaticGather` distance overrides in loot-money and loot-release paths | **Missing** — auto-gather |
| `Spells/SpellEffects.cpp` | +13/−2 | `SendLoot(..., automaticGather)`; chest and skinning guards | **Missing** — auto-gather |
| `Spells/Spell.cpp` | +41/−7 | `ResolveCastCost()` + `m_secondaryPayment` (secondary-class resource adapter); `automaticGather` cast-time and moving-cast bypass | **Ported** — auto-gather earlier; resource adapter 2026-12-07 |
| `Spells/Spell.h` | +5/−1 | `SpellCastTargets::automaticGather`, `ResolveCastCost()`, `std::optional<Powers> m_secondaryPayment` | **Ported** 2026-12-07 |
| `Spells/SpellInfo.cpp` | +5/−2 | `CalcPowerCost(..., uint32 projectedBasePool)` — costs `%`-of-base-mana against the secondary pool | **Ported** 2026-12-07 |
| `Spells/SpellInfo.h` | +2/−1 | matching signature | **Ported** 2026-12-07 |
| `coa/AscensionWildcardCremation.cpp` | +1/−1 | `CastCustomSpell(..., true)` instead of `TRIGGERED_FULL_MASK` | **Already converged** — branch line 86 has `true`; not an outstanding edit |

This corrects the earlier grouping in §8: the five `Spells/*` files are **not** one dual-class block. They
split into a secondary-resource adapter (`Spell.cpp` `ResolveCastCost`, `Spell.h` `m_secondaryPayment`,
`SpellInfo.*` `projectedBasePool`) and an auto-gather plumbing set (`automaticGather`, `SendLoot`, chest and
skinning guards). Auto-gather was ported on 2026-11-30; the resource adapter was ported on 2026-12-07 after the
2026-12-06 plan was reconciled against source.

### 7.2 Modules and documents the export has that this branch lacks

- `mod-loom-dualclass`: `LoomSecondaryCatalog.cpp|h`, `LoomSecondaryCatalogDBC.cpp`,
  `LoomSecondaryPurchasePolicy.h`, `LoomSecondaryPurchaseContext.h`, `LoomSecondaryPurchaseSQL.h`,
  `LoomSecondaryPurchases.cpp|h`, two tests and two Python probes.
- `mod-loom`: `LoomCarrionRules.h` (+ its test); `mod-loom-loot`: `LoomGatherPolicy.h` (+ `GatherPolicy.cpp`).
- `docs/superpowers/plans/2026-11-25-secondary-advancement.md`.
- `data/sql/updates/pending_db_characters/rev_20261126_01_loom_secondary_purchases.sql` — restored
  2026-12-07; `rev_20261204_02_loom_secondary_purchase_operation.sql` is now idempotent.
- `client/tests/LoomSecondaryAdvancementTest.lua`.

### 7.3 Work the branch has that the export lacks

- The entire `modules/mod-loom-paragon` module (4 files, 781 lines) plus its graph.
- `src/test/server/game/Entities/ExperienceCapTest.cpp` +43.
- Newer `SpellAuraEffects.cpp`, `SpellAuras.cpp|h` edits.
- `LoomTormentRulesTest.cpp` wiring in `mod-loom.cmake`.

### 7.4 Present in both, different content

`LoomComm.cpp`, `LoomPerks.cpp`, `LoomPerkCatalog.h`, `LoomSharedPerkDefinitions.inc`, `LoomLoot.cpp`,
`LoomDualClass.cpp|h`, `LoomSecondaryTalents.cpp`, `LoomSecondaryTalentPolicy.h`, `mod-loom-dualclass.cmake`,
both module READMEs, `mod-loom-loot.conf.dist`, `LoomBridge.lua`, `LoomHub.lua`,
`LoomSecondarySpecWireTest.lua`, `client/DBFilesClient/Spell.dbc`.

### 7.5 Bundle gap (verified)

`mod-loom-paragon` appears **zero times** in `working-tree-manifest.txt` and is absent from
`active-checkout/modules/`, yet both the export's and the worktree's `mod-loom/README.md` describe
"Paragon and Ascendance: three boards per class, four for Druid". The export's claim to hold "full copies
of the Loom modules" therefore does not cover Paragon. Restoring from the export alone would silently lose
2,000+ lines of Paragon work and break the hub's 2959 capability advertisement for it.

### 7.6 Reconciliation performed 2026-11-28 (hand port, no patch)

`active-checkout.diff` was **not** applied. Its context assumes a different revision and would have fought
the Paragon module and the newer aura edits. The world-layer routing was transcribed by hand into
`Map.h`, `Map.cpp`, `MapMgr.h`, `MapMgr.cpp` and the companion `Object.cpp` guard.

**Latent bug this fixed.** The branch already contained `Map::WriteWorldTierRespawn`, the four
`CHAR_*_LOOM_WORLD_RESPAWN` prepared statements and `rev_20261124_01_loom_world_respawn.sql`, but **no caller
reached them**. Every Torment-layer kill therefore wrote to the native `character_creature_respawn` /
`character_gameobject_respawn` rows, which is precisely the cross-tier contamination the design forbids.
The ported `Save*`/`Remove*`/`Load`/`Delete` branches are what make the existing table real.

**What the port adds.**

- `Map::IsTormentWorldLayer()`; `OnCreateMap` skips eager `LoadAllGrids()` for a layer.
- Tier-scoped respawn save, remove, load and delete, with timestamp and kind validation on load, and
  `CHAR_CLEAR_LOOM_WORLD_RESPAWN` on `DeleteRespawnTimes`.
- `MapMgr::PrepareTormentWorldMap`: one shared layer per `(mapId, TormentI)`, `REGULAR_DIFFICULTY` spawn mode,
  `ASSERT` in `Map` already limits a non-Normal tier to a non-instanceable world map.
- `FindMap` resolves a layer by `(mapId, instanceId)` before scripted-private maps; `FindTormentWorldMap`
  returns null on an instance-id mismatch, so a Normal request can never resolve into the layer.
- `MapMgr::Update` snapshots the layers once per tick and updates them on the continent step, including the
  `GameTime::IsSimulated` path and delayed updates; `DoForAllMaps`/`DoForAllMapsWithMapId` include them.
- `UnloadAll` drains and deletes the layers before the native maps.
- `WorldObject::SetZoneScript` clears the outdoor controller on a layer, because `sOutdoorPvPMgr` keys its
  scripts by zone and two maps of one zone would otherwise share one controller.

**Deliberate omissions.** No layer eviction while empty — the spec requires that unloading an empty grid must
not reset kills, so a layer lives until shutdown. `LoadCorpseData()` is not called for a layer, because the
native corpse table is keyed without tier and would import Normal corpses. `Player::TakeTormentTransferInstance`
and the `MovementHandler` admission guard were **not** invented: they belong to Task 3, which needs a
pending/confirmed tier persisted with the saved position.

**Canonical location.** Every edit recorded here was made in `C:\CoAC\Source Code\azerothcore-wotlk-coa`,
the tree that is built into `C:\CoAC\Build`. The Codex worktree
`C:\Users\skulb\.codex\worktrees\loom-torment-duality\azerothcore-wotlk-coa` is retained only as a backup of
the module work; do not treat it as a second source of truth.

**Locking (deliberately not the export's design).** The export held the global map `Lock` for the whole of
`PrepareTormentWorldMap`, stalling every map tick across a synchronous respawn query and `OnCreateMap()`.
That is replaced by two narrow locks. `_tormentPrepareMutex` serialises construction only, so two concurrent
callers cannot build two layers for one map. `_tormentRegistryMutex` guards `_tormentWorldMaps` and is held
only for a lookup or an insert — never across the DB query, `new Map` or the script hook. The layer is built
in a `std::unique_ptr<Map>` released only after registration, so a failed build cannot leak.

Lock order is `_tormentPrepareMutex -> _tormentRegistryMutex` (prepare), `Lock -> _tormentRegistryMutex`
(`DoForAllMaps*`), and `_tormentRegistryMutex` alone (`FindTormentLayer`, `FindTormentWorldMap`,
`SnapshotTormentWorldMaps`). The registry mutex is a leaf: nothing takes it and then `Lock` or the prepare
mutex, so there is no inversion. `worker(...)` is always called after the registry lock is released, so a
callback that re-enters `MapMgr` cannot deadlock on it.

**Half-built visibility.** A layer becomes reachable only at `emplace`, the last step, so
`FindMap`/`FindTormentWorldMap`/`SnapshotTormentWorldMaps` never return a map that is still loading respawn
times or running `OnCreateMap`. The rest of the process is not blind to it: the `Map` constructor already
registers with `sPoolMgr` (`InitPoolsForMap`) and builds `MapCollisionData` against the base map before
publication. That is inherent to constructing a `Map` at all and matches `CreateScriptedPrivateWorldMap`;
pools live in per-map data rather than a map-id key, so the base map is not clobbered. During a build a
concurrent `FindMap(mapId, instanceId)` sees no layer and falls through to the base map, which is harmless
because the layer's instance id only reaches the client after `PrepareTormentWorldMap` returns.

**Second-pass review (2026-11-28).** Applied: the redundant `InitVisibilityDistance()` call is gone (the
constructor already calls it); the four hand-written registry lock blocks collapsed into one
`MapMgr::FindTormentLayer(mapId)` accessor used by prepare, `DoForAllMapsWithMapId` and
`FindTormentWorldMap`; `_tormentPrepareMutex` lost its needless `mutable`; and `UnloadAll` now takes
`_tormentPrepareMutex` before draining, so an in-flight build cannot insert a layer after teardown emptied
the registry. Left as-is on purpose: `OnCreateMap()` runs while `_tormentPrepareMutex` is held, so a script
hook that itself called `PrepareTormentWorldMap` would self-deadlock on a non-recursive mutex — no such hook
exists, and releasing the mutex would trade that for duplicate builds, duplicate script hooks and a discarded
`Map` whose guids were already handed to `ObjectMgr`. `MapMgr::Update` still takes one snapshot vector per
tick.

**Verification.** `python -B tools/verify_all.py --stages source --base HEAD` → **PASSED, 5 suites, exit 0**
(`check_comments`, `check_source`, `check_registrations`, `test_mechanic_map`, `mechanic_map check`).
**Compiled** on 2026-11-28: `cmake --build C:\CoAC\Build --config RelWithDebInfo --target ALL_BUILD` →
exit 0, 1,582 translation units, `worldserver.exe` relinked. `apps/coa-mechanics/mechanic_map.py check`
also passes on its own (exit 0); the single `source`-stage failure seen that day was that suite timing out
while a 20-way build saturated the machine, not a real regression.

**Build-environment notes.** This fork adds `/MP` to every target, so `--parallel N` multiplies compiler
processes (49 `cl.exe` at `--parallel 8`) and 32 GB of RAM is not enough for it: the result is `C1076`,
`C3859` and `D8040`. `--parallel 1` lets `/MP` fill the cores inside one project and is stable. Googletest
is fetched without `gtest_force_shared_crt`, so enabling `BUILD_TESTING` needs
`-Dgtest_force_shared_crt=ON` or `unit_tests` fails with `LNK2038` `/MT`-vs-`/MD`. Also needed:
`BOOST_ALL_NO_LIB` when the installed Boost is tagged for an older toolset than VS 18's `vc145`.

Also fixed while unblocking the check (pre-existing, unrelated to the port): a banned module docstring in
`apps/coa-tests/loom_torment_respawns/test_storage.py:1` and a banned explanatory comment at
`src/server/coa/AscensionCharacterSelection.cpp:262`. Both violated the repo's “no explanatory comments in
CoA-owned files” rule and were the only two failures in the first source run.

---

## 8. Core integration (28 files)

Grouped by intent, from `active-checkout.diff`:

1. **Loom statements** — `CharacterDatabase.cpp` +57, `.h` +19. Prepared statements for wallet, receipts,
   pairing, secondary spec and respawn tables.
2. **Auto-loot and loot pipeline** — `Player.cpp` +215/−38 (`AutoLootOwnedCreature` and the corpse scan),
   `Player.h` +21, `LootHandler.cpp`, `Object.cpp`, `ManastormCacheLoot.cpp`.
3. **Torment routing** — `MapMgr.cpp|h` (layer allocation), `Map.cpp` +78 (respawn keys), `Map.h`,
   `Object.cpp` (zone-script guard), `MovementHandler.cpp` (commit after admission), `WorldSession.h`.
4. **Secondary resource adapter** — `Spell.cpp` `ResolveCastCost` + `Spell.h` `m_secondaryPayment` /
   `automaticGather`, `SpellInfo.cpp|h` `projectedBasePool`. Verified from the hunks, not inferred.
   `SpellEffects.cpp` here is auto-gather (`SendLoot` + chest/skinning guards), not dual-class.
5. **Hooks** — `ScriptMgr.h`, `PlayerScript.cpp` +50, `PlayerScript.h` +7.
6. **Character presentation** — `AscensionCharacterSelection.cpp` +21 (pre-login pair names),
   `AscensionWildcardCremation.cpp`.
7. **Test** — `ExperienceCapTest.cpp` +43.

---

## 9. Open defects and limitations (as recorded by the project itself)

1. Secondary-spell **cooldown-category collisions**.
2. Secondary **Advancement essence allocation/visibility** edge cases.
3. **Universal instant gathering / skinning / container pickup** — not implemented.
4. **Loot-quantity utility node** — outstanding.
5. **Torment I–X finalization** — only I is wired; II–X preview only; XI–XXX are research-only.
6. **Checkpoints** disabled after unreliable discovery behaviour.
7. Auto-loot and checkpoint changes were **never rebuilt or played**; the ledger says so explicitly.
8. `mod-loom-loot.conf` and `mod_ilusixn_devmenu.conf` file-open warnings were left unresolved.
9. `.loomaddxp` may now be redundant after Wayfinder's removal — decide before keeping it.
10. Legacy affix IDs `611xxx` collide with native CoAC spells and must be reallocated.

---

## 10. Invariants that constrain all future work

Violating any of these breaks the design, not just the code:

- The **primary class byte stays native**. Never emulate dual class by overwriting
  `UNIT_FIELD_BYTES_0`, never call `mod-coa-change-potions`' destructive swap.
- **Server is authoritative**; client Lua renders only. No rank, balance or eligibility from Lua.
- **One wallet debit per grant**, receipt-identified, replayed safely.
- **No six-slot perk cap**, and no activation tax.
- Shared-perk coefficient ceiling **20 %** (Salvage Sense's crafting windfall is the single explicit exception).
- Proc-created events **cannot retrigger** Loom perks.
- **Loom wire IDs are never native difficulty enums** (Normal = `1`, Torment I = `2`, X = `11`).
- Native saves, resets, raid size, group loot and quest phases remain untouched per tier.
- Attunement is **2 % of baseline item stats**, once per item entry, never multiplicative on current stats.
- SQL is **additive**, in `pending_db_*`, never a `base/` edit.
- **The user compiles and plays.** Agents do not claim a successful build or in-game behaviour.

Process preferences recorded in memory: query Graphify before Loom work and refresh the affected graph after
changes; keep reference/audit material separate from deployable data; return actionable, prioritized test
checklists.

---

## 11. Traps to avoid

- **Two Looms.** `workspace/docs/superpowers/plans/2026-08-09-mod-loom-entrypoint-inventory.md` describes the
  legacy CoffingCore module at `C:/Users/skulb/OneDrive/Documents/CoffingCore` with ~200 opcodes
  (`REQUEST_ADV_*`, `REQUEST_MANASTORM_*`, `REQUEST_VOID_STORAGE`, etc.). None of that exists in the CoAC
  rebuild. Reusing an opcode number from that document would corrupt the 2950–2973 band.
- **Reference data is not port data.** Ebonhold's 218 checkpoint pins / 195 IDs, 1,711 Echo rows, 1,690 skill
  nodes and the six-row tier table are client artifacts. Pins are not landing coordinates; village waystones
  are unvalidated; Synastria's cache is binary and its server logic was never recovered.
- **`active-checkout/working-tree/` is not a checkout.** 21,772 files with no build system state.
- **The attached README's recovery step 3** ("review and apply `active-checkout.diff`") is correct in intent
  but unsafe against this worktree — compare revisions first.

---

## 12. Recommended next milestone

The repo's own plan already names it, and the scope supports the choice:
**finish Torment Task 2 — `MapMgr` world-layer identity** — because it is the only path where the worktree is
missing code the export already has, and every remaining Torment acceptance case depends on it.

Order of work — steps 2–3 are now done (§7.6):

1. ~~Reconcile the two snapshots by hand.~~ Done for core routing. Still outstanding: copy
   `mod-loom-paragon` into any tree restored from the export, and port the export's secondary-Advancement
   module files if that work is wanted here.
2. ~~Complete `MapMgr` world-layer allocation.~~ Done.
3. ~~Verify `loom_world_respawn` keys drive load/save/delete.~~ Done — and it fixed a latent write to the
   native respawn tables.
4. **Next:** persist a pending/confirmed tier with the saved position and add
   `Player::TakeTormentTransferInstance` + the `MovementHandler` admission guard (plan Task 3).
5. Wire the end-to-end switch (Task 5) with a versioned effective-state reply kept separate from 2970.
6. Compile, then run the four solo acceptance cases in `2026-11-24-loom-torment-isolation-design.md`.
7. Only then enable Torment II.

Deliberately **not** next: attunement, affixes, Last Vigil, Stronghold, resource bank. Each needs an
authoritative event source that does not exist yet.

---

## 13. Source index

| Question | Read |
|---|---|
| What is Loom supposed to become? | `workspace/docs/superpowers/specs/2026-08-08-mod-loom-rebuild-design.md` |
| What are the 540 perks and set bonuses? | `workspace/docs/design/2026-11-08-loom-perks-dualclass-loot-concept.md` |
| Why is dual class built this way? | `docs/superpowers/specs/2026-11-23-loom-dualclass-identity.md` |
| What is left in secondary progression? | `docs/superpowers/specs/2026-11-24-loom-secondary-progression.md` |
| How does Torment isolate tiers? | `docs/superpowers/specs/2026-11-24-loom-torment-isolation-design.md` + `plans/2026-11-24-torment-first-layer.md` |
| What did the last session actually do? | `memory/2026-11-05T18-04-52-VSuK-…universal_loot.md` |
| What did Ebonhold/Synastria expose? | `workspace/docs/research/2026-11-08-synastria-live-ui-inventory.md`, `2026-11-22-ebonhold-v2.md`, `ebonhold-v2-stones-and-torment.md` |
| Why not import Ascension data? | `memory/loom-memory-registry.md` (Task Group 2) |
| What does each module claim today? | `modules/mod-loom{,-dualclass,-loot,-paragon}/README.md` |

---

## 14. Graphify: installation and what the graphs actually cover

Graphify **0.9.113** is installed at `C:\Users\skulb\.local\bin\graphify` (standalone binary; not a pip
package, which is why `import graphify` and `pip show graphify` find nothing). It matches the epoch recorded in
the export's cache directories (`v0.9.113-s49-g0539ede898e7`). Nothing needed installing.

### The workspace graph at `sc/graphify-out`

Inspected as requested. `graph.json` holds **8,751 nodes / 13,049 edges / 256 communities** from 190 files,
`scan_root` = `C:\Users\skulb\Documents\Codex\2026-08-02\sc`, built 2026-11-24; `graph.html` is its static
visualisation, so the queries below were run against `graph.json`, which is the same content.

**It does not cover the CoAC Loom.** Its `work/` corpus is a *reference* copy
(`work/azerothcore-compat/src/server/game/...`) plus `work/foundation-final-fix/modules/mod-loom/...`, and that
second tree is the **legacy CoffingCore module** — `LoomHub/LoomHub.lua`, `LoomComm.h` containing
`SEND_PERK_XP`. Queries confirm it: `explain "LoomPerkCatalog"` and `explain "LoomLoot"` return no node, and a
Loom query resolves to `work/foundation-final-fix/.../LoomHub.lua`

Its god nodes are AzerothCore reference symbols, which is what it is genuinely good for:
`Anim` (507 edges), `ObjectMgr` (501), `ScriptMgr` (481), `AuraType` (360), `Op` (302), `SpellEffects` (192),
`SpellCastResult` (190). Use it to answer "how does 3.3.5a do X", never "what does Loom do".

### Fresh graphs of the real modules

Built on 2026-11-28 into each module's `graphify-out/` (covered by `.gitignore` rule `/modules/*`, so nothing
enters version control):

| Graph | Nodes | Edges | Communities |
|---|---:|---:|---:|
| `modules/mod-loom` | 667 | 1,202 | 34 |
| `modules/mod-loom-dualclass` | 148 | 299 | 9 |
| `modules/mod-loom-loot` | 30 | 43 | 5 |
| `modules/mod-loom-paragon` | 135 | 262 | 9 |

`mod-loom` hubs: `CheckpointDefinition` 29, `PerkDefinition` 21, `Outbox` 19, `UpdateCharacterList()` 18,
`CheckpointUse` 17, `Reassembler` 16, `CharacterSelect_OnEvent()` 15, `DebitRequest` 14 — consistent with the
module being transport + catalog + rules rather than gameplay code.

**Extraction gaps to remember.** `LoomSharedPerkDefinitions.inc` yields **no symbols** (it is a data include),
and so do `LoomCheckpointTransportTest.lua` and `LoomCheckpointsSnapshotTest.lua`. `LoomBridge.toc` reports a
parse error at line 2. `.xml`, `.dbc` and `.cmake` are skipped by design. The 59 shared perk definitions are
therefore invisible to every graph: read the `.inc` directly. The core `src/server/game` routing added in
§7.6 is outside all four module graphs — use `code_search` there.
