# mod-faction-free — DBC staging

These are the three edited 3.3.5a DBCs from gitdalisar/mod-Faction-Free v1.3.6,
verbatim. They are **diffs against pristine**, not CQ-merged masters:

| File | Changed rows | What changed |
|---|---|---|
| `Faction.dbc` | 38 rows | opposite-faction rep slot: ReputationBase −42000 (hated) → ~3100/3300/3500 (fields 10/11) + ReputationFlags made visible/at-peace (fields 14/15). Rows: 47, 54, 67, 68, 69, 72, 76, 81, 469, 471, 509, 510, 530, 589, 729, 730, 889–892, 911, 922, 930, 941, 946, 947, 978, 1037, 1050, 1052, 1064, 1067, 1068, 1082, 1085, 1094, 1124, 1126 |
| `FactionTemplate.dbc` | 274 rows | FriendGroup gains both player bits (2→6, 4→6) and EnemyGroup drops the opposing player bit (e.g. 12→8 Monster-only) so standard Alliance/Horde NPC templates are friendly to BOTH player factions |
| `Achievement.dbc` | 248 rows | Faction column (field 1) → −1 so both factions can earn faction-locked achievements |

## Deploy = Loom.Forge merge into Patch-CQ (NEVER ship Patch-F.mpq)

The upstream `mpq/Patch-F.mpq` must **not** be shipped: under later-wins MPQ load
order Patch-F sorts before patch-G/I/m/s and Patch-CQ, so any later patch carrying
`Faction*.dbc` would silently override it, and it would add a fourth DBC source of
truth. Its only contents are exactly these 3 DBCs — merge them instead:

1. **Merge changed rows into the CQ masters** with Loom.Forge `dbc_merge`
   (upsert-by-id), pristine reference:
   `C:\SQL Queries for WoW Toolbox\DBC Files\.wow-toolbox-backups\.pristine\`.
   Patch-CQ staging (`C:\CoffingQuest - A New Journey\05_ClientPatches_MPQ\Patch-CQ\DBFilesClient`)
   currently contains **no** Faction.dbc / FactionTemplate.dbc / Achievement.dbc,
   so there are no row conflicts — first merge wins clean.
   - Optional retune during merge: the mod bakes ~3100 ("friendly-ish") starting
     rep with opposite-faction capitals; set fields 10/11 to 0 for neutral start
     if preferred.
2. **Stage the merged DBCs** into the Patch-CQ staging dir above and repack
   Patch-CQ.mpq (Loom.Forge `loom_mpq`).
3. **Copy the SAME merged files server-side** to the live worldserver DBC dir:
   `C:\azc - Copy\bin\RelWithDebInfo\Data\dbc\`
   (worldserver reads Faction/FactionTemplate for reactions + rep and Achievement
   via AchievementMgr — client and server MUST match or reactions desync).
4. Restart worldserver + clear client `Cache\` after swapping the MPQ.

Zero overlap with mod-arac (it ships CharBaseInfo/CharStartOutfit/SkillRaceClassInfo
only) — these are complementary.
