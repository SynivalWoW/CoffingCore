CREATE TABLE IF NOT EXISTS `loom_progress_debit` (
  `operation_id` CHAR(32) CHARACTER SET `ascii` COLLATE `ascii_bin` NOT NULL,
  `actor_guid` INT UNSIGNED NOT NULL,
  `scope` TINYINT UNSIGNED NOT NULL COMMENT '0 character, 1 account',
  `owner` INT UNSIGNED NOT NULL,
  `amount` BIGINT UNSIGNED NOT NULL,
  `purpose` VARCHAR(64) CHARACTER SET `ascii` COLLATE `ascii_bin` NOT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`operation_id`),
  KEY `idx_loom_progress_debit_owner` (`scope`, `owner`, `created_at`),
  KEY `idx_loom_progress_debit_perk` (`actor_guid`, `purpose`),
  CONSTRAINT `chk_loom_progress_debit_scope` CHECK (`scope` IN (0, 1)),
  CONSTRAINT `chk_loom_progress_debit_amount` CHECK (`amount` > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
