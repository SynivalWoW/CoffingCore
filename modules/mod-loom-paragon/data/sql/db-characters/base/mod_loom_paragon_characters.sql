-- LoomParagon — character-DB schema (rebuild on the Design System model)
-- Apply to: characters database
-- Replaces the grid-era tables (character_paragon, character_paragon_nodes).
-- node_id is now the procedural graph's string id (e.g. 'w0_s2_3', 'start').
CREATE TABLE IF NOT EXISTS `character_paragon_embers` (
  `guid`          INT UNSIGNED      NOT NULL,
  `embers`        INT UNSIGNED      NOT NULL DEFAULT 48,
  `total_earned`  INT UNSIGNED      NOT NULL DEFAULT 48,
  `capacity`      INT UNSIGNED      NOT NULL DEFAULT 120,
  `reset_count`   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `alloc_version` INT UNSIGNED      NOT NULL DEFAULT 0,
  `dirty`         TINYINT UNSIGNED  NOT NULL DEFAULT 0,  -- set by AIO Lua on change; C++ polls + clears to re-apply stats
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_paragon_alloc` (
  `guid`       INT UNSIGNED     NOT NULL,
  `class_id`   TINYINT UNSIGNED NOT NULL,
  `node_id`    VARCHAR(32)      NOT NULL,
  `stat_type`  TINYINT UNSIGNED NOT NULL DEFAULT 0,  -- ParagonStatType (0 = flavor/no-stat)
  `stat_value` FLOAT            NOT NULL DEFAULT 0,
  `stat_mode`  TINYINT UNSIGNED NOT NULL DEFAULT 0,  -- 0 = flat, 1 = percent
  PRIMARY KEY (`guid`, `class_id`, `node_id`),
  KEY `idx_guid_class` (`guid`, `class_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_paragon_glyphs` (
  `guid`     INT UNSIGNED     NOT NULL,
  `class_id` TINYINT UNSIGNED NOT NULL,
  `node_id`  VARCHAR(32)      NOT NULL,  -- the jewel/socket node the glyph sits in
  `glyph_id` SMALLINT UNSIGNED NOT NULL,
  PRIMARY KEY (`guid`, `class_id`, `node_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Guild Hub (Phase 4): one row per guild; track tiers + last reward timestamp.
CREATE TABLE IF NOT EXISTS `guild_hub_data` (
  `guild_id`          INT UNSIGNED     NOT NULL,
  `track_crafting`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `track_alchemy`     TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `track_smithing`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `track_enchanting`  TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `track_treasury`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `last_reward_time`  BIGINT UNSIGNED  NOT NULL DEFAULT 0,
  PRIMARY KEY (`guild_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ── migration from the grid-era module (run once; safe if tables are absent) ──
-- The old character_paragon_nodes used integer node_ids on a 7x7 grid that do
-- not map onto the new procedural graph, so allocations are reset. Unspent
-- currency is carried over into the new ember pool.
-- The legacy table is referenced only inside a dynamic statement, so it is
-- parsed/executed ONLY when it actually exists. On a fresh DB this is a no-op
-- (avoids SQL error 1146 "Table 'character_paragon' doesn't exist").
SET @cp_has_legacy := (SELECT COUNT(*) FROM information_schema.tables
                       WHERE table_schema = DATABASE() AND table_name = 'character_paragon');
SET @cp_mig := IF(@cp_has_legacy > 0,
  'INSERT IGNORE INTO `character_paragon_embers` (guid, embers, total_earned, capacity)
     SELECT guid, LEAST(paragon_points, 120), GREATEST(total_points_earned, 48), 120
     FROM `character_paragon`',
  'DO 0');
PREPARE cp_stmt FROM @cp_mig;
EXECUTE cp_stmt;
DEALLOCATE PREPARE cp_stmt;

-- Drop the grid tables once migrated (uncomment to finalize):
-- DROP TABLE IF EXISTS `character_paragon_nodes`;
-- DROP TABLE IF EXISTS `character_paragon`;
