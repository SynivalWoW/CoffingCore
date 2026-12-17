# Memory: Loom Auto-Gather / Auto-Loot

Durable ledger for the `mod-loom-loot` investigation and fixes.
Worktree: `C:\Users\skulb\.codex\worktrees\loom-torment-duality\azerothcore-wotlk-coa`
Branch: detached, HEAD `e4d91c3285` (same as the build tree).
Last updated: 2026-12-07.

Cross-references: `findings.md` (full project scope), `progress.md` (session log),
`task_plan.md` (roadmap). `modules/` is tracked in both trees; module edits appear in `git status`.

---

## 0. Project context

CoffingQuest is a WoW 3.3.5a server on the Conquest of Azeroth (CoAC) fork of AzerothCore.
**Loom** is its additive meta-progression suite, split into four static modules:

| Module | Role |
|---|---|
| `mod-loom` | Wire transport (`AAM0x9`), wallet, perks, checkpoints, Torment policy, hub client |
| `mod-loom-dualclass` | Pairing, projection, secondary talents and purchases |
| `mod-loom-loot` | Universal creature auto-loot plus radius gathering, skinning and container pickup |
| `mod-loom-paragon` | Paragon boards and Ascendance wings |

Loom uses one contiguous 24-opcode band, **2950–2973**, on the `AAM0x9` whisper transport. Addon
frames are `<opcode>\t<body>`; server frames are `AAM0x9\t<opcode>\t<body>`. Loom wire IDs are never
native difficulty enums. The native class byte, saves, resets, raid size, group loot and quest phases
stay native.

---

## 1. Reported symptoms

| Symptom | Actual cause |
|---|---|
| Auto-mining fails in and out of combat | `GetGatherSpell` required `HasSpell(2575)`; characters knowing only a higher rank (2576 / 3564 / 10248) were rejected before any cast. |
| Auto-gathering chests still fails | `Lock.dbc` row 57 (Battered Chest) is type 0 with no key/skill/spell entry. The old classifier handled only `LOCK_KEY_SKILL` and returned 0, so ordinary chests were never opened. |
| Herb auto-gather range feels reduced | `LoomLoot.GatherRadius` was never reduced: default 25, clamped to 100. The native 3 s herb cast and movement interruption clipped effective reach, so only nodes very close to the player completed. |

No configuration or radius regression exists. The perceived reduction was cast-time and movement
cancellation, not distance.

---

## 2. Root causes in detail

### 2.1 Profession rank gating (mining and herbing)

The old gate checked the base spell ID only. A character who trained Apprentice then learned a higher
rank still has the profession skill but not the base spellbook entry, so the gate rejected every node.

Rank tables (highest first, as resolved in `KnownGatherSpell`):

| Profession | Ranks |
|---|---|
| Herbalism | 28695, 11993, 3570, 2367, 2366 |
| Mining | 10248, 3564, 2576, 2575 |

Resolution rule: return the highest rank the player actually knows; fall back to the base rank when
none is known. The native lock check reads the character's profession skill value and the lock's
required skill, not the spell rank, so any known rank opens the node correctly.

### 2.2 Lock 57 and requirement-free containers

`Lock.dbc` facts verified against the 3.3.5 data:

| Lock | Type / Index / Skill | Used by |
|---|---|---|
| 57 | 0 / 0 / 0 | Battered Chest and other ordinary world chests |
| 38 | 2 / index 3 / skill 0 | Copper Vein (Mining) |
| 29 | 2 / index 2 / skill 0 | Peacebloom, Silverleaf (Herbalism) |
| 30 | 2 / index 2 / skill 15 | Earthroot (Herbalism) |

The corrected classifier walks every `MAX_LOCK_CASE` entry:

- `LOCK_KEY_ITEM` / `LOCK_KEY_SPELL` with a non-zero index: stays manual (keys and unlock spells).
- `LOCK_KEY_SKILL` with `LOCKTYPE_OPEN` (5): resolves to 3365 (Opening).
- `LOCK_KEY_SKILL` with `LOCKTYPE_HERBALISM` (2) or `LOCKTYPE_MINING` (3): resolve the rank spell,
  provided `LoomGatherSpell` confirms the player is trained and meets the lock's minimum skill.
