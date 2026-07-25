# mod-clancentaur dbc-staging — Faction.dbc patch (rows 92 / 93)

`Faction.csv` here is the source's `DBClientFiles\Faction.csv` with one fix: the stray
trailing TAB inside the Gelkis `Name_Lang_enUS` value (`"Gelkis Clan Centaur\t"`) is
trimmed. Two rows, full 57-column build-12340 Faction layout.

What the patch changes vs stock (verified against the live server Faction.dbc):

| Field | Stock 92/93 | Patched |
|---|---|---|
| `ReputationFlags_1` | 2 (At War default) | **16** (Peace Forced) |
| `ParentFactionCap_1/2` | 5 (capped at Honored) | **7** (Exalted reachable) |
| `Description_Lang_enUS` | empty | clan lore text |
| `Name_Lang_enUS` | Gelkis/Magram Clan Centaur | unchanged |

IDs 92/93 are far below the protected 80000–89999 custom-form window — this is an
in-place upsert of two existing rows, no protect-window concern.

## Exact Loom.Forge merge step

Targets (NOTE: `loom_forge.live.config.json` `server.dataDirDbc` points at
`C:\azc\var\extractors\dbc`, which does **not exist** — the real LIVE worldserver dbc
dir is `C:\azc - Copy\bin\RelWithDebInfo\Data\dbc`; the plan's path was stale):

1. **Client staging**: `C:\CoffingQuest\MPQ Patch Files\DBFilesClient\Faction.dbc` → packed into Patch-CQ (`C:\CoffingQuest\data\patch-t.mpq`, loads alphabetically last, wins).
2. **LIVE server**: `C:\azc - Copy\bin\RelWithDebInfo\Data\dbc\Faction.dbc`.

Both get the SAME rebuilt bytes (client/server must agree). Run with the worldserver
**stopped** (it holds `Data\dbc` open on Windows); fully restart the client (Faction.dbc
caches at login).

```python
# Run: "C:\Program Files\PyManager\python.exe" this_script.py
# from anywhere; Loom.Forge is imported by path.
import csv, os, sys
sys.path.insert(0, r"C:\Users\skulb\Coffingquest Module Development\Loom.Forge")
os.environ.setdefault("LOOM_MULTITOOL_DIR", r"C:\Program Files\Loom.MultiTool")
from loomforge import dbc_merge, mpq

# Faction.dbc build 12340: 57 fields, record size 228 (verified vs live server copy).
# Layout: ID, ReputationIndex, RaceMask[4], ClassMask[4], Base[4], Flags[4],
#         ParentFactionID, ParentFactionMod[2] (float), ParentFactionCap[2],
#         Name_Lang[16] (str) + mask, Description_Lang[16] (str) + mask.
FACTION_FIELD_TYPES = (
    [int, int] + [int] * 4 + [int] * 4 + [int] * 4 + [int] * 4
    + [int] + [float] * 2 + [int] * 2
    + [str] * 16 + [int] + [str] * 16 + [int]
)
assert len(FACTION_FIELD_TYPES) == 57

CSV = r"C:\azc\modules\mod-clancentaur\dbc-staging\Faction.csv"
SERVER_DBC = r"C:\azc - Copy\bin\RelWithDebInfo\Data\dbc\Faction.dbc"
CLIENT_STAGED = r"C:\CoffingQuest\MPQ Patch Files\DBFilesClient\Faction.dbc"
PATCH_MPQ = r"C:\CoffingQuest\data\patch-t.mpq"

rows = []
with open(CSV, newline="", encoding="utf-8") as fh:
    reader = csv.reader(fh)
    next(reader)  # header
    for raw in reader:
        rows.append([t(v) if t is not str else v
                     for v, t in zip(raw, FACTION_FIELD_TYPES)])
assert [r[0] for r in rows] == [92, 93]

# Upsert rows 92/93 into both masters. The client staged copy is seeded from the
# live server Faction.dbc on first run (full 401-row table, not a 2-row fragment).
for target in (CLIENT_STAGED, SERVER_DBC):
    count = dbc_merge.upsert_file(
        target, FACTION_FIELD_TYPES, rows, id_col=0, seed_path=SERVER_DBC)
    print(f"{target}: {count} records")   # expect 401

# Pack the client copy into Patch-CQ (idempotent REPLACEEXISTING).
result = mpq.add_or_replace(
    PATCH_MPQ, [(CLIENT_STAGED, r"DBFilesClient\Faction.dbc")])
print(result)

# Verify the packed bytes match the staged file.
print(mpq.verify(PATCH_MPQ, [(CLIENT_STAGED, r"DBFilesClient\Faction.dbc")]))
```

`upsert_file` keeps a one-deep `.bak` of each target and writes atomically.
Re-running is a no-op upsert (same 401-record count, no duplicate rows).

## Verify in-game

Faction pane (U): Gelkis Clan Centaur / Magram Clan Centaur show the new description
text and the bar can pass Honored toward Exalted. If rep gains look wrong while the
pane looks right, the server copy didn't get the same bytes — re-run the script with
the worldserver stopped.
