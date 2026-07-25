# CoffingQuest — Shaman weapon-imbues as Trinket Enchants

Five of the shaman weapon imbues, rebuilt as **individual, Trinket-only Enchanting
enchants**. Because they live on trinkets instead of a weapon, they bypass the vanilla
"one imbue per weapon" exclusivity — a player can run them on both trinket slots at once
(and still have a real weapon imbue). Fully **data-driven** (no module recompile).

## The chain (per imbue)

```
Formula tome (item 710440-710444, learn-on-use)
  └─ teaches Enchant spell (610920-610924)   ENCHANT_ITEM, trinket-only, shows in Enchanting
       └─ applies SpellItemEnchantment (7020-7024)   type 3 = EQUIP_SPELL
            └─ on equip, casts the equip/proc aura (610900-610904)
                 └─ procs / passively grants the effect spell (610910-610913)
```

## ID map

| Imbue | Tome | Enchant spell | Enchant id | Equip/proc aura | Effect spell | Skill row |
|---|---|---|---|---|---|---|
| Flametongue | 710440 | 610920 | 7020 | 610900 | 610910 | 6100040 |
| Windfury | 710441 | 610921 | 7021 | 610901 | 610912 | 6100041 |
| Earthliving | 710442 | 610922 | 7022 | 610902 | 610913 | 6100042 |
| Frostbrand | 710443 | 610923 | 7023 | 610903 | 610911 | 6100043 |
| Rockbiter | 710444 | 610924 | 7024 | 610904 | — (passive) | 6100044 |

## Effects (baseline values — tune to taste)

- **Flametongue** — 35% on melee swing → **~500 Fire** damage (spell 610910, school dmg).
- **Windfury** — 20% on melee swing (2s ICD) → **2 extra attacks** (610912, SPELL_EFFECT_ADD_EXTRA_ATTACKS; core recursion guards apply).
- **Earthliving** — 35% on heal cast → **~300 HoT** over 12s, 3s ticks (610913, periodic heal).
- **Frostbrand** — 30% on melee swing → **~350 Frost** damage + **−50% movement** for the slow duration (610911, school dmg + MOD_DECREASE_SPEED).
- **Rockbiter** — passive **+150 Attack Power** while equipped (610904, MOD_ATTACK_POWER; no proc).

Proc chances/cooldowns are in `spell_proc`; damage/heal/AP magnitudes are `EffectBasePoints+1`
in the binary Spell.dbc. All are easy to retune.

## Why it's binary-DBC, not the spell_dbc table

The AC `spell_dbc` override table does **not** carry `ProcFlags`, `EffectAmplitude`, or
`EquippedItemInventoryTypeMask` — exactly the fields this design needs (proc behaviour, HoT
ticks, trinket gate). So all 14 spells live in the binary `Spell.dbc` (full 234 fields), which
the server reads directly from `data/dbc/Spell.dbc` (same as the 4th-tree spells). The enchant-
apply spells use the verified stock-enchant attribute set (`Attributes=65568`, `AttributesEx=1024`,
`CastingTimeIndex=6`, `EquippedItemClass=4` + `EquippedItemInventoryTypeMask=4096`), so they render
in the Enchanting window and `Item::IsFitToSpellRequirements` restricts them to **INVTYPE_TRINKET (12)**.

## Deployment

1. **DBCs** (in the staged sets, already in the rebuilt server ZIP + 13-file client set):
   - `Spell.dbc` +14, `SpellItemEnchantment.dbc` +5, `SkillLineAbility.dbc` +5 — client **and** server.
   - Server: extract `CoffingQuest_NextJourney_Server_DBCs.zip` to `data/dbc/`. Client: repack `Patch-CQ.mpq`.
2. **SQL** (`mod_loom_imbue_trinkets.sql`, in this module's `data/sql/db-world/base/` + staged `01_SQL/`):
   `spell_proc` (4 rows) + 5 teaching tomes. Idempotent; auto-applies from `base/` on worldserver start,
   or apply manually to `acore_world`. **Validated clean against the local DB.**
3. Distribute a tome (vendor / drop / `.additem 710440`) so enchanters can learn the recipe.

## In-game test checklist (NOT yet tested live)

1. `.additem 710440` → use it → "Enchant Trinket - Loom Flametongue" appears in the Enchanting window.
2. Cast it → cursor should accept **only trinkets** (reject weapons/armor/rings).
3. Equip the enchanted trinket → "Loom Flametongue" buff appears.
4. Melee a target → Fire damage procs (~35%). Repeat per imbue (Windfury extra swings, Frostbrand
   slow, Earthliving HoT on heals, Rockbiter +AP on the character sheet).
5. Enchant a 2nd trinket with a different imbue → confirm **both** are active simultaneously.

## Known assumptions / likely tweak points

- Equip/proc auras are `Attributes=0` (visible, non-passive) so they reliably apply via the
  EQUIP_SPELL cast and proc. If the buff icon is unwanted, add `0x80` (DO_NOT_DISPLAY).
- Duration index 21 is treated as infinite (inherited from passive template 11232) — holds the aura
  while equipped. HoT/slow durations reuse stock indices 29/31.
- If an enchant doesn't list in the Enchanting window, recheck the trade-spell `Attributes` (65568).
- Effects use the player's stats when they proc, so non-shaman wearers also benefit (class-agnostic).
- Built by `_dbcwork/build_imbues.py` + `fix_enchant_attrs.py`; pre-change Spell.dbc backups in
  `_dbcwork/precraft_backups/`.
