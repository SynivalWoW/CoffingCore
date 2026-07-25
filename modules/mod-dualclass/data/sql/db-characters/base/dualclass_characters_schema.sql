-- =====================================================================
-- mod-dualclass : CHARACTERS DB SCHEMA
-- Target: acore_characters (MySQL 8.4.4 compatible — no MariaDB syntax)
-- =====================================================================

-- ---------------------------------------------------------------------
-- dualclass_character
-- One row per character that has an active (or formerly active) dual
-- class assignment. enabled=0 retains history without granting anything
-- — OnPlayerLogin / spell grant logic must check enabled, not just
-- row existence.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS `dualclass_character`;
CREATE TABLE `dualclass_character` (
  `guid`            INT UNSIGNED NOT NULL,
  `primary_class`   TINYINT UNSIGNED NOT NULL,
  `secondary_class` TINYINT UNSIGNED NOT NULL,
  `title_id`        INT UNSIGNED NOT NULL DEFAULT 0,
  `active_buff_slot` ENUM('NONE','A','B') NOT NULL DEFAULT 'NONE' COMMENT 'Player toggle state, persisted across logout',
  `enabled`         TINYINT(1) NOT NULL DEFAULT 1,
  `assigned_at`     TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `assigned_by`     VARCHAR(32) NOT NULL DEFAULT 'SYSTEM' COMMENT 'GM account name who ran .dualclass set',
  PRIMARY KEY (`guid`),
  KEY `idx_secondary_class` (`secondary_class`),
  KEY `idx_enabled` (`enabled`),
  CONSTRAINT `fk_dualclass_character_guid` FOREIGN KEY (`guid`)
    REFERENCES `characters` (`guid`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='Per-character active dual-class assignment';

-- ---------------------------------------------------------------------
-- dualclass_character_spells
-- Tracks which cloned spell IDs were granted to which character, so
-- removal/reassignment can cleanly strip exactly what was given —
-- never guess-strip based on the current grant table (grant table can
-- change between assignment and removal).
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS `dualclass_character_spells`;
CREATE TABLE `dualclass_character_spells` (
  `guid`            INT UNSIGNED NOT NULL,
  `cloned_spell_id` INT UNSIGNED NOT NULL,
  `granted_at_level` TINYINT UNSIGNED NOT NULL,
  PRIMARY KEY (`guid`, `cloned_spell_id`),
  CONSTRAINT `fk_dualclass_character_spells_guid` FOREIGN KEY (`guid`)
    REFERENCES `characters` (`guid`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='Exact grant ledger per character for clean removal';

-- ---------------------------------------------------------------------
-- dualclass_proximity_owner
-- Runtime ownership cache for the 500yd Option-A (first-source-wins)
-- buff logic. This table is a CRASH-RECOVERY snapshot only — the live
-- authority is the in-memory unordered_map in DualClassMgr. Written on
-- a slow interval (not every 3s tick) purely so a server restart can
-- rehydrate ownership without a flicker storm. Safe to TRUNCATE.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS `dualclass_proximity_owner`;
CREATE TABLE `dualclass_proximity_owner` (
  `target_guid`   INT UNSIGNED NOT NULL,
  `buff_spell_id` INT UNSIGNED NOT NULL,
  `source_guid`   INT UNSIGNED NOT NULL,
  `updated_at`    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`target_guid`, `buff_spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='Crash-recovery snapshot of proximity buff ownership';
