# mod-loom

CoffingQuest's **unified port** of the custom systems from **Project Ascension**
and **Project Ebonhold**, rebuilt as one AzerothCore module with the CoffingQuest
Design System polish over everything. Supersedes `mod-loom-paragon` (its Rune
Ember economy is folded in here) and absorbs the other `mod-loom-*` ports.

## Architecture

```
mod-loom/
├── src/
│   ├── loader.cpp              ← Addmod_loomScripts() — registers every subsystem
│   ├── LoomComm.{h,cpp}        ← shared AAM0x9 addon-message transport  ✅ done
│   └── systems/                ← one unit per ported subsystem
│       ├── LoomEconomy.cpp         (Rune Ember currency + stat engine)        [next]
│       ├── LoomSkillTree.cpp       (Ebonhold Soul Ash tree → Paragon)         [queued]
│       ├── LoomRun.cpp / LoomPerks.cpp / LoomTorment.cpp / ...                [queued]
│       └── LoomManastorm.cpp       (Ascension Manastorm, fresh server)        [queued]
├── conf/mod_loom.conf.dist
├── data/sql/{db-characters,db-world}/base/
└── client/Interface/AddOns/    ← bundled, reskinned client addons (→ also MPQ)
```

### How client ↔ server works

The Ebonhold-derived client addons speak a custom AddonMessage protocol,
prefix **`AAM0x9`** (whisper-to-self, tab-delimited, chunked when large).
`LoomComm` owns that transport in C++:

- intercepts inbound frames via `PlayerScript::OnPlayerBeforeSendChatMessage`,
  reassembles chunks, and dispatches by opcode to the owning subsystem;
- replies with `LoomComm::Send(player, SS::opcode, body)` (mirrors
  `ArenaSpectator::CreatePacket`).

Each subsystem just calls `Loom::RegisterHandler(CS::opcode, fn)` at startup and
`Loom::Send(...)` to answer. Opcode enums (`Loom::CS` / `Loom::SS`) mirror
`projectebonhold.lua`.

The Ascension systems (Manastorm, etc.) were client-only shells over proprietary
`C_*` APIs; their server logic is authored fresh and exposed to the bundled UI.

## Status

- [x] Module scaffold + shared `AAM0x9` transport (`LoomComm`).
- [x] Rune Ember economy (`LoomEconomy`: lifetime/gain/cap; earns on kills).
- [x] Skill tree **server** (`LoomSkillTree` + generated node SQL): loadouts,
      validation, currency, persistence — static-verified, build pending.
- [~] Skill tree **client** (`client/.../Loom`): framework + skillTree module
      ported & rebranded to Rune Embers. Remaining: visual polish (CQ colors/
      font/art), in-client runtime QA, custom node-spell DBC port.
- [ ] Ebonhold suite: run/perks/torment/checkpoint/extraction, shop/void/QoL.
- [ ] Ascension: Manastorm first, then the rest (fresh server impls).
- [ ] CoffingQuest design polish + MPQ staging.

## Install (will be finalized as systems land)

1. Build the worldserver (module auto-collected by CMake; re-run configure once
   after adding it). Requires the `mod-ale` (Eluna) module only if any retained
   AIO subsystem is enabled — the core transport is pure C++.
2. Copy `conf/mod_loom.conf.dist` → your config dir as `mod_loom.conf`.
3. `data/sql/.../base/` files auto-apply via the DB updater (idempotent).
4. Install the bundled client addon(s) from `client/Interface/AddOns/` into the
   WoW client, or pack them into a CoffingQuest `patch-?.MPQ`.
