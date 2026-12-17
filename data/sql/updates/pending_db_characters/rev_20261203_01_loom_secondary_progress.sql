-- The secondary class has its own level and XP bar. It advances from the same
-- XP awards as the native character, including awards routed through GiveXP at
-- the level cap. Quest XP converted to money at the cap and exploration XP
-- discarded at the cap do not advance it. A row is created lazily on the first
-- login with an active secondary class.
CREATE TABLE IF NOT EXISTS `loom_secondary_progress` (
  `guid` INT UNSIGNED NOT NULL,
  `class_id` TINYINT UNSIGNED NOT NULL,
  `level` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `xp` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`guid`, `class_id`),
  CONSTRAINT `chk_loom_secondary_progress_class` CHECK (`class_id` BETWEEN 1 AND 32),
  CONSTRAINT `chk_loom_secondary_progress_level` CHECK (`level` BETWEEN 1 AND 255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
