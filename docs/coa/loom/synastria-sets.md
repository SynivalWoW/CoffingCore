# Synastria sets and task gating: what Loom can reuse

Source: `C:/Synastria/SynastriaDump/perks.json`, captured 2026-12-02. Analysis is Python stdlib over the
JSON; every count below is computed from that file, not inferred from the UI.

Reconciliation against the dump:

| Item | Count |
|---|---:|
| Catalog perks | 459 |
| Set definitions | 44 |
| Set member slots | 314 |
| Unique set members | 314 |
| Bonus entries | 131 |
| Task definitions | 720 |
| Task headers | 51 (47 used, including the unlabeled `0`) |
| Catalog perks with `unlock != 0` | 422 |
| Catalog perks with `unlock == 0` | 37 |

Every set member resolves in the catalog (0 missing IDs). Every `unlock` value resolves in the task table
(422 unique tasks, one perk per task). The 37 ungated perks are all `Misc`.

Loom current state, read from `modules/mod-loom/src/LoomPerkCatalog.h` and
`LoomSharedPerkDefinitions.inc`: 63 catalog entries = 60 shared definitions (15 each Offensive, Defensive,
Support, Utility) + Bound Heart (2001) + two unpurchasable ClassFocused placeholders (4001, 4002). There is
**no set schema and no set-bonus runtime**. Only three effects are live: Bound Heart (2001), Field Scholar
(5002), Carrion Dividend (5016). All shared perks are 20 ranks at `100 + 100 * currentRank`.

---

## 1. Set census

| Set size | Sets | Which |
|---:|---:|---|
| 3 | 3 | Overhealed, Revitalization, Wandslinger |
| 5 | 7 | Assassination Rogue, Retribution Paladin, Affliction Warlock, Master Summoner, Unholy Death Knight, Furious Charge, Wandering Spirits |
| 6 | 2 | Frost Mage, Survival Hunter |
| 7 | 1 | Feral Druid |
| 8 | 30 | Every other class specialization set |
| 11 | 1 | Classes |
| **Total** | **44** | |

Bonus entries per set: 1 entry in 1 set; 2 in 13; 3 in 20; 4 in 9; 8 in 1 (`Oathbreaker`).

Threshold distribution across all 131 bonuses:

| Threshold | Bonuses |
|---:|---:|
| 1 piece | 18 |
| 2 pieces | 48 |
| 3 pieces | 11 |
| 4 pieces | 46 |
| 5 pieces | 8 |

The 2/4 pattern dominates because 30 sets have 8 members: 71 of the 93 thresholds in 8-member sets
are 2 or 4. Three-member sets use 1/2/3; five-member sets use 1/2/4/5;
`Restoration Druid` reaches 5; `Oathbreaker` defines every threshold from 1 to 5.

Class distribution: **40 class sets = 10 WotLK classes x 4 sets**. Each class's set members are exactly
its class-labeled catalog perks, so every class perk is in one set and no perk is in two sets.

| Class | Sets | Unique members | Catalog class perks | Task-gated |
|---|---:|---:|---:|---:|
| Warrior | 4 | 29 | 29 | 29 |
| Paladin | 4 | 29 | 29 | 29 |
| Hunter | 4 | 30 | 30 | 30 |
| Rogue | 4 | 29 | 29 | 29 |
| Priest | 4 | 29 | 29 | 29 |
| Death Knight | 4 | 29 | 29 | 29 |
| Shaman | 4 | 32 | 32 | 32 |
| Mage | 4 | 30 | 30 | 30 |
| Warlock | 4 | 26 | 26 | 26 |
| Druid | 4 | 31 | 31 | 31 |
| **Class total** | **40** | **294** | **294** | **294** |

Shared/thematic sets: `Overhealed` (3 Offensive), `Revitalization` (3 Defensive), `Wandslinger`
(3 Offensive), `Classes` (11 Misc). No Support or Utility set exists. The 20 thematic members plus 294
class members are the 314 unique set members; 145 of the 459 catalog perks are outside any set.

Class set names by class:

