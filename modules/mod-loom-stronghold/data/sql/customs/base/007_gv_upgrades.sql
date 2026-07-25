-- Exportování struktury pro tabulku customs.loom_stronghold_upgrades
DROP TABLE IF EXISTS `customs`.`loom_stronghold_upgrades`;
CREATE TABLE IF NOT EXISTS `customs`.`loom_stronghold_upgrades` (
  `guildId` int unsigned NOT NULL,
  `expansion_key` varchar(64) NOT NULL,
  `purchased_at` int unsigned NOT NULL,
  PRIMARY KEY (`guildId`,`expansion_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;