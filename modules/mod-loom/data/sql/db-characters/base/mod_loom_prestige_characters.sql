-- mod-loom — prestige + hardcore-access state (characters DB, account-keyed).
-- Prestige is account-wide (LoomPrestige.cpp): a character prestiges at max level
-- (resets to level 1) and the ACCOUNT's prestige_rank increments. That rank gates
-- the Ebonhold hardcore (torment) difficulty tiers 2-5 (defaults 2/5/7/10), unless
-- a GM grants the account access via `.loom hardcore grant <char> [tier]`.
--
-- NB: the column is `prestige_rank`, not `rank` — `rank` is a reserved word in
-- MySQL 8.0+ (the RANK() window function).
CREATE TABLE IF NOT EXISTS `account_loom_prestige` (
  `account`       INT UNSIGNED NOT NULL,
  `prestige_rank` INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- GM override: the highest hardcore tier the account may select regardless of
-- prestige rank. Set/cleared by `.loom hardcore grant|revoke`.
CREATE TABLE IF NOT EXISTS `account_loom_hardcore_grant` (
  `account`  INT UNSIGNED NOT NULL,
  `max_tier` INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
