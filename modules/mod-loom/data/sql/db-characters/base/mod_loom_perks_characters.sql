-- mod_loom_perks_characters.sql
-- Account-wide state for the CoffingQuest Perks system (LoomPerks.cpp).
-- Also self-healed at runtime (EnsureStateTables) so an already-installed realm
-- gets these without a fresh characters DB; shipped here for clean installs.

CREATE TABLE IF NOT EXISTS `account_loom_perk_xp` (
  `account`  INT UNSIGNED NOT NULL,
  `lifetime` BIGINT UNSIGNED NOT NULL DEFAULT 0,   -- total Perk XP ever earned (10% siphon of XP gained)
  `siphon`   TINYINT UNSIGNED NOT NULL DEFAULT 1,  -- 1 = divert 10% of XP into the Perk pool
  PRIMARY KEY (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `account_loom_perk_ranks` (
  `account` INT UNSIGNED NOT NULL,
  `perk_id` INT UNSIGNED NOT NULL,
  `rank`    TINYINT UNSIGNED NOT NULL DEFAULT 0,   -- 1..max_rank; committed XP = sum of rank costs 1..rank
  PRIMARY KEY (`account`, `perk_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
