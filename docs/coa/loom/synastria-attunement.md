# Synastria attunement → Loom: dataset map and join plan

Status: schema and sample decoded; the live stat-attunement dump is pending. The sample at
`.cache/synastria-dump/attune/attunements.json` is a **2-item fixture**, not a census. Its schema conclusions are
usable; its counts, class mix, affix catalog and `counts` totals are not.

Sources read: `client-addons/SynastriaDump/Attunements.lua`, `client-addons/SynastriaDump/README.md`,
`client-addons/SynastriaDump/tools/README.md`, `.agents/plans/synastria-dump/SPEC.md`,
`.cache/synastria-dump/attune/attunements.json`, `C:/Synastria/SynastriaDump/items.json`,
`C:/Synastria/SynastriaDump/bank.json`, `C:/Synastria/Interface/AddOns/SynastriaCompanion/Attuned.lua`,
`C:/Synastria/Interface/AddOns/SynastriaCompanion/Attune.lua`, `modules/mod-loom/README.md`,
`modules/mod-loom/src/LoomPerkCatalog.h`, `src/server/game/Entities/Item/ItemTemplate.h`,
`src/server/game/Entities/Player/Player.cpp`, `data/sql/base/db_world/item_template.sql`, `findings.md`.

## 0. Verdict

Usable now, without tomorrow's dump:

- The 64-bit affix-mask decoder (two 32-bit words) and forge-level model.
- The nine-category `stats[]` model and the stat-id → CoAC mapping, including which ids CoAC cannot consume.
- The item-entry join (Synastria ids are stock 3.3.5 ids; 2447 Peacebloom and 34057 Abyss Crystal match CoAC
  `item_template` by name), the 2% baseline extractor, and the per-character storage/lookup path.
- The analyzer `tools/synastria/attunement_report.py`.

Must wait for the live dump:

- Live item coverage, real affix catalog completeness, class-eligibility distribution, whether `stats[]` actually
  arrives, and whether Synastria's custom school-power ids 56–62 appear in real totals. The fixture does not prove
  any of those.

## 1. Field map

`attunements.json` is assembled by `Attunements.lua`. `available`, `captured`, `player`, `realm`, `forgeNames`,
`statNames`, `affixes`, `items` and `scanned`/`attunable` are client-side; `stats`, `statsAvailable` and `counts`
depend on server responses.

| Field | Source | Meaning |
| --- | --- | --- |
| `available` | addon | `IsAttunableBySomeone` and `GetItemInfoCustom` both exist. False means the client build/addon is wrong, not that no items are attunable. |
| `captured` | addon | Local `date()` at scan start. Not server time. |
| `player`, `realm` | addon | `UnitName("player")`, `GetRealmName()`. |
| `forgeNames` | addon | Fixed `{ "Attuned", "Titanforged", "Warforged", "Lightforged" }`, levels 0–3. |
| `statNames` | addon | Fixed map of Synastria stat id → display name, 38 entries (0–1, 3–7, 12–15, 31–32, 35–39, 43–49, 50–62). It is not derived from the server. |
| `affixes` | addon | `ItemAttuneAffix` catalog: `index` (0-based, equals the mask bit), `prop`, `name`, `name2`. |
| `items` | addon | Every item the scan found `IsAttunableBySomeone`; fields below. |
| `stats` | server | `ItemAttuneStats`, nine category rows sent when the View Attuned Items spell (80189) is used. Empty unless the server has sent it. |
| `statsAvailable` | addon | `#stats > 0`; true in the sample. |
| `counts` | server | `CalculateAttunedCount(flags)`: account (`flags=0`) and character (`flags=1`), each `total`, `titanforged`, `warforged`, `lightforged`. Counts items, not stats. |
| `scanned` | addon | Ids walked, fixed ceiling 100000. |
| `attunable` | addon | Number of `items[]` entries written. |

`items[]`:

