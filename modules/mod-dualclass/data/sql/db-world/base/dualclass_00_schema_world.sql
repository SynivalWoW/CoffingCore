-- =====================================================================
-- mod-dualclass : WORLD DB SCHEMA
-- Target: acore_world (MySQL 8.4.4 compatible — no MariaDB syntax)
-- =====================================================================

-- ---------------------------------------------------------------------
-- dualclass_combo_names
-- Static lookup: every unordered pair of classes -> lore display name.
-- class_a is ALWAYS the lower numeric class ID (enforced at insert time).
-- Class IDs (standard WotLK Chrclasses.dbc):
--   1 Warrior, 2 Paladin, 3 Hunter, 4 Rogue, 5 Priest,
--   6 Death Knight, 7 Shaman, 8 Mage, 9 Warlock, 11 Druid
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS `dualclass_combo_names`;
CREATE TABLE `dualclass_combo_names` (
  `class_a`      TINYINT UNSIGNED NOT NULL,
  `class_b`      TINYINT UNSIGNED NOT NULL,
  `display_name` VARCHAR(32) NOT NULL,
  `title_id`     INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'FK -> custom CharTitles.dbc row, populated after DBC gen',
  PRIMARY KEY (`class_a`, `class_b`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='Dual-class lore name + title binding per class pair';

-- ---------------------------------------------------------------------
-- dualclass_spell_grants
-- The 12 curated signature abilities per SECONDARY (donor) class.
-- cloned_spell_id is the CUSTOM CoffingQuest spell (resource-reflavored),
-- NEVER the original donor spell ID. source_spell_id kept for reference
-- only — do not grant it directly.
-- min_level gates when the ability unlocks for the dual-classed player.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS `dualclass_spell_grants`;
CREATE TABLE `dualclass_spell_grants` (
  `id`               INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `secondary_class`  TINYINT UNSIGNED NOT NULL,
  `source_spell_id`  INT UNSIGNED NOT NULL COMMENT 'Reference only — original donor spell, NEVER granted directly',
  `source_spell_name` VARCHAR(64) NOT NULL COMMENT 'Human-readable, reference only',
  `cloned_spell_id`  INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'Custom CQ spell_dbc entry, populated after DBC gen',
  `min_level`        TINYINT UNSIGNED NOT NULL DEFAULT 10,
  PRIMARY KEY (`id`),
  KEY `idx_secondary_class` (`secondary_class`),
  KEY `idx_cloned_spell` (`cloned_spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='12 signature abilities per donor class, pre-clone';

-- ---------------------------------------------------------------------
-- dualclass_combo_buffs
-- The 2 toggleable, mutually-exclusive, 500yd-radius proximity buffs
-- per class COMBO (not per class — these are combo-unique).
-- spell_group_id binds Buff A / Buff B into the same exclusivity group.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS `dualclass_combo_buffs`;
CREATE TABLE `dualclass_combo_buffs` (
  `id`             INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `class_a`        TINYINT UNSIGNED NOT NULL,
  `class_b`        TINYINT UNSIGNED NOT NULL,
  `slot`           ENUM('A','B') NOT NULL,
  `buff_name`      VARCHAR(48) NOT NULL,
  `archetype`      VARCHAR(16) NOT NULL COMMENT 'STAT_PCT, AP_PCT, SP_PCT, HASTE_PCT, CRIT_PCT, ARMOR_PCT, MANA_REGEN_PCT, MOVESPEED_PCT, DR_PCT, THREAT_PCT, HEAL_RECV_PCT, RESOURCE_GEN_PCT',
  `pct_value`      FLOAT NOT NULL DEFAULT 0 COMMENT 'Tuned at DBC-gen time, 0 = not yet tuned',
  `spell_id`       INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'Custom CQ spell_dbc entry, populated after DBC gen',
  `spell_group_id` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'Shared between slot A/B of same combo for exclusivity',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uniq_combo_slot` (`class_a`, `class_b`, `slot`),
  KEY `idx_spell_id` (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='2 proximity buffs per combo, A/B mutually exclusive same-caster';

-- ---------------------------------------------------------------------
-- spell_group / spell_group_stack_rules
-- Native AC tables — NOT created here (they ship with core). This block
-- documents the convention only: every dualclass_combo_buffs row pair
-- shares one spell_group id, with EXCLUSIVE_FROM_SAME_CASTER applied.
-- Populated in dualclass_spell_groups.sql after DBC gen assigns real
-- spell_id values.
-- ---------------------------------------------------------------------
