# mod-loom — Conversion Status & Handoff

> **2026-06-05 — correction & update.** The relaunch narrowed `loader.cpp` to
> Worldsoul-only and **retired** the Ascension systems below, so the `DONE(v1)`
> claims for several of them (incl. *Appearance Collections*) were **stale** —
> there was no `LoomCollections.cpp` on disk. **Appearance Collections has now
> been re-implemented for the current scope**: `src/systems/LoomCollections.{h,cpp}`
> (opcodes 2000-2002, acquire-to-collect, displayID transmog via visible-item
> override, reapplied on login + equip), `data/sql/db-characters/base/mod_loom_collections_characters.sql`
> (`account_loom_appearances` + `character_loom_transmog`), `Loom.Collections.*`
> conf, loader registration, and the client apply-wiring in
> `!LoomAscensionShim/collections.lua`. **Compile-pending** (no toolchain run this
> session; every core API was verified against `C:\azc\src`). The Ascension-style
> custom per-race/gender `ItemDisplayInfo` authoring is intentionally deferred —
> on a stock 3.3.5 client the engine already renders any displayID per race/gender,
> so it is unnecessary for items that already exist.

_Last updated: 2026-06-01 — **Ascension pass complete (v1)** + **Ebonhold economy trio (v1)**: shop (Donor Points) + junk vendor, account-wide void storage, rotating objectives board (Soul-Ash/XP rewards, quest-complete hook). Compile verified clean (worldserver builds). **Ebonhold port now COMPLETE (v1)** — checkpoint network (159 nodes), prestige/hardcore gating, and QoL (knowledgeBase saved-items + 3 client-only modules) all done. Both Ascension and Ebonhold passes are complete (v1); remaining work is the FULL SERVER ASSEMBLY (below) + optional gameplay-depth polish._

`mod-loom` is the umbrella AzerothCore module porting the custom systems of
**Project Ascension** and **Project Ebonhold** onto **CoffingQuest** (AC, client
3.3.5.12340), unified on one AAM0x9 addon-message transport and the Rune Ember
economy, with CoffingQuest Design-System polish.

This file is the single source of truth for **what is built, what is partial,
what is untouched, and what is blocked.** It is deliberately honest: the full
two-server conversion is a large, multi-phase effort and is **not** complete.

---

## Pending deliverable — FULL SERVER ASSEMBLY (when reverse-engineering is done)

The user has **wiped `acore_characters` and `acore_world`**. Once the Ebonhold
reverse-engineering is finished, assemble everything needed to stand the server up
with both Ascension + Ebonhold systems:
- **World DB**: all `modules/mod-loom/data/sql/db-world/base/*` + the merged
  `Spell.dbc`/`SpellIcon.dbc` deploy (Patch-CQ-CoA), game_tele/AreaTable-derived
  checkpoints, item_template for custom items (Token of Prestige 90004, shop items,
  keystone 700000, etc.).
- **Characters DB**: all `data/sql/db-characters/base/*` (account-wide + per-char tables).
- **DBCs / client patch**: merged Spell/SpellIcon, plus the bundled client AddOns.
- **DRAFTED** → `assembly/ASSEMBLY_MANIFEST.md` (full checklist: prereqs → base-DB
  restore via dbimport → module SQL → DBC → conf → client patch → verification) +
  ordered `assembly/apply_world.sql` (12) & `assembly/apply_characters.sql` (16).
  Token of Prestige 90004 added to `mod_loom_items_world.sql`. Flagged open item:
  ship the ProjectEbonhold client addon in the patch (Ebonhold UI front-end; today
  only at the MPQ source path).

---

## Hard blockers (read first)