| Field | Meaning |
| --- | --- |
| `id`, `name`, `quality`, `ilvl`, `req`, `class`, `subclass`, `equipLoc`, `icon` | `GetItemInfoCustom(id)`. `equipLoc` is an `INVTYPE_*` string. |
| `tags` | Raw `GetItemTagsCustom` triple `[tags1, tags2, tags3]`. |
| `disabled` | `tags1 & 32`. |
| `mythic` | `tags1 & 128`. |
| `tagExp` | `(tags1 & 28) / 4`. |
| `affix` | `tags2 & 1`. |
| `prop` | `tags2 & 8`. |
| `tracksAffix` | `tags2 & 16`; without it `affixMasks` is legitimately empty. |
| `bind` | Bitmask: 1 = BOP (`tags2 & 0x80`), 2 = BOE (`tags3 & 1`), 4 = BOA (`tags3 & 2`). The sample's `7` is synthetic and should not occur on a live item. |
| `forge` | Best **account-wide** forge: -1 unattuned, 0 Attuned, 1 Titanforged, 2 Warforged, 3 Lightforged. Not per character. |
| `attuned` | `forge >= 0`. |
| `canAttune` | Whether the **current character** can attune it (`CanAttuneItemHelperEx(id, nil)`). |
| `classes` | Every class id that can attune it (`1..9, 11`; class 10 is excluded). Empty means `CanAttuneItemHelperEx` was unavailable. |
| `sourceCount` | `ItemLocGetSourceCount(id)`. |
| `affixMasks` | One row per forge level that exposes a nonzero mask; see §3. |

Sample values: 2 items, 2 affixes, 2 stat rows (1 valid, 1 inactive), 38 stat names, 4 forge names,
`scanned=100000`, `attunable=2`. Item 2447 Peacebloom has `forge=2`, `classes=[5]`, tags `[8,153,3]`, `bind=7`;
item 12345 Test Ore has `forge=-1`, `classes=[1]`, tags `[0,0,0]` and no masks.

## 2. Stat encoding

`stats[]` has up to nine rows. `SynastriaCompanion/Attuned.lua` maps them:

| `index` | Category | Notes |
| --- | --- | --- |
| 1 | misc | |
| 2 | misc | |
| 3 | armor | Cloth |
| 4 | armor | Leather |
| 5 | armor | Mail |
| 6 | armor | Plate |
| 7 | armor | Unlabeled in `ARMOR_NAMES`; treat as shield/offhand until confirmed |
| 8 | weapon | |
| 9 | weapon | |

Each row is `{ index, count, valid, stats }`:

- `count` — number of attuned items summed into this row.
- `valid` — active for the current character. `false` rows are attuned but inactive, and are excluded from the
  character's displayed totals.
- `stats` — stat id → summed value. This is a **server aggregate**, not an item baseline and not a per-item map.

The sample: row 1 (`misc`, `count=2`, `valid=true`) contains Strength 20 and Stamina 15; row 2 (`misc`,
`count=1`, `valid=false`) contains Intellect 4. The analyzer reports valid totals `4:20, 7:15` and inactive
totals `5:4`.

With the server response, expect up to nine rows, one per category the character has attuned items in; `valid`
is the character's active armor/weapon categories, and `stats` is the sum of those items' attuned stats. Without
the response, `stats` is `[]` and `statsAvailable` is false, but `items`, `affixMasks` and `counts` can still be
present: `counts` comes from `CalculateAttunedCount`, a different API, and does not depend on `ItemAttuneStats`.
This distinction is the first thing to check in tomorrow's dump.

Stat ids and CoAC handling:

