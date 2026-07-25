-- mod-loom — Shattered Reflections (roguelike perks) per-character state (characters DB).
--
-- character_loom_echoes : every reflection a character has been granted this run, plus
--   the permanent (locked) reflections that survive a run reset. `locked` rows count
--   against the character's permanent-reflection slots (character_loom_embers.max_permanent).
-- character_loom_echo_state : run bookkeeping — how many perk picks have been made
--   this run, and the last seen level (to detect a new run = level dropped to 1).
CREATE TABLE IF NOT EXISTS `character_loom_echoes` (
  `guid`      INT UNSIGNED      NOT NULL,
  `spell_id`  INT UNSIGNED      NOT NULL,
  `stack`     INT UNSIGNED      NOT NULL DEFAULT 1,
  `quality`   TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  `locked`    TINYINT UNSIGNED  NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `spell_id`),
  KEY `idx_guid_locked` (`guid`, `locked`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_echo_state` (
  `guid`        INT UNSIGNED  NOT NULL,
  `picks_made`  INT UNSIGNED  NOT NULL DEFAULT 0,
  `run_level`   INT UNSIGNED  NOT NULL DEFAULT 1,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
