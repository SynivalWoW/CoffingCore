# CoffingQuest Crafting Suite (WS5) — install & overview

A server-side crafting overhaul split across **mod-loom-loot** (standalone),
**mod-item-upgrade** (quality tiers + consumable item-scripts), and a new client
addon **CoffingQuest_Professions**. No mod-loom CORE file was touched.

## What it adds

1. **Inventory-action buttons** — Disenchant-all / Mill-all / Prospect-all.
   - Disenchant: every Uncommon+ bag item with a DisenchantID is disenchanted
     (rolls `disenchant_loot_template`). If you have Enchanting (333) and the
     item is within up-skill range → **+1 Enchanting**; if your skill already
     **exceeds** the requirement → **2x mats + 20% sell value in gold**.
   - Mill (Inscription 773) / Prospect (Jewelcrafting 755): stacks ≥ 5 of a
     `ITEM_FLAG_IS_MILLABLE` / `ITEM_FLAG_IS_PROSPECTABLE` good, same
     skill-up-or-bonus rule via the gather skill.
   - Driven by the addon (self-whisper addon-message, prefix `CQPROF1`) **or**
     the gossip NPC **Loomwright Tessa** (creature 710900).
2. **Craft-Doubler tome** (item 710001 → passive spell 610001): while learned,
   every craft yields **double output** and has a **25% chance to refund all
   reagents**. All professions.
3. **Quality-tier consumables** (+25% / +50%): used on an equipped item, they
   raise **all its stats, its weapon damage, and (as a delay cut) its attack
   speed** by the tier %, via mod-item-upgrade's `CalculateModPct` path.
4. **Affix → craftable enchants**: per-profession "Loom Sigil" items that etch a
   stat affix (Str/Agi/Int/Spi/Sta/AP/Crit/Haste) onto gear — a 1:1 conversion
   of mod-loom-loot's `loom_loot_affix_*` stat pools.
5. **Custom recipes for all 8 professions** — sample CREATE_ITEM craftables +
   teaching tomes, with reagents.

## ID ranges chosen (collision-checked against the live world DB)

| Range | Use |
|-------|-----|
| spell `610000–610999` | recipes, learn/markers, quality + enchant cast spells |
| item  `710000–710999` | tomes, products, consumables, sigils, gossip NPC 710900 |
| acore_string `51100–51199` | reserved (unused so far) |
| `mod_item_upgrade_stats` 9000–9099 | reserved (quality uses the float layer, not these) |

(Pre-existing reserved: 60010/60011, 600100–600105, item 70000, item-upgrade
stat ids 1–~64.)

## SQL apply order (auto-applied by the AC DB updater, or run manually)

World DB (`acore_world`):
1. `data/sql/db-world/mod_loom_craft_spell_dbc.sql`  ← needs `spell_dbc` row 11232
2. `data/sql/db-world/mod_loom_craft_items.sql`
3. `data/sql/db-world/mod_loom_craft_recipes.sql`
4. `data/sql/db-world/base/mod_loom_craft_creature.sql`

Characters DB (`acore_characters`), from **mod-item-upgrade**:
5. `data/sql/db-characters/base/b_character_quality_upgrade.sql`

> Order among 1–4 is not strictly required (no FK), but applying spells before
> items keeps item-spell validation clean in the worldserver log.

## Build

Both modules are CMakeLists-free (sources auto-globbed). New TUs:
- mod-loom-loot: `src/LoomCraft.h`, `src/LoomCraft.cpp` (registered from
  `AddSC_mod_loom_loot()`).
- mod-item-upgrade: `src/item_upgrade_quality_itemscript.cpp` (registered from
  `Addmod_item_upgradeScripts()`), plus additions to `item_upgrade.h/.cpp`.

Recompile the worldserver after applying SQL.

## Client addon

`CoffingQuest_Professions` → copy to the client `Interface/AddOns/`. Provides a
movable 3-button panel and `/cqprof` slash command. It sends control messages as
an **addon-language self-whisper** (`SendAddonMessage("CQPROF1", <cmd>,
"WHISPER", UnitName("player"))`); the server's `LoomCraftServerScript`
intercepts `CMSG_MESSAGECHAT`, matches the `CQPROF1\t` prefix, runs the action,
and swallows the packet so nothing appears in chat.

## DBC follow-up

See `CoffingQuest_Crafting_SkillLineAbility.md` for the `SkillLineAbility.dbc`
and `SpellItemEnchantment.dbc` rows to add in the Python DBC pass (needed for
recipes to show in the trade window and for the affix enchant ids 7001–7008 to
resolve). The server mechanisms run without those; they only affect the
profession-book UX and the enchant tooltips.
