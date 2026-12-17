-- Hero progression is per character and independent of the Loom wallet mode.
-- earned_xp stores raw awarded XP; spendable Hero Threads are earned_xp DIV 10
-- minus spent_xp. Backfill only the character wallet: account-mode XP has no
-- per-character attribution, and wallet spending must not become Hero spending.
CREATE TABLE IF NOT EXISTS `loom_hero_progress` (
  `guid` INT UNSIGNED NOT NULL,
  `earned_xp` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `spent_xp` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `last_debit_id` CHAR(32) CHARACTER SET `ascii` COLLATE `ascii_bin` NULL DEFAULT NULL
    COMMENT 'Transaction-local guard linking a Hero debit to its receipt',
  PRIMARY KEY (`guid`),
  CONSTRAINT `chk_loom_hero_progress_spent` CHECK (`spent_xp` <= (`earned_xp` DIV 10))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `loom_hero_progress` (`guid`, `earned_xp`, `spent_xp`)
SELECT `owner`, `earned_xp`, 0 FROM `loom_progress_wallet` WHERE `scope` = 0
ON DUPLICATE KEY UPDATE
  `earned_xp` = GREATEST(`loom_hero_progress`.`earned_xp`, VALUES(`earned_xp`));
