-- LoomStronghold treasury (Phase 1, CoffingQuest model A). The village's 4-material
-- wallet is REPURPOSED in place to a two-currency Ascension economy (compile-safe:
-- every existing material1..4 read/write keeps working; slots 3/4 stay 0):
--   material1 = Ser Coffington's Coins (item 1297307)  -- the bulk currency
--   material2 = Souls of CoffingQuest  (item 98462)     -- the rare unlock material
--   material3 / material4 = unused (always 0; catalogs cost 0 there, production yields material1)
-- Column names are unchanged so the proven village logic is untouched; the labels are
-- relabelled in guild_village_names.cpp and the GuildVillage::LoomTreasury helper maps
-- bulk->material1 / rare->material2.
DROP TABLE IF EXISTS `customs`.`loom_stronghold_currency`;
CREATE TABLE IF NOT EXISTS `customs`.`loom_stronghold_currency` (
  `guildId` int unsigned NOT NULL,
  `material1` bigint unsigned NOT NULL DEFAULT '0' COMMENT 'Ser Coffington Coins (bulk)',
  `material2` bigint unsigned NOT NULL DEFAULT '0' COMMENT 'Souls of CoffingQuest (rare)',
  `material3` bigint unsigned NOT NULL DEFAULT '0' COMMENT 'unused (model A)',
  `material4` bigint unsigned NOT NULL DEFAULT '0' COMMENT 'unused (model A)',
  `last_update` timestamp NULL DEFAULT NULL,
  PRIMARY KEY (`guildId`),
  KEY `idx_last_update` (`last_update`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
