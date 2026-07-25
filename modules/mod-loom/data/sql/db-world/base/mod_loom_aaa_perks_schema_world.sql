-- mod_loom_perks `required_tab` schema migration (Perks reusable SPEC GATE).
-- Adds the talent-tab bitmask that additionally gates a perk's EFFECT on the char's CURRENT spec
-- (bit0=tab0,bit1=tab1,bit2=tab2; 0 = no spec requirement). class_mask cannot express a spec.
-- 'aaa_perks' sorts BEFORE 'perks' so the column exists before mod_loom_perks_world.sql's INSERT names it.
-- Idempotent + MySQL-8.4-safe + AC-auto-updater-safe (SET @/PREPARE guard, INFORMATION_SCHEMA-probed).

-- (1) Fresh rig: ensure the table can exist with the column (CREATE mirrors mod_loom_perks_world.sql).
CREATE TABLE IF NOT EXISTS `mod_loom_perks` (
  `perk_id` INT NOT NULL,
  `category` VARCHAR(16) NOT NULL,
  `name` VARCHAR(128) NOT NULL,
  `icon` VARCHAR(128) NOT NULL DEFAULT '',
  `class_mask` INT NOT NULL DEFAULT 0,
  `max_rank` TINYINT NOT NULL DEFAULT 10,
  `effect_spell_id` INT NOT NULL DEFAULT 0,
  `effect_status` VARCHAR(16) NOT NULL DEFAULT 'reuse',
  `capstone_spell_id` INT NOT NULL DEFAULT 0,
  `required_tab` INT NOT NULL DEFAULT 0,
  `unlock_task_id` INT DEFAULT NULL,
  `source` VARCHAR(24) NOT NULL DEFAULT '',
  `sort` INT NOT NULL DEFAULT 0,
  PRIMARY KEY (`perk_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- (2) Existing rig created before the spec gate: add the column (guarded; harmless 'SELECT 1' else branch).
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_perks' AND COLUMN_NAME='required_tab');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_perks` ADD COLUMN `required_tab` INT NOT NULL DEFAULT 0 AFTER `capstone_spell_id`','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
