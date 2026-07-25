-- mod-loom — spell_dbc schema widening. The "aaa" prefix sorts this FIRST among the module's
-- db-world/base files so it runs BEFORE any spell_dbc data import (advancement / ascendance / custom /
-- mystic / echo ...). Stock spell_dbc defines AuraDescription_Lang_enUS as varchar(550), but Ascension's
-- ported aura descriptions can exceed that (ERROR 1406 "Data too long" on import). Widen it to TEXT —
-- matching Description_Lang_enUS, which is already TEXT. Guarded + idempotent (only alters when the
-- column exists and is not already TEXT), so it is a no-op on fresh installs and on re-apply.
SET @col := (SELECT DATA_TYPE FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'spell_dbc'
               AND COLUMN_NAME = 'AuraDescription_Lang_enUS');
SET @sql := IF(@col IS NOT NULL AND @col <> 'text',
  'ALTER TABLE `spell_dbc` MODIFY COLUMN `AuraDescription_Lang_enUS` TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL',
  'DO 0');
PREPARE _w FROM @sql;
EXECUTE _w;
DEALLOCATE PREPARE _w;