| Synastria id | Name | CoAC handling |
| ---: | --- | --- |
| 0 | Mana | `ITEM_MOD_MANA` |
| 1 | Health | `ITEM_MOD_HEALTH` |
| 3 | Agility | `ITEM_MOD_AGILITY` |
| 4 | Strength | `ITEM_MOD_STRENGTH` |
| 5 | Intellect | `ITEM_MOD_INTELLECT` |
| 6 | Spirit | `ITEM_MOD_SPIRIT` |
| 7 | Stamina | `ITEM_MOD_STAMINA` |
| 12 | Defense Rating | `ITEM_MOD_DEFENSE_SKILL_RATING` |
| 13 | Dodge Rating | `ITEM_MOD_DODGE_RATING` |
| 14 | Parry Rating | `ITEM_MOD_PARRY_RATING` |
| 15 | Block Rating | `ITEM_MOD_BLOCK_RATING` |
| 31 | Hit Rating | `ITEM_MOD_HIT_RATING` |
| 32 | Crit Rating | `ITEM_MOD_CRIT_RATING` |
| 35 | Resilience Rating | `ITEM_MOD_RESILIENCE_RATING` |
| 36 | Haste Rating | `ITEM_MOD_HASTE_RATING` |
| 37 | Expertise Rating | `ITEM_MOD_EXPERTISE_RATING` |
| 38 | Attack Power | `ITEM_MOD_ATTACK_POWER` |
| 39 | Ranged Attack Power | `ITEM_MOD_RANGED_ATTACK_POWER` |
| 43 | Mana Regen | `ITEM_MOD_MANA_REGENERATION` |
| 44 | Armor Penetration | `ITEM_MOD_ARMOR_PENETRATION_RATING` |
| 45 | Spell Power | `ITEM_MOD_SPELL_POWER` |
| 46 | Health Regen | `ITEM_MOD_HEALTH_REGEN` |
| 47 | Spell Penetration | `ITEM_MOD_SPELL_PENETRATION` |
| 48 | Block Value | `ITEM_MOD_BLOCK_VALUE` |
| 49 | Armor | `item_template.armor`; **not** an `ItemModType` |
| 50 | Holy Resistance | `item_template.holy_res` |
| 51 | Fire Resistance | `item_template.fire_res` |
| 52 | Nature Resistance | `item_template.nature_res` |
| 53 | Frost Resistance | `item_template.frost_res` |
| 54 | Shadow Resistance | `item_template.shadow_res` |
| 55 | Arcane Resistance | `item_template.arcane_res` |
| 56 | Physical Power | No CoAC `ItemModType`; unsupported |
| 57–62 | Holy/Fire/Nature/Frost/Shadow/Arcane Power | No CoAC `ItemModType`; unsupported |

Evidence: `ItemTemplate.h` defines `ItemModType` through `ITEM_MOD_BLOCK_VALUE = 48` and
`MAX_ITEM_MOD = 49`; `Player::_ApplyItemMods` switches only on those cases. A stat type of 49–62 placed in
`item_template.stat_typeN` is silently ignored. Synastria's 49–62 are its own extension, not stock 3.3.5 item
mods. Do not import them as stat mods. If Loom wants school power, it needs a CoAC-side effect, not a data map.

Absent from Synastria's `statNames`: 2, 8–11, 16–30, 33–34, 40–42. Do not assume those are zero; they are simply
not exported.

## 3. Affix masks

`affixMasks[]` row: `{ forge, possible1, possible2, attuned1, attuned2, total, attuned, left }`.

- The mask is 64 bits split into two 32-bit words. Bit `i` for `i < 32` is in `possible1`/`attuned1`; bit `i` for
  `i >= 32` is in `possible2`/`attuned2`.
- Bit index = `ItemAttuneAffix.index` (0-based).
- The addon passes `id | (forge << 24)` to `GetItemAffixMask`, so the item id must fit 24 bits; the 1..100000 scan
  does.
- `total` = popcount(possible1) + popcount(possible2).
- `attuned` = popcount(attuned1) + popcount(attuned2).
- `left` = `total - attuned`; the addon computes these, and the analyzer verifies them against the masks.
- `possible` is what the item can roll at that forge; `attuned` is what is already unlocked; `left` is still
  available.

Forge levels: 0 Attuned, 1 Titanforged, 2 Warforged, 3 Lightforged. Higher levels can add mask bits; only levels
with a nonzero mask are exported.

Worked example — item 2447, forge 2:

```
possible1 = 31 = 0b00000000000000000000000000011111  -> affix bits 0,1,2,3,4
attuned1  =  3 = 0b00000000000000000000000000000011  -> affix bits 0,1
possible2 = 0, attuned2 = 0
total = 5, attuned = 2, left = 3
```

`affixes[]` in the sample only has indices 0 and 1, so bits 2, 3 and 4 are **unknown names**; the analyzer flags
`unknown affix bits: 3 (indexes 2, 3, 4)`. A live dump must have a catalog at least as long as the highest mask
bit + 1, or names are missing.

`affixes[]` entries: `index` (0-based, equals the bit), `prop` (true groups the name under random properties,
false under suffixes in `Attune.lua`), `name`, `name2` (second variant). `Attune.lua` also documents index 52 as a
stand-in that expands to resistance schools 0–4 for naming; do not treat bit 52 as a literal school.

## 4. Loom join plan

The module README sets the contract: "Track equipped instances; apply the requested 2% via native stat modifiers, not
the legacy entry-keyed permanent bonuses." `findings.md` adds the invariant: "Attunement is 2% of baseline item
stats, once per item entry, never multiplicative on current stats." The plan below is built to those two statements.

### 4.1 Identity and item mapping

