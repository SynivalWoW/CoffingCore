-- Upgrade pre-2026 character_nemesis rows; base schema already includes these columns.
--
-- NOTE: The auto-updater applies a module's base/ and updates/ folders in one
-- filename-sorted batch. This dated file sorts BEFORE nemesis_system.sql (the
-- base table), so on a fresh install the table does not exist yet when this
-- runs. Every change below is therefore guarded on the table existing as well:
-- when it is absent there are no legacy rows to upgrade and the base file will
-- create the complete, up-to-date schema, making this update a correct no-op.

SET @tbl_exists := (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.TABLES
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'character_nemesis'
);

SET @col_exists := (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'character_nemesis'
      AND COLUMN_NAME = 'zone_id'
);
SET @sql := IF(@tbl_exists = 1 AND @col_exists = 0,
    'ALTER TABLE `character_nemesis` ADD COLUMN `zone_id` int unsigned NOT NULL DEFAULT 0 AFTER `map_id`',
    'SELECT 1'
);
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

SET @col_exists := (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'character_nemesis'
      AND COLUMN_NAME = 'last_seen_at'
);
SET @sql := IF(@tbl_exists = 1 AND @col_exists = 0,
    'ALTER TABLE `character_nemesis` ADD COLUMN `last_seen_at` int unsigned NOT NULL DEFAULT 0 AFTER `last_victim_guid`',
    'SELECT 1'
);
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

SET @idx_exists := (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.STATISTICS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'character_nemesis'
      AND INDEX_NAME = 'idx_character_nemesis_last_seen'
);
SET @sql := IF(@tbl_exists = 1 AND @idx_exists = 0,
    'ALTER TABLE `character_nemesis` ADD KEY `idx_character_nemesis_last_seen` (`last_seen_at`)',
    'SELECT 1'
);
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
