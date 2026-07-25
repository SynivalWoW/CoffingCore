-- mod-loom — mod_loom_perk_ranks NUMERIC-COLUMN schema migration (Perks Phase 1).
-- Adds the per-rank NUMERIC effect columns the engine PREFERS over the donor-aura x rank fallback:
--   `effect_amount` BIGINT   — the literal magnitude for this rank (e.g. rating points, a permille pct, a flat int).
--   `effect_kind`   VARCHAR  — how to read effect_amount: 'rating' / 'pct' / 'flat' / 'spell' / '' (none -> fallback).
--
-- WHY 'aaa' + this guard: the perk CATALOG ships as db-world/base SQL applied by the AzerothCore auto-updater
-- during the DB-update phase. mod_loom_perk_ranks_world.sql's INSERT lists these new columns by name, so on an
-- EXISTING rig (table created before Phase 1) that INSERT would ERROR 1054 (Unknown column) unless the columns
-- already exist. The 'aaa_perk_ranks' filename sorts BEFORE 'perk_ranks' on the updater's filename sort, so this
-- runs first. Mirrors mod_loom_aaa_echo_effects_schema_world.sql / mod_loom_aaa_spell_dbc_schema_world.sql.
--
-- Idempotent + MySQL-8.4-safe + AC-auto-updater-safe: SET @/PREPARE column guard (NO MariaDB `IF NOT EXISTS`
-- on ADD COLUMN, NO stored procs — the updater splits on ';'), INFORMATION_SCHEMA-probed. No USE statement.

-- (1) Fresh rig: born complete (mirrors the CREATE in mod_loom_perk_ranks_world.sql + the two new columns).
CREATE TABLE IF NOT EXISTS `mod_loom_perk_ranks` (
  `perk_id` INT NOT NULL,
  `rank` TINYINT NOT NULL,
  `xp_cost` BIGINT NOT NULL,
  `effect_spell_id` INT NOT NULL DEFAULT 0,
  `note` VARCHAR(64) NOT NULL DEFAULT '',
  `effect_amount` BIGINT NOT NULL DEFAULT 0,
  `effect_kind` VARCHAR(16) NOT NULL DEFAULT '',
  PRIMARY KEY (`perk_id`,`rank`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- (2) Existing rig created before Phase 1: add either missing column (guarded; harmless 'SELECT 1' else branch).
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_perk_ranks' AND COLUMN_NAME='effect_amount');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_perk_ranks` ADD COLUMN `effect_amount` BIGINT NOT NULL DEFAULT 0','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_perk_ranks' AND COLUMN_NAME='effect_kind');
SET @s := IF(@c=0,'ALTER TABLE `mod_loom_perk_ranks` ADD COLUMN `effect_kind` VARCHAR(16) NOT NULL DEFAULT ''''','SELECT 1');
PREPARE _a FROM @s; EXECUTE _a; DEALLOCATE PREPARE _a;
