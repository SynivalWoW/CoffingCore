-- ============================================================================
-- mod-tower-of-souls — world DB objects  (THE LAST VIGIL overhaul)
-- Target: acore_world (PROD) / Acpb_world (TEST). No USE.
--
--   • 15 new besieger creatures (Project Ascension demon/Illidari display IDs)
--   • the defended objective: Lich Phylactery (9240200)
--   • loom_vigil_enemies : the wave catalog (re-themed Illidari / Fel Demon /
--     Shadowmoon pools + a boss tier) with is_boss + min_wave columns native.
--   • command : the `.vigil` (canonical) + `.tower` (alias) registrations.
--
-- enemy_type after the re-theme: 0 = Illidari, 1 = Fel Demon, 2 = Shadowmoon,
--   3 = reserve.  is_boss=1 rows feed the boss pool (every-10th wave);  min_wave
--   gates which bosses can surface by depth.
--
-- This file is fully declarative + idempotent (DROP/CREATE/DELETE+INSERT) so it
-- is safe to re-run on every startup. The engine validates every creature_entry
-- against creature_template at load and skips unknown ones.
-- ENTRY BAND 9240000 (9240001-110 besiegers, 9240200 objective).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1) new besieger creatures (Ascension demon models) — faction 14 (hostile)
-- ---------------------------------------------------------------------------
DELETE FROM `creature_template` WHERE `entry` BETWEEN 9240001 AND 9240110;
INSERT INTO `creature_template`
 (`entry`,`name`,`subname`,`minlevel`,`maxlevel`,`exp`,`faction`,`npcflag`,`rank`,`unit_class`,`type`,`type_flags`,`HealthModifier`,`ManaModifier`,`ArmorModifier`,`DamageModifier`,`RegenHealth`,`MovementType`,`AIName`) VALUES
-- regular adds (rank 0)
 (9240001,'Felforged Wrathguard','The Last Vigil',80,80,2,14,0,0, 1,10,0,  3.0,1.0,1.0,1.8, 1,0,''),
 (9240002,'Mo''arg Siegebreaker','The Last Vigil',80,80,2,14,0,0, 1,10,0,  5.0,1.0,1.2,2.2, 1,0,''),
 (9240003,'Shadowmoon Fel Beast','The Last Vigil',80,80,2,14,0,0, 1,10,0,  3.5,1.0,1.0,1.9, 1,0,''),
 (9240004,'Void Terror','The Last Vigil',80,80,2,14,0,0, 1,10,0,  2.5,1.0,1.0,1.7, 1,0,''),
 (9240005,'Crystalfel Satyr','The Last Vigil',80,80,2,14,0,0, 8,10,0,  2.0,1.5,1.0,1.6, 1,0,''),
-- bosses (rank 1 elite; high health — wave scaling stacks further)
 (9240101,'Magtheridon, the Caged Wrath','The Last Vigil',80,80,2,14,0,1, 1,10,0, 45.0,1.0,1.5,3.5, 1,0,''),
 (9240102,'Echo of Archimonde','The Last Vigil',80,80,2,14,0,1, 1,10,0, 50.0,1.0,1.5,4.0, 1,0,''),
 (9240103,'Eredar Lord of the Black Gate','The Last Vigil',80,80,2,14,0,1, 8,10,0, 35.0,2.0,1.4,3.2, 1,0,''),
 (9240104,'Eredar Sorceress','The Last Vigil',80,80,2,14,0,1, 8,10,0, 30.0,2.5,1.2,3.0, 1,0,''),
 (9240105,'Doomguard Overlord','The Last Vigil',80,80,2,14,0,1, 1,10,0, 38.0,1.0,1.4,3.4, 1,0,''),
 (9240106,'Annihilan Pit Lord','The Last Vigil',80,80,2,14,0,1, 1,10,0, 42.0,1.0,1.5,3.6, 1,0,''),
 (9240107,'Void Lord','The Last Vigil',80,80,2,14,0,1, 1,10,0, 36.0,1.5,1.4,3.2, 1,0,''),
 (9240108,'The Void God','The Last Vigil',80,80,2,14,0,3, 1,10,0, 80.0,2.0,1.6,4.5, 1,0,''),
 (9240109,'Nether-Drakonid Warlord','The Last Vigil',80,80,2,14,0,1, 1,10,0, 40.0,1.0,1.4,3.4, 1,0,''),
 (9240110,'Infernal Colossus','The Last Vigil',80,80,2,14,0,1, 1,10,0, 44.0,1.0,1.6,3.5, 1,0,'');