| Class | Sets |
|---|---|
| Warrior | Arms Warrior, Fury Warrior, Protection Warrior, Furious Charge |
| Paladin | Retribution Paladin, Holy Paladin, Protection Paladin, Oathbreaker |
| Hunter | Beastmaster Hunter, Marksman Hunter, Survival Hunter, Volley |
| Rogue | Assassination Rogue, Combat Rogue, Subtlety Rogue, Tinker |
| Priest | Shadow Priest, Discipline Priest, Holy Priest, Wandering Spirits |
| Death Knight | Unholy Death Knight, Blood Death Knight, Frost Death Knight, Undead Army |
| Shaman | Elemental Conflux, Summoner, Enhance Shaman, Restoration Shaman |
| Mage | Fire Mage, Frost Mage, Mirror Images, Arcane Surge |
| Warlock | Affliction Warlock, Master Summoner, Reaper of Souls, Shadowflame |
| Druid | Balance Druid, Feral Druid, Restoration Druid, Sage |

`Classes` is not a class set: its 11 members are `Automatic Buffs` plus one `Buffs: <class>` perk for each
of the 10 WotLK classes.

---

## 2. Set bonus anatomy

Each bonus object has exactly five fields:

| Field | Meaning in the dump |
|---|---|
| `count` | Threshold: number of active set members required. Values 1–5. |
| `desc` | Tooltip template; `$0`..`$3` are substituted from `amounts`. |
| `amounts` | Five numeric parameters, indexed by `$0`..`$3` (slot 5 is unused in every entry). |
| `amounts2` | Always byte-identical to `amounts` in all 131 entries. |
| `perkid` | Non-zero in all 131 entries; absent from the visible catalog. Range 46–1713. |

