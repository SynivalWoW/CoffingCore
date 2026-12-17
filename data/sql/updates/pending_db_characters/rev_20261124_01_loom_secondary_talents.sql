-- Secondary choices only. Removing the parent (including character deletion)
-- removes every retained secondary specialization for that character.
CREATE TABLE IF NOT EXISTS `loom_secondary_talent_spec` (
  `guid` INT UNSIGNED NOT NULL,
  `secondary_class` TINYINT UNSIGNED NOT NULL,
  `spec_id` INT UNSIGNED NOT NULL,
  `revision` INT UNSIGNED NOT NULL,
  PRIMARY KEY (`guid`, `secondary_class`),
  CONSTRAINT `fk_loom_secondary_spec_parent` FOREIGN KEY (`guid`)
    REFERENCES `loom_dual_class` (`guid`) ON DELETE CASCADE,
  CHECK (`secondary_class` BETWEEN 1 AND 32 AND `spec_id` > 0 AND `revision` > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
