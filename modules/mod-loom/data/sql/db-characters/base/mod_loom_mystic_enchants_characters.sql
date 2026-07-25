-- mod-loom — Mystic Enchants per-account collection + per-character loadout.
--
-- Mystic Enchants (Project Ascension) is a COLLECTIBLE enchant system that coexists
-- with the bespoke item-affix system (mod-loom-loot). The COLLECTION (which enchants
-- you have learned) is ACCOUNT-WIDE; the applied LOADOUT (which enchant sits in which
-- mystic slot) is PER-CHARACTER. Revealed scrolls are server-tracked instances.
--
-- Currencies are REAL items (item_template): 97884 Untarnished Mystic Scroll,
-- 97887 Mystic Extract, 97888 Mark of Ascension — counted via GetItemCount client-side.

-- Account-wide learned collection: spell_id -> how many copies collected.
CREATE TABLE IF NOT EXISTS `account_loom_mystic_known` (
  `account`   INT UNSIGNED  NOT NULL,
  `spell_id`  INT UNSIGNED  NOT NULL,
  `stacks`    INT UNSIGNED  NOT NULL DEFAULT 1,
  PRIMARY KEY (`account`, `spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Account-wide revealed (tarnished) scroll instances awaiting disenchant.
-- enchant_spell = the enchant rolled onto the scroll (0 = blank/untarnished).
CREATE TABLE IF NOT EXISTS `account_loom_mystic_scrolls` (
  `id`            INT UNSIGNED  NOT NULL AUTO_INCREMENT,
  `account`       INT UNSIGNED  NOT NULL,
  `enchant_spell` INT UNSIGNED  NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`),
  KEY `idx_account` (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Per-character applied mystic-enchant loadout: slot (1..N) -> enchant spell_id.
-- LEGACY (v1 flat 12-slot). Retained one release as a migration source / rollback net;
-- v2 reads me_socketed instead. Safe to DROP in a later deploy once me_socketed is proven.
CREATE TABLE IF NOT EXISTS `character_loom_mystic_slots` (
  `guid`      INT UNSIGNED      NOT NULL,
  `slot`      TINYINT UNSIGNED  NOT NULL,
  `spell_id`  INT UNSIGNED      NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `slot`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- v2 B+C SOCKET LAYER: 24 sockets = 12 equip_slot x 2 (prefix + suffix), per character
-- AND per active spec (spec=0 = the shared loadout when Loom.Enchants.SpecBound=0).
--   equip_slot 1..12 = Head,Neck,Shoulder,Back,Chest,Wrist,Hands,Waist,Legs,Feet,Ring,Weapon
--   affix_type 0=prefix(offense) 1=suffix(defense/utility) — must match the enchant's catalog affix_type
--   tier 1..5 (mystic_enchant_tiers); locked reserved for Phase-3 fracture/lock.
-- The PRIMARY KEY enforces the 24-row natural cap per (guid,spec); no slot-count guard needed.
CREATE TABLE IF NOT EXISTS `me_socketed` (
  `guid`       INT UNSIGNED     NOT NULL,
  `spec`       TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `equip_slot` TINYINT UNSIGNED NOT NULL,
  `affix_type` TINYINT UNSIGNED NOT NULL,
  `enchant_id` INT UNSIGNED     NOT NULL DEFAULT 0,
  `tier`       TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `locked`     TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `spec`, `equip_slot`, `affix_type`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- 12->24 MIGRATION (idempotent): fold any legacy character_loom_mystic_slots rows into
-- me_socketed. The old flat slot 1..12 maps 1:1 to equip_slot 1..12; everything lands on
-- spec=0, affix_type=0 (prefix) at tier 1 (the v1 direct-AddAura baseline, mult 1.0). A
-- prefix-default is correct for the offense-dominated v1 catalog; the C++ apply path is
-- authoritative for the affix half on any fresh socket. INSERT IGNORE makes re-runs no-ops,
-- and an absent/empty legacy table simply yields zero rows. Same-db only (no cross-db JOIN).
INSERT IGNORE INTO `me_socketed` (`guid`, `spec`, `equip_slot`, `affix_type`, `enchant_id`, `tier`, `locked`)
SELECT `guid`, 0, `slot`, 0, `spell_id`, 1, 0
FROM `character_loom_mystic_slots`
WHERE `spell_id` <> 0 AND `slot` BETWEEN 1 AND 12;
