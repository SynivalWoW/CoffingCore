-- mod-loom — In-game NPC Creator (Phase 1) custom-NPC store (WORLD DB).
--
-- One row per player-race "mirror image" creature the GM builds in-game. `entry`
-- doubles as the creature_template entry the module registers at runtime, so it is
-- constrained to the reserved 610000-619999 band (design A3; nothing else uses it).
-- The stored appearance bytes feed the SMSG_MIRRORIMAGE_DATA packet LoomNpcCreator
-- sends for these creatures; base_display is the CreatureDisplayInfo placeholder
-- model the runtime creature_template carries (from GetPlayerInfo by gender).
--
-- MySQL 8.4 safe (InnoDB, utf8mb4, plain DDL).
CREATE TABLE IF NOT EXISTS `loom_custom_npc` (
  `entry`        INT UNSIGNED      NOT NULL,
  `name`         VARCHAR(100)      NOT NULL DEFAULT '',
  `race`         TINYINT UNSIGNED  NOT NULL DEFAULT 1,
  `gender`       TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  `skin`         TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  `face`         TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  `hairStyle`    TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  `hairColor`    TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  `facialHair`   TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  `base_display` INT UNSIGNED      NOT NULL DEFAULT 0,
  `scale`        FLOAT             NOT NULL DEFAULT 1,
  PRIMARY KEY (`entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ── Phase 2 (EQUIPMENT) columns ───────────────────────────────────────────────
-- 11 armor DISPLAY ids (head..tabard) feed the SMSG_MIRRORIMAGE_DATA packet.
-- 3 weapon ITEM ENTRIES (mainhand/offhand/ranged) feed UNIT_VIRTUAL_ITEM_SLOT_ID.
--
-- CREATE TABLE IF NOT EXISTS above will NOT add these to a table that already
-- exists from Phase 1, so every column is added with an information_schema-guarded
-- PREPARE/EXECUTE/DEALLOCATE block (idempotent + MySQL 8.4 safe — no ADD COLUMN IF
-- NOT EXISTS, which 8.x rejects).

-- helper macro per column: only ALTER when the column is absent.
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_head');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_head` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_shoulders');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_shoulders` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_body');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_body` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_chest');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_chest` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_waist');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_waist` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_legs');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_legs` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_feet');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_feet` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_wrists');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_wrists` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_hands');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_hands` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_back');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_back` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'eq_tabard');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `eq_tabard` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- weapon ITEM ENTRIES (render via creature virtual item slots; client resolves
-- item entry -> display from itemcache).
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'wp_mainhand');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `wp_mainhand` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'wp_offhand');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `wp_offhand` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'wp_ranged');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `wp_ranged` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- ── Phase 4 (BEHAVIOR / STATS) columns ────────────────────────────────────────
-- creature_template fields surfaced by the editor's Stats + Behavior tabs.
-- (`scale` already exists from Phase 1 — not re-added here.)
-- Same information_schema-guarded PREPARE/EXECUTE/DEALLOCATE idempotent pattern as
-- Phase 2 (MySQL 8.4 safe — no ADD COLUMN IF NOT EXISTS). `rank` is a MySQL keyword
-- so it is backticked everywhere.

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'minlevel');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `minlevel` SMALLINT UNSIGNED NOT NULL DEFAULT 1', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'maxlevel');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `maxlevel` SMALLINT UNSIGNED NOT NULL DEFAULT 1', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'faction');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `faction` SMALLINT UNSIGNED NOT NULL DEFAULT 35', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'unit_class');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `unit_class` TINYINT UNSIGNED NOT NULL DEFAULT 1', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'npc_type');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `npc_type` TINYINT UNSIGNED NOT NULL DEFAULT 7', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'rank');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `rank` TINYINT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'health_mod');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `health_mod` FLOAT NOT NULL DEFAULT 1', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'mana_mod');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `mana_mod` FLOAT NOT NULL DEFAULT 1', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'npcflag');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `npcflag` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'ai_name');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `ai_name` VARCHAR(64) NOT NULL DEFAULT ''''', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'gossip_menu_id');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `gossip_menu_id` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'movement_type');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `movement_type` TINYINT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'loom_custom_npc' AND COLUMN_NAME = 'flags_extra');
SET @s := IF(@c = 0, 'ALTER TABLE `loom_custom_npc` ADD COLUMN `flags_extra` INT UNSIGNED NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE stmt FROM @s; EXECUTE stmt; DEALLOCATE PREPARE stmt;
