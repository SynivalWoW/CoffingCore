# CoffingQuest Crafting Suite (WS5) — DBC pass documentation

This file documents the **binary DBC rows** the crafting suite needs but that
are NOT applied by SQL (the `spell_dbc` world table is a server-only mirror; the
client-facing `SkillLineAbility.dbc` and `SpellItemEnchantment.dbc` live in the
MPQ/patch and must be edited with the Python DBC toolkit, then shipped to both
server `dbc/` and the client).

Nothing here is required for the **server mechanisms** (disenchant/mill/prospect
all, craft-doubler, quality tiers) to compile and run — those work purely from
C++ + the `spell_dbc`/`item_template` SQL. These DBC rows are needed only so the
custom **recipes** (item ids 7104xx tomes, spell ids 6102xx/6104xx) appear in the
profession spellbook, grant skill-ups, and so the affix **enchant** ids resolve.

---

## 1. SkillLineAbility.dbc rows (recipe → profession book link)

`SkillLineAbility.dbc` columns (3.3.5a, from `DBCStructure.h:1597`):

| Col | Field | Meaning |
|----:|-------|---------|
| 0 | `ID` | unique row id (pick 6100000+ to avoid collisions) |
| 1 | `SkillLine` | SkillLine.dbc id of the profession |
| 2 | `Spell` | the recipe/craft spell id |
| 3 | `RaceMask` | 0 = all races |
| 4 | `ClassMask` | 0 = all classes |
| 7 | `MinSkillLineRank` | skill required to use the recipe |
| 8 | `SupercededBySpell` | 0 |
| 9 | `AcquireMethod` | 0 = learned/trained (NOT auto-granted) |
| 10 | `TrivialSkillLineRankHigh` | grey threshold (no skill-up at/above) |
| 11 | `TrivialSkillLineRankLow` | orange threshold (guaranteed skill-up below) |

> SkillLine ids: Blacksmithing **164**, Leatherworking **165**, Alchemy **171**,
> Tailoring **197**, Engineering **202**, Enchanting **333**, Jewelcrafting
> **755**, Inscription **773**.

### 1a. Sample-recipe craft spells (one per profession) — spells 610200–610207

| Suggested ID | SkillLine | Spell  | MinRank | TrivialHigh | TrivialLow | Profession |
|------|-----------|--------|--------:|------------:|-----------:|------------|
| 6100001 | 164 | 610200 | 1 | 80  | 1  | Blacksmithing |
| 6100002 | 165 | 610201 | 1 | 80  | 1  | Leatherworking |
| 6100003 | 171 | 610202 | 1 | 80  | 1  | Alchemy |
| 6100004 | 197 | 610203 | 1 | 80  | 1  | Tailoring |
| 6100005 | 202 | 610204 | 1 | 80  | 1  | Engineering |
| 6100006 | 333 | 610205 | 1 | 80  | 1  | Enchanting |
| 6100007 | 755 | 610206 | 1 | 80  | 1  | Jewelcrafting |
| 6100008 | 773 | 610207 | 1 | 80  | 1  | Inscription |

### 1b. Quality-tier consumable CREATE recipes — spells 610400–610405

| Suggested ID | SkillLine | Spell  | MinRank | TrivialHigh | TrivialLow | Produces |
|------|-----------|--------|--------:|------------:|-----------:|----------|
| 6100010 | 164 | 610400 | 1 | 100 | 1 | 710600 Lesser solvent |
| 6100011 | 171 | 610401 | 1 | 150 | 1 | 710601 Greater solvent |
| 6100012 | 164 | 610402 | 1 | 100 | 1 | 710602 BS tempering |
| 6100013 | 171 | 610403 | 1 | 150 | 1 | 710603 Alch reagent |
| 6100014 | 202 | 610404 | 1 | 100 | 1 | 710604 Eng kit |
| 6100015 | 755 | 610405 | 1 | 150 | 1 | 710605 JC polish |

### 1c. Affix-sigil CREATE recipes — spells 610410–610417