- Loom keys attunement by **item entry** (`item_template.entry`), not by item GUID and not by enchant/suffix.
  Two equipped copies of one entry contribute once. This matches the project invariant: 2% of baseline item
  stats, once per item entry, never multiplicative on current stats (`findings.md`).
- Synastria's item ids are stock 3.3.5 ids: `items.json` has 36,616 items (mode `full`, `scanned=100000`,
  `matched=36616`, `truncated=false`), ids 25..63,711, all ≤100000. CoAC `item_template` rows 2447 (Peacebloom)
  and 34057 (Abyss Crystal) match Synastria by name, class and subclass. Do not assume every id matches: validate
  `name`, `class`, `subclass`, `InventoryType`/`equipLoc` and `ItemLevel` before accepting a row. Write mismatches
  to a report; add a mapping table only if the report shows real divergence.
- `bank.json` holds 255 owned stacks totalling 16,057 items. It adds no identity fields beyond `items.json`; use
  it only to measure how much of the player's owned gear the item catalog covers.
- Synastria's `classes` field covers only the ten stock class ids (1–9, 11). CoAC has 32 playable classes, so
  those masks are a cross-check for stock classes, never the authority for CoAC eligibility. CoAC's
  `item_template.AllowableClass` and `AllowableRace` decide who may equip and attune an item.
- Consequence: CoAC custom items outside Synastria's stock range (for example 100000+ entries) will never appear
  in this dump. Loom's 2% system reads CoAC's own `item_template`, so custom items still work; the dump is only a
  cross-check for stock items, not an authority for CoAC content.

Proposed optional mapping table, only if needed:

```sql
CREATE TABLE IF NOT EXISTS `loom_item_attunement_map` (
  `synastria_entry` INT UNSIGNED NOT NULL,
  `coac_entry` INT UNSIGNED NOT NULL,
  PRIMARY KEY (`synastria_entry`),
  UNIQUE KEY `uq_loom_item_attunement_map_coac` (`coac_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
```

### 4.2 Baseline stats per equipped slot

Read CoAC's `item_template`, never Synastria's `stats[]`:

- `stat_type1..10` / `stat_value1..10`, accepting only ids 0–48.
- `armor`.
- `holy_res`, `fire_res`, `nature_res`, `frost_res`, `shadow_res`, `arcane_res`.
- Exclude weapon damage, enchants, gems, set bonuses, and temporary buffs: the invariant is the item's baseline.
- `ScalingStatDistribution != 0` items (heirlooms and some low-level gear) resolve differently in
  `Player::_ApplyItemMods`. V1 should skip them and count them; V2 should reuse the same resolved `statType/val`,
  either through a shared core helper or by capturing them in `OnPlayerApplyItemModsBefore`.
- Slots: only equipped items contribute; bag and bank copies do not. `InventoryType` decides the slot; a
  two-handed weapon is one entry even though it occupies the main- and off-hand display slots. Bags, quiver, ammo
  and tabard usually contribute nothing; do not special-case them beyond the baseline.

### 4.3 The 2% calculation

Accumulate in basis points across all unique equipped attuned entries, then round once:

```
bp[stat] += baseline_value * 200          // 200 bp = 2%
bonus[stat] = (bp[stat] + 5000) / 10000   // round half up
```

A single 20-Strength item contributes 0.4 → 0; 20 Strength plus 40 more Strength contributes 1.2 → 1. This is
exact 2% of the aggregate. Do **not** floor each item to 1: that turns a 15-Stamina item into 6.7%, violating
the invariant. Do not apply the bonus to current (buffed) stats; always recompute from templates.

### 4.4 Persistence

```sql
CREATE TABLE IF NOT EXISTS `loom_item_attunement` (
  `guid` INT UNSIGNED NOT NULL,
  `item_entry` INT UNSIGNED NOT NULL,
  `progress` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `forge` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `source` TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 equip, 1 import, 2 gm',
  `attuned_at` TIMESTAMP NULL DEFAULT NULL,
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`guid`, `item_entry`),
  KEY `idx_loom_item_attunement_entry` (`item_entry`),
  CONSTRAINT `chk_loom_item_attunement_progress` CHECK (`progress` <= 1000),
  CONSTRAINT `chk_loom_item_attunement_forge` CHECK (`forge` <= 3),
  CONSTRAINT `chk_loom_item_attunement_complete`
    CHECK ((`attuned_at` IS NULL) OR (`progress` = 1000))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
