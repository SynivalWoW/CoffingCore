# Task Plan: Full scope of the CoffingQuest / CoAC "Loom" project

Use this file as the durable roadmap for the task. Create it before complex work and keep it current as phases change.

## Goal

Produce an evidence-backed scope of the entire Loom export and the live worktree — every module, subsystem, protocol opcode, SQL migration, design doc and known defect — so the next implementation milestone can be chosen without re-discovery.

## Next Step

Run Torment acceptance case 1 (switch at an inn, kill on I, return to Normal before respawn) against the built server. The tree compiles (`ALL_BUILD` exit 0, 2026-11-28) and the routing, `Player::TakeTormentTransferInstance` and the `MovementHandler` admission guard are all in place. The first real gap behind that is persistence: the tier is not stored anywhere durable, so a relog lands the player on Normal.

## Current Phase

Phase 6 (complete)

## Phases

Break the task into three to seven verifiable phases. Use only `pending`, `in_progress`, or `complete` for each status and update the value when work advances.

### Phase 1: Requirements & Discovery

- [x] Understand user intent: scope, not implementation
- [x] Read both attached documents (README.md, MILESTONE-LEDGER.md)
- [x] Confirm the export directory and module paths exist and are readable
- [x] Document findings in findings.md
- **Status:** complete

### Phase 2: Structural Inventory

- [x] Enumerate the export tree: skills/, memory/, workspace/, active-checkout/
- [x] Record file counts, sizes and which directories are signal vs. bulk checkout copy
- [x] Identify the live worktree target and its branch state
- **Status:** complete

### Phase 3: Subsystem Inventory

- [x] Read all module READMEs (mod-loom, mod-loom-dualclass, mod-loom-loot, mod-loom-paragon)
- [x] Map the AAM0x9 wire protocol opcode range and ownership per module
- [x] Read every design/research/spec/plan document in workspace/ and docs/superpowers/
- [x] Record implemented vs. designed-only vs. blocked per subsystem
- **Status:** complete

### Phase 4: Divergence and Gap Analysis

- [x] Diff export modules against the worktree modules file-by-file
- [x] Diff the registered opcode sets and rule headers across both states
- [x] Identify export-only and worktree-only work (including the missing Paragon module)
- [x] Extract the open defect list from the milestone ledger, memory and specs
- **Status:** complete

### Phase 5: Consolidate and Deliver

- [x] Assemble findings.md as the durable scope reference
- [x] State the reconciliation recommendation and remaining unknowns
- [x] Record the session in progress.md
- **Status:** complete

### Phase 6: Reconcile and Port Torment World Layers

- [x] Enumerate precisely which core edits the export has and this branch lacks
- [x] Port `MapMgr` world-layer routing by hand (no `active-checkout.diff` application)
- [x] Wire the already-present `loom_world_respawn` statements into the respawn paths
- [x] Add the companion `Object::SetZoneScript` layer guard
- [x] Clear the two pre-existing comment-policy violations blocking the source stage
- [x] Verify with `tools/verify_all.py --stages source --base HEAD`
- [x] Record the reconciliation in findings.md §7.6
- **Status:** complete

## Key Questions

Record important questions and replace them with answers as they are resolved.

1. Is the export a superset of the worktree? — **No.** They are divergent snapshots; each has work the other lacks (findings.md §7).
2. Does the export contain every Loom module? — **No.** `mod-loom-paragon` is described in both mod-loom READMEs but is absent from `active-checkout/modules/` and from the manifest.
3. Which Torment work is real? — Tier policy, wire IDs and the `loom_world_respawn` outdoor timer store exist in the worktree; `MapMgr` world-layer routing exists only in the export diff.
4. Is anything compiled or gameplay-verified? — No. Every source document defers compilation and in-game validation to the user.

## Decisions Made

Record significant choices and the reason for each one.

| Decision | Rationale |
|----------|-----------|
| Treat `active-checkout.diff` as the authoritative record of core integration | It is the only 28-file, line-attributed artifact; `working-tree/` is a 21,772-file partial copy that is not buildable as-is |
| Scope the worktree, not the legacy CoffingCore inventory | The 2026-08-09 entrypoint inventory describes a ~200-opcode legacy module; the CoAC rebuild is a 24-opcode band (2950–2973) and is the live target |
| Write planning files at the worktree root | It is the active checkout; native skill scripts are unavailable, so template structure is reproduced by hand |

## Errors Encountered

Record each distinct error, the attempt number, and the resolution. Change the approach before retrying a failed action.

| Error | Attempt | Resolution |
|-------|---------|------------|
| `find ... -printf` over the whole export timed out at 60s | 1 | Scoped the search per directory and excluded the 21,772-file `working-tree/` copy from file listings |
| `read_files` exceeded the 20k-token limit when batching large docs | 1 | Read large documents in line windows instead of whole-file batches |

## Notes

- Update phase status as work progresses: `pending` to `in_progress` to `complete`.
- Re-read the goal and next step before major decisions.
- Log errors promptly so failed approaches are not repeated.
- Native `planning-with-files` scripts (`init-session`, `check-complete`, `resolve-plan-dir`) are not installed on this machine; structure follows `templates/task_plan.md` exactly, and script validation is unavailable.
