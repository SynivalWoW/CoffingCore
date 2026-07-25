-- mod-loom — Ebonhold run objectives per-character state (characters DB).
--
-- character_loom_objective_proposals : the 3 Objectives Board proposal cards
--   currently offered to a character. The client selects by ZERO-BASED list
--   index (CS 201), so the order is load-bearing: rows are keyed by slot 0..2
--   and always replayed in slot order. Each row carries the full wire record
--   (synthetic quest_id, title, objective text, zone, type) plus the v1
--   kill-objective payload (creature_entry, kill_count) and the reward tuple
--   (ember_reward = Normal-tier Rune Embers, gold_reward in copper,
--   xp_reward = display-only XP/gold figure for the SS 101 reward rows).
-- character_loom_objective_active : the single accepted objective (at most one
--   per character) plus live kill progress; same record fields as a proposal.
CREATE TABLE IF NOT EXISTS `character_loom_objective_proposals` (
  `guid`           INT UNSIGNED      NOT NULL,
  `slot`           TINYINT UNSIGNED  NOT NULL,
  `quest_id`       INT UNSIGNED      NOT NULL,
  `title`          VARCHAR(120)      NOT NULL DEFAULT '',
  `objective_text` VARCHAR(240)      NOT NULL DEFAULT '',
  `zone_id`        INT UNSIGNED      NOT NULL DEFAULT 0,
  `quest_type`     TINYINT UNSIGNED  NOT NULL DEFAULT 1,
  `creature_entry` INT UNSIGNED      NOT NULL DEFAULT 0,
  `kill_count`     INT UNSIGNED      NOT NULL DEFAULT 0,
  `ember_reward`   INT UNSIGNED      NOT NULL DEFAULT 0,
  `gold_reward`    INT UNSIGNED      NOT NULL DEFAULT 0,
  `xp_reward`      INT UNSIGNED      NOT NULL DEFAULT 0,
  `target_map_id`  INT UNSIGNED      NOT NULL DEFAULT 0,
  `target_x`       FLOAT             NOT NULL DEFAULT 0,
  `target_y`       FLOAT             NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `slot`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_objective_active` (
  `guid`           INT UNSIGNED      NOT NULL,
  `quest_id`       INT UNSIGNED      NOT NULL,
  `title`          VARCHAR(120)      NOT NULL DEFAULT '',
  `objective_text` VARCHAR(240)      NOT NULL DEFAULT '',
  `zone_id`        INT UNSIGNED      NOT NULL DEFAULT 0,
  `quest_type`     TINYINT UNSIGNED  NOT NULL DEFAULT 1,
  `creature_entry` INT UNSIGNED      NOT NULL DEFAULT 0,
  `kill_count`     INT UNSIGNED      NOT NULL DEFAULT 0,
  `ember_reward`   INT UNSIGNED      NOT NULL DEFAULT 0,
  `gold_reward`    INT UNSIGNED      NOT NULL DEFAULT 0,
  `xp_reward`      INT UNSIGNED      NOT NULL DEFAULT 0,
  `target_map_id`  INT UNSIGNED      NOT NULL DEFAULT 0,
  `target_x`       FLOAT             NOT NULL DEFAULT 0,
  `target_y`       FLOAT             NOT NULL DEFAULT 0,
  `progress`       INT UNSIGNED      NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
