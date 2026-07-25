-- CoffingQuest — mod-huntmaster
-- creature_template entry for the Improved Pack Leader R3 extra pets.
-- Run against `acore_world` before using Triple Pet.
--
-- NOTE (AzerothCore schema): creature_template has NO modelid* columns —
-- display IDs live in the separate `creature_template_model` table.

DELETE FROM `creature_template` WHERE `entry` = 800100;
INSERT INTO `creature_template`
    (`entry`, `name`, `subname`, `minlevel`, `maxlevel`,
     `faction`, `npcflag`, `speed_walk`, `speed_run`, `BaseAttackTime`,
     `RangeAttackTime`, `unit_class`, `unit_flags`, `type`,
     `type_flags`, `lootid`, `pickpocketloot`, `skinloot`,
     `mingold`, `maxgold`, `AIName`, `ScriptName`)
VALUES
    (800100, 'Huntmaster Companion', 'Pack Pet',
     80, 80,
     -- faction 35 = friendly to all (overridden by script to match pet)
     35, 0, 1.0, 1.14, 2000, 2000,
     -- unit_class 1 = Warrior (melee)
     1,
     0,    -- unit_flags
     1,    -- type 1 = Beast
     0,    -- type_flags
     0, 0, 0,   -- lootid, pickpocketloot, skinloot
     0, 0,      -- mingold, maxgold
     '', 'npc_hm_extra_pet');

-- Display model: placeholder (wolf 903); the npc_hm_extra_pet ScriptedAI
-- overrides the display at spawn to match the player's active pet.
DELETE FROM `creature_template_model` WHERE `CreatureID` = 800100;
INSERT INTO `creature_template_model`
    (`CreatureID`, `Idx`, `CreatureDisplayID`, `DisplayScale`, `Probability`, `VerifiedBuild`)
VALUES
    (800100, 0, 903, 1, 1, 0);
