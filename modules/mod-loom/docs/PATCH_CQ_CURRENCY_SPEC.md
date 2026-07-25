# Patch-CQ: Ability/Talent Essence as in-game currencies

> **STATUS 2026-06-11 — SHIPPED.** Canonical values (what is actually deployed):
> **CurrencyTypes 901 → item 1278048 (Ability), 902 → item 1278049 (Talent), Category 90, BitIndex 30/31.**
> Any earlier mention of IDs **5001/5002 / category 101 / a Cata `Flags 0x10000000`** below is **STALE — ignore it.**
> The 3.3.5a mechanism is a **currency-token item**: items 1278048/1278049 carry `BagFamily=8192`, which routes
> AddItem/GetItemCount/DestroyItemCount through the hidden currency slots + Currency tab (there is **no**
> `ModifyCurrency` in 3.3.5a). Server reveals them via `AddKnownCurrency(itemId)` on login (IG-6, mod-loom).
> DBCs (CurrencyTypes/CurrencyCategory) are packed into patch-t.mpq + the server DataDir/dbc (dual-target rule).

Folds into the Patch-CQ client rebuild (task #30). Makes the two advancement
"Essence" items show up in the **Currency** tab of the character sheet.

## Items (already exist server-side, world DB)
- `1278048` Ability Essence (advancement spend currency, "AE")
- `1278049` Talent Essence (advancement spend currency, "TE")
  Source: `mod-loom/data/sql/db-world/base/mod_loom_items_world.sql`

## Required client DBC edits (merge into Patch-CQ)

### CurrencyTypes.dbc
3.3.5a (build 12340) layout: `ID(uint), ItemID(uint), Category(uint), BitIndex(uint)`.
The Currency frame lists a token because a CurrencyTypes row points at its ItemID.

Add two rows (pick free CurrencyTypes IDs — the Ascension extract at
`C:\CoffingQuest\Project Ascension MPQ Files\DBFilesClient\CurrencyTypes.dbc`
already has custom rows; allocate IDs above its max, e.g. 5001/5002):

| ID   | ItemID  | Category | BitIndex |
|------|---------|----------|----------|
| 5001 | 1278048 | <CQ cat> | 0        |
| 5002 | 1278049 | <CQ cat> | 0        |

### CurrencyCategory.dbc
Add (or reuse) a category row so both land under a "CoffingQuest" header in the
currency frame, e.g.:

| ID  | Unk | Name_Lang_enUS  |
|-----|-----|-----------------|
| 101 | 0   | CoffingQuest    |

Set `Category` = 101 in the two CurrencyTypes rows above.

## Item flag note
The items must be flagged as currency tokens so the client routes them to the
currency frame rather than bags. In WotLK this is item `Flags` bit
`ITEM_FLAG_IS_CURRENCY_TOKEN` (0x10000000 / FLAGS column). Verify the two rows in
`mod_loom_items_world.sql` carry that flag; if not, add it (world-DB, no client
rebuild needed for the flag itself — but the DBC rows above ARE needed for the
tab to display them).

## Verification
After the Patch-CQ rebuild: open the character sheet → Currency tab → a
"CoffingQuest" section should list Ability Essence and Talent Essence with the
live `GetCurrencyInfo`/`GetItemCount` balances.
