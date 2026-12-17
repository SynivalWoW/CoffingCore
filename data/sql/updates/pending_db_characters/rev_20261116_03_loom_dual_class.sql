CREATE TABLE IF NOT EXISTS `loom_dual_class` (
  `guid` INT UNSIGNED NOT NULL,
  `primary_class` TINYINT UNSIGNED NOT NULL,
  `secondary_class` TINYINT UNSIGNED NOT NULL,
  `revision` INT UNSIGNED NOT NULL,
  PRIMARY KEY (`guid`),
  CONSTRAINT `chk_loom_dual_class_primary` CHECK (`primary_class` BETWEEN 1 AND 32),
  CONSTRAINT `chk_loom_dual_class_secondary` CHECK (`secondary_class` <= 32 AND `secondary_class` <> `primary_class`),
  CONSTRAINT `chk_loom_dual_class_revision` CHECK (`revision` > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
