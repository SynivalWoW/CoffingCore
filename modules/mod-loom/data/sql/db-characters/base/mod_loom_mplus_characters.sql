-- mod-loom — Mythic+ per-character state (characters DB).
--
-- character_loom_mplus_keystone : the character's single keystone — which
--   dungeon (LFGDungeons.dbc id) it is for and its level. Seeded (0,0) via
--   INSERT IGNORE on login; assigned a random roster dungeon at start level
--   when the character first hits max level; upserted ON DUPLICATE KEY on
--   every completion (+1 level + dungeon reroll if timed, -1 floored at 2 if
--   depleted). The in-bag keystone item (700000) is a persistent token; only
--   this row carries the dungeon/level (LoomMythicPlus.cpp).
-- character_loom_mplus_best : per-dungeon record — highest keystone level
--   completed and fastest clear seconds (GREATEST/LEAST upsert on completion).
--
-- Active run/timer state is deliberately NOT persisted: runs live in memory
-- keyed by instance id and the client re-polls state on every
-- PLAYER_ENTERING_WORLD.
CREATE TABLE IF NOT EXISTS `character_loom_mplus_keystone` (
  `guid`     INT UNSIGNED  NOT NULL,
  `dungeon`  INT UNSIGNED  NOT NULL DEFAULT 0,
  `level`    INT UNSIGNED  NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_mplus_best` (
  `guid`        INT UNSIGNED  NOT NULL,
  `dungeon`     INT UNSIGNED  NOT NULL,
  `best_level`  INT UNSIGNED  NOT NULL DEFAULT 0,
  `best_time`   INT UNSIGNED  NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `dungeon`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