- Any other skill action (picklocking, etc.): stays manual.
- No key/spell/skill requirement at all (lock 57, type 0): resolves to 3365 and opens directly.

### 2.3 Cast time and movement

Automatic probes reused the native profession spell, which carries a 3.0–3.2 s cast and native
movement interruption. A server-driven scan the player did not initiate must not be cancelled by
walking or by a long cast. The fix keeps the native spell so tool, skill and lock validation still
run, but resolves the probe immediately and tolerates movement.

---

## 3. Code changes (verified)

### 3.1 `src/server/game/Spells/Spell.h`

- `SpellCastTargets::automaticGather` (float, default 0) marks a server-driven gather probe and
  carries the scan radius used for range checks (lines 138–139).

### 3.2 `src/server/game/Spells/Spell.cpp`

| Line | Change |
|---|---|
| 3648–3649 | `if (m_targets.automaticGather > 0.0f) m_casttime = 0;` — probe resolves with no cast bar. |
| 3653–3656 | Movement-interrupt guard skips probes (`automaticGather <= 0.0f` required to fail). |
| 4815–4817 | `SendCastResult` suppresses `SPELL_FAILED_OUT_OF_RANGE` and `SPELL_FAILED_MOVING` for probes, preventing client spam. |
| 5983–5984 | Autorepeat start-while-moving guard skips probes. |
| 7299–7307 | `CheckRange` accepts a skinning target within `automaticGather` radius. |
| 7380–7387 | GameObject range check accepts a node within `automaticGather` radius instead of interaction distance. |

### 3.3 `src/server/game/Spells/SpellEffects.cpp`

- `EffectOpenLock` sends `player->SendLoot(guid, loottype, m_targets.automaticGather > 0.0f)` (line 3111).
- Skinning effect sends `LOOT_SKINNING` with the same auto flag (line 5990).

### 3.4 `src/server/game/Entities/Player/Player.cpp` / `Player.h`

- `Player::SendLoot(ObjectGuid, LootType, bool autoLoot)` (line 8445) unifies manual and automatic
  loot. The GameObject branch generates loot only at `GO_READY`, sets `GO_ACTIVATED`, and
  auto-collects `ALLOW_LOOT` / `OWNER` slots.
- On completion it calls `m_session->AwardLootMoney(autoLoot)` and
  `m_session->DoLootRelease(guid, autoLoot)` (lines 8887–8888), which bypass GameObject distance
  for automatic collection.
- `AutoLootOwnedCreature` applies the same flow to creature corpses.

### 3.5 `src/server/game/Handlers/LootHandler.cpp` / `Server/WorldSession.h`

- `WorldSession::AwardLootMoney(bool autoLoot)` (line 136) and
  `DoLootRelease(ObjectGuid, bool autoLoot = false)` (line 343) carry the auto flag.
- Signatures declared at `WorldSession.h` lines 661 and 783.

### 3.6 `modules/mod-loom-loot/src/LoomLoot.cpp`

| Line | Symbol | Behavior |
|---|---|---|
| 36 | `KnownGatherSpell` | Highest-known rank resolver; falls back to base rank. |
| 61 | `GetGatherSpell` | Eligibility gate + lock classification. Rejects non-chest GOs, unspawned/busy/flagged nodes, owner mismatch, no loot id, loot not allowed, no visibility/LOS, "Point" icons, and quest chests whose quest is not incomplete. |
| 124 | `SkinCorpsesNearby` | Spell 8613; requires `HasSpell(8613)` and `SKILL_SKINNING`; beast, dead, skinnable, looted, LOS, range; solo/group tap ownership. |
| 160 | `LootContainersNearby` | Scans `LoomLoot.GatherRadius`; direct `SendLoot(guid, LOOT_CORPSE, true)` for 3365; profession spell cast for herbs/ore. Mounted or mid-cast characters skip profession casts but can still direct-loot requirement-free containers. |
| 191 | `GatherNearby` | Skinning only out of combat; containers in or out of combat. |
| 204 | `WantsAutoLoot` | Reads `core.loom_loot`; no setting means enabled. |
| 214 | `SendSnapshot` | Opcode 2966 reply: `disabled`, `1\t0`, or `1\t1`. |

