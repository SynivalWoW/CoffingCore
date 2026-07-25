-- mod-loom — Resource Bank: account-wide fungible item VAULT (the Synastria "Resource Bank").
-- Forked from the reagent bank; stores ANY stackable/non-bound/non-quest/non-conjured item by entry,
-- bucketed client-side by item_class. Self-healed at startup by LoomResourceBank.cpp
-- (OnBeforeConfigLoad CREATE TABLE IF NOT EXISTS); shipped here for clean installs / from-base rebuilds.
-- No USE statement (dual acore_*/Acpb_* portability).
CREATE TABLE IF NOT EXISTS `account_loom_vault` (
  `account_id` INT UNSIGNED NOT NULL,
  `item_entry` INT UNSIGNED NOT NULL,
  `item_class` INT UNSIGNED NOT NULL DEFAULT 0,
  `subclass`   INT UNSIGNED NOT NULL DEFAULT 0,
  `count`      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`,`item_entry`),
  KEY `idx_acct_class` (`account_id`,`item_class`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
