-- Exportování struktury pro tabulku customs.loom_stronghold_expedition_catalog
DROP TABLE IF EXISTS `customs`.`loom_stronghold_expedition_catalog`;
CREATE TABLE IF NOT EXISTS `customs`.`loom_stronghold_expedition_catalog` (
  `slot` tinyint unsigned NOT NULL,
  `label_cs` varchar(64) NOT NULL DEFAULT 'Hrdina',
  `label_en` varchar(64) NOT NULL DEFAULT 'Hero',
  `cost_mat1` int unsigned NOT NULL DEFAULT '0',
  `cost_mat2` int unsigned NOT NULL DEFAULT '0',
  `cost_mat3` int unsigned NOT NULL DEFAULT '0',
  `cost_mat4` int unsigned NOT NULL DEFAULT '0',
  `cost_gold` int unsigned NOT NULL DEFAULT '0',
  `successChance` tinyint unsigned NOT NULL DEFAULT '100',
  PRIMARY KEY (`slot`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- Exportování dat pro tabulku customs.loom_stronghold_expedition_catalog
INSERT INTO `customs`.`loom_stronghold_expedition_catalog` (`slot`, `label_cs`, `label_en`, `cost_mat1`, `cost_mat2`, `cost_mat3`, `cost_mat4`, `cost_gold`, `successChance`) VALUES
	(1, 'Arendil', 'Arendil', 150, 0, 0, 0, 250, 50),
	(2, 'Morvyn', 'Morvyn', 150, 0, 0, 0, 250, 60),
	(3, 'Kaelthara', 'Kaelthara', 150, 0, 0, 0, 250, 70),
	(4, 'Dravon', 'Dravon', 150, 0, 0, 0, 250, 80),
	(5, 'Lysara', 'Lysara', 250, 0, 0, 0, 500, 90),
	(6, 'Vorthan', 'Vorthan', 350, 0, 0, 0, 750, 35),
	(7, 'Elurien', 'Elurien', 350, 0, 0, 0, 750, 45),
	(8, 'Sarthor', 'Sarthor', 350, 0, 0, 0, 750, 55),
	(9, 'Myrdel', 'Myrdel', 350, 0, 0, 0, 750, 75),
	(10, 'Thaliora', 'Thaliora', 450, 0, 0, 0, 1000, 85),
	(11, 'Radanor', 'Radanor', 550, 0, 0, 0, 1250, 5),
	(12, 'Velthar', 'Velthar', 550, 0, 0, 0, 1250, 5),
	(13, 'Serina', 'Serina', 550, 0, 0, 0, 1250, 5),
	(14, 'Korveth', 'Korveth', 550, 0, 0, 0, 1250, 5),
	(15, 'Malenra', 'Malenra', 550, 0, 0, 0, 1250, 15),
	(16, 'Dareth', 'Dareth', 550, 0, 0, 0, 1250, 15),
	(17, 'Isyra', 'Isyra', 550, 0, 0, 0, 1250, 15),
	(18, 'Thorgar', 'Thorgar', 550, 0, 0, 0, 1250, 15),
	(19, 'Nerya', 'Nerya', 550, 0, 0, 0, 1250, 15),
	(20, 'Keldros', 'Keldros', 550, 0, 0, 0, 1250, 50),
	(21, 'Althira', 'Althira', 550, 0, 0, 0, 1250, 50),
	(22, 'Fenrath', 'Fenrath', 550, 0, 0, 0, 1250, 55),
	(23, 'Sylven', 'Sylven', 750, 0, 0, 0, 1500, 60),
	(24, 'Garanir', 'Garanir', 950, 0, 0, 0, 2000, 65),
	(25, 'Veyra', 'Veyra', 1150, 0, 0, 0, 2500, 70);