```

- `progress` 0..1000 is authoritative for `Loom Surveyor`; `1000` plus a non-null `attuned_at` means complete.
- `forge` is provenance only. Loom's requested effect is a flat 2%, not a forge multiplier; keep the column so a
  later forge-scaling design does not need a migration.
- No wallet debit and no receipt. Attunement is earned by an authoritative progress event, not bought. If a cost
  is added later, add an `operation_id CHAR(32)` and a separate unique key. Do **not** insert `loomattune.*` rows
  into `loom_progress_debit`: its generated `loom_tree_slot` only matches `loomtree.%`, so the existing unique
  key would be NULL and would not guard the receipt.
- No foreign key, matching `loom_dual_class` and `loom_progress_debit` style.

### 4.5 Server lookup path

1. Login: `SELECT item_entry, progress, forge, attuned_at FROM loom_item_attunement WHERE guid = ?`; cache the
   completed entries in a per-player set.
2. `OnPlayerEquip`, `OnPlayerUnequip`, and `OnPlayerAfterApplyItemMods` (login load) mark the player dirty.
3. `Rebuild(player)`:
   - Remove the previously applied delta (stored per player) with `apply=false`.
   - Walk `EQUIPMENT_SLOT_START..EQUIPMENT_SLOT_END`, `GetItemByPos(INVENTORY_SLOT_BAG_0, slot)`.
   - Skip entries not in the completed set; dedupe by entry.
   - Sum `baseline * 200` per stat, plus armor/resists; round once.
   - Apply the new delta and store it.
4. `GrantAttunementProgress(player, entry, amount, source)`:
   - Validate `sObjectMgr->GetItemTemplate(entry)` and that the item is equippable by the class
     (`AllowableClass`, `AllowableRace`, `InventoryType`).
   - Multiply `amount` by `Loom Surveyor` rank: `(10000 + rank * 100) / 10000` (rank 20 = +20%).
   - Upsert with `LEAST(1000, progress + ?)`; read back.
   - If it crossed to 1000 and the item is equipped, call `Rebuild`.
5. Application: use the native modifier functions, not an aura or a permanent character stat:
   - stats: `HandleStatFlatModifier(UNIT_MOD_STAT_*, BASE_VALUE, value, apply)`
   - ratings: `ApplyRatingMod(CR_*, value, apply)`
   - armor: `HandleStatFlatModifier(UNIT_MOD_ARMOR, BASE_VALUE, value, apply)` (`TOTAL_VALUE` is only for
     `ArmorDamageModifier` in native code)
   - resists: `HandleStatFlatModifier(UNIT_MOD_RESISTANCE_*, BASE_VALUE, value, apply)`
   - attack power: `HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER, TOTAL_VALUE, ...)`
   - spell power: `ApplySpellPowerBonus`
   - mana/health regen: `ApplyManaRegenBonus` / `ApplyHealthRegenBonus`
   - spell penetration: `ApplySpellPenetrationBonus`
   - block value: `HandleBaseModFlatValue(SHIELD_BLOCK_VALUE, ...)`
6. Logout: clear the per-player cache and applied delta. No DB write is needed for a rebuild; the delta is derived.

**Modifier durability trap.** `HandleStatFlatModifier` stores the delta in `m_auraFlatModifiersGroup`, which
`Unit::InitStatBuffMods` zeroes (`Unit.cpp:513`) and the core comment discourages calling outside aura handlers.
A direct delta can therefore disappear after a reinitialization or aura churn. V1 may use it only with a
reconciliation path: reapply on login, equip change, and a low-frequency check (for example compare a cached
checksum every 5 s), and test shapeshift, mount, death, and aura-heavy fights for drift. The durable design is a
hidden aura updated with `AuraEffect::ChangeAmount`, one aura per stat family, so the native stat pipeline owns
the value. Do not ship direct modifiers without the reconciliation test.

CoAC has no item-attunement system today: `grep -ri attun src/server/game src/server/coa modules` returns only LFG
lock statuses, an unrelated Runemaster `AttunedChapter`, spell names, and the locked Loom perk. This module is new
work, not a port of an existing CoAC system. Until a gameplay source is defined, the GM command is the only
progress event; do not enable `Loom Surveyor` (perk 5003) before that event exists. Its `purchasable` flag is
currently false in `LoomPerkCatalog.h` for exactly that reason.

## 5. Tomorrow's dump

### 5.1 In-game sequence

1. Log in fully; wait for the item cache.
2. Open the **View Attuned Items** UI once (spell 80189). This is what makes the server send `ItemAttuneStats`;
   without it `stats[]` is empty.
3. `/sydump attune`; wait for the final `attunements: ... bytes` and `saved.` lines. Do not `/reload` early.
4. `/reload`.
5. `python client-addons/SynastriaDump/tools/synastria_dump.py --wow C:/Synastria`.
6. Confirm `C:/Synastria/SynastriaDump/attunements.json` exists.
7. `python tools/synastria/attunement_report.py --self-test` and
   `python tools/synastria/attunement_report.py C:/Synastria/SynastriaDump/attunements.json`.

### 5.2 Acceptance for the join plan

- `available: true`, `statsAvailable: true`.
- `scanned: 100000`, `attunable > 0`, `items` length equals `attunable`.
- `stats` has nine rows (or at least every category the character uses) with `valid` rows; `statNames` covers every
  id in `stats`.
- `affixes` length is at least the highest mask bit + 1; no unknown affix bits.
- `counts.account.total` and `counts.character.total` are plausible against `attunable` (they count all attuned
  items, while `attunable` counts items currently attunable by someone; the two sets can differ, so the tool
  reports this as a warning, not a failure. A very large gap still deserves inspection).
- Every `affixMasks` row's `total`/`attuned`/`left` matches its popcounts.
- `forge` is in -1..3; `classes` is non-empty for attunable equipment.

### 5.3 Failure modes

| Symptom | Meaning | Action |
| --- | --- | --- |
| `available: false` | `IsAttunableBySomeone`/`GetItemInfoCustom` missing | Wrong client or addon not enabled |
| `statsAvailable: false`, `stats: []` | Server never sent `ItemAttuneStats` | Open View Attuned Items first, then redo `/sydump attune`; the global does not survive a reload |
| `attunable: 0` | Item cache not ready | Wait for client load and retry |
| `scanned < 100000` | Scan interrupted | Rerun `/sydump attune`, wait for `saved.` |
| `counts.account.total` far above `attunable` | Filtered scan or stale counts | Compare with the previous dump; inspect `items[]` coverage |
| `affixes` shorter than mask bits | Catalog incomplete | Names missing for high bits; export is still usable for masks, not names |
| `classes: []` on equipment | `CanAttuneItemHelperEx` missing | Check client build; do not infer eligibility |
| `left`/`total` mismatch | Addon cache vs mask divergence | Report the item id and forge; re-scan |
| `forge` outside -1..3 | Corrupt item row | Re-scan; do not import |
| `statNames` misses a `stats` key | Decoder gap | Extend the stat map before importing |
| Converter exit 3 | Chunk/JSON malformed | Do not hand-edit; rerun the section |

### 5.4 What the dump cannot answer

- Per-item stat baselines or per-item stat contributions. `stats[]` is category totals.
- Per-character item ownership; `forge` is account-wide and `counts` is only a split total.
- CoAC custom item entries outside the 1..100000 stock range.
- Which affix names correspond to bits above the exported catalog.
- Whether a stat id is meaningful in CoAC just because Synastria exports it (ids 56–62 are the clear counterexample).
- CoAC class eligibility; `classes` is limited to stock class ids and cannot describe the other 22 CoAC classes.

## 6. Analyzer

`tools/synastria/attunement_report.py` is stdlib-only, Python 3.9+. Per-item stats do not exist in the payload, so
the tool reports global `stats` rows and coverage, not "items missing stats"; it does report items with empty
masks and items that claim to track affixes but export none.

```
python tools/synastria/attunement_report.py [path] [--json] [--top N] [--self-test]
```

Default path: `C:/Synastria/SynastriaDump/attunements.json`. Exit codes: 0 success, 2 file missing, 3 malformed
JSON, 4 unexpected schema. `--json` emits a stable machine summary; `--self-test` runs 29 embedded and sample
checks.

Actual run against the fixture:

```
Synastria attunement report
file: C:\Users\skulb\.codex\worktrees\loom-torment-duality\azerothcore-wotlk-coa\.cache\synastria-dump\attune\attunements.json (3444 bytes)
captured: 2026-12-02 16:43:06   player: Rhiannon   realm: Synastria
available: True   statsAvailable: True   scanned: 100000   attunable: 2

