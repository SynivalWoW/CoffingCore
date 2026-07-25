-- mod-loom — Mystic Enchants v2: the deterministic TIER LADDER (PoE2 affix-tier analog).
-- A small GLOBAL ladder keyed by tier (NOT one row per enchant-tier). The live magnitude an enchant
-- grants = its `mystic_enchants.base_magnitude` * this tier's `mult`. The unlocked tier for a character
-- = the highest tier whose BOTH gates are met: char level >= min_level AND deepest-Manastorm-cleared
-- >= min_manastorm_depth (the item-level analog). No rarity caps, no RNG — pushing content raises the
-- ceiling deterministically. Read by LoomEnchants (Phase 2: OnApply gates applied tier <= unlocked).
-- Dual-target (acore_world / Acpb_world), no USE.
DROP TABLE IF EXISTS `mystic_enchant_tiers`;
CREATE TABLE `mystic_enchant_tiers` (
  `tier` TINYINT UNSIGNED NOT NULL,
  `name` VARCHAR(32) NOT NULL DEFAULT '',
  `mult` FLOAT NOT NULL DEFAULT 1,
  `min_level` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `min_manastorm_depth` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `quality` VARCHAR(16) NOT NULL DEFAULT 'Common',
  `color` VARCHAR(8) NOT NULL DEFAULT 'ffffff',
  PRIMARY KEY (`tier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
INSERT INTO `mystic_enchant_tiers` (`tier`,`name`,`mult`,`min_level`,`min_manastorm_depth`,`quality`,`color`) VALUES
(1,'Tarnished',1.00,1,0,'Common','ffffff'),
(2,'Polished',1.60,20,5,'Uncommon','1eff00'),
(3,'Gleaming',2.40,40,15,'Rare','0070dd'),
(4,'Radiant',3.40,60,30,'Epic','a335ee'),
(5,'Ascendant',5.00,80,50,'Legendary','ff8000');