`perkid` is not a catalog perk. 111 of 131 values fall **inside or immediately adjacent to the set's member
ID block** (36 inside the min/max member range; 24 at `max+1`; 40 two-to-eight above the maximum;
8 two-to-eight below the minimum; 3 at `min-1`). The remaining 20 point elsewhere, including 1008 (Arms Warrior's bleed bonus), which sits outside that
set's member block. That pattern is consistent with a hidden perk/spell row reserved next to each set block,
not a player-visible catalog entry. Treat `perkid` as the server's effect handle, not as a Loom perk ID.

Threshold semantics:

- A set can have **more than one bonus at the same threshold**. 13 sets do: Elemental Conflux, Balance
  Druid, Feral Druid, Arms Warrior, Fury Warrior, Subtlety Rogue, Frost Death Knight, Undead Army,
  Overhealed, Revitalization, Oathbreaker, Shadowflame, Arcane Surge.
- `Arms Warrior` has two 4-piece bonuses; `Fury Warrior` has three 4-piece bonuses; `Oathbreaker` has two
  bonuses at 1, two at 2, two at 4, plus one at 3 and one at 5.
- Thresholds are cumulative by convention: the 2-piece bonus remains when the 4-piece is reached. The
  dump does not encode an "exclusive" flag, but multiple bonuses at one threshold prove that bonuses at
  a threshold are parallel effects, not alternatives.
- 109/131 bonuses carry at least one non-zero `amounts` value. 22 are pure zero-parameter entries
  (likely grants/placeholders); 8 have an empty `desc`; 7 are both zero-parameter and empty. 34 entries
  have no `$n` placeholder at all, 69 use only `$0`, 23 use `$0`+`$1`, 2 use `$0`..`$2`, 2 use
  `$0`..`$3`, and 1 uses only `$2`.
- `amounts` uses mixed units: integer percent (`$0d`), multiplier (`$0f1x`, `$1F1x`), seconds
  (`$0D`), and raw counts. The suffix is part of the format code, not a separate field.

### Exemplar sets (exact values)

**Fire Mage** — 8 members; thresholds 2, 4.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 2 | Increase duration of Ignite by `$0d` second`$0s`. | `[6,0,0,0,0]` | 1121 |
| 4 | Increase fire damage by `$0d%`. You take `$1d%` less damage from Ignited enemies. | `[125,30,0,0,0]` | 1122 |

**Arms Warrior** — 8 members; thresholds 2, 4, 4.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 2 | Reduces damage taken from a bleeding enemy by `$0d%`. | `[20,0,0,0,0]` | 1466 |
| 4 | Increases bleeding damage by `$0d%`. | `[100,0,0,0,0]` | 1008 |
| 4 | Reduces cooldowns of Execute, Bladestorm, Mortal Strike and Overpower by `$0f1x` of your melee haste. | `[1,0,0,0,0]` | 1467 |

**Protection Warrior** — 8 members; thresholds 2, 3, 4.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 2 | Each stack of Sunder Armor reduces enemy's damage done by `$0d%`. | `[3,0,0,0,0]` | 303 |
| 3 | Regular melee hits have `$0d%` chance to apply a stack of Sunder Armor if enemy has less than maximum stacks. | `[50,0,0,0,0]` | 997 |
| 4 | Each stack of Sunder Armor increases enemy's damage taken by `$0d%`. Sunder Armor can stack up to `$1D` times. | `[3,10,0,0,0]` | 304 |

**Balance Druid** — 8 members; thresholds 2, 2, 3, 4.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 2 | Eclipse automatically triggers in combat. | `[0,0,0,0,0]` | 1150 |
| 2 | You can dodge while casting. | `[100,0,0,0,0]` | 1278 |
| 3 | Increase Nature and Arcane damage by `$0d%`. | `[45,0,0,0,0]` | 1275 |
| 4 | Increase duration of Eclipse by `$0d` second`$0s`. | `[5,0,0,0,0]` | 1151 |

**Restoration Druid** — 8 members; thresholds 1, 2, 4, 5.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 1 | *(empty description)* | `[0,0,0,0,0]` | 1271 |
| 2 | While in combat summon a sporeling friend to help you plant seeds. | `[1,0,0,0,0]` | 1266 |
| 4 | Whenever you receive overhealing from your own healing over time effects `$0d%` of that also applies to all your plants. | `[100,0,0,0,0]` | 1267 |
| 5 | Whenever a druid healing over time spell ticks on yourself it also spreads to nearby plants. Your plants deal `$0d%` more damage. | `[30,0,0,0,0]` | 1508 |

**Oathbreaker** — 8 members; thresholds 1, 1, 2, 2, 3, 4, 4, 5.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 1 | Learn new abilities for each active perk from this set. Damage of these abilities scales with spell power. | `[0,0,0,0,0]` | 1227 |
| 1 | *(empty description)* | `[50,0,0,0,0]` | 1230 |
| 2 | Enter Shadowform if you haven't cast a holy spell or performed a melee attack in the last `$0D` second`$0s`. | `[10,0,0,0,0]` | 1228 |
| 2 | *(empty description)* | `[0,0,0,0,0]` | 1231 |
| 3 | *(empty description)* | `[0,0,0,0,0]` | 1232 |
| 4 | Increases shadow damage by `$0d%`. | `[50,0,0,0,0]` | 1229 |
| 4 | *(empty description)* | `[0,0,0,0,0]` | 1233 |
| 5 | *(empty description)* | `[0,0,0,0,0]` | 1234 |

**Overhealed** — 3 members; thresholds 2, 3, 3.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 2 | These perks count overhealing as if it was `$0f1x`. | `[1.3,0,0,0,0]` | 863 |
| 3 | Reduces self healing done by `$0d%`. | `[50,0,0,0,0]` | 866 |
| 3 | These perks count overhealing as if it was `$0f1x`. | `[3,0,0,0,0]` | 867 |

**Arcane Surge** — 8 members; thresholds 1, 2, 2, 4.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 1 | Spending `$0H` mana on damaging arcane mage spells grants a stack of Arcane Potency. | `[5,0,0,0,0]` | 1587 |
| 2 | Casting a damaging arcane mage spell grants a stack of Arcane Surge. Each stack increases the cost of all damaging arcane mage spells by `$0d%`. | `[50,0,0,0,0]` | 1588 |
| 2 | Casting Evocation clears all Arcane Surge stacks. Evocation no longer has a cooldown. | `[100,0,0,0,0]` | 1589 |
| 4 | Each stack of Arcane Surge increases your arcane damage done by `$0d%`. | `[3,0,0,0,0]` | 1591 |

**Reaper of Souls** — 8 members; thresholds 1, 2, 4.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 1 | *(empty description)* | `[0,0,0,0,0]` | 1457 |
| 2 | Drain Soul ticks reduce the remaining cooldown of an ability from this perk set by `$0d` second`$0s`, but Drain Soul can no longer benefit from haste. | `[1,0,0,0,0]` | 1443 |
| 4 | Increases damage of abilities from this perk set equal to `$0f1x` of your casting speed. | `[1,0,0,0,0]` | 1444 |

**Wandslinger** — 3 members; thresholds 1, 2, 3.

| Tier | Description | `amounts` | `perkid` |
|---:|---|---|---|
| 1 | Your wand attacks are replaced by a random spell or ability instead. Wand attack speed is set to `$0D` second`$0s`. | `[3,0,0,0,0]` | 1084 |
| 2 | Wand attack speed is set to `$0D` second`$0s`. | `[2,0,0,0,0]` | 1085 |
| 3 | Wand attack speed is set to `$0D` second`$0s`. Wand perks also increase your damage resistance by `$1F1x` their amount. | `[1,0.2,0,0,0]` | 1086 |

These ten cover 2/4, duplicate thresholds, 1/2/3, 1/2/4/5, empty descriptions, zero-parameter grants and
mixed integer/float units. The set descriptions above are copied from the dump, including placeholders.

---

## 3. Task and unlock anatomy

720 tasks, IDs 1–743 with **23 missing IDs**: 41, 59, 67, 68, 69, 77, 78, 356, 357, 367, 369, 370, 380,
382, 383, 405, 416, 429, 441, 481, 598, 625, 626. Do not assume a contiguous task block.

| Property | Count |
|---|---:|
| Header `0` (unlabeled flat list) | 450 |
| Grouped under a defined header | 270 |
| Defined headers never used | 5: 12, 13, 32, 33, 36 |
| Empty task text | 10 |
| Text exactly `#<id>` (back-reference placeholder) | 39 |
| Text `<NOT_IMPL>` | 6 (140, 200, 201, 202, 304, 306) |
| Tasks whose ID is a perk `unlock` | 422 |
| Tasks not referenced by any `unlock` | 298 |

Of the 298 unreferenced tasks, 270 are the grouped activity tasks (headers 1–51) and 28 are header-0
tasks with no `unlock`; that 28 includes the six `<NOT_IMPL>` placeholders and standalone kill tasks
such as 138 (`Deal a killing blow with Death Coil 5 times`) and 253 (`Use Black Arrow on a level 77+ full
health enemy...`). Their role is not declared in the dump; they may be prerequisites or display-only
objectives, but the JSON carries no link field proving that.

### Flags

| `flags` | Tasks | Correlation in the dump |
|---:|---:|---|
| 0 | 626 | Mixed; all 415 plain gate tasks are here |
| 16 (`0x10`) | 62 | 57 dungeon/raid meta tasks, 5 header-0 gate tasks |
| 1024 (`0x400`) | 24 | All 24 heroic Icecrown/Ruby Sanctum boss tasks |
| 32 (`0x20`) | 6 | Raid-variety tasks (header 6) plus one header-0/one Misc |
| 256 (`0x100`) | 1 | Exploration achievement (header 1) |
| 4096 (`0x1000`) | 1 | `Complete Icecrown Citadel 25-man heroic dungeon challenge with a class.` |

The dump does **not** document these bits. Treat them as category/visibility hints only; do not infer
account scope from them.

### `req0`..`req3`

There is no universal meaning. The four fields are positional parameters interpreted by the task's
header/type:

| Task | Header | `req0..req3` | Text | Reading |
|---:|---:|---|---|---|
| 101 | 0 | `10,0,0,0` | Freeze 10 enemies at once with Shattered Barrier. | `req0` = count |
| 102 | 0 | `1,50,0,0` | Defeat a boss 1 time while not falling below 50% resource. | `req0` = count; `req1` = resource threshold |
| 103 | 0 | `2,0,0,0` | Block an attack 2 times in a row. | `req0` = count |
| 104 | 0 | `15,0,0,0` | Hit an enemy with melee attacks 15 times in a row. | `req0` = count |
| 2 | 2 (Race) | `1,1,240,0` | Run from Mirage Raceway to Thalanaar in under 240 seconds. | `req0` = run count; `req1` = route handle; `req2` = time limit |
| 324 | 30 (Naxx 10) | `1,673,674,0` | Defeat Anub'Rekhan in Naxxramas on 10-man. | `req1`/`req2` = boss/encounter handles |
| 403 | 44 (ICC 10N) | `1,845,857,0` | Defeat Lord Marrowgar in ICC 10-man normal. | `req1`/`req2` = boss/encounter handles |
| 614 | 0 | `1,0,0,0` | Complete ICC 25-man heroic dungeon challenge with a class. | `req0` = completion count |
| 743 | 0 | `1,0,0,0` | Jump or fall while a running speed buff expires on you and you're moving. | generic "do it once" |

The 422 gate tasks are all header 0, one perk each, and all sit in 101–743. Their `req0` distribution is
dominated by simple counts: 76 tasks use `(1,0,0,0)`, 20 use `(5,0,0,0)`, 20 use `(3,0,0,0)`, 14 use
`(1,77,0,0)`, 13 use `(10,0,0,0)`, 11 use `(2,0,0,0)`, 10 use `(50,0,0,0)`, and 9 use `(5,5,0,0)`. The
remaining 249 use other combinations.

The text is **baked**, not templated: 720/720 tasks contain no `$n` placeholder. Example texts in this section strip chat colour codes and may
shorten trailing sentences; the exact strings are in the dump. The visible number is
already colored inside chat escape sequences, e.g. `|cffff808010|cffffffff`, and 39 tasks replace the whole text
with `#<id>`. A data consumer must either use the rendered text as-is or resolve the `#<id>` chain and
extract the number from the escape sequence; the JSON does not expose a clean `(description, count)` pair.

### Gating examples

| Task | Gates perk | Flags | `req0..req3` | Text |
|---:|---|---:|---|---|
| 101 | 405 Improved Ice Barrier | 16 | `10,0,0,0` | Freeze 10 enemies at once with Shattered Barrier. |
| 102 | 1 Excess | 16 | `1,50,0,0` | Defeat a boss 1 time while not falling below 50% resource. |
| 103 | 2 Aegis | 0 | `2,0,0,0` | Block an attack 2 times in a row. |
| 104 | 3 Double Strike | 16 | `15,0,0,0` | Hit an enemy with melee attacks 15 times in a row without missing or having the enemy avoid it. |
| 614 | 1172 Automatic Buffs | 4096 | `1,0,0,0` | Complete Icecrown Citadel 25-man heroic dungeon challenge with a class. |
| 742 | 1711 Surge of Light | 0 | `1,0,0,0` | Deal a killing blow to a level 2+ enemy with Smite that is affected by Surge of Light talent. |
| 743 | 1720 Momentum | 0 | `1,0,0,0` | Jump or fall while a running speed buff expires on you and you're moving. |
| 12 | *(none)* | 16 | `10,0,0,0` | Defeat 10 different heroic dungeon bosses. |
| 2 | *(none)* | 0 | `1,1,240,0` | Run from Mirage Raceway to Thalanaar in under 240 seconds without teleporting or using wind rider. |

### Per-character or account-wide?

The capture is **per character**: `character` has `classId`, `classMask`, `classCount`, `classes`,
`activeCount`, `limits`, and `perks[]` with this character's `rank`, `active`, `optionMask`, `ability`,
and task `progress`/`max`. There is no account identifier and no second character to compare. The task
records themselves carry no scope field. Therefore: **per-character in this dump; account scope is not
established by the data.** Synastria's own addon README describes account-wide behaviour for the loot
filter, bank, and attunement scan, not for perk tasks. Do not assume perk tasks are account-wide.

---

## 4. Loom fit

### Current Loom model

| Item | Current |
|---|---|
| Catalog entries | 63 |
| Shared definitions | 60: 15 Offensive, 15 Defensive, 15 Support, 15 Utility |
| Extra entries | Bound Heart 2001 (purchasable), First Calling 4001 / Deep Practice 4002 (unpurchasable ClassFocused placeholders) |
| Set schema | none |
| Set bonus runtime | none |
| Live effects | 3: Bound Heart, Field Scholar, Carrion Dividend |
| Rank model | Shared: 20 ranks, `100 + 100 * currentRank`, automatic capstone at 20; Bound Heart and the two placeholders: 5 ranks |
| Class perks | none; the 32-class x 15-perk target is not implemented |
| Receipts | one wallet debit per rank; `purpose` identifies the perk |

### 2/4 versus 3/5

| Aspect | Synastria 2/4 | Loom 3/5 + 5/5 |
|---|---|---|
| Set size it fits | 8 members (two 4-piece halves) | 5 members (majority + full) |
| Coverage beyond 4 pieces | Members 5–8 sit outside the 4-piece cap | All five members contribute to 5/5 |
| Threshold count | 2–4 typical | 2 |
| Multiple bonuses per threshold | 13 sets use it | Not needed in v1; keep the schema able to express it |
| Player readability | "wear 2, wear 4" | "own 3, own 5" |
| Fit to Loom's 15-per-class plan | Weak: 8-member sets don't match 3x5 | Strong: each five-perk set is exactly one 5/5 |

**Recommendation: adopt 3/5 + 5/5 only.** Do not use 2/4. Loom's class sets are exactly five perks; a
2/4 model would leave the fifth perk outside the bonus structure and force either a 4-member set or a
dead perk. If Loom later adds 10-perk category sets, extend to 3/5/10, not 2/4.

### Proposed schema

```cpp
enum class PerkEffect : uint8 { Health, Damage, Healing, Mitigation, Count };

struct PerkSetBonus
{
    uint8 required;          // 3 or 5
    PerkEffect effect;       // Health, Damage, Healing, Mitigation
    uint16 basisPoints;      // 150 = 1.50%
};

struct PerkSetDefinition
{
    uint16 id;
    std::string_view name;
    PerkCategory category;
    std::array<uint16, 5> members;          // catalog perk IDs, all five required
    std::array<PerkSetBonus, 4> bonuses;    // ordered; cumulative at 3 and 5
};
```

Fields and invariants:

- `members` is five unique, purchasable entries in one category. No perk belongs to two sets. Class
  sets use `PerkCategory::ClassFocused`; shared sets keep Offensive, Defensive, Support, or Utility.
- Class-bounded sets need a `uint8 classId` on `PerkDefinition` (0 = shared) or an explicit class mask.
  Add it as a defaulted trailing field (`uint8 classId = 0;`) so the 60 shared initializers stay unchanged;
  `SendCatalog` filters by `player->getClass()` and `HandleUpgrade` rejects a mismatched class. The set
  inherits its class from its members; shared sets use 0. Without this field, all 32 classes would see every
  class set.
- `bonuses` uses `required` 3 or 5; entries at 5 are cumulative with entries at 3, matching Synastria's
  convention. A maximum of four entries allows two effects at each tier without copying Synastria's
  eight-entry `Oathbreaker` shape.
- `basisPoints` is additive, not multiplicative. Define `PerkEffect` in `mod-loom` and match
  `mod-loom-paragon`'s four effect meanings and scaling so the two systems cannot disagree on what "1%"
  means. Do **not** include `LoomParagonGraph.h`: `mod-loom-paragon` depends on `mod-loom`, so the dependency
  cannot run the other way.
- The schema is static and constexpr; validate it with a `static_assert` loop rather than a runtime query.

### Persistence and receipts

- **No new table.** `ReadRanks` already returns `std::unordered_map<uint16, uint8>` for every purchased
  perk purpose. A set tier is a pure function of that map.
- Compute `SetTier(ranks, set)` on login and after every purchase: count members with `rank > 0`; return
  0, 3, or 5. Cache the aggregate `std::array<unsigned, static_cast<std::size_t>(PerkEffect::Count)>`
  beside `boundHeartRanks` and erase it on logout.
- **No set receipt.** The set bonus is never bought, granted, or refunded separately. One wallet debit
  per perk rank remains the only transaction. This preserves Loom's one-debit-per-grant invariant and
  avoids a second grant/revoke path if a rank is ever refunded.
- Do **not** copy Synastria's hidden `perkid` grant. That model would require granting and revoking a
  spell/aura whenever the tier changes, which is exactly the second receipt Loom does not need.
- If a set bonus must be a spell later, gate it behind a separate, explicit design; do not silently
  extend the debit ledger.

### Validation

`static_assert` on the catalog:

1. Set IDs unique; names non-empty; category is one of the five Loom categories.
2. All five members exist, are unique, are purchasable, and share the set's category and `classId`
   (nonzero for class sets, 0 for shared sets).
3. No member appears in two sets.
4. `bonuses` are ordered by `required`; only 3 and 5 are allowed; `effect < PerkEffect::Count`;
   `basisPoints > 0`.
5. Each set has at least one bonus at 3 and one at 5.
6. A unit test compares the set count and member count against the catalog, mirroring
   `LoomPerkCatalogTest`'s unique-ID/purpose checks.

### UI and protocol

- Reuse `2953` (catalog). Add `setId`, `setTier`, and `setMemberIndex` columns to the node row, or send a
  second newline-delimited set block after the perk rows; bump the catalog payload version. Either way the
  client can group the five perks and render `3/5` / `5/5` without a new opcode.
- The client must not compute the tier from raw ranks; it renders the server's `setTier`. That keeps the
  authority rule intact if the threshold ever changes.
- No new opcode is needed. A new opcode would repeat the existing catalog payload and create another
  version to keep in sync.

---

## 5. Concrete proposals

### 5a. One complete five-perk set for Warrior, Mage, and Druid

All values are per rank at `maxRank = 20`, `firstRankCost = 100`, `rankCostStep = 100` (21,000 Loom XP per
perk; 105,000 per set). Set bonuses are flat and cumulative. IDs use
`6000 + (classId - 1) * 15 + (setIndex - 1) * 5 + perkIndex` for perks and
`7000 + classId * 10 + setIndex` for the set, reserving 15 class perks per class.

**Warrior — Iron Vanguard** (classId 1, set 7011, perks 6001–6005)

| Perk | Effect per rank | At rank 20 |
|---|---|---:|
| Shieldwall Discipline | 25 bp maximum health | +5.00% |
| Vanguard's Grit | 10 bp damage reduction from NPCs | +2.00% |
| Line Holder | 25 bp maximum health | +5.00% |
| Counterpress | 10 bp damage to NPCs | +2.00% |
| Unbroken Formation | 10 bp damage reduction from NPCs | +2.00% |

- 3/5: **+1.50% maximum health** (150 bp).
- 5/5: **+2.50% damage reduction from NPCs** (250 bp).
- Fully ranked totals: **+11.50% maximum health, +6.50% mitigation, +2.00% damage**.

**Mage — Arcane Vortex** (classId 8, set 7081, perks 6106–6110)

| Perk | Effect per rank | At rank 20 |
|---|---|---:|
| Mana Thread | 15 bp damage to NPCs | +3.00% |
| Prismatic Focus | 15 bp damage to NPCs | +3.00% |
| Ley Conduit | 15 bp damage to NPCs | +3.00% |
| Arcane Recursion | 10 bp damage to NPCs | +2.00% |
| Vortex Mastery | 15 bp damage to NPCs | +3.00% |

- 3/5: **+1.50% damage to NPCs** (150 bp).
- 5/5: **+2.50% damage to NPCs** (250 bp).
- Fully ranked total: **+18.00% damage to NPCs**.

**Druid — Ironbark** (classId 11, set 7111, perks 6151–6155)

| Perk | Effect per rank | At rank 20 |
|---|---|---:|
| Bark Skin | 20 bp maximum health | +4.00% |
| Deep Roots | 10 bp damage reduction from NPCs | +2.00% |
| Dreamtender | 15 bp spell healing | +3.00% |
| Wild Growth | 15 bp spell healing | +3.00% |
| Grove Ward | 15 bp maximum health | +3.00% |

- 3/5: **+1.50% spell healing** (150 bp).
- 5/5: **+2.50% maximum health** (250 bp).
- Fully ranked totals: **+9.50% maximum health, +7.50% healing, +2.00% mitigation**.

The health channel is already wired in `LoomPerkPlayer::OnPlayerAfterUpdateMaxHealth`; the damage,
mitigation, and healing channels need a `UnitScript` equivalent to `LoomParagonCombat` (the Paragon module
already proves the `AdjustDamage`/`OnBeforeHealAbsorb` pattern). This is implementable today without new
data or a new opcode.

### 5b. Reusable bonus templates

All values are basis points and additive. "5/5 total" includes the 3/5 bonus.

| Template | 3/5 | 5/5 | 5/5 total | Archetype |
|---|---:|---:|---:|---|
| A | +150 health | +250 health | +400 health | Tank / bruiser |
| B | +150 damage | +250 damage | +400 damage | Pure damage |
| C | +150 healing | +250 healing | +400 healing | Healer |
| D | +150 mitigation | +250 mitigation | +400 mitigation | Warden |
| E | +100 health | +200 damage | +100 health, +200 damage | Battlemage |
| F | +100 healing | +200 health | +200 health, +100 healing | Support |
| G | +100 damage | +200 mitigation | +100 damage, +200 mitigation | Skirmisher |
| H | +100 mitigation | +200 healing | +100 mitigation, +200 healing | Sustain |

Template A is the smallest shippable runtime change because it needs only the existing max-health hook.
Templates B–D need the combat/heal hooks; E–H need two channels each.

Synastria pattern → Loom archetype:

| Synastria pattern | Loom archetype | Reusable as |
|---|---|---|
| 2-piece defensive stat, 4-piece offensive stat (Protection Warrior) | Defense with pressure | 3/5 mitigation, 5/5 damage |
| 2-piece resource/rotation, 4-piece damage (Fire Mage, Arcane Surge) | Offense | 3/5 damage, 5/5 damage |
| 2-piece heal, 4-piece healing amplification (Restoration Druid) | Support | 3/5 healing, 5/5 healing |
| Defensive/heal hybrid (Revitalization) | Sustain | 3/5 mitigation, 5/5 healing |
| 1-piece grant, 2-piece stat, 4-piece damage (Oathbreaker) | Hybrid | 3/5 health, 5/5 damage |
| 1/2/3 thresholds on a 3-member set (Overhealed) | Small thematic set | 3/5 only; avoid 1/2 |

### 5c. Gating patterns

Adopt:

1. **One gate task per perk.** 422/459 perks have exactly one `unlock`; 422 unique tasks, one perk each.
   Loom should keep one explicit unlock key per perk, not a four-field criteria blob.
2. **Gate the members, derive the set bonus.** All 314 set members are task-gated; no set bonus has its
   own gate. Loom gets the same property for free because the tier is a pure function of member ranks.
3. **One integer threshold per simple task.** 76 gate tasks use `(1,0,0,0)`, and most of the next largest
   groups use a single count in `req0`. Loom should store a typed `{kind, count}` criterion, not `req0..req3`.
4. **Group by activity.** Synastria's 270 grouped tasks are organized by dungeon, raid, profession, fishing, and exploration categories. Loom can group its class sets by the same content buckets
   without copying 51 headers.
5. **Progressive thresholds.** The 10/15/20 heroic-boss tasks show a clean ramp. Loom can reuse the idea
   for 3/5/10-member category sets later.

Avoid:

1. **Four positional `req` fields with header-dependent meaning.** `req1` is a resource threshold in one
   task, an encounter ID in another, and a time limit in another. Use named criteria.
2. **`#<id>` back-references and empty text.** 39 tasks use `#<id>`; 10 have empty text. Loom should store
   the full rendered text and the criterion together.
3. **298 unreferenced tasks.** 41% of Synastria's tasks are not linked to any perk. Do not create tasks
   without an explicit consumer.
4. **Unordered duplicate thresholds or empty bonuses.** 13 sets put multiple bonuses at one threshold
   without an order field; 22 bonuses have no numeric parameter, 8 have no description, 7 are both.
   Declare order explicitly and reject empty bonuses at compile time.
5. **Unknown flag bits.** `0x10`, `0x20`, `0x100`, `0x400`, `0x1000` have no documented semantics in the
   dump. Define named Loom flags with tests instead of copying raw bits.

---

## 6. Implementation order

| Step | Work | Smallest test |
|---:|---|---|
| 1 | Add `PerkSetBonus` / `PerkSetDefinition` and the `static_assert` validation to `LoomPerkCatalog.h` | Catalog compiles; set IDs, member uniqueness, thresholds pass |
| 2 | Add one five-perk set (Warrior Iron Vanguard) in a new `LoomClassPerkDefinitions.inc`; extend the catalog array and tests | 5 new perks, 1 set, all IDs/purposes unique; scope the existing 15/15/15/0/15 capstone test to `classId == 0` |
| 3 | Aggregate the 3/5 health bonus into `LoomPerkPlayer::OnPlayerAfterUpdateMaxHealth`; cache the tier beside `boundHeartRanks` | Test: 2/3/5 members owned -> tier 0/3/5; health rises only at 3 |
| 4 | Add damage/mitigation/healing aggregation with a `UnitScript` copied from `LoomParagonCombat` | Test: 5/5 totals for the Mage and Druid sets |
| 5 | Send `setId`/`setTier` in the 2953 row or a set block; group the five perks in `LoomPerks.lua` | Manual client check; no new opcode |

Smallest shippable first step: **step 1 plus the Warrior set's 3/5 health bonus**. It needs no DB
migration, no new receipt, no new opcode, and no combat hook; it proves the schema, the tier function and
the effect aggregation on the one channel Loom already owns.

Do not start with the full 32-class catalog. Synastria's 294 class perks and 40 class sets are a content
library, not a schema; copying them before the runtime exists would produce 294 unpurchasable
descriptions, which is exactly the state Loom's current 60 shared entries are in.

---

## Highest-value findings

1. Synastria's 44 sets are 40 class sets (4 per class) plus 4 thematic sets; 314 unique members, zero
   overlap, every class perk in a set and task-gated.
2. 2/4 is shaped by Synastria's 8-member sets; Loom's 5-perk class sets should use 3/5 + 5/5, with bonuses
   cumulative and at most two effects per tier.
3. Set bonuses are parameterized hidden effects (`perkid`), not visible perks; Loom should implement them
   as derived passive aggregates, never as a second grant or receipt.
4. The task layer is 422 one-perk gates in a flat header-0 block, plus 298 mostly unreferenced activity
   tasks; copy the one-perk gate, not the four positional `req` fields or the `#<id>` placeholders.
5. The smallest shippable Loom change is schema + one Warrior set + the 3/5 health bonus; it requires no
   migration, no new opcode, and no combat hook.
