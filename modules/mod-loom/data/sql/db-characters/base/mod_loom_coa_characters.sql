-- CoffingQuest — Conquest of Azeroth per-character state (chars DB).
-- character_loom_coa        : learned node ranks (spell_id is the node id, in Spell.dbc 260000+).
-- character_loom_coa_wallet : CoA Point wallet (lifetime grind; spendable = lifetime - sum(rank*cost)).
-- Run against acore_characters.

CREATE TABLE IF NOT EXISTS `character_loom_coa` (
  `guid`     INT UNSIGNED     NOT NULL,
  `spell_id` INT UNSIGNED     NOT NULL,
  `rank`     TINYINT UNSIGNED NOT NULL DEFAULT 1,
  PRIMARY KEY (`guid`, `spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_coa_wallet` (
  `guid`     INT UNSIGNED    NOT NULL,
  `lifetime` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
