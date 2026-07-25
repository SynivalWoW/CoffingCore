-- =====================================================================
-- mod-dualclass : ACTIVATION (player-facing unlock) — CHARACTERS DB
-- Target: acore_characters (MySQL 8.0.46 — NO MariaDB syntax; this project
-- has boot-failed worldserver twice on `ADD COLUMN IF NOT EXISTS`).
-- =====================================================================
--
-- Dual-Class is unlocked by an ATTUNEMENT gate (50% of the player's class-usable
-- attunable items) and ACTIVATION IS DESTRUCTIVE BY DESIGN (user, 2026-07-17):
--   • wipes ALL of the activating character's attunements
--   • resets the character to level 1 (a prestige-style reset, but explicitly NOT a
--     real prestige — it must not bump the account's prestige_rank)
--   • resets completed quests
--   • KEEPS reputations and currencies
--
-- Because that deletes real, earned progress, every activation is SNAPSHOTTED here
-- FIRST. This table is the ONLY undo path — treat it as load-bearing, not as a log.
-- ---------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS `dualclass_activation_log` (
  `id`              INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `guid`            INT UNSIGNED NOT NULL,
  `account_id`      INT UNSIGNED NOT NULL,
  `activated_at`    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `gate_pct`        FLOAT NOT NULL DEFAULT 0 COMMENT 'attunement gate %% at activation time',
  `level_before`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `primary_class`   TINYINT UNSIGNED NOT NULL,
  `secondary_class` TINYINT UNSIGNED NOT NULL,
  `attuned_count`   INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'rows in attuned_blob',
  `attuned_blob`    MEDIUMTEXT NULL COMMENT 'entry:progress:forged_tier; ... the wiped attunement set',
  `quests_count`    INT UNSIGNED NOT NULL DEFAULT 0,
  `quests_blob`     MEDIUMTEXT NULL COMMENT 'space-separated rewarded quest ids that were reset',
  `restored_at`     TIMESTAMP NULL DEFAULT NULL COMMENT 'set when a GM restores from this snapshot',
  PRIMARY KEY (`id`),
  KEY `idx_guid` (`guid`),
  KEY `idx_account` (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='Undo snapshot for destructive Dual-Class activation';

-- ---------------------------------------------------------------------
-- dualclass_character gains provenance for gate-activated rows so a
-- gate activation is distinguishable from a GM `.dualclass set`.
-- INFORMATION_SCHEMA + PREPARE guards (idempotent, MySQL-safe).
-- ---------------------------------------------------------------------
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'dualclass_character'
             AND COLUMN_NAME = 'activated_by_gate');
SET @q := IF(@c = 0,
  'ALTER TABLE `dualclass_character` ADD COLUMN `activated_by_gate` TINYINT(1) NOT NULL DEFAULT 0
     COMMENT ''1 = player unlocked via the attunement gate; 0 = GM .dualclass set''',
  'SELECT 1');
PREPARE s FROM @q; EXECUTE s; DEALLOCATE PREPARE s;
