-- mod-loom — DK level-1 start: per-character "already processed" flag.
-- Self-healed at startup by LoomDkStart.cpp; shipped here for clean installs. No USE statement.
CREATE TABLE IF NOT EXISTS `character_loom_dkstart` (
  `guid` INT UNSIGNED NOT NULL,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
