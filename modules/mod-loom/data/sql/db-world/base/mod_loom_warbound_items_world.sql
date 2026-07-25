-- mod-loom — Warbands Phase 5: Warbound Until Equipped catalog (world DB, content-authored).
--
-- mod_loom_warbound_items : an item_entry present here is Warbound-eligible — stays
--   unbound in bags or the account-wide instanced store (account_loom_warband_instanced)
--   until first equipped, at which point LoomWarboundItems.cpp's OnPlayerEquip hook
--   locks it (soulbind) to that character, exactly like stock Bind-on-Equip. Empty by
--   default — seeding the curated starting set is a content-authoring task, separate
--   from the engine (see COFFINGQUEST_WARBANDS_PLAN.md §3.2 / §8).
CREATE TABLE IF NOT EXISTS `mod_loom_warbound_items` (
  `item_entry`  INT UNSIGNED NOT NULL,
  PRIMARY KEY (`item_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
