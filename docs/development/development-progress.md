# CoffingQuest Development Progress

Updated 2026-12-17 from the worktree, the Graphify reports, and the project planning files.

## Current snapshot

| Area | State |
|---|---|
| Native build + unit tests | `verify_all.py --stages build,unit --jobs 2` passed (build 81.9 s, unit 1.9 s) after the Hero ledger/purchase hardening. |
| Loom Python checks | `test_loom_constellation.py` passed (330 nodes, catalog hash, 1 valid and 10 malformed 2978 snapshots). |
| Hero migration check | `test_loom_constellation_migration.py --mysql-bin "C:/Program Files/MySQL/MySQL Server 8.0/bin"` passed (pair move, Hero row wins rank collision, atomic receipt accepted, missing/wallet/account receipts refused, stale revision refused, duplicate rank aborts). |
| Source stage | 44 passed / 5 failed; the five failures are known Windows host artifacts (`test_capture_sql.py` chmod check and four conformance path-separator assertions), unrelated to the Hero changes. |
| CoffingCore | `main` updated with `0c8ab13b` (`feat(Loom): Add Hero constellation ledger and guarded launcher`) and a follow-up fix for the secondary-purchase MySQL test and strict Hero insert guard; Source Code copy updated with the same files. |
| Owner Only ruleset | Ruleset `22113283` remains `active` with its four branch rules. Bypass actor added: `SynivalWoW` (user `204938332`, `User`, `always`). The push reported the bypass without disabling the ruleset. |
| Graphify | All five graphs refreshed; merged development graph has 2,082 nodes and 4,095 edges over 133 scanned files. See `docs/development/development-graph.md`. |
| Phase 0 CMS | Awaiting the nine owner decisions in `.agents/plans/coffingquest-cms/plan.md` §11; site, status page, and placeholder download manifest scaffold next. |

## Workstream progress

| Workstream | Graphify knowledge | Status |
|---|---|---|
| Loom transport and client | `mod-loom` hubs: `Player`, `Frame`, `CheckpointDefinition`, `PerkDefinition`, `Outbox`, `LoomBridge.send()`, `Reassembler`; `LoomHub.lua` and `LoomHubWireTest.lua` communities | Implemented (2950–2978 wire, addon hub, patch builder). |
| Progression, wallet, and Hero | `LoomProgression.cpp`, `LoomWalletRules.h`, `LoomProgression.h` in `mod-loom`; Hero path added across `LoomProgression`, `LoomConstellation`, `CharacterDatabase` | Ledger, migration, and atomic 2975 purchase path ready; live in-game test is the next check. |
| Dual-class and Secondary advancement | `mod-loom-dualclass`: `LoomSecondaryTalents.cpp`, `LoomSecondaryOwnership.cpp`, `LoomDualClass.cpp`, `SpellPresentation`, `Entry`, `Node`, `Choose()`, `Check()`, `LoomConstellation.cpp` | P0 reconciliation and Hero constellation implemented; 992-pair live verification checklist exists and awaits live run. |
| Paragon | `mod-loom-paragon`: `Node`, `SendSnapshot()`, `HandleBuy()`, `ReadBoth()`, `IsEndless()`, `ReadRanks()` | Implemented with GoogleTest coverage; runtime verification not recorded this session. |
| Loot | `mod-loom-loot`: `GatherNearby()`, `GetGatherSpell()`, `LootPlayerScript`, `SkinCorpse()`, `WantsAutoLoot()` | Auto-gather/auto-loot completion recorded 2026-11-30; runtime check was unavailable in that worktree. |
| Torment | `docs/superpowers`: `Normal ↔ Torment I Implementation Plan`, `Loom Torment: first playable isolation milestone` | Routing and persistence ports done; acceptance case 1 remains open in `task_plan.md`. |
| CoffingQuest CMS | `.agents/plans/coffingquest-cms/plan.md`; `docs/superpowers` verification plans support the content/status work | Phase 0 blocked on owner decisions; Phase 1+ not started. |

## Completed this session

- Reviewed the uncommitted Hero ledger, migration, and purchase fixes. Added `HasRankConflict` gating, atomic Hero rank insert inside the debit transaction, strict duplicate-key and stale-revision rollback, `CHAR_DEL_LOOM_HERO_PROGRESS` on character deletion, and fresh-operation/account-scope receipt tests.
- Fixed `secondary_purchase_mysql.py` to select the `AppendRank` template by name and reran the full MySQL fixture.
- Simplified the Hero purchase SQL contract and corrected the XP award chat wording so full awarded XP is described as Hero progress and 10% as the wallet credit.
- Copied the 15 modified Hero files, 14 new Hero files, and `tools/launch-worldserver.ps1` into `C:\CoAC\Source Code\azerothcore-wotlk-coa`, preserving source-only edits.
- Committed and pushed `0c8ab13b` to `SynivalWoW/CoffingCore` `main`, followed by the secondary-purchase fixture and strict Hero insert guard fix; the Owner Only ruleset stayed active and bypassed the push for `SynivalWoW`.
- Updated all five Graphify graphs with `graphify update` and regenerated their reports; merged the graphs into `docs/development/graphify-out/development-graph.json` and `development-graph.html`.

## Open items and next steps

1. Answer the nine owner decisions and scaffold the Phase 0 CMS site, status page, and placeholder download manifest.
2. Run the live Hero constellation test (XP award, 2978 state, 2975 purchase, relog, and character deletion).
3. Run the 992-pair live verification matrix from `docs/superpowers/plans/2026-12-07-dual-class-live-verification.md`.
4. Run Torment acceptance case 1 after persisting the tier across relog.
5. Optional: give Graphify an LLM backend with `graphify label modules/mod-loom` (and the other graph roots) to replace hub-derived community names; refresh semantic doc edges with `/graphify --update` if docs change.
6. Known host-only failures in `tools/verify_all.py --stages source --base HEAD`: `apps/coa-dbc/test_capture_sql.py`, `apps/coa-gameplay-test/conformance/test_bonus_data.py`, `test_custom_attr.py`, `test_sheets.py`, and `test_prove.py`.
