-- mod-loom — Loot Filter: account-wide rule payload (9 toggles + 13 per-category actions, serialized).
-- Self-healed at startup by LoomLootFilter.cpp; shipped here for clean installs. No USE statement.
CREATE TABLE IF NOT EXISTS `account_loom_lootfilter` (
  `account_id` INT UNSIGNED NOT NULL,
  `payload`    TEXT,
  PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