Config (`LootConfigScript::OnAfterConfigLoad`):

- `LoomLoot.Enable` default `true`.
- `LoomLoot.CorpseScanRadius` default 20, clamped to 100.
- `LoomLoot.GatherRadius` default 25, clamped to 100.

Scan cadence: `OnPlayerUpdate` every 1000 ms, only when in world, alive, not teleporting, not in
flight, no open loot GUID, auto-loot enabled, and preference enabled. Corpses are gathered with
`GetDeadCreatureListInGrid(..., max(corpseRadius, gatherRadius), true)`.

### 3.7 `modules/mod-loom-loot/src/LoomGatherPolicy.h`

- `LoomGatherSpell(action, trained, skill, minimum)`:
  - action 5 (`LOCKTYPE_OPEN`) → 3365;
  - untrained or `skill < minimum` → 0;
  - action 2 (herbalism) → 2366; action 3 (mining) → 2575;
  - anything else → 0.
- `LoomDirectContainerLoot(spell)` → `spell == 3365`.

### 3.8 `modules/mod-loom-loot/tests/GatherPolicy.cpp`

Compile-time contract (`static_assert`) covering: mining at/under minimum skill, herbalism with and
without training, lock 29 and 38 zero-minimum nodes, Earthroot at skill 15, Opening without a
profession, picklock staying manual, and direct-loot classification for chests vs. herbs/ore/skinning.

### 3.9 `modules/mod-loom-loot/README.md`

Behavior contract updated: chests, herbs and ore inside `LoomLoot.GatherRadius` open in or out of
combat; automatic probes ignore profession cast time and movement; highest known rank is used;
native skill/tool/lock checks still decide; keys and picklocks stay manual; every collection passes
through the native loot view.

---

## 4. Spell and lock constants

| Constant | Value |
|---|---|
| Spell 2575 | Mining, Apprentice (3.2 s, 5 yd, Open Lock) |
| Spell 2366 | Herb Gathering (3 s, 5 yd, Open Lock) |
| Spell 3365 | Opening (no profession requirement) |
| Spell 8613 | Skinning |
| `LOCKTYPE_HERBALISM` | 2 |
| `LOCKTYPE_MINING` | 3 |
| `LOCKTYPE_OPEN` | 5 |
| `MAX_LOCK_CASE` | 8 (per DBC schema) |

Native `EffectOpenLock` remains the authority for skill, tool and lock validation. The module never
grants a gather the native check would deny.

---

## 5. Build evidence

| Build | Result |
|---|---|
| Debug `game` | 0 errors |
| Debug `modules` | 0 errors (includes `LoomLoot.cpp`) |
| Debug `worldserver` link | Failed only on missing `libboost_program_options-vc145-mt-gd-x64-1_92.lib`; not a code error |
| RelWithDebInfo `game` | 0 errors |
| RelWithDebInfo `modules` | 0 errors |
| RelWithDebInfo `worldserver` | 0 errors, linked |
| Binary | `build/bin/RelWithDebInfo/worldserver.exe`, 55,470,080 bytes, 2026-11-29 19:34 |
| Codestyle | `python apps/codestyle/codestyle-cpp.py --files ...` passed on every touched C++ file |
| `verify_all --stages source --base HEAD` | **FAILED** on 2026-11-30: `43 passed, 6 failed` in 46.4 s. Output `.cache/verify-all/20261130-110933/`. Source checks only; `build`, `unit`, `harness`, `gameplay` skipped. See §5.1. |

Build command:

```bash
cmake --build build --config RelWithDebInfo --target <game|modules|worldserver> --parallel 8
```

Environment: Visual Studio 18 Community; Boost 1.92 at `C:/local/boost_1_92_0`;
`-DBOOST_LIBRARYDIR=C:/local/boost_1_92_0/stage/lib`.

Known unrelated blocker: the full `tools/verify_all.py` build stage fails on a pre-existing gmock
static-CRT mismatch (`/MT` vs `/MD`). It is not caused by this change.

### 5.1 Source-stage result (2026-11-30)

```bash
python -B tools/verify_all.py --stages source --base HEAD
# source   FAILED   46.4 s   43 passed, 6 failed
# build / unit / harness / gameplay  SKIPPED
# VERIFY ALL: FAILED
```

