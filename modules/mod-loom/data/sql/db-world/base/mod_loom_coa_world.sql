-- CoffingQuest — Conquest of Azeroth node catalog (classless World-Soul grid).
-- Drives LoomCoA unlock validation + the CoA UI. Spells live in Spell.dbc 260000+.
-- cost_per_rank in CoA Points (grind currency, Rune-Ember-style). Run vs acore_world.

DROP TABLE IF EXISTS `mod_loom_coa_nodes`;
CREATE TABLE `mod_loom_coa_nodes` (
  `aspect` VARCHAR(16) NOT NULL,
  `tier` TINYINT UNSIGNED NOT NULL,
  `spell_id` INT UNSIGNED NOT NULL,
  `max_rank` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `cost_per_rank` INT UNSIGNED NOT NULL DEFAULT 1,
  `req_points` INT UNSIGNED NOT NULL DEFAULT 0,
  `node_name` VARCHAR(48) NOT NULL DEFAULT '',
  PRIMARY KEY (`spell_id`),
  KEY `aspect` (`aspect`,`tier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `mod_loom_coa_nodes` (`aspect`,`tier`,`spell_id`,`max_rank`,`cost_per_rank`,`req_points`,`node_name`) VALUES
-- req_points rebalanced 2026-06-15: per-tier 0,2,4,6,9,12,15. Each aspect's nodes sum to 19 obtainable
-- points (t1=5, t2=2+3, t3=1, t4=3, t5=1, t6=3, t7=1); the OLD 0,5,5,10,15,20,25 made tiers 5-7
-- mathematically unreachable (cap 19, only 14 after tier 4). New values are reachable with margin so the
-- whole tree can be completed while deep investment still gates the capstone (tier 7 needs 15 of 19).
('flame',1,260001,5,1,0,'Cinders'),
('flame',2,260002,3,1,2,'Ember Veins'),
('flame',2,260003,2,1,2,'Kindle'),
('flame',3,260004,1,1,4,'Living Flame'),
('flame',4,260005,3,1,6,'Molten Core'),
('flame',5,260006,1,1,9,'Eruption'),
('flame',6,260007,3,1,12,'Wildfire Mastery'),
('flame',7,260008,1,1,15,'Heart of Sulfuras'),
('order',1,260101,5,1,0,'Runic Wards'),
('order',2,260102,2,1,2,'Sigil of Order'),
('order',2,260103,3,1,2,'Disciplined Mind'),
('order',3,260104,1,1,4,'Titanic Resolve'),
('order',4,260105,3,1,6,'Forged Plating'),
('order',5,260106,1,1,9,'Aegis Construct'),
('order',6,260107,3,1,12,'Order Mastery'),
('order',7,260108,1,1,15,'Keeper''s Bulwark'),
('life',1,260201,5,1,0,'Verdant Vigor'),
('life',2,260202,2,1,2,'Bloom'),
('life',2,260203,3,1,2,'Renewing Roots'),
('life',3,260204,1,1,4,'Heart of the Wild-Soul'),
('life',4,260205,3,1,6,'Lifebind'),
('life',5,260206,1,1,9,'Wildgrowth'),
('life',6,260207,3,1,12,'Life Mastery'),
('life',7,260208,1,1,15,'Worldheart Bloom'),
('tempest',1,260301,5,1,0,'Static Charge'),
('tempest',2,260302,2,1,2,'Gale Step'),
('tempest',2,260303,3,1,2,'Conductive'),
('tempest',3,260304,1,1,4,'Stormflow'),
('tempest',4,260305,3,1,6,'Tidal Momentum'),
('tempest',5,260306,1,1,9,'Maelstrom'),
('tempest',6,260307,3,1,12,'Tempest Mastery'),
('tempest',7,260308,1,1,15,'Eye of the Storm'),
('stone',1,260401,5,1,0,'Stoneskin'),
('stone',2,260402,2,1,2,'Tremor'),
('stone',2,260403,3,1,2,'Unyielding'),
('stone',3,260404,1,1,4,'Living Stone'),
('stone',4,260405,3,1,6,'Seismic Retort'),
('stone',5,260406,1,1,9,'Fault Line'),
('stone',6,260407,3,1,12,'Stone Mastery'),
('stone',7,260408,1,1,15,'Avatar of Deepholm'),
('void',1,260501,5,1,0,'Whispers'),
('void',2,260502,2,1,2,'Mind Spike'),
('void',2,260503,3,1,2,'Corrupting Touch'),
('void',3,260504,1,1,4,'Embrace the Void'),
('void',4,260505,3,1,6,'Devour'),
('void',5,260506,1,1,9,'Void Eruption'),
('void',6,260507,3,1,12,'Void Mastery'),
('void',7,260508,1,1,15,'Voice of the Old Gods'),
('hub',1,260901,1,1,0,'Awakening'),
('hub',1,260902,5,1,0,'Attunement'),
('hub',2,260903,3,1,0,'Conduit'),
('hub',3,260904,1,1,0,'Worldsoul Surge');
