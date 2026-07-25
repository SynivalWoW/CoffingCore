-- mod-loom — Item Attunement: RE-KEY from ACCOUNT-wide to PER-CHARACTER.
--
-- WHY (user decision 2026-07-17):
--   Attunement was account-keyed (`account_loom_attunement` PK (account_id,item_entry)) while
--   Dual-Class is character-keyed (`dualclass_character.guid`). Dual-Class activation wipes all
--   attunements — on an account-keyed table that would nuke EVERY character on the account and
--   destroy the 50%-attunement gate the player's other characters had earned. Circular by
--   construction. Attunement is therefore re-keyed per-character; the gate and the wipe are then
--   both character-scoped and coherent.
--
--   This also changes live gameplay semantics: attuning on one character NO LONGER benefits the
--   account's other characters. That is intended (Synastria-style per-character attunement).
--
-- MIGRATION SEMANTICS (chosen so nobody loses earned progress):
--   Each account's attuned set is COPIED to EVERY character on that account. After this, each
--   character owns an identical starting set and they diverge from here on.
--   NOTE: this multiplies rows by characters-per-account (3,353 account rows -> N x that).
--
-- The OLD `account_loom_attunement` table is deliberately KEPT (not dropped) as the rollback path.
-- Do not drop it until the re-key is confirmed good in-game.
--
-- MySQL 8.0.46 — NOT MariaDB. `ADD COLUMN IF NOT EXISTS` is MariaDB-only and has boot-failed
-- worldserver twice on this project; use INFORMATION_SCHEMA + PREPARE guards only.
-- Load AFTER mod_loom_attunement_characters.sql / mod_loom_attunement_tier_characters.sql.

CREATE TABLE IF NOT EXISTS `character_loom_attunement` (
  `guid`        INT UNSIGNED NOT NULL,
  `item_entry`  INT UNSIGNED NOT NULL,
  `progress`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `forged_tier` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`,`item_entry`),
  KEY `idx_guid` (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- One-time fan-out. Idempotent: only runs when the new table is still empty AND the old table
-- exists. Re-running after players have diverged would otherwise hand every alt the old account
-- set again (and, worse, re-grant sets to characters created after the migration).
SET @already    := (SELECT COUNT(*) FROM `character_loom_attunement`);
SET @old_exists := (SELECT COUNT(*) FROM information_schema.TABLES
                    WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'account_loom_attunement');

SET @q := IF(@already = 0 AND @old_exists = 1,
  'INSERT IGNORE INTO `character_loom_attunement` (`guid`,`item_entry`,`progress`,`forged_tier`)
     SELECT c.`guid`, a.`item_entry`, a.`progress`, a.`forged_tier`
       FROM `account_loom_attunement` a
       JOIN `characters` c ON c.`account` = a.`account_id`',
  'SELECT 1');
PREPARE s FROM @q; EXECUTE s; DEALLOCATE PREPARE s;

-- Catalog versioning for the gate denominator. The "% of all attunable items" gate is computed
-- against a class-scoped catalog derived from item_template, so the denominator MOVES whenever
-- item_template is re-imported — silently re-tuning the 50% gate under players. Persist the last
-- computed total; LoomAttunement warns on boot when it drifts beyond Loom.Attunement.Gate.DriftWarnPct.
CREATE TABLE IF NOT EXISTS `loom_attunable_catalog_meta` (
  `id`           TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `total`        INT UNSIGNED NOT NULL DEFAULT 0,
  `computed_at`  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
