-- Path to Luminant — reward pool. World DB (acore_world / Acpb_world). No USE.
-- reward_type: 0=gold (amount=copper, ref ignored), 1=currency (ref=item, amount=count),
--              2=cosmetic (ref=Bazaar item entry, amount ignored)
-- clean transition: rebuild the reward catalog fresh
DROP TABLE IF EXISTS `luminant_reward_catalog`;
CREATE TABLE IF NOT EXISTS `luminant_reward_catalog` (
  `id`           INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `reward_type`  TINYINT UNSIGNED NOT NULL,
  `ref_entry`    INT UNSIGNED NOT NULL DEFAULT 0,
  `min_amount`   INT UNSIGNED NOT NULL DEFAULT 0,
  `max_amount`   INT UNSIGNED NOT NULL DEFAULT 0,
  `weight`       INT UNSIGNED NOT NULL DEFAULT 1,
  `min_luminant` INT UNSIGNED NOT NULL DEFAULT 0,
  `enabled`      TINYINT(1) NOT NULL DEFAULT 1,
  `comment`      VARCHAR(96) DEFAULT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

REPLACE INTO `luminant_reward_catalog`
 (`id`,`reward_type`,`ref_entry`,`min_amount`,`max_amount`,`weight`,`min_luminant`,`enabled`,`comment`) VALUES
-- currency: Ser Coffington's Coins (bulk; common, scales with depth bands)
 (1, 1, 1297307,  500, 1500, 60,  0, 1, 'Coins (low band)'),
 (2, 1, 1297307, 1500, 4000, 60, 10, 1, 'Coins (mid band)'),
 (3, 1, 1297307, 4000, 9000, 60, 25, 1, 'Coins (high band)'),
-- currency: Soul-Shards (Tower of Souls) — mid rarity
 (4, 1, 1297308,   25,   75, 25,  5, 1, 'Soul-Shards'),
 (5, 1, 1297308,   75,  200, 25, 20, 1, 'Soul-Shards (deep)'),
-- currency: Souls of CoffingQuest (premier; rare, deeper only)
 (6, 1,   98462,    5,   15, 10, 15, 1, 'Souls of CoffingQuest'),
 (7, 1,   98462,   15,   40, 10, 35, 1, 'Souls of CoffingQuest (deep)'),
-- cosmetic: Bazaar cosmetics — placeholder entries 900001-3; swap in real Bazaar/Emporium
-- cosmetic item entries (Emporium catalog cat 6/7 cosmetic_id values) when curated.
 (8, 2,  900001,    1,    1, 40,  0, 1, 'Bazaar cosmetic — common (REPLACE entry)'),
 (9, 2,  900002,    1,    1, 25, 15, 1, 'Bazaar cosmetic — rare (REPLACE entry)'),
 (10,2,  900003,    1,    1, 10, 30, 1, 'Bazaar cosmetic — prestige (REPLACE entry)');
