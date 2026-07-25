-- mod-loom-loot — Jack of All Trades rank store (characters DB).
-- Self-healed at worldserver startup by JoAT_EnsureSchema(); shipped here so a
-- fresh rig is born complete and the table is present before first login.
-- Idempotent + re-runnable. No USE statement (AC auto-loader targets the chars DB).
CREATE TABLE IF NOT EXISTS `loom_joat_rank` (
  `guid` INT UNSIGNED NOT NULL,
  `rank` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
