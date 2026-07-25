-- mod-loom — Character Advancement (Ascension grid) per-character state (characters DB).
--
-- character_loom_advancement : every grid entry a character has learned — current
--   rank plus the `locked` flag (lock protects an entry from unlearn / mass-respec).
--   Catalog lives in the world DB (mod_loom_advancement_entries / _entry_spells);
--   AE/TE currency is items 1278048 / 1278049, flagged as 3.3.5a currency tokens
--   (BagFamily=8192) so they live in the character-sheet Currency tab, not the
--   bags — CurrencyTypes 901/902 (mod_loom_items_world.sql).
-- character_loom_advancement_state : essence-grant bookkeeping — the highest level
--   for which the per-level AE/TE grants have been paid out (covers the one-time
--   backfill on first login and per-level-up grants; lowered on a run reset so the
--   climb back up pays out again).
CREATE TABLE IF NOT EXISTS `character_loom_advancement` (
  `guid`      INT UNSIGNED     NOT NULL,
  `entry_id`  INT UNSIGNED     NOT NULL,
  `rank`      TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `locked`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `entry_id`),
  KEY `idx_guid_locked` (`guid`, `locked`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_advancement_state` (
  `guid`           INT UNSIGNED NOT NULL,
  `granted_level`  INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
