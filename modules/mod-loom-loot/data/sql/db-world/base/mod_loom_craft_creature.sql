-- ============================================================================
-- mod-loom-loot — CoffingQuest Crafting Suite (WS5)
-- Professions gossip NPC (fallback for the *-all inventory actions when the
-- client addon is not installed). ScriptName = "npc_loom_professions"
-- (registered in LoomCraft.cpp). Spawn it with .npc add 710900 in-world.
--
-- Mirrors the mod-item-upgrade NPC pattern (creature_template +
-- creature_template_model). Entry 710900 is clear of all custom ranges.
-- ============================================================================

DELETE FROM `creature_template_model` WHERE `CreatureID` = 710900;
DELETE FROM `creature_template`        WHERE `entry`      = 710900;

INSERT INTO `creature_template`
    (`entry`,`name`,`subname`,`IconName`,`gossip_menu_id`,`minlevel`,`maxlevel`,`exp`,`faction`,
     `npcflag`,`rank`,`dmgschool`,`baseattacktime`,`rangeattacktime`,`unit_class`,`unit_flags`,
     `type`,`type_flags`,`lootid`,`pickpocketloot`,`skinloot`,`AIName`,`MovementType`,`HoverHeight`,
     `RacialLeader`,`movementId`,`RegenHealth`,`flags_extra`,`ScriptName`)
VALUES
    (710900, 'Loomwright Tessa', 'CoffingQuest Professions', 'Buy', 0, 80, 80, 2, 35,
     1, 0, 0, 2000, 0, 1, 2147483648,
     7, 138936390, 0, 0, 0, '', 0, 1,
     0, 0, 1, 0, 'npc_loom_professions');

INSERT INTO `creature_template_model`
    (`CreatureID`,`Idx`,`CreatureDisplayID`,`DisplayScale`,`Probability`,`VerifiedBuild`)
VALUES
    (710900, 0, 19646, 1, 1, 0);
