/*
mod-faction-free EntryChecker -- RUN FIRST, before factionfree_world.sql is applied.
(from gitdalisar/mod-Faction-Free; `acore_world`. qualifiers stripped -- select your
world DB first, e.g. USE acore_world; on live or USE Acpb_world; on the test realm)

Every query below MUST return zero rows. Any hit = an ID collision with existing
content (CQ has heavy custom ranges: HeroicFlags / mod-loom / guild-village) and
you must renumber the colliding block in factionfree_world.sql before applying.
*/


/*Check to see if entry 500000 and 500001 are free to add the creature templates for the Teleport Network*/
SELECT `entry`, `name`, `subname`, `faction`, `npcflag` FROM `creature_template` WHERE `entry` IN (500000, 500001);
/*Check to see if GUIDs 500000000-500000019 are free to add the creature objects for the Teleport Network*/
SELECT `guid`, `id1`, `map`, `zoneId`, `areaId` FROM `creature` WHERE `guid` BETWEEN 5000000 AND 5000019;
/*Check to see if entry 500000, 500001, and 500003 are free to add the broadcast text entries for the Teleport Network*/
SELECT `ID`, `LanguageID`, `MaleText`, `FemaleText` FROM `broadcast_text` WHERE `ID` IN (500000, 500001, 500003);
/*Check to see if entry 500000, 500001, and 500003 are free to add the npc text entries for the Teleport Network*/
SELECT `ID`, `text0_0`, `text0_1`, `lang0` FROM `npc_text` WHERE `ID` IN (500000, 500001, 500003);
/*Check to see if entry 500000-500004 are free to add the gameobject templates for the Teleport Network*/
SELECT `entry`, `type`, `displayId`, `name` FROM `gameobject_template` WHERE `entry` BETWEEN 500000 AND 500004;
/*Check to see if GUIDs 500000000-500000049 are free to add the gameobjects for the Teleport Network*/
SELECT `guid`, `id`, `map`, `zoneId`, `areaId` FROM `gameobject` WHERE `guid` BETWEEN 5000000 AND 5000049;

/*AGAIN: Please note that if you have any results back from these queries you will need to modify the FactionFree.sql
to use new and free entry, id, or GUID values.*/