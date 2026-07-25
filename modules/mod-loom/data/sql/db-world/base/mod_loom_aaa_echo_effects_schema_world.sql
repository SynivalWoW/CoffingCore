-- mod-loom — mod_loom_echo_effects SCHEMA migration. MUST run FIRST (filename sorts 'aaa_echo' before every
-- echo/tree file on the AC auto-updater, and is SOURCEd early in apply_world.sql). The engine self-heals these
-- columns in LoomEchoEffects.cpp::LoadSpecs, but that runs at WORLDSERVER STARTUP — AFTER the DB-update phase
-- applies the tree SQLs. So a Driver-2/4 tree (e.g. mod_loom_zz_astromancer_world.sql) that INSERTs `pool_spell`
-- hit ERROR 1054 (Unknown column) because the column didn't exist yet at import time. This file guarantees the
-- FULL schema before any tree INSERT. Idempotent + MySQL-8.4-safe + AC-auto-updater-safe: no client-only
-- directives, no stored procs (the updater splits on ';'), no MariaDB-only column syntax — uses the
-- SET @/PREPARE column guard (mirrors mod_loom_aaa_spell_dbc_schema_world.sql). No USE statement.

-- (1) Fresh rig: born complete. (Existing rig: no-op here; columns added by the guarded ALTERs in (2).)
CREATE TABLE IF NOT EXISTS `mod_loom_echo_effects` (
  `spell_id` INT UNSIGNED NOT NULL,
  `kind` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `effect` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `eff_index` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `school` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `target` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `radius` FLOAT NOT NULL DEFAULT 0,
  `icd_ms` INT UNSIGNED NOT NULL DEFAULT 0,
  `proc_chance` INT UNSIGNED NOT NULL DEFAULT 0,
  `low_hp_pct` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `low_hp_mult` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `crit_only` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `combat_only` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `stack_scale` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `k_flat` FLOAT NOT NULL DEFAULT 0,
  `k_ap` FLOAT NOT NULL DEFAULT 0,
  `k_sp` FLOAT NOT NULL DEFAULT 0,
  `k_maxhp` FLOAT NOT NULL DEFAULT 0,
  `k_proc` FLOAT NOT NULL DEFAULT 0,
  `k_stat` FLOAT NOT NULL DEFAULT 0,
  `stat_idx` TINYINT NOT NULL DEFAULT -1,
  `trigger_spell` INT UNSIGNED NOT NULL DEFAULT 0,
  `amplitude_ms` INT UNSIGNED NOT NULL DEFAULT 0,
  `proc_event` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `hit_mask` INT UNSIGNED NOT NULL DEFAULT 0,
  `power_type` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `per_amount` INT UNSIGNED NOT NULL DEFAULT 0,
  `mark_spell` INT UNSIGNED NOT NULL DEFAULT 0,
  `k_mark` FLOAT NOT NULL DEFAULT 0,
  `k_leech` FLOAT NOT NULL DEFAULT 0,
  `pool_spell` INT UNSIGNED NOT NULL DEFAULT 0,
  `pool_cost` INT UNSIGNED NOT NULL DEFAULT 0,
  `feed_mask` INT UNSIGNED NOT NULL DEFAULT 0,
  `pendulum_aura` INT UNSIGNED NOT NULL DEFAULT 0,
  `pole_n` TINYINT UNSIGNED NOT NULL DEFAULT 3,
  `shift_amount` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `pole_a_school` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `pole_b_school` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `pole_a_helper` INT UNSIGNED NOT NULL DEFAULT 0,
  `pole_b_helper` INT UNSIGNED NOT NULL DEFAULT 0,
  `comment` VARCHAR(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- (2) Existing rig created before Driver 1/2/4: add any missing column (guarded). Named INSERTs in the trees
--     map by name + the engine SELECT is by-name, so end-position is fine. ELSE branch = harmless 'SELECT 1'.
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='mark_spell');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `mark_spell` INT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='k_mark');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `k_mark` FLOAT NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='k_leech');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `k_leech` FLOAT NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pool_spell');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pool_spell` INT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pool_cost');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pool_cost` INT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='feed_mask');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `feed_mask` INT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pendulum_aura');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pendulum_aura` INT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_n');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_n` TINYINT UNSIGNED NOT NULL DEFAULT 3','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='shift_amount');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `shift_amount` TINYINT UNSIGNED NOT NULL DEFAULT 1','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_a_school');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_a_school` TINYINT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_b_school');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_b_school` TINYINT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_a_helper');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_a_helper` INT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_b_helper');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_b_helper` INT UNSIGNED NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;

-- (3) Companion engine tables a tree may INSERT into during import (defensive; engine also self-heals at startup).
CREATE TABLE IF NOT EXISTS `mod_loom_echo_trigger_names` (
  `spell_id` INT UNSIGNED NOT NULL,
  `trigger_name` VARCHAR(100) NOT NULL,
  PRIMARY KEY (`spell_id`,`trigger_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE TABLE IF NOT EXISTS `mod_loom_echo_pendulum_names` (
  `spell_id` INT UNSIGNED NOT NULL,
  `trigger_name` VARCHAR(100) NOT NULL,
  `sign` TINYINT NOT NULL DEFAULT 1,
  PRIMARY KEY (`spell_id`,`trigger_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
