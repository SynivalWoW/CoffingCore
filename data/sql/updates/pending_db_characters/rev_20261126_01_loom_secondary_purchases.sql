-- The receipt is the grant. sequence_id preserves purchase order per pairing;
-- the rank key makes a replay of an owned rank a no-op instead of a second
-- charge, and operation_id supplies the request-level idempotency key.
CREATE TABLE IF NOT EXISTS `loom_secondary_purchase` (
  `guid` INT UNSIGNED NOT NULL,
  `secondary_class` TINYINT UNSIGNED NOT NULL,
  `sequence_id` INT UNSIGNED NOT NULL,
  `build_id` INT UNSIGNED NOT NULL,
  `source_class` TINYINT UNSIGNED NOT NULL,
  `entry_id` INT UNSIGNED NOT NULL,
  `rank_no` TINYINT UNSIGNED NOT NULL,
  `spell_id` INT UNSIGNED NOT NULL,
  `tab_id` INT UNSIGNED NOT NULL,
  `choice_group` INT UNSIGNED NOT NULL,
  `tp_cost` INT UNSIGNED NOT NULL,
  `ae_cost` INT UNSIGNED NOT NULL,
  `te_cost` INT UNSIGNED NOT NULL,
  `operation_id` CHAR(32) CHARACTER SET `ascii` COLLATE `ascii_bin` NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`guid`, `secondary_class`, `sequence_id`),
  UNIQUE KEY `uq_loom_secondary_purchase_rank`
    (`guid`, `secondary_class`, `source_class`, `entry_id`, `rank_no`),
  UNIQUE KEY `uq_loom_secondary_purchase_operation` (`operation_id`),
  CONSTRAINT `fk_loom_secondary_purchase_parent` FOREIGN KEY (`guid`)
    REFERENCES `loom_dual_class` (`guid`) ON DELETE CASCADE,
  CONSTRAINT `chk_loom_secondary_purchase_secondary` CHECK (`secondary_class` BETWEEN 1 AND 32),
  CONSTRAINT `chk_loom_secondary_purchase_source` CHECK (`source_class` BETWEEN 1 AND 32),
  CONSTRAINT `chk_loom_secondary_purchase_sequence` CHECK (`sequence_id` > 0),
  CONSTRAINT `chk_loom_secondary_purchase_rank` CHECK (`rank_no` BETWEEN 1 AND 5),
  CONSTRAINT `chk_loom_secondary_purchase_spell` CHECK (`spell_id` > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