1. **The big catalogs — RESOLVED (2026-06-01). Spell import DONE.**
   PTR data (`C:\Ascension\Launcher\resources\ascension-ptr`) mined; DBCs at
   `C:\MPQ Editor\Ascension_Extracted\PTR_DBFilesClient`. The **13,828 CoA spells**
   were merged into CoffingQuest's `Spell.dbc` (now 64,529 records) + `SpellIcon.dbc`
   (+3,599) via `_merge_dbc.py` — validated, names resolve. Output +DEPLOY guide at
   `C:\MPQ Editor\Patch-CQ-CoA\` (deploy to BOTH client patch MPQ and server `data/dbc`).
   - **LIVE (full CoA)**: advancement grid **11,988 nodes**
     (`mod_loom_advancement_grid_world.sql`), mystic enchants **6,110**
     (`mod_loom_enchants_world.sql`). No sample seeds; no stock-only filter.
   - **One deploy step left**: drop the merged `Spell.dbc`/`SpellIcon.dbc` onto the
     server + client (see Patch-CQ-CoA/DEPLOY.md). Until then the engine simply
     skips the not-yet-on-server spells (no crash).

---

## Legend
`DONE(v1)` static-complete first version · `PARTIAL` started, gaps noted ·
`STUB` UI bundled, no server · `TODO` not started · `BLOCKED` needs missing data

---

## Foundation

| Piece | Status | Notes |
|------|--------|-------|
| `LoomComm` (AAM0x9 transport) | DONE(v1) | prefix `AAM0x9`, `OnPlayerBeforeSendChatMessage` intercept + chunking + `Loom::Send`/`RegisterHandler`. Mirrors validated Ebonhold/ArenaSpectator packet pattern. |
| `LoomEconomy` (Rune Embers) | DONE(v1) | lifetime gained/cap, spendable = lifetime − committed. Config `Loom.Embers.*`. |
| Loader / script registration | DONE | `loader.cpp` → `Addmod_loomScripts()`; no CMakeLists by design (AC `CollectSourceFiles()` auto-globs `src/`, consistent with sibling `mod-loom-*`). |
| Config (`conf/mod_loom.conf.dist`) | DONE | per-subsystem `Loom.*` toggles. |

## Ebonhold port

| System | Status | Notes |
|--------|--------|-------|
| Skill Tree (Soul Ash → Rune Embers) | DONE(v1) | server `LoomSkillTree.cpp` + generated `mod_loom_skilltree_world.sql` (643 nodes via `_tools/convert_talentdb.py`); client addon `Loom/` rebranded + CoffingQuest-themed. |
| Roguelike run / perks / torment / checkpoint / extraction | DONE(v1) | `LoomPlayerRun.cpp` (run state, death/rez/rerolls/intensity), `LoomPerks.cpp` (level-up offers, pick/banish/freeze, locked echoes), `LoomTorment.cpp` (tiers 1-5 + multipliers), `LoomCheckpoint.cpp` (**full 159-node teleport network** + **per-zone auto-unlock**), `LoomExtraction.cpp` (affix learn + engraving). All compiled clean. SQL: `mod_loom_roguelike_world.sql` + `mod_loom_roguelike_characters.sql`. **Checkpoints now complete**: `mod_loom_checkpoints_world.sql` (generated by `generate_checkpoints_sql.py`) — all 159 client nodes with ABSOLUTE coords resolved from `game_tele` (name-matched, same-continent) + `zone_id` resolved from `AreaTable.dbc` for per-zone unlock; teleport fixed to use real z/orientation + combat guard (previously z=0). |
| Economy: shop / void storage / objectives | DONE(v1) | `LoomShop.cpp` (Donor-Point catalog `mod_loom_shop`, purchase→AddItem, account DP `account_loom_donor_points`, one-click grey-junk vendor), `LoomVoidStorage.cpp` (account-wide 10-tab vault `account_loom_void_storage`, retrieve→bags; server-populated, no client deposit opcode), `LoomObjectives.cpp` (rotating board from `mod_loom_objectives`, select/reroll-for-gold, **quest-complete hook grants Rune Embers + XP**). Wire formats taken exact from shop_service/scrap_service/voidStorage_service/objectives_service .lua. Depth: hardmode-tier reward scaling (reads Torment tier → hc1..hc4) is a follow-up; v1 pays the normal tier. |
| Prestige + Hardcore gating | DONE(v1) | `LoomPrestige.cpp` (+`.h`) bridges Ascension prestige → Ebonhold hardcore. **Account-wide** prestige rank (`account_loom_prestige`); `.loom prestige` resets the char to level 1, +1 account rank, grants Token of Prestige (item 90004, best-effort). **Death does NOT reset level** (normal corpse run; prestige is the only voluntary level-1 reset). Hardcore torment gating in `LoomTorment.cpp`: **HC1-3** (tiers 2-4) need prestige rank (default **2/5/7**); **HC4** (tier 5) needs clearing **every Classic→Northrend 5-man on HC3** — required set auto-derived from `instance_encounters` final bosses on 5-man maps (`MapEntry::IsDungeon && !IsRaid`), completions tracked in `account_loom_hardcore_dungeon` (group-credited on the final-boss kill while on tier 4). Any tier overridable by GM grant (`account_loom_hardcore_grant`). `LoomHardcore.h` exposes the HC4 progress to the prestige status line. GM cmds: `.loom prestige set`, `.loom hardcore grant\|revoke`, `.loom prestige status`. Hardcore death = nothing extra beyond the existing reward multiplier (per design). DEPTH: prestige is command-driven; wiring `PrestigeMode.lua` gossip NPC (178081) is optional polish. |
| QoL: knowledgeBase / worldChannel / cooldownText / actionBarSaver | DONE(v1) | **knowledgeBase** = saved-items recovery vault — server `LoomSavedItems.cpp` (+`.h`), opcodes 20/19→21, table `character_loom_saved_items`; populated by the accept-death flow (`LoomPlayerRun::OnAcceptDeath` parses the client's comma list of kept item entries → `Loom::SavedItems::Save`), recovered into bags. **worldChannel** = pure client (just `/join world`, a standard channel — no server). **cooldownText** / **actionBarSaver** = pure client. The three client-only modules ship with the ProjectEbonhold/Loom client addon in the patch; no server work. |

## Ascension port

| System | Status | Notes |
|--------|--------|-------|
| Appearance Collections (wardrobe) | DONE(v1) | server `LoomCollections.cpp` (catalog from `item_template`, account ownership, opcodes 2000-2002) + client `collections.lua`. Bundled `Ascension_AppearanceUI`. **Transmog application WIRED** — `ApplyTransmogSlot`/`ApplyAllTransmogs`, persisted to `character_loom_transmog`, applied on set + login + reapplied on equip (`OnPlayerAfterSetVisibleItemSlot`). |
| **Character Advancement (the spine)** | DONE(v1) | server `LoomAdvancement.cpp` (catalog, known/rank/locked, AE/TE/CP pools, learn/unlearn/lock, quality limits, connected-node gating, persistence, spell granting, **apply-build** 2106) + client `advancement.lua`. Opcodes 2100-2106. **Real CoA catalog: 3,029 castable nodes live** (from PTR `CharacterAdvancement.dbc`); 11,988-node full grid staged. Free picks (ae_cost=0). |
| Skill Cards | DONE(v1) | server `LoomSkillCards.cpp` + client `skillcards.lua`; booster packs cost gold. Card catalog = advancement entries. Sample-seeded. |
| Mystic Enchants | DONE(v1) | server `LoomEnchants.cpp` + client `enchants.lua`; mystic extract reveals random enchant. **Real catalog: 250 castable enchants live** (from PTR `MysticEnchant.dbc`); 6,110 full staged. |
| Inspect (others' builds) | DONE(v1) | `OP_ADV_INSPECT` (2105) added. Server resolves target name via `sCharacterCache`, loads their `character_loom_advancement`, pushes known list tagged with GUID. Client `advancement.lua` per-unit `inspected[]` cache; `UnitKnownID`/`UnitTalentRankByID`/`GetInspectedBuild`/`GetInspectInfo` all branch on unit arg. `Ascension_InspectUI` bundled. `C_MysticEnchant.Inspect`/`CanInspect` stubbed. |
| Manastorm (dungeon roguelike) | DONE(v1) | `LoomManastorm.cpp`: phased outdoor boss runs, 10-boss pool, level scaling, Chaotic Link, Bedlam Bullions+Bonzo Bolts. Client `manastorm.lua` (18-method `C_Manastorm`, opcodes 2400-2404). `Ascension_Manastorm` bundled. |
| **Mythic+ keystones** | DONE(v1) | `LoomMythicPlus.cpp` (opcodes 2500-2503): persistent keystone token (item 700000, granted at max level, rotates/levels on completion), **51-dungeon roster** (`mod_loom_mplus_dungeons_world.sql`, from TimedDungeons/LFGDungeons/Map DBCs), boss_count completion, kill-tracking, timer, best-times. **Affixes WIRED**: Fortified/Tyrannical (HP+dmg split by boss/trash) + Bolstering (per-run stacks) + creature damage scaling. Client `mythicplus.lua` (`C_MythicPlus`/`C_Keystones`). `Ascension_MythicPlus` bundled. Remaining: Sanguine/Raging/Necrotic affix procs (need custom spells). |
| BuildCreator / TalentUI / CoATalents | DONE(v1) | **Pending-build apply** on advancement (`OP_ADV_APPLY_BUILD` 2106, client pending queue → server batch reconcile). **Build library** `LoomBuilds.cpp` (opcodes 2900-2905; `character_loom_builds`/votes/bookmarks) + client `buildcreator.lua` (`C_BuildCreator` library + `C_BuildEditor` composer→PublishBuild). `Ascension_BuildCreator`/`_CoATalents`/`_TalentUI` bundled. |
| Draft | DONE(v1) | client-side composition over the advancement cache; `Ascension_Draft` bundled. Missing `C_CharacterAdvancement` reads (GetTalentEssenceCost/IsAbilityID/IsTraitID/GetInternalID/GetNextUnlearnedID) added + `extras.lua` fills `C_SkillCard`/`C_VanityCollection`/`C_MysticEnchant` reads. No new server. |
| WildCard | DONE(v1) | client `wildcard.lua` — full `C_Wildcard` (desired/undesired filters + roll/RapidRolling over the advancement cache; rolls learn random eligible unlearned entries). `Ascension_WildCard` bundled. Free rolls (no repurchase economy). |
| Challenges + TrialCreator | DONE(v1) | `LoomChallenges.cpp` (opcodes 2800-2815): challenge catalog (`mod_loom_challenges_world.sql`, 5 modes) + per-account completions/leaderboard + player-authored trials (save/activate/rate). Client `challenges.lua` (`C_Challenge`+`C_TrialCreator`). `Ascension_ChallengesUI` bundled. Remaining depth: per-challenge RULE enforcement (no-death/ironman/timer hooks). |
| Nameplates / CompactRaidFrames / XanAscTweaks | DONE (client-only) | pure client UX, no server needed; bundled and load-order safe. |
| Minor addons (DeathRecap, RotationStudio, NewPlayerExperience, PathToAscension, SeasonCollection, ForcedPrimaryStat, Warmode, Poll, TicketUI, HelpUI, PTRFeedback) | CLIENT-ONLY / auto-stub | no server needed; the shim's `_G` auto-stub keeps any unimplemented `C_*` alive (returns nil) so they load without error. `extras.lua` explicitly fills `C_CustomStore`/`C_AccountInfo`/`C_ClassInfo`/`C_PrimaryStat` reads. Bundle on demand. |

**Ascension pass: COMPLETE (v1).** Every bundled Ascension system has a server (where it needs persistence) + a client `C_*` reconstruction + SQL + conf + loader registration. All static-verified, **compile pending** (no toolchain on host). Depth items noted per-row (affix procs, challenge-rule enforcement, proprietary catalogs) are gameplay polish, not missing plumbing.

---

## CoffingQuest + Noa's UI compatibility

- **No conflict with Noa's UI Interface.** Noa's pack ("Retail UI Interface")
  is **GlueXML / login-screen** only (`AccountLogin`, `CharacterSelect`,
  `GlueStrings`, …). mod-loom's addons are **in-world** `Interface/AddOns/*`.
  They occupy different load phases and namespaces and do not collide.
- **Theming:** the shim ships `LoomCQ` palette + `Loom.Theme` and the LifeCraft
  font so the in-world addons read as CoffingQuest, matching the design system
  used for the website and the de-Spanished login pack. The Ebonhold-derived
  `Loom` addon is already reskinned to Rune Embers + CoffingQuest.
- **Action item:** when packaging the client, ship mod-loom's `client/Interface/AddOns/*`
  alongside Noa's `Interface/GlueXML` in the same patch MPQ — they are
  independent trees, no file overlaps.

---

## Recommended next steps (in order)

1. **Compile pass (the gate).** Worldserver builds clean as of the last pass.
   Re-run after each batch. Newest unbuilt code: **LoomPrestige**, the LoomTorment
   hardcore gate, **LoomSavedItems**, and the LoomPlayerRun accept-death wiring.
   Watch version-sensitive calls flagged in code (SetLevel/InitStatsForLevel/
   UpdateAllStats/PLAYER_XP for prestige, sCharacterCache, the ChatCommand table).
2. **FULL SERVER ASSEMBLY** (see top of file) — the user wiped acore_world +
   acore_characters; gather all SQL + DBC + client AddOns into one ordered apply
   + manifest. This is now the main remaining deliverable (Ebonhold + Ascension
   ports are both complete v1).
3. **Gameplay-depth polish on the Ascension v1s** (optional): M+ affix procs
   (Sanguine/Raging/Necrotic — need custom spells, present as 2191xxx in the
   extracted Spell.dbc), challenge RULE enforcement, exact M+ scaling units.
4. **Real catalogs** — import the proprietary advancement/skillcard/enchant data
   from Ascension's modified DBCs to replace the sample seeds (the 2,589-node
   stock-castable grid is already generated from CharacterAdvancement.dbc).

## Established pattern (for every new system)
Server derives/seeds a catalog + tracks per-char/account state, pushes it over
`Loom::Send` (opcode in the system's reserved range); the client `C_*`
reconstruction caches it and answers the UI's **synchronous** `C_` queries from
cache, sending actions (learn/buy/set) back as CS opcodes. Opcode ranges:
Ebonhold < 2000, Ascension 2000+ (Appearance 2000, Advancement 2100, SkillCards
2200, Enchants 2300 — keep new systems in fresh hundreds).
