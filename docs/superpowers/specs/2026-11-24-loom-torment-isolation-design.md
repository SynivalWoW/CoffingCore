# Loom Torment: first playable isolation milestone

Scope: Normal and Torment I–X in all ordinary outdoor zones. Torment II–X use the same isolation rule as I: one shared world copy and respawn namespace per (map, tier), with no stat or tuning changes. No XI–XXX, new reward rolls or changes to dual-class. This milestone proves isolation, not final tuning.

## Approaches and chosen rule

A shared kill/loot lockout would prevent earning loot from the same boss on two tiers during a reset. The chosen rule is independent encounter progress **and** loot eligibility per tier. A kill on Normal leaves the boss available on I. Switching back, regrouping or relogging cannot clear an existing lockout. Keep native Normal saves intact; do not migrate them into a new namespace. Native difficulty, raid size, reset schedule, group distribution, quest phasing and loot ownership remain independent of Torment.

## Routing and persistence

- Outdoors, resolve one shared world copy per (map, tier), not a private copy per character or a visibility mask on shared creatures. Keep creatures, game objects and respawn timers isolated; unloading an empty grid must not reset its kills prematurely.
- Inside dungeons and raids, extend the native save selection with tier. Preserve native owner/group binding, native shared-difficulty relationships, encounter script save data and reset behavior within each tier. Never join a save from another tier; refuse incompatible group entry instead of silently moving players or creating a fresh save. PvP/private scripted content stays outside this feature; reject unsupported transitions without rewriting existing state.
- The authoritative tier belongs to the character. On a request, verify alive, out of combat, rested, outdoors and not already transferring. Repeated requests for the active tier are no-ops. Prepare a destination without modifying the active tier, then perform a real map transfer even when continent and coordinates are unchanged. Confirm destination admission before acknowledging success. Persist confirmed tier and location together; recover the last committed pair after failure or disconnect. At login, resolve the saved tier before placing the player; never silently attach a Torment player to Normal spawns.
- Carry tier through zone/continent transfers and instance exits. Reuse native boss kill and reward paths with tier-scoped saves/eligibility; switching tiers must never recreate loot or bypass native group loot. A player in a different group still retains applicable personal eligibility for that reset.
- Never substitute Loom wire IDs for native difficulty enums. Normal stays on its current path. The Hub displays the server-confirmed state after login or a rejected change.

## Solo acceptance before enabling II–X

1. From an inn switch to I. Kill an outdoor spawn; return to Normal before respawn. Normal's counterpart is alive. Switch back to I: it remains dead until its own respawn.
2. Relog on I away from the inn, cross a continent, enter/leave a dungeon, then restart worldserver: same tier, correct position, no reset of saved encounter progress.
3. Within one raid reset, kill and loot a boss on Normal, then on I. Re-enter both tiers. Neither boss nor its loot becomes available again until the native reset. An existing Normal bind still points to the original instance.
4. Try changing tier outside a rested area, in combat, in an instance and with a pending transfer. No tier, location, bind or eligibility changes. Simulate failed admission and disconnect during transfer. No false success or new lockout.

Implementation choices left to the builder: schema and indices, map lifetime, transfer hook, capability versioning and automated fixtures. Gate activation until routing, persistence and failure recovery work together. Server compilation and in-game validation remain with the developer.

## November 27 checkpoint

MapMgr can prepare one Torment I outdoor copy per map ID. The copy has its own instance identity and respawn namespace, loads grids lazily, and participates in map updates and shutdown cleanup. No player-facing command invokes this allocator. The next integration must route transfers and login to the prepared copy, persist confirmed admission, and keep dungeon and raid saves tier-scoped. The Hub remains preview-only.

The outdoor transfer entry point checks resting and travel state, requests a far transfer even on the same map ID, and passes the prepared instance identity to worldport acknowledgment. Opcode 2970 now starts it, and the confirmed tier is written only after the destination admits the player.

## November 28 checkpoint

Characters persist their tier in `characters.loom_torment_tier` (default 0 = Normal). Login resolves the tier before the map is chosen, so a saved Torment character lands in that tier's copy instead of Normal spawns; if the copy cannot be prepared, the tier is cleared to match the admitted map. A tier change is committed after `AddPlayerToMap` succeeds, and a failed admission leaves the previous confirmed tier and location untouched.

Ordinary travel keeps the tier: a hearthstone, portal, summon or taxi map change re-enters the confirmed tier's copy because the worldport resolves the tier layer when no explicit transfer is pending. Still open before release: tier-scoped dungeon and raid binds, disconnect recovery during a transfer, ordinary group entry, and the four solo acceptance cases. Server compilation and in-game validation remain with the developer.
