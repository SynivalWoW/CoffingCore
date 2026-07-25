-- mod-torment — per-character torment tier (characters DB).
-- This module owns only the tier table. The HC4 dungeon-clear table
-- (account_loom_hardcore_dungeon) and the prestige tables it reads/gates on are
-- created by mod-loom, which ships alongside this module.
--
-- NB: this table previously had no CREATE anywhere (a latent bug in mod-loom's
-- LoomTorment) — it is created here as part of the carve-out.
CREATE TABLE IF NOT EXISTS `character_loom_torment` (
  `guid` INT UNSIGNED      NOT NULL,
  `tier` TINYINT UNSIGNED  NOT NULL DEFAULT 1,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