DELETE FROM `creature_template_model` WHERE `CreatureID` BETWEEN 9240001 AND 9240110;
INSERT INTO `creature_template_model`
 (`CreatureID`,`Idx`,`CreatureDisplayID`,`DisplayScale`,`Probability`) VALUES
 (9240001,0, 17542,1,1),  -- Wrathguard
 (9240002,0, 17206,1,1),  -- Mo'arg (Moarg1)
 (9240003,0, 19679,1,1),  -- FelBeastShadowmoon
 (9240004,0, 14173,1,1),  -- VoidTerror
 (9240005,0, 27358,1,1),  -- CrystalSatyr
 (9240101,0,133442,1,1),  -- MagtheridonHD
 (9240102,0, 70006,1,1),  -- Archimonde (Archimondea)
 (9240103,0,218291,1,1),  -- Eredar
 (9240104,0, 23177,1,1),  -- EredarFemale
 (9240105,0, 17095,1,1),  -- DoomGuardOutland
 (9240106,0, 16632,1,1),  -- Pitlord
 (9240107,0, 16635,1,1),  -- VoidLord
 (9240108,0, 23428,1,1),  -- VoidGod
 (9240109,0, 20731,1,1),  -- NetherDrakonidBoss
 (9240110,0,   169,1,1);  -- Infernal

-- ---------------------------------------------------------------------------
-- 2) the defended objective: Lich Phylactery (9240200)
-- faction 35 (Friendly) + UNIT_FLAG_IMMUNE_TO_PC (256): players cannot attack it;
-- the wave engine seeds it onto every besieger's threat (300% baseline) so they
-- collapse onto it. The engine OVERRIDES HP/armor/regen at spawn (TowerOfSouls.cpp
-- EnsureObjective): HP scales with group level (cap 500M), armor 500, regen
-- 0.001%/s in+out of combat, full-heal each wave clear, death ENDS THE RUN.
-- Both shadow visuals (15473 Shadowform + 72523 Shadowmourne Visual High) are
-- applied at spawn. type 6 = Undead.
-- ---------------------------------------------------------------------------
DELETE FROM `creature_template` WHERE `entry` = 9240200;
INSERT INTO `creature_template`
 (`entry`,`name`,`subname`,`minlevel`,`maxlevel`,`exp`,`faction`,`npcflag`,`rank`,`unit_class`,`unit_flags`,`type`,`type_flags`,`HealthModifier`,`ManaModifier`,`ArmorModifier`,`DamageModifier`,`RegenHealth`,`MovementType`,`AIName`) VALUES
 (9240200,'Lich Phylactery','The Last Vigil',80,80,2,35,0,0,
  1,256,6,0, 1.0,1.0,1.0, 0.0,0,0,'');

DELETE FROM `creature_template_model` WHERE `CreatureID` = 9240200;
INSERT INTO `creature_template_model`
 (`CreatureID`,`Idx`,`CreatureDisplayID`,`DisplayScale`,`Probability`) VALUES
 (9240200,0, 7919, 1, 1);   -- Lich (base); shrouded by the two spawn auras

