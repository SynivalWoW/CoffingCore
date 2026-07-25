# Companions (CoffingQuest / mod-loom — ALE)

Server-side personal combat companions. A player casts a (zero-effect dummy)
summon spell and gets a personal NPC that follows them, attacks only what the
player attacks, despawns on flight / 40yd distance / death / logout, re-summons
after landing, and is limited to one active companion at a time (30s cooldown).
A single dismiss spell removes the active companion.

Ported from `Felskorn-WoW/companions_system` and adapted for the AzerothCore
Lua Engine (ALE / mod-ale), which is compiled and enabled on this server.

## Files

| File | Role |
|------|------|
| `companions_config.lua` | spellID→NPC map + the global **dismiss** handler + one-companion-at-a-time cleanup |
| `companions_coffing_squire.lua` | Coffing Squire (melee), NPC `600400`, summon spell `42880` |
| `companions_ember_acolyte.lua` | Ember Acolyte (caster), NPC `600401`, summon spell `64446` |
| `companions_soulbound_wolf.lua` | Soulbound Wolf (beast), NPC `600402`, summon spell `45451` |

Creatures are defined in
`mod-loom/data/sql/db-world/base/mod_loom_companions_world.sql`
(auto-applied by the DB updater). Stats come from `creature_template` + the
core class/level stat tables — the Lua never sets stats.

## Spells used (all stock 3.3.5a, ZERO gameplay effect)

These were chosen because they have **no SpellEffect** — casting them does
nothing server-side except fire `PLAYER_EVENT_ON_SPELL_CAST`, which is all the
Lua needs. Each was verified zero-effect, non-passive, non-hidden, instant, no
weapon requirement, and collision-free against existing mod-loom spell data.

| Spell | Stock name | Use |
|-------|-----------|-----|
| `42880` | Cosmetic - Combat Attack 1H | Summon Coffing Squire |
| `64446` | Teleport Visual Only | Summon Ember Acolyte |
| `45451` | Teleport to Boss 1 DND | Summon Soulbound Wolf |
| `24875` | Undercity Mint | Dismiss (global) |

## ALE adaptation notes (what changed vs. the upstream TrinityCore script)

1. **`SetCustomSubName` / `GetCustomSubName` removed** — these methods do not
   exist in ALE; every summon would have thrown a nil-method error. The
   `"<owner>'s Companion"` flavor is replaced by a static
   `creature_template.subname` ("A loyal companion").
2. **`OnAreaUpdate` (event 27) and `OnLogin` (event 3) handlers removed**, along
   with their `RegisterPlayerEvent(27,…)` / `RegisterPlayerEvent(3,…)` — they
   only re-broadcast the subname, which is meaningless without the rename API.
3. **`GetMap():GetHeight(x, y, z)` → `GetHeight(x, y)`** — in ALE the 3rd arg is
   a `phasemask` (uint32); passing a negative `z` raised a Lua error.
4. **`SetFaction` override OFF** — the companion always uses
   `creature_template` faction **35** (friendly-to-all). On this cross-faction
   (ARAC) realm, copying the player's faction could cause aggro/killsteal in
   mixed parties. The SQL row is the single source of truth.
5. **Owner-GUID comparisons wrapped in `tostring()`** — ALE `ObjectGuid`
   userdata `==` is not guaranteed; string compare is safe.
6. Fixed an upstream bug in the post-landing re-summon duplicate check
   (`c:GetEntry() ~= NPC_ENTRY` → `==`).

## Granting the summon spells (v1)

v1 grant path is a **GM command**. To give a player a summon/dismiss spell:

```
.learn 42880      # Coffing Squire
.learn 64446      # Ember Acolyte
.learn 45451      # Soulbound Wolf
.learn 24875      # Dismiss
```

(`.cast 42880` etc. also works for a one-off test without learning.)

For a player-facing grant later, the SQL file has a commented-out **spell
scroll item + vendor** block (and an optional SmartAI ability example).

## Deploy

1. Stage canonical source lives here:
   `C:\azc\modules\mod-loom\lua_scripts\Companions\`
2. Copy this `Companions\` folder into the runtime script dir:
   `C:\azc - Copy\bin\RelWithDebInfo\lua_scripts\Companions\`
   (done automatically by the install; ALE loads everything under
   `lua_scripts`).
3. Apply `mod_loom_companions_world.sql` (auto-applied by the DB updater on
   worldserver start, or run it manually against `acore_world`).
4. **Restart worldserver.** `ALE.AutoReload = false` on this server, so a hot
   reload will NOT pick up new scripts — a full restart is required.

## Smoke test

- `.cast 42880` → Coffing Squire spawns and follows.
- Attack a mob → companion attacks the same target.
- Cast a second summon while one is active → "only one companion" message.
- Mount + fly → companion despawns; land + stand still → it re-summons.
- Run >40 yd ahead → companion vanishes ("too far away").
- Die, then log out → companion despawns.
- `.cast 24875` → "Your companion has been dismissed."
