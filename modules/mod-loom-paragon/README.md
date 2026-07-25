# mod-loom-paragon

CoffingQuest's Paragon system, rebuilt on the **Design System** model: a PoE-style
per-class **passive graph**, a **Rune Embers** currency, and a real in-game
**FrameXML/Lua client addon** (LoomParagon) talking to this module over **AIO**.

Standalone AzerothCore module — no dependency on any other module. (It supersedes
the older grid/points `mod-synival-paragon`; that module is not installed.)

## What this module (server side) does

- **Rune Ember economy** — post-max-level XP mints Rune Embers (capped); bonus
  chance on creature kills. Persisted in `character_paragon_embers`.
- **Node stats** — applies the stats of allocated graph nodes (resolved by the AIO
  Lua and stored in `character_paragon_alloc`) via the standard stat-modifier API,
  with an idempotent remove/reapply.
- **In-session reconcile** — a one-query `dirty`-flag poll in `WorldScript::OnUpdate`
  re-applies a character's board stats moments after the Lua writes a change.
- **Commands** — `.cparagon embers`, `.cparagon reapply`.

The graph itself, allocation validation, and stat resolution live in the AIO Lua
(`lua_scripts/LoomParagon_Server.lua` + the shared `ParagonGraph.lua`). The in-game
board is the **LoomParagon** client addon.

## Layout

```
mod-loom-paragon/
├── src/
│   ├── mod_loom_paragon.cpp   ← economy + stat engine + reconciler + commands
│   └── loader.cpp             ← Addmod_loom_paragonScripts()
├── conf/mod_loom_paragon.conf.dist
├── data/sql/
│   ├── db-characters/base/mod_loom_paragon_characters.sql
│   └── db-world/base/mod_loom_paragon_world.sql
└── lua_scripts/               ← copy these into the live Eluna ScriptPath
    ├── LoomParagon_Server.lua
    └── ParagonGraph.lua
```

## Install

1. Build the worldserver (the module is auto-collected by CMake — re-run configure
   once after adding it).
2. Copy `conf/mod_loom_paragon.conf.dist` to your config dir as `mod_loom_paragon.conf`.
3. The `data/sql/.../base/` files auto-apply via the DB updater (idempotent).
4. Copy `lua_scripts/*.lua` into the live Eluna ScriptPath; AIO must be installed.
5. Install the **LoomParagon** client addon into the WoW client `Interface/AddOns/`.

In-game: `/paragon` (or `/loom`).
