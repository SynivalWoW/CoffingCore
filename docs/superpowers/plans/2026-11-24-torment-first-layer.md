# Normal ↔ Torment I Implementation Plan

> **For agentic workers:** Use superpowers:subagent-driven-development or superpowers:executing-plans. Check off tasks only after their checks pass.

**Goal:** A solo player can switch at an inn, relog, and encounter independently living creatures and separately lootable raid bosses.

**Architecture:** Store a Loom tier beside, never inside, native difficulty. Core owns map identity, transfer, saves and recovery; Loom owns request validation and rendering. Keep activation off until all paths agree.

**Tech stack:** CoAC C++, character DB migrations, existing addon transport and Lua 5.1.

**Spec:** ../specs/2026-11-24-loom-torment-isolation-design.md

## Global constraints

Normal and Torment I–X route to isolated copies. No XI–XXX. Preserve Normal saves, native raid size, difficulty, resets, group loot and quest phases. No application to private scenarios, arenas or battlegrounds. User builds worldserver and performs the solo run.

## Review focus

Same-map transfer incorrectly completing as a near teleport (3); last player unloading the grid prematurely respawning a kill (2); disconnect between admission and save (3); permanent bind accidentally replaced when changing groups (4); old Hub confusing preview with success (5).

## 1. Define the tier and eligibility contract

**Active checkout, 2026-11-25:** Rules and the legacy preview handler are in place. The outdoor storage portion of task 2 uses `loom_world_respawn` and has a disposable SQLite restart/cleanup regression. No map allocator passes Torment I to the map constructor yet. Do not enable transfers on the strength of these tests alone: a second outdoor copy must not register its capture points with Normal's global OutdoorPvP controller, and continent transports must resolve their destination layer. Tasks 3–5 are not live.

- [ ] In modules/mod-loom/tests/LoomTormentRulesTest.cpp assert wire IDs 1 and 2 map to playable Normal and I, 3–11 preview, malformed/noncanonical IDs invalid, repeated active requests no-op; reject actual changes during combat, death, transit, instance or outside rest.
- [ ] Run focused rules fixture red, then add a typed tier and pure request decision in modules/mod-loom/src/LoomTormentRules.h. Keep native Difficulty separate. Re-run fixtures green; commit tested policy without enabling transfers.

## 2. Route public outdoor maps and isolate respawns

- [ ] Add coverage for two characters on I sharing a map, Normal using its original map, identical spawn IDs on distinct layers, empty grid reload and restart before respawn.
- [ ] In src/server/game/Maps/MapMgr.{h,cpp} resolve a stable world-layer identity for (mapId, tier); allocate only on demand, integrate update/unload/find paths, never borrow an instance ID that can be recycled into a dungeon. In Maps/Map.cpp verify creature and game-object respawn load/save/delete keys use the stable identity. Keep private world routing separate. Retain quest phase checks inside each map.
- [ ] Run map and respawn fixtures red then green; verify empty-map cleanup does not delete saved timers. Commit routing with the feature still off.

## 3. Make transfers and login recoverable

- [ ] Test duplicate requests, negative admission, disconnect before/after acknowledgement, cross-continent travel, unsupported content and relog on I away from the inn.
- [ ] In Entities/Player/Player.{h,cpp} distinguish pending from confirmed tier; force far teleport on same-map layer changes. In Handlers/MovementHandler.cpp commit only after AddPlayerToMap succeeds. Pair tier with the authoritative saved position in the same character transaction; gate periodic saves during an uncommitted transfer. Do not reuse scripted-private return coordinates. Load tier before MapMgr chooses the login map; if destination recovery fails, retain the previous committed pair and report failure.
- [ ] Verify a crash cannot produce Normal at a Torment-only position or vice versa. Test migration on a scratch characters DB: old characters default to Normal. Commit once green.

## 4. Namespace native instance saves and boss eligibility

- [ ] Fixture: existing Normal permanent bind, native shared difficulties, I kill, group change, relog, reset; no extra reward from re-entry. Check identical boss IDs across native raid sizes and tiers. Mixed-tier group entry must not create a new bind.
- [ ] Carry tier through Maps/MapInstanced.cpp and Instances/InstanceSaveMgr.{h,cpp} lookup, bind, copy, unload, extend, and reset paths. Persist tier alongside instance/binding identity using additive migrations; first inspect actual native uniqueness constraints. Keep Normal rows and instance IDs intact. Audit boss-specific reward/eligibility readers outside InstanceSaveMgr before enabling: include tier wherever the native mechanism tracks per-reset entitlement. Do not award an extra item from Loom.
- [ ] Prove one boss kill per eligible native lockout per tier; unchanged Normal-only fixture before/after migration. Commit after unit and scratch-DB fixtures pass.

## 5. Enable the end-to-end switch

- [ ] In modules/mod-loom/src/LoomComm.cpp and client/Interface/AddOns/LoomBridge/{LoomBridge,LoomHub}.lua add a versioned effective-state reply separate from the legacy preview handler. Old capability or old packet must never enable a transfer. Query on login/reopen; after failure display the confirmed tier.
- [ ] Run Lua fixtures across old/new client and server contracts. Refresh both source graphs; verify changed source membership and record SQL/MPQ coverage separately. Stage and verify the MPQ, install only with client closed.
- [ ] User compile and solo acceptance: execute all four cases in the linked spec. Do not enable tiers II–X based on a passing build alone.

## November 28 status

Tier II–X reuse the same map-copy and respawn isolation as I. Characters persist `loom_torment_tier`; login resolves the tier before the map is chosen; a transfer commits the tier only after `AddPlayerToMap` succeeds, and a failed admission keeps the previous confirmed tier. Opcode 2970 starts a transfer instead of previewing one. Disconnect recovery, tier-scoped instance binds, cross-map routing and the four solo cases remain open, so the task boxes above stay unchecked.
