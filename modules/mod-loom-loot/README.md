# mod-loom-loot (CoffingQuest) — Phase 1

Clean rebuild of the standalone Loom loot module for AzerothCore **MAIN** (3.3.5a).
Phase 1 is the automation + on-acquire affix-roll foundation. The BiS rules
engine is Phase 2.

## Scope (Phase 1)

- **Auto-loot** — items + gold from killed creatures, deposited directly (no
  core patch, no custom hook). Respects loot rights; skips group need/greed/
  master loot when `AutoLoot.SoloOnly = 1`.
- **Auto-skin** — skinnable corpses are skinned and despawned. Skinner's Edge
  (spell 60011) bypasses the skill check.
- **Auto-gather** — herbalism + mining nodes within a configurable radius.
  Botanist's Insight (spell 60010) bypasses the herbalism skill check.
- **Auto-sell** — Poor always; non-protected Common optional. Trade Goods
  (crafting materials) are always protected. Fires after a configurable
  out-of-combat delay, optionally vendor-gated, with a chat summary.
- **On-acquire affix rolls** — Uncommon+ open-world drops roll a 25%/50% armor+
  stat boost by chance; Rare+ boss drops roll a 50% boost. Boosts are stored per
  item, applied as an idempotent, hard-capped percentage while equipped, and
  reversed on unequip/logout.

Out of scope here: crafting overhaul (`mod-loom-forge`), PoE2 enchants/gems
(`mod-loom-gems`), Paragon (`mod-loom-of-ramza`), UI + BiS config addons
(`extras/`). The BiS **rules engine** lands in Phase 2 of this module.

## Layout

```
mod-loom-loot/
├── conf/mod_loom_loot.conf.dist
├── data/sql/
│   ├── db-world/
│   │   ├── mod_loom_loot_spell_dbc.sql      # 8 marker/cosmetic spells (regen)
│   │   └── mod_loom_loot_affixes.sql        # affix content tables + seed
│   └── db-characters/
│       └── mod_loom_loot_item_affixes.sql   # per-item affix state + failsafe
└── src/                                     # auto-discovered; no CMakeLists.txt
```

## Install

1. Drop the folder in `modules/`.
2. Apply SQL (auto-applied by the DB updater, or run manually):
   - world DB: `mod_loom_loot_spell_dbc.sql`, then `mod_loom_loot_affixes.sql`
   - characters DB: `mod_loom_loot_item_affixes.sql`
3. Recompile. Copy `mod_loom_loot.conf.dist` → `mod_loom_loot.conf` in configs.
4. The `spell_dbc` regen edits the server DBC cache table; reload/restart so the
   8 spells are live.

## Schema notes

- **spell_dbc**: idempotent DELETE+INSERT, cloned from template **11232** then
  field-overridden — no fragile 234-column hand-INSERT.
- **characters**: the rebuild **backs up** any existing `loom_loot_item_affixes`
  to `loom_loot_item_affixes_bak` (non-destructive) before creating the new
  table empty. The column-mapped re-import needs the OLD `SHOW CREATE TABLE`
  and ships as a follow-up — nothing is lost in the meantime.

## Compile-watch items (verify on first build)

These are the only version-sensitive call sites; everything else is verified
against current MAIN source:

1. **`Cell::VisitObjects`** (gather + vendor scans) — used per the build's
   confirmed pattern. If the compiler rejects it, swap to
   `Cell::VisitGridObjects` (same arguments).
2. **`PlayerScript("name")`** name-only constructor — standard/back-compatible.
   If this build mandates an explicit hook list, add the enabled-hook vector.
3. **Affix application** uses `ApplyStatPctModifier(UNIT_MOD_*, TOTAL_PCT, pct)`
   + `UpdateAllStats()`. The modifier is cumulative, so removal re-applies the
   negated percentage to cancel it exactly. Hard per-player caps + per-item
   idempotent tracking guard against int32 overflow.

## Known Phase 1 edges (by design)

- Affixes are keyed by item GUID and loaded per owner; a traded item won't
  auto-load for its new owner until Phase 2 adds owner reconciliation.
- Bag-full loot is left on the corpse for manual pickup.
