# mod-faction-free (CoffingQuest concept-port)

Cross-faction Player-to-NPC play for CQ, ported from
[gitdalisar/mod-Faction-Free v1.3.6](https://github.com/gitdalisar/mod-Faction-Free)
(AGPLv3). This is a **concept-port, not the upstream drop-in**: upstream ships a
stale full-file core replacement, SQL with 4 columns deleted from MAIN, an MPQ
letter that violates the CQ patch convention, and Eluna lua. Everything here is
adapted to AzerothCore MAIN (post-PR#21020) + ALE + Patch-CQ.

## What's in this module

| Path | What |
|---|---|
| `data/sql/db-world/base/factionfree_world.sql` | Adapted FactionFree.sql (auto-applies). Quests/inns/languages/items opened to all races+factions, NPC speech → universal, teleport-network content (entries 500000–500001, GOs 500000–500004), creature_template faction moves so city NPCs stop attacking the opposite faction. trainer_* columns stripped for MAIN; schema qualifiers stripped; idempotent. |
| `tools/EntryChecker_RUN_FIRST.sql` | Collision check — run BEFORE first apply (see checklist). |
| `dbc-staging/` | The 3 upstream DBC diffs (Faction / FactionTemplate / Achievement) + README with the Loom.Forge → Patch-CQ merge procedure. **Never ship upstream Patch-F.mpq.** |
| `lua_scripts/` | The two teleport-NPC gossip scripts, verified API-compatible with ALE (RegisterCreatureGossipEvent + Player gossip methods). Also deployed to the live runtime tree. |
| (core patch) | `C:\azc\src\server\game\Entities\Player\PlayerUpdates.cpp` — `Player::UpdateZone` AREATEAM_ALLY/AREATEAM_HORDE hostile-flag cases commented out, marked `// CoffingQuest cross-faction:`. The ONLY C++ change; requires worldserver rebuild. |

No `src/` — the C++ piece is a deliberate core patch (the hostile-area switch is
not hookable), tagged so it survives rebases.

## Deploy checklist (in order)

1. **EntryChecker (DB was not reachable when this module was staged — deploy-time
   step):** select your world DB (test `Acpb_world` first, then live `acore_world`)
   and run `tools/EntryChecker_RUN_FIRST.sql`. Every query must return zero rows;
   any hit = renumber that block in `factionfree_world.sql` (CQ has heavy custom
   ranges: HeroicFlags / mod-loom / guild-village).
2. **Rebuild worldserver** (picks up the PlayerUpdates.cpp core patch).
3. **SQL:** `data/sql/db-world/base/factionfree_world.sql` auto-applies on
   startup via the module updater (test realm first).
4. **DBC merge:** follow `dbc-staging/README.md` — Loom.Forge merge of the 3 DBCs
   into Patch-CQ + copy the same merged files to
   `C:\azc - Copy\bin\RelWithDebInfo\Data\dbc\`. Client and server must match.
5. **Lua:** scripts live in `lua_scripts/` here and are already copied to
   `C:\azc - Copy\bin\RelWithDebInfo\lua_scripts\FactionFree\`. ALE picks them up
   on restart / `.reload eluna`. They are inert until step 3 spawns NPCs
   500000/500001.
6. **worldserver.conf — the player-to-player half** (upstream explicitly does NOT
   cover it; rig config at `C:\azc - Copy\bin\RelWithDebInfo\configs\worldserver.conf`):

   ```ini
   AllowTwoSide.Interaction.Group = 1
   AllowTwoSide.Interaction.Guild = 1
   AllowTwoSide.Interaction.Trade = 1
   AllowTwoSide.Interaction.Auction = 1
   AllowTwoSide.Interaction.Mail = 1
   AllowTwoSide.Interaction.Channel = 1
   AllowTwoSide.Interaction.Calendar = 1
   AllowTwoSide.Interaction.Emote = 1
   AllowTwoSide.WhoList = 1
   AllowTwoSide.AddFriend = 1
   AllowTwoSide.Accounts = 1
   ```
7. **Smoke test (both factions):** enter the opposite capital (no PvP flag,
   guards friendly); rep tab shows opposite-faction reps non-hostile; cross-faction
   group/trade/whisper works; a faction-locked achievement is earnable; inns give
   rested XP; teleport NPCs in each capital gossip + port correctly; ICC gunship
   NPCs still attackable; The Battered Hilt chain NPCs (36776/36774) attackable.

## Notes / decisions

- Core patch removes faction-zone hostile flagging for **both** realm types; on a
  PvP realm this changes world-PvP flagging realm-wide (intended for CQ ARAC).
- The blanket `UPDATE item_template SET AllowableRace = -1` touches every row
  including custom items — fine on an ARAC realm, but re-apply any future
  intentionally race-locked custom item after re-running this file.
- Teleport network kept (option "ALE is live" — no C++ gossip port needed).
- FactionTemplate edits superset the "Guildhub NPCs friendly to both" need.
- Starting rep with opposite capitals is upstream's ~3100 (friendly-ish); retune
  to 0/neutral during the DBC merge if desired (`dbc-staging/README.md`).
