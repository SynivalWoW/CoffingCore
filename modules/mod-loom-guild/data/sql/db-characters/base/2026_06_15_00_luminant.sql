-- Path to Luminant — track the infinite post-25 Luminant level on loom_guild_progress.
-- Characters DB (acore_characters / Acpb_characters). No USE; MySQL-safe guarded ALTER.
SET @s := (SELECT COUNT(*) FROM information_schema.COLUMNS
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_guild_progress'
             AND COLUMN_NAME = 'luminant_level');
SET @q := IF(@s = 0,
  'ALTER TABLE `loom_guild_progress` ADD COLUMN `luminant_level` INT UNSIGNED NOT NULL DEFAULT 0 AFTER `level`',
  'DO 0');
PREPARE st FROM @q; EXECUTE st; DEALLOCATE PREPARE st;