| Suggested ID | SkillLine | Spell  | MinRank | TrivialHigh | TrivialLow | Produces |
|------|-----------|--------|--------:|------------:|-----------:|----------|
| 6100020 | 333 | 610410 | 1 | 120 | 1 | 710700 Sigil of Strength |
| 6100021 | 333 | 610411 | 1 | 120 | 1 | 710701 Sigil of Agility |
| 6100022 | 333 | 610412 | 1 | 120 | 1 | 710702 Sigil of Intellect |
| 6100023 | 333 | 610413 | 1 | 120 | 1 | 710703 Sigil of Spirit |
| 6100024 | 773 | 610414 | 1 | 120 | 1 | 710704 Sigil of Stamina |
| 6100025 | 773 | 610415 | 1 | 120 | 1 | 710705 Sigil of Attack Power |
| 6100026 | 773 | 610416 | 1 | 120 | 1 | 710706 Sigil of Critical Strike |
| 6100027 | 773 | 610417 | 1 | 120 | 1 | 710707 Sigil of Haste |

> The tomes (`item_template` 7103xx / 7104xx, `spellid_2` = the spell above,
> `spelltrigger_2 = 6`) already teach these spells when used. The
> SkillLineAbility row is what makes the learned spell show in the trade window
> and grant skill-ups; without it the player still LEARNS the spell (the item
> teaches it) but it won't appear in the profession UI.

---

## 2. SpellItemEnchantment.dbc rows (affix-sigil enchant ids 7001–7008)

The affix sigils (`item_template` 710700–710707) cast real
`SPELL_EFFECT_ENCHANT_ITEM` spells (610700–610707) whose `EffectMiscValue_1`
points at a `SpellItemEnchantment.dbc` id. Those ids (7001–7008) must exist in
the client + server `SpellItemEnchantment.dbc`. Suggested rows (permanent stat
enchants applied to slot `PERM_ENCHANTMENT_SLOT`):

`SpellItemEnchantment.dbc` relevant columns: `ID`, `Type_1` (5 =
`ITEM_ENCHANTMENT_TYPE_STAT`), `Amount_1` (stat amount), `Spell_1`/`EffectArg`
(stat id for type 5 → uses `ITEM_MOD_*`), `Name_Lang_enUS`, `ItemVisual` (0).

> For `Type = 5` (resistance/stat) the stat is encoded in the enchant's
> `EffectArg_1` as an `ITEM_MOD_*` value, and `Amount_1` is the magnitude.

| Enchant ID | ITEM_MOD (stat) | Amount | Name |
|-----------:|------------------|-------:|------|
| 7001 | 4  (STRENGTH)       | 20 | Loom Strength |
| 7002 | 3  (AGILITY)        | 20 | Loom Agility |
| 7003 | 5  (INTELLECT)      | 20 | Loom Intellect |
| 7004 | 6  (SPIRIT)         | 20 | Loom Spirit |
| 7005 | 7  (STAMINA)        | 20 | Loom Stamina |
| 7006 | 38 (ATTACK_POWER)   | 40 | Loom Attack Power |
| 7007 | 32 (CRIT_RATING)    | 20 | Loom Critical Strike |
| 7008 | 36 (HASTE_RATING)   | 20 | Loom Haste |

These mirror the affix stat themes already used by mod-loom-loot's
`loom_loot_affix_prefix` / `loom_loot_affix_suffix` `statType` column (3=Agi,
4=Str, 5=Int, 6=Spi, 7=Sta, 38=AP), so the craftable enchants are a 1:1
"affix → enchant" conversion of those pools. Tune `Amount` per server balance.

---

## 3. Python DBC toolkit hand-off

Use the existing Retroport / DBC toolkit (see MEMORY.md "Retroport Toolkit" and
"CoffingQuest ARAC via DBC") to:

1. Append the **§1** rows to `SkillLineAbility.dbc` (server `dbc/` + client MPQ).
2. Append the **§2** rows to `SpellItemEnchantment.dbc` (server + client).
3. Repack and deploy to both the server `data/dbc` and the client patch MPQ.

No `spell_dbc`/`item_template` changes are needed beyond the SQL already shipped
in `data/sql/db-world/` — those are loaded straight from the world DB.

---

## 4. Affix-sigil alternative (NO DBC dependency)

If editing `SpellItemEnchantment.dbc` is undesirable, the affix sigils can
instead be re-pointed at the **item-upgrade stat layer** (the same mechanism the
quality tiers use) by changing each sigil's `ScriptName` to a small item-script
that calls a new `ItemUpgrade::ApplyAffixStat(player, target, ITEM_MOD, amount)`
(a flat-stat sibling of `ApplyQualityTier`). That keeps everything in the world
DB + C++ with zero binary DBC work. The current build ships the ENCHANT_ITEM
route (more "native" tooltips) and documents the DBC rows here; switching to the
stat-layer route is a follow-up toggle, not a blocker.