Catalog
  items: 2
  affixes: 2
  stat rows: 2 (valid 1, inactive 1)
  stat names: 38
  forge names: Attuned, Titanforged, Warforged, Lightforged

Items
  forge histogram: unattuned:1, 2:1
  class eligibility histogram: Warrior:1, Priest:1
  items without affix masks: 1: 12345
  items tracking affixes without masks: 0
  mask rows: 1; possible bits: 5; attuned bits: 2; left: 3
  unknown affix bits: 3 (indexes 2, 3, 4)

Stats
  row 1: count=2 valid=True stats={Strength 20, Stamina 15}
  row 2: count=1 valid=False stats={Intellect 4}
  stat index histogram (rows containing): Strength:1, Intellect:1, Stamina:1
  stat totals (valid): Strength 20, Stamina 15
  stat totals (inactive): Intellect 4
  unknown stat ids: none

Affixes (top by attuned bits)
  0 of the Bear: attuned 1, possible 1, prop=True
  1 of Stamina / of the Whale: attuned 1, possible 1, prop=False

Counts
  account: total 7 (titanforged 2, warforged 1, lightforged 0)
  character: total 3 (titanforged 1, warforged 0, lightforged 0)

Warnings
  - counts.account.total=7 != attunable=2 (attuned items and currently attunable items are different sets)
