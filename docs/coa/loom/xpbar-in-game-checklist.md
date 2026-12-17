# Loom secondary XP bar — in-game checklist

Live login pass for `LoomXPBar.lua` (opcode 2968) against DragonUI, the base UI and an active
reputation bar. Nothing here was rendered by an agent.

## Preconditions

- `authserver.exe` + `worldserver.exe` from `C:\CoAC\Build\bin\RelWithDebInfo`, ports 3724/8085,
  `World Initialized` in `Server.log`.
- `Data/Patch-ZZZZSyn1.mpq` installed; `LoomBridge` enabled; loose `LoomXPBar.lua` equals the archive copy.
- Secondary class: Cylleria Shadowsong (Primalist / Mage, guid 11) or Drekthane Shadowsong
  (Necromancer / Death Knight, guid 9).

## 1. Load

1. `/run print(IsAddOnLoaded("LoomBridge"))` → `1`.
2. `/run print(LoomSecondaryXPBar:IsShown(), LoomSecondaryXPBar:GetWidth())` → `true`, a width.
3. Label: `Secondary Mage  |  Level <n>  |  <xp>/<next>`, or `Level <max> (max)`.

## 2. DragonUI

1. No faction watched: Loom bar sits directly above `DragonUI_XPBar` at the same width.
2. Watch a faction (Character → Reputation → select → *Show as XP bar*): bar moves above
   `DragonUI_RepBar`.
3. Unwatch the faction: bar returns above `DragonUI_XPBar` immediately.
4. Re-watch it (step 3 unwatched). On a **character level 80** DragonUI hides its XP bar, so the bar must
   stay above `DragonUI_RepBar`.
5. `/run local _,r,_,x,y=LoomSecondaryXPBar:GetPoint(1); print(r and r:GetName(), x, y)` → that frame,
   `0, 2`.
6. Retail style hides the `DragonUI_*` bars and reparents the native ones, so `GetPoint` then names
   `ReputationWatchBar` / `MainMenuExpBar`; Dragonflight style (default) names `DragonUI_*`.

## 3. Base UI

1. Disable `DragonUI` and `DragonUI_Options` at character select; log in with no faction watched: bar
   sits above `MainMenuExpBar` at its width.
2. Watch a faction: bar moves above `ReputationWatchBar`.
3. Unwatch: bar returns above `MainMenuExpBar`.
4. On a **character level 80** with no faction watched (both native bars hidden): bar falls back above
   `MainMenuBar` at width 220.

## 4. Progress

1. Kill a mob or turn in a quest: secondary XP rises by the native award and the text updates.
2. `.loomsecondaryxp 5000` (GM): bar advances; repeated awards level the secondary and change the label.
3. At the secondary maximum: label ends `(max)`, value 0, no overflow.
4. Wait 5 seconds or relog: level and XP persist (`loom_secondary_progress` row).
5. No secondary class: bar stays hidden (`2968` replies `0`).

## Failure triage

- No bar: `IsAddOnLoaded` nil → addon not loading (TOC / loose folder). With a secondary class, check
  `SELECT * FROM acore_characters.loom_secondary_progress WHERE guid=<guid>;` and SQL errors in
  `Errors.log`; addon frames are not in `Server.log`.
- Wrong anchor: `GetPoint(1)` names the frame; it must be `IsVisible` and have the greater `GetTop()`.
- One-pixel overlap: frame level is raised automatically; report the anchor name.

## Runtime state

- `worldserver.exe` is the worktree build (SHA-256 `22e39088…`), copied over the CoAC binary; previous
  binary `worldserver.exe.pre-20261203-loom-bak`. Both trees carry
  `modules/mod-loom-paragon/src/LoomSecondaryProgress.{h,cpp}`, `LoomXPBar.lua` and
  `data/sql/updates/pending_db_characters/rev_20261203_01_loom_secondary_progress.sql`; a rebuild
  picks up 2968 and the table.
- `Updates.EnableDatabases = 0` (restore `configs/worldserver.conf.pre-20261203-updates`);
  `Data/enUS/realmlist.wtf` = `100.88.231.73` (previous `realmlist.wtf.pre-20261203`); the migration is
  applied to `acore_characters`.