-- ---------------------------------------------------------------------------
-- 3) the wave catalog (with is_boss + min_wave native)
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS `tower_of_souls_enemies`;   -- clean transition: legacy pre-rename table
DROP TABLE IF EXISTS `loom_vigil_enemies`;
CREATE TABLE `loom_vigil_enemies` (
  `enemy_type`     TINYINT UNSIGNED NOT NULL COMMENT '0=Illidari 1=FelDemon 2=Shadowmoon 3=reserve',
  `creature_entry` INT UNSIGNED     NOT NULL COMMENT 'creature_template.entry',
  `is_boss`        TINYINT(1)       NOT NULL DEFAULT 0 COMMENT '1=boss pool (every-10th wave)',
  `min_wave`       INT UNSIGNED     NOT NULL DEFAULT 0 COMMENT 'boss surfaces only at/after this wave',
  `comment`        VARCHAR(100)     NOT NULL DEFAULT '',
  PRIMARY KEY (`enemy_type`, `creature_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='mod-tower-of-souls (The Last Vigil) enemy catalog';

INSERT INTO `loom_vigil_enemies` (`enemy_type`,`creature_entry`,`is_boss`,`min_wave`,`comment`) VALUES
-- 0 Illidari (stock blood elf / demon hunter besiegers)
(0,21742,0,0,'Sunfury Eradicator'),
(0,21743,0,0,'Sunfury Blood Lord'),
(0,21180,0,0,'Demon Hunter Initiate'),
(0,21505,0,0,'Sunfury Summoner'),
(0,28720,0,0,'Illidari Dreadlord'),
-- 1 Fel Demon (stock Shadowhoof + new Ascension demons)
(1,22859,0,0,'Shadowhoof Summoner'),
(1,9240001,0,0,'Felforged Wrathguard'),
(1,9240002,0,0,'Mo''arg Siegebreaker'),
(1,9240004,0,0,'Void Terror'),
(1,9240005,0,0,'Crystalfel Satyr'),
-- 2 Shadowmoon (stock orcs/drakonid + new fel beast)
(2,22082,0,0,'Shadowmoon Slayer'),
(2,22084,0,0,'Shadowmoon Chosen'),
(2,22072,0,0,'Shadowsworn Drakonid'),
(2,22081,0,0,'Shadowmoon Darkweaver'),
(2,9240003,0,0,'Shadowmoon Fel Beast'),
-- BOSS tier (is_boss=1) — escalating by min_wave
(1,27036,1,10,'Dreadlord (Metamorphosis)'),
(1,29620,1,10,'Dreadlord Mal''ganis'),
(1,9240105,1,10,'Doomguard Overlord'),
(1,9240106,1,10,'Annihilan Pit Lord'),
(1,9240103,1,20,'Eredar Lord of the Black Gate'),
(1,9240104,1,20,'Eredar Sorceress'),
(1,9240109,1,20,'Nether-Drakonid Warlord'),
(1,9240110,1,20,'Infernal Colossus'),
(1,9240101,1,30,'Magtheridon, the Caged Wrath'),
(1,9240107,1,30,'Void Lord'),
(1,9240102,1,40,'Echo of Archimonde'),
(1,9240108,1,40,'The Void God');

-- ----------------------------------------------------------------------------
-- 4) Chat command registrations (acore_world.command).
-- security: 0=Player 1=Moderator 2=GameMaster 3=Administrator
-- `.vigil` is canonical (The Last Vigil); `.tower` is kept as a back-compat alias.
-- ----------------------------------------------------------------------------
DELETE FROM `command` WHERE `name` IN
 ('vigil','vigil enter','vigil leave','vigil status','vigil start',
  'tower','tower enter','tower leave','tower status','tower start');
INSERT INTO `command` (`name`, `security`, `help`) VALUES
('vigil',        0, 'The Last Vigil — guild objective-defense survival. See .vigil enter/leave/status/start.'),
('vigil enter',  0, 'Start a Last Vigil run for you and your nearby party (phased; level-gated).'),
('vigil leave',  0, 'Leave the Last Vigil run. As leader/solo this ends the run for the group.'),
('vigil status', 0, 'Show your current wave, time left, difficulty, live enemies, and best wave reached.'),
('vigil start',  0, 'Force the pre-wave countdown to end and begin the assault immediately.'),
('tower',        0, '(alias of .vigil) The Last Vigil — objective-defense survival.'),
('tower enter',  0, '(alias) Start a Last Vigil run for you and your nearby party.'),
('tower leave',  0, '(alias) Leave the Last Vigil run.'),
('tower status', 0, '(alias) Show your current wave, time left, difficulty, live enemies, and best wave.'),
('tower start',  0, '(alias) Force the pre-wave countdown to end and begin the assault immediately.');
