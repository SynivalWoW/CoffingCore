CREATE TABLE IF NOT EXISTS `loom_progress_wallet` (
  `scope` TINYINT UNSIGNED NOT NULL COMMENT '0 character, 1 account',
  `owner` INT UNSIGNED NOT NULL,
  `earned_xp` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `spent_xp` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`scope`, `owner`),
  CONSTRAINT `chk_loom_progress_wallet_scope` CHECK (`scope` IN (0, 1)),
  CONSTRAINT `chk_loom_progress_wallet_spent` CHECK (`spent_xp` <= (`earned_xp` DIV 10))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `loom_progress_mode` (
  `guid` INT UNSIGNED NOT NULL,
  `mode` TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 character, 1 account',
  PRIMARY KEY (`guid`),
  CONSTRAINT `chk_loom_progress_mode` CHECK (`mode` IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
