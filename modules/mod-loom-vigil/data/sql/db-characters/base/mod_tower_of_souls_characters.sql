-- ============================================================================
-- mod-tower-of-souls — characters DB (per-character Tower progress).
--
-- One row per character (keyed by characters.guid):
--   best_wave : the highest wave this character has ever reached.
--   runs      : how many Tower runs this character has started.
--
-- Written by TowerOfSouls.cpp (RecordBestWave / IncrementRuns). The run itself
-- is tracked in-memory (process-local) and is intentionally NOT persisted —
-- a worldserver restart cleanly ends all in-flight runs.
-- ============================================================================

-- clean transition: drop the legacy pre-rename table + any stale new one
DROP TABLE IF EXISTS `character_tower_of_souls`;
DROP TABLE IF EXISTS `character_loom_vigil`;
CREATE TABLE IF NOT EXISTS `character_loom_vigil` (
  `guid`      INT UNSIGNED NOT NULL COMMENT 'characters.guid',
  `best_wave` INT UNSIGNED NOT NULL DEFAULT 0,
  `runs`      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='mod-tower-of-souls per-character progress';
