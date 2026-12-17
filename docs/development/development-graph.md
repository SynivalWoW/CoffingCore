# CoffingQuest Development Graph

Built from the project's Graphify 0.9.113 knowledge graphs on 2026-12-17 (worktree `316c927d` plus the Hero constellation, ledger, migration, and launcher changes). The merged graph and interactive view are in `docs/development/graphify-out/` (ignored by Git).

## Graphify coverage

| Graph | Files | Nodes | Edges | Communities | Main hubs |
|---|---:|---:|---:|---:|---|
| `modules/mod-loom` | 54 | 884 | 1,648 | 49 | `Player` 40, `Frame` 32, `CheckpointDefinition` 29, `switch()` 26, `PerkDefinition` 21, `Outbox` 19, `UpdateCharacterList()` 18, `LoomBridge.send()` 17, `CheckpointUse` 17, `Reassembler` 16 |
| `modules/mod-loom-dualclass` | 56 | 826 | 1,655 | 43 | `SpellPresentation` 26, `Entry` 21, `Node` 18, `Choose()` 17, `HandleSelection()` 15, `Check()` 15, `Selection` 15, `LockReason` 15, `Contract` 14, `Snapshot` 14 |
| `modules/mod-loom-paragon` | 10 | 316 | 664 | 31 | `Node` 32, `SendSnapshot()` 21, `TEST()` 21, `HandleBuy()` 20, `ReadBoth()` 14, `IsEndless()` 14, `ReadRanks()` 13, `LoomParagonPlayer` 12, `State` 12 |
| `modules/mod-loom-loot` | 6 | 43 | 68 | 6 | `GatherNearby()` 7, `GetGatherSpell()` 6, `LootPlayerScript` 6, `SkinCorpse()` 5, `WantsAutoLoot()` 5, `SendSnapshot()` 4, `LootConfigScript` 4 |
| `docs/superpowers` | 7 | 67 | 60 | 9 | `Dual-class live verification — all 32 classes, 992 ordered pairs` 12, `Normal ↔ Torment I Implementation Plan` 9, `Playable Secondary Advancement Implementation Plan` 9, `Dual-Class completion plan (2026-12-06)` 9 |
| **Merged** | **133** | **2,082** | **4,095** | not reclustered | Shared external nodes unified across repos: `Player` 40, `Frame` 32, `Node` 32, `CheckpointDefinition` 29, `SpellPresentation` 26 |

The merged graph is `docs/development/graphify-out/development-graph.json`; `development-graph.html` is the collapsible tree view.

## Development graph

```mermaid
flowchart LR
    subgraph Client["Client addon: LoomBridge"]
        Hub["LoomHub.lua"]
        Bridge["LoomBridge.lua / LoomWire.lua"]
        ConstData["LoomConstellationData.lua"]
        ConstWire["LoomConstellationWire.lua"]
    end

    subgraph Wire["AAM0x9 transport"]
        Comm["LoomComm (2950-2978)"]
        Outbox["LoomOutbox / LoomReassembler"]
    end

    subgraph Modules["Server modules"]
        Progression["mod-loom\nLoomProgression"]
        Perks["mod-loom\nLoomPerks / Checkpoints"]
        Dual["mod-loom-dualclass\nLoomDualClass / SecondaryTalents"]
        Constellation["LoomConstellation\n2978 state, 2975 purchase"]
        Paragon["mod-loom-paragon\nLoomParagon"]
        Loot["mod-loom-loot\nLoomLoot"]
    end

    subgraph Data["Character database"]
        Wallet["loom_progress_wallet / debit / mode"]
        Hero["loom_hero_progress"]
        Secondary["loom_dual_class / secondary_purchase / secondary_talent_spec"]
    end

    subgraph Content["Content and verification"]
        Generator["apps/coa-dbc\ngenerate_loom_constellation.py"]
        DataH["LoomConstellationData.h"]
        Tests["GoogleTest, Python, MySQL migration tests"]
    end

    Hub --> Bridge --> Comm
    ConstData --> Hub
    ConstWire --> Hub
    Comm --> Outbox
    Outbox --> Progression
    Outbox --> Perks
    Outbox --> Dual
    Outbox --> Paragon
    Dual --> Constellation
    Progression --> Wallet
    Progression --> Hero
    Constellation --> Hero
    Constellation --> Secondary
    Dual --> Secondary
    Perks --> Wallet
    Paragon --> Wallet
    Loot --> Comm
    Generator --> DataH --> Constellation
    Generator --> ConstData
    Generator --> Tests
```

## Hero data path

1. **XP award.** `Loom::CreditAward` appends `CHAR_INS_LOOM_PROGRESS_AWARD` and `CHAR_INS_LOOM_HERO_AWARD` in one async transaction. Wallet XP follows the selected wallet mode; Hero progress always uses the character's `loom_hero_progress` row.
2. **2978 state.** `LoomHub.lua` sends pair revision, nonce, and `LoomConstellation.catalogHash`. `Constellation::SendState` validates the Hero pairing and hash, loads the Hero ledger and hero totals, evaluates every manifest node, and returns the compact 330-row state.
3. **2975 purchase.** `LoomSecondaryPurchases::Buy` routes Hero requests to `Constellation::Buy`. After manifest, ownership, rank-conflict, prerequisite, level, and ledger checks, `TryDebitHero` runs the debit, receipt, and `AppendHeroRank` insert in one transaction. `AppendHeroRank` requires a matching actor, `scope=0` receipt with purpose `hero.purchase`; a missing context/receipt row, stale revision, duplicate key, or failed insert aborts the transaction and rolls the debit back. On success the client refreshes projected spells.
4. **Migrations.** `rev_20261208_01_loom_hero_constellation.sql` moves normal pairs and receipts to secondary 10, keeps existing Hero rows on rank-key collisions, renumbers old receipts above the highest Hero sequence, and leaves Hero-primary characters untouched. `rev_20261210_01_loom_hero_progress.sql` creates `loom_hero_progress` and backfills character-wallet (`scope=0`) earned XP with zero Hero spending.

## Key communities from Graphify

- **mod-loom:** `LoomHub.lua`, `Reassembler`, `PerkDefinition`, `CheckpointDefinition`, `Frame`, `CheckpointUse`, `HandleTravel`, `LoomProgression.cpp`, `LoomPerks.lua/.cpp`, `Outbox`, `LoomWalletRules.h`, `LoomBoardWire.lua`, `LoomConstellationWire.lua`.
- **mod-loom-dualclass:** secondary talents, ownership, talent policy, dual-class selection, DBC catalog, reviewed secondary ranks, constellation, pair buffs, purchase policy/board graph, and their GoogleTest communities.
- **mod-loom-paragon:** Paragon graph, effect/damage adjustment, snapshots, buy handler, and tests.
- **mod-loom-loot:** auto-gather, gather spell resolution, corpse skinning, auto-loot, and config.
- **docs/superpowers:** Torment first-layer plan, secondary advancement plan, Dual-Class completion plan, and the 992-pair live verification matrix.

## Graphify extraction gaps

- Data-only files yield no symbols: `LoomConstellationData.lua`, `LoomSecondaryPurchaseSQL.h`, `LoomSharedPerkDefinitions.inc`, and `GatherPolicy.cpp`.
- `LoomBridge.toc` reports a parser warning at line 2; `.cmake`, `.conf.dist`, `.xml`, and `.csv` are skipped by design.
- The core files in `src/server/` and `src/server/database/` are outside the five module graphs; use code search for them.
- `graphify update` refreshed code AST edges only. Community labels remain hub-derived until `graphify label` runs with an LLM backend.
