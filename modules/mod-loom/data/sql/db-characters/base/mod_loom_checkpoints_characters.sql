-- mod-loom — Checkpoints per-character state (characters DB).
--
-- character_loom_checkpoints : every checkpoint this character has unlocked
--   (checkpoint_id = TaxiNodes.dbc node id from world.mod_loom_checkpoints).
--   Rows are written by the auto-unlock evaluation at login/level-up and are
--   re-served on every CS 800 as the SS 800 "<id>;<id>;..." snapshot.
CREATE TABLE IF NOT EXISTS `character_loom_checkpoints` (
  `guid`           INT UNSIGNED  NOT NULL,
  `checkpoint_id`  INT UNSIGNED  NOT NULL,
  PRIMARY KEY (`guid`, `checkpoint_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
