-- mod-loom — Item Tracker: account-wide wishlist of item entries (alert on loot).
-- Self-healed at startup by LoomItemTracker.cpp; shipped here for clean installs. No USE statement.
CREATE TABLE IF NOT EXISTS `account_loom_tracker` (
  `account_id` INT UNSIGNED NOT NULL,
  `item_entry` INT UNSIGNED NOT NULL,
  PRIMARY KEY (`account_id`,`item_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