- Base: `HEAD` at the time = `d112e41678` (detached; now `e4d91c3285`).
- Tree under test **did** contain the final auto-gather edits: `Spell.h`, `Spell.cpp`,
  `SpellEffects.cpp`, `Player.cpp`, `Player.h`, `LootHandler.cpp`, `WorldSession.h`, plus the on-disk
  `modules/mod-loom-loot` sources. The module sources were gitignored in that checkout, so
  `--base HEAD` could not see them; they are tracked now.
- Selected suites: `dbc`, `mechanics`, `conformance`. `tools/check_change_boundaries.py --base HEAD`
  passed (SQL boundary rules are clean for the pending updates).
- Scope: static source checks only. Nothing was compiled, linked, or executed against a server, so
  this run does **not** verify gather behavior and does not substitute for the live checklist in §6.

| Command | Failure | Attribution |
|---|---|---|
| `tools/check_comments.py --base HEAD` | `apps/coa-dbc/generate_loom_reviewed_secondary.py:2` — explanatory docstring | Untracked helper script from the Loom review work. Reported `checked_files: 2`, so this is not evidence that the changed core C++ passes the comment rule — only that the files it checked did, apart from that script. |
| `apps/coa-dbc/test_capture_sql.py` | asserts config file mode `0o600`, gets `0o666` | Windows/NTFS has no POSIX file modes. |
| `apps/coa-gameplay-test/conformance/test_bonus_data.py` | 3 failures: fixture paths return with `\` separators | Windows `pathlib` separators. |
| `apps/coa-gameplay-test/conformance/test_custom_attr.py` | 1 failure: same separator mismatch | Windows `pathlib` separators. |
| `apps/coa-gameplay-test/conformance/test_sheets.py` | `path.startswith('src/server/coa/')` is false | Windows `pathlib` separators. |
| `apps/coa-gameplay-test/conformance/test_prove.py` | 3 failures + 1 error: `os.killpg` missing; `Path('/w')` becomes `\w` | POSIX-only APIs and separators. |

None of the six reads the changed C++ or the module sources. Every failure is a POSIX assumption in a
test file this change does not touch — host artifacts of running the suite on Windows, not
regressions from the auto-gather work. The source stage is nonetheless **not green** on this host,
and must not be reported as passing.

Second gap: the report set `conformance_reruns.enforced = false` while flagging `Spell.cpp`,
`Spell.h` and `SpellEffects.cpp` as shared engine files. Its rule asks for regeneration and diff of
the necromancer (23) and templar (19, `all` and `stack`) conformance selections before a PR. Those
runs need `--stages build,gameplay` and were **not** performed.

---

## 6. Verification status and live test checklist

**Not runtime-verified.** This worktree has no DBC data, database, or worldserver configuration, so
no in-game test was possible. The binary was compiled and linked; behavior is unproven until played.

Static checks: the source stage ran against the final edits on 2026-11-30 and ended
`VERIFY ALL: FAILED` (43 passed / 6 failed, all six unrelated to this change — §5.1). No verification
stage compiled, linked, or executed the server.

Live checklist:

1. Mine a Copper Vein with a character that knows only a higher Mining rank, in combat and out.
2. Gather Peacebloom/Silverleaf and Earthroot while moving; confirm the node opens at gather range.
3. Open a Battered Chest (lock 57) in and out of combat; confirm loot is collected and the chest despawns.
4. Confirm a locked chest requiring a key or picklock stays manual.
5. Confirm a node below the lock's minimum skill still refuses.
6. Confirm `LoomLoot.GatherRadius` changes reach and `0` disables container gathering.
7. Confirm skinning still waits for combat to end and respects tap ownership.

If a node still fails, log its `lockId` and `Lock.dbc` row plus the character's profession skill and
known ranks. Do not reintroduce a base-rank `HasSpell` gate.

---

## 7. Invariants and traps

- Loom state is additive and separate; never overwrite the native class byte, difficulty enum, saves,
  resets, raid size or quest phases.
- The server is authoritative; client Lua renders only.
- Native loot rules (rolls, master loot, quest eligibility, bag limits, play-time restrictions) are
  preserved by routing through `Player::SendLoot`.
- Keys, unlock spells, picklocks and unsupported lock actions must stay manual.
- `3365` direct loot is only for containers whose lock imposes no key or skill requirement.
- Herbalism and Mining probes must still cast the profession spell so native tool/skill checks run.
- Do not "fix" reach by raising `GatherRadius`; the default 25 is intentional and a config value.
- `modules/` is tracked in both trees: verify module state with `git status` and the file content.

---

## 8. Graphify state

Binary: `graphify 0.9.113` at `C:\Users\skulb\.local\bin\graphify`. Per-module graphs live in each
module's generated `graphify-out/` caches.

Updated 2026-11-30:

| Graph | Nodes | Edges | Communities |
|---|---:|---:|---:|
| `modules/mod-loom-loot` | 46 | 78 | 7 |
| `modules/mod-loom` | 725 | 1,272 | 57 |

Commands used (AST-only, no LLM cost):

```bash
graphify update modules/mod-loom-loot
graphify update modules/mod-loom
```

Loot graph now contains `KnownGatherSpell()`, `GetGatherSpell()`, `SkinCorpsesNearby()`,
`LootContainersNearby()`, `GatherNearby()`, `LoomGatherSpell()`, `LoomDirectContainerLoot()`.
`GetGatherSpell()` and `GatherNearby()` are the top hubs at 8 edges each.

Extraction gaps:

- `tests/GatherPolicy.cpp` yields no function symbols (file node only; static asserts); read it directly.
- `.cmake` and `.conf.dist` are skipped by design.
- `modules/mod-loom` skips 34 of 81 files (MPQ, DBC, XML, TOC parse issues); 42 % of its corpus is
  absent from the graph.
- Community labels in `mod-loom` were not refreshed (`0 saved labels`); run `graphify label` if
  human-readable community names matter.
- Core files (`Spell.cpp`, `SpellEffects.cpp`, `Player.cpp`, `LootHandler.cpp`) are outside every
  module graph. Use `code_search` for core behavior; do not claim the graph covers it.
- `graphify explain` hung past 60 s on this host; inspect `graph.json` directly or use
  `graphify god-nodes`.

Graph reports are regenerated at `modules/<module>/graphify-out/GRAPH_REPORT.md`; `graph.html` is the
static visualization.

---

## 9. Operational facts

- Build directory: `build/`; configuration `RelWithDebInfo`.
- Debug configuration cannot link `worldserver` because the Boost `-gd` program_options library is
  missing. RelWithDebInfo is the usable target.
- Codestyle: `python apps/codestyle/codestyle-cpp.py --files <paths>`.
- Verification: `python -B tools/verify_all.py` — the full run is blocked by the gmock `/MT` vs `/MD`
  mismatch. Source stage only: `python -B tools/verify_all.py --stages source --base HEAD`; the
  2026-11-30 run failed 6 of 49 checks, all traceable to Windows host assumptions or an untracked
  helper script (§5.1). No stage of it compiles anything.
- No commit was made. The earlier broader Loom consolidation diff is no longer present; both trees
  are at `e4d91c3285` and carry the same tracked Loom source.
- The Loom module source of truth is the build tree at `C:\CoAC\Source Code\azerothcore-wotlk-coa`;
  this worktree is a mirror, not a separate copy.

---

## 10. Open items

1. Live-test the checklist in §6 against the rebuilt binary.
2. If a chest still fails, inspect `GOInfo->GetLootId()`, `isSpawned()`, `lootState`, and the exact
   `Lock.dbc` row; the type-0 fallback only covers locks with no requirement.
3. If a max-rank miner is refused, inspect the lock's `Skill` minimum against the character's
   `GetSkillValue(SKILL_MINING)`; rank resolution is not the gate anymore.
4. Decide whether core gather routing belongs in a dedicated graph; module graphs cannot see it.
5. Drop the explanatory docstring at `apps/coa-dbc/generate_loom_reviewed_secondary.py:2` if that
   helper is kept; it is the only `check_comments` issue in the source stage.
6. Run the flagged conformance selections (necromancer 23; templar 19 `all` and `stack`) with
   `--stages build,gameplay` before any PR — the source stage only warns (`enforced: false`).
