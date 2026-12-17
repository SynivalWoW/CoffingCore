-- Only learned meeting stones live here. Learned flight paths remain in the
-- native PlayerTaxi mask and must never be inferred from this table.
CREATE TABLE IF NOT EXISTS `loom_checkpoint_discovery` (
  `guid` INT UNSIGNED NOT NULL,
  `checkpoint_id` INT UNSIGNED NOT NULL,
  `discovered_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`guid`, `checkpoint_id`),
  KEY `idx_loom_checkpoint_discovery_checkpoint` (`checkpoint_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
