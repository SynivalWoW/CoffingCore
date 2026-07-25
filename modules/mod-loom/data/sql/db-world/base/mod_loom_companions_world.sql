-- ============================================================================
-- mod-loom — Companions system: starter companion creatures
-- ----------------------------------------------------------------------------
-- Three summonable personal companions for the ALE Companions Lua system
-- (lua_scripts/Companions/). Stats come from creature_template + the core
-- class/level stat tables; the Lua only spawns/follows/attacks. See README.
--
-- Faction 35 = "Friendly" (friendly to ALL players & factions) — required for
-- the cross-faction (ARAC) realm so companions never aggro or killsteal across
-- factions. The Lua SetFaction override is intentionally NOT used; this row is
-- the single source of truth for faction.
--
-- Idempotent: DELETE+INSERT, safe to re-apply (DB updater re-runs changed base
-- files). MySQL 8.4 / AzerothCore MAIN schema (creature_template_model split).
-- ============================================================================

DELETE FROM `creature_template` WHERE `entry` IN (600400, 600401, 600402);
DELETE FROM `creature_template_model` WHERE `CreatureID` IN (600400, 600401, 600402);

-- ---------------------------------------------------------------------------
-- creature_template
--   unit_class 1 (Warrior) for melee/beast, 2 (Paladin) gives a mana bar for
--   the caster. minlevel=maxlevel=80 so base health/mana scale to the level cap
--   via creature_classlevelstats, then HealthModifier/ManaModifier tune it.
--   AIName 'SmartAI' so abilities can be bolted on later via smart_scripts
--   (none shipped in v1 — see the optional block at the bottom of this file).
--   subname carries the companion flavor text (replaces the removed Lua rename).
-- ---------------------------------------------------------------------------
INSERT INTO `creature_template`
(`entry`,`difficulty_entry_1`,`difficulty_entry_2`,`difficulty_entry_3`,`KillCredit1`,`KillCredit2`,
 `name`,`subname`,`IconName`,`gossip_menu_id`,`minlevel`,`maxlevel`,`exp`,`faction`,`npcflag`,
 `speed_walk`,`speed_run`,`rank`,`dmgschool`,`BaseAttackTime`,`RangeAttackTime`,
 `BaseVariance`,`RangeVariance`,`unit_class`,`unit_flags`,`unit_flags2`,`dynamicflags`,`family`,`type`,`type_flags`,`lootid`,
 `pickpocketloot`,`skinloot`,`PetSpellDataId`,`VehicleId`,`mingold`,`maxgold`,`AIName`,
 `MovementType`,`HoverHeight`,`HealthModifier`,`ManaModifier`,`ArmorModifier`,`ExperienceModifier`,
 `RacialLeader`,`movementId`,`RegenHealth`,
 `flags_extra`,`ScriptName`,`VerifiedBuild`)
VALUES
 (600400,0,0,0,0,0,'Coffing Squire',"A loyal companion","",0,80,80,0,35,0,
  1,1.14286,1,0,2000,2000,1,1,1,0,2048,0,0,7,0,0,
  0,0,0,0,0,0,'SmartAI',
  2,1,1.2,1,1,1,
  0,0,1,
  0,'',0),
(600401,0,0,0,0,0,'Ember Acolyte',"A loyal companion","",0,80,80,0,35,0,
  1,1.14286,1,0,2000,2000,1,1,2,0,2048,0,0,7,0,0,
  0,0,0,0,0,0,'SmartAI',
  2,1,0.9,1,1,1,
  0,0,1,
  0,'',0),
(600402,0,0,0,0,0,'Soulbound Wolf',"A loyal companion","",0,80,80,0,35,0,
  1,1.14286,1,0,1800,2000,1,1,1,0,2048,0,1,7,0,0,
  0,0,0,0,0,0,'SmartAI',
  2,1,1.0,1,1,1,
  0,0,1,
  0,'',0);

-- ---------------------------------------------------------------------------
-- creature_template_model — verified stock 3.3.5a display IDs:
--   600400 -> 3167  Character\Human\Male\HumanMale.mdx      (melee squire)
--   600401 -> 11672 Creature\HighElf\HighElfFemale_Mage.mdx (caster acolyte)
--   600402 -> 1100  Creature\Wolf\Wolf.mdx                  (beast wolf)
-- ---------------------------------------------------------------------------
INSERT INTO `creature_template_model`
(`CreatureID`,`Idx`,`CreatureDisplayID`,`DisplayScale`,`Probability`,`VerifiedBuild`)
VALUES
 (600400,0,3167,1,1,0),
 (600401,0,11672,1,1,0),
 (600402,0,1100,1,1,0);

-- ===========================================================================
-- OPTIONAL — granting the summon/dismiss spells to players
-- ---------------------------------------------------------------------------
-- v1 grant path is a GM command (see README). To instead sell the spells from
-- a vendor, teach them via a "spell scroll" item like the block below (commented
-- out — uncomment, pick free item entries, and add the items to an npc_vendor).
--
-- Summon/dismiss spell IDs (all zero-effect stock dummies, fire the ALE hook):
--   42880 Coffing Squire | 64446 Ember Acolyte | 49305 Soulbound Wolf | 24875 Dismiss
--
-- DELETE FROM `item_template` WHERE `entry` IN (600400,600401,600402,600403);
-- INSERT INTO `item_template`
-- (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`Flags`,`bonding`,
--  `spellid_1`,`spelltrigger_1`,`spellcharges_1`,`SkillID`,`InventoryType`,
--  `stackable`,`maxcount`,`Material`,`sheath`)
-- VALUES
--  (600400,0,0,'Whistle: Coffing Squire',13868,3,0,1,  42880,0,1,0,0, 1,1,0,0),
--  (600401,0,0,'Whistle: Ember Acolyte',13868,3,0,1,   64446,0,1,0,0, 1,1,0,0),
--  (600402,0,0,'Whistle: Soulbound Wolf',13868,3,0,1,  49305,0,1,0,0, 1,1,0,0),
--  (600403,0,0,'Companion Dismissal Charm',13868,3,0,1,24875,0,1,0,0, 1,1,0,0);
--
-- OPTIONAL — give a companion an ability via SmartAI (AIName='SmartAI' is set):
--   e.g. make the Coffing Squire cast a strike on aggro. Pick a real spell id.
-- DELETE FROM `smart_scripts` WHERE `entryorguid` = 600400 AND `source_type` = 0;
-- INSERT INTO `smart_scripts`
-- (`entryorguid`,`source_type`,`id`,`link`,`event_type`,`event_phase_mask`,`event_chance`,
--  `event_flags`,`event_param1`,`event_param2`,`event_param3`,`event_param4`,
--  `action_type`,`action_param1`,`action_param2`,`action_param3`,`action_param4`,
--  `action_param5`,`action_param6`,`target_type`,`target_param1`,`target_param2`,
--  `target_param3`,`target_x`,`target_y`,`target_z`,`target_o`,`comment`)
-- VALUES
--  (600400,0,0,0,0,0,100,0,3000,6000,8000,12000, 11,6660,0,0,0,0,0, 2,0,0,0,0,0,0,0,'Coffing Squire - cast on victim');
-- ===========================================================================
