-- mod-loom — Appearance Collections (transmog wardrobe) state. Characters DB.
--
-- Four tables:
--   account_loom_appearances  — account-wide set of collected appearances. One row
--                               per (account, displayID). Populated by acquire-to-
--                               collect (item hooks + login backfill) or
--                               `.wardrobe collectall`.
--   character_loom_transmog    — per-character active transmog, one row per
--                               equipment slot (0..18). display_id is the appearance
--                               shown in that slot; the row is deleted when cleared.
--   account_loom_illusions     — account-wide set of collected weapon illusions
--                               (AD-14). One row per (account, enchant_id). Granted
--                               by `.wardrobe unlockall` (or future drop/quest hooks).
--   character_loom_illusion    — per-character active illusion, one row per weapon
--                               slot (15/16/17). enchant_id is the visible-enchant
--                               glow applied to that slot; the row is deleted on clear.
--
-- displayID == ItemDisplayInfo.dbc id == the client's appearanceID. An illusion's
-- enchant_id == SpellItemEnchantment.dbc id (the visible weapon-enchant subfield;
-- the client renders the glow from SpellItemEnchantment[id].ItemVisual). No USE
-- statement (dual acore_*/Acpb_* portability); MySQL 8.4-safe (no MariaDB syntax).
-- These tables are ALSO auto-created at module load by EnsureSchema(); this file
-- keeps them in version control and lets a fresh DB import them up front.

CREATE TABLE IF NOT EXISTS `account_loom_appearances` (
  `account`      INT UNSIGNED NOT NULL,
  `display_id`   INT UNSIGNED NOT NULL,
  `collected_at` TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`account`, `display_id`),
  KEY `idx_account` (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_transmog` (
  `guid`       INT UNSIGNED    NOT NULL,
  `slot`       TINYINT UNSIGNED NOT NULL,   -- EQUIPMENT_SLOT 0..18
  `display_id` INT UNSIGNED    NOT NULL,    -- ItemDisplayInfo id shown in this slot
                                            -- (0xFFFFFFFF = XMOG_HIDDEN: slot blanked)
  PRIMARY KEY (`guid`, `slot`),
  KEY `idx_guid` (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `account_loom_illusions` (
  `account`      INT UNSIGNED NOT NULL,
  `enchant_id`   INT UNSIGNED NOT NULL,    -- SpellItemEnchantment.dbc id
  `collected_at` TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`account`, `enchant_id`),
  KEY `idx_account` (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_illusion` (
  `guid`       INT UNSIGNED     NOT NULL,
  `slot`       TINYINT UNSIGNED NOT NULL,   -- EQUIPMENT_SLOT_MAINHAND(15)/OFFHAND(16)/RANGED(17)
  `enchant_id` INT UNSIGNED     NOT NULL,   -- SpellItemEnchantment id (visible glow); 0/no-row = none
  PRIMARY KEY (`guid`, `slot`),
  KEY `idx_guid` (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