```

`--self-test` output, exit 0:

```
self-test: sample C:\Users\skulb\.codex\worktrees\loom-torment-duality\azerothcore-wotlk-coa\.cache\synastria-dump\attune\attunements.json validated
self-test: OK (29 checks)
```

Observed exit statuses: `--self-test` 0, fixture 0, malformed JSON 3, missing file 2. `--json` on the fixture also
exits 0 and emits the same counts in machine-readable form.

## 7. Next steps

Priority 0 — before tomorrow's dump (can be built now):

1. Keep the analyzer as the gate; add the item-id join report (name/class/subclass/ilvl) to it or a sibling script.
2. Add the `loom_item_attunement` migration draft and a `LoomAttunement` module skeleton with a GM `.loomattune`
   command; no player-facing progress yet.
3. Write unit tests for mask decode (32-bit split, bit 31, bit 32, negative), 2% aggregate rounding, dedupe by
   entry, and removal on unequip.
4. Decide the `ScalingStatDistribution` policy: skip v1, log the count, or capture resolved values through
   `OnPlayerApplyItemModsBefore`.

Priority 1 — the dump:

5. Run the sequence in §5; keep the JSON, the converter's exit code, and the analyzer output together.
6. Record: live item count, affix catalog length, max mask bit, class histogram, forge histogram, `stats` row
   count, stat ids present, and any join mismatches.
7. If `stats` is empty, stop and fix the View Attuned Items step before building against it.

Priority 2 — implementation:

8. Implement `Rebuild` and the applied-delta cache; verify with a GM command before any UI.
9. Wire `GrantAttunementProgress`; enable `Loom Surveyor` only after the event exists and has a rank source.
10. Add a server-side reconciliation report: for a character, sum 2% of equipped templates and compare with
    Synastria's `stats[]` only as a sanity band. They model different things; equality is not expected.

Priority 3 — calibration and limits:

11. If the live dump shows ids 56–62 in `stats`, do not import them; either add a CoAC school-power effect or
    exclude them explicitly.
12. If the live dump's affix catalog is shorter than the masks, treat high bits as unnamed and do not guess.
13. Re-run the analyzer after every re-dump; a schema change must fail loudly, not silently shift columns.

## Summary

1. The payload is a client scan plus a server stat reply: item eligibility, forge, 64-bit affix masks and nine
   category totals, not per-item baselines.
2. Affix bits are `index` in two 32-bit words; the sample's item 2447 at forge 2 has possible 0–4, attuned 0–1,
   total 5, attuned 2, left 3.
3. CoAC can consume stat ids 0–48; 49 is `item_template.armor`, 50–55 are resist columns, and 56–62 have no CoAC
   item mod and must not be imported as stats.
4. Loom should key attunement by item entry, read CoAC `item_template`, sum 2% in basis points across unique
   equipped entries, round once, and apply native modifiers; store progress in `loom_item_attunement` with no
   wallet receipt.
5. The analyzer and self-test pass on the fixture; the live dump is still required for coverage, affix names,
   class mix and proof that `ItemAttuneStats` arrives.
