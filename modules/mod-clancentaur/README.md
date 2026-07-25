# mod-clancentaur — Gelkis & Magram Centaur Reputation System

Data-only AzerothCore module (no C++ / no CMake — same pattern as `mod-arac`).
Port of **ClanCentaur** ("Gelkis & Magram Centaur Reputation System", adapted from the
Turtle WoW concept) for CoffingQuest 3.3.5a MAIN.

Source: `C:\Users\skulb\Coffingquest Module Development\_incoming\ClanCentaur-main\ClanCentaur-main`
(item screenshots 200300–200318 are in the source's `Screenshots\` folder).

## What it is

Level 40–60 reputation + vendor progression content for Desolace, hung off the two
**real stock Blizzard centaur factions** — this is NOT a new faction and NOT a playable race:

- **Gelkis Clan Centaur** (faction **92**) — quartermaster **Earthcaller Jalyssa** (entry **600320**), Gelkis Village
- **Magram Clan Centaur** (faction **93**) — quartermaster **Deathcaller Aisha** (entry **600321**), Magram Village

The two clans are mutually exclusive per character: killing one clan's centaur grants
reputation with the rival (stock `creature_onkill_reputation` — the module adds none).
19 custom items (entries **200300–200318**, Uncommon → Rare → Epic) are gated by
`RequiredReputationFaction` 92/93 + `RequiredReputationRank` (Neutral → Honored → Revered →
Exalted). The shared **Centaur Longbow** (200306) sells at Neutral on both vendors. All
items reuse existing Blizzard displayids — no item-DBC client patch needed.

## Server install (SQL)

`data/sql/db-world/base/clancentaur_world.sql` auto-applies via the AzerothCore DB
updater when the module sits in `C:\azc\modules` (same as every other module's
`db-world/base`). It is idempotent (every INSERT is guarded by a DELETE) and is
`Items.sql` + `NPCVendors.sql` from the source merged into one file.

Tables touched: `item_template`, `creature_template`, `creature_template_model`,
`npc_vendor`, `creature`.

### Re-ID fix applied (deviation from source)

The source used creature entries **320/321**, which are real stock rows
(`[UNUSED] Brother Cryus` / `Brother Deros` — `C:\azc\data\sql\base\db_world\creature_template.sql:291-292`).
To keep the Blizzard ID range clean, everything is re-mapped:

| What | Source | This module |
|---|---|---|
| Earthcaller Jalyssa (Gelkis) entry | 320 | **600320** |
| Deathcaller Aisha (Magram) entry | 321 | **600321** |
| Jalyssa spawn GUID | 10001217 | **20001217** |
| Aisha spawn GUID | 10001218 | **20001218** |

Item entries 200300–200318 are unchanged (well clear of stock max ~56806).

Other source fixes: trimmed stray leading spaces from three item names
(`Gelkis Earthbinder`, `Mantle of Centaur Authority`, `Centaur Skullcap`); corrected
the source's wrong "Faction 132/133" comment headers (the rep factions are 92/93).

## Client install (Faction.dbc) — REQUIRED

Without this step the rep bars stay capped at **Honored** (stock rows 92/93 have
`ParentFactionCap = 5`) and the faction-pane description text is missing. The patch
upserts rows 92/93: `ParentFactionCap 5 → 7` (Exalted reachable),
`ReputationFlags_1 2 → 16` (drops default At-War flag, sets Peace-Forced), and adds
the English faction descriptions. The names are unchanged from stock.

The cleaned CSV and the **exact Loom.Forge merge procedure** (client `Patch-CQ`
`patch-t.mpq` + LIVE server `Data\dbc`) are in [`dbc-staging/`](dbc-staging/README.md).
The client and server Faction.dbc **must match** or rep state desyncs.

## In-game smoke test

1. Faction pane (U): Gelkis/Magram show descriptions and an Exalted-reachable bar.
2. Desolace: Jalyssa spawns at Gelkis Village (-1928.31 2595.88 63.04), Aisha at
   Magram Village (-1583.57 933.561 89.98), both map 1.
3. Vendor windows list the 200300+ items; purchases lock/unlock by rep rank.
