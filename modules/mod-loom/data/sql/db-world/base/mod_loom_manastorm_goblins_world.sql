-- ============================================================================
-- mod-loom — Manastorm "Greedy Goblins" (Realm Stage 5)
-- ----------------------------------------------------------------------------
-- WORLD DB. A rare fleeing treasure goblin that has a small chance to appear on
-- a NON-boss creature kill inside a Ser Coffington's Realm run (LoomManastorm.cpp
-- Stage 5). It is summoned near the killer, scaled to the Realm difficulty level
-- (LevelScale), runs FOR ITS LIFE on aggro (so the party has to chase it down),
-- and despawns after ~60s if not slain. On death it drops scaled gold + a chance
-- at bonus Coins/Soul-Shards + a small chance to roll one cache item from the
-- killer's loot band (the Stage-1 GrantRealmCache helper).
--
--   entry        600420   (CoffingQuest custom NPC band 600400-619999; companions
--                          use 600400-600402, the reagent auctioneer 600410 — this
--                          is well clear of the 90000+ custom-data bands and every
--                          stock 3.3.5a creature_template entry).
--   name         'Greedy Goblin'
--   display      7109     stock 3.3.5a green goblin model (the "Goblin Engineer"
--                         creature 622 model). Pulled by sub-query from creature
--                         622's creature_template_model row so the look is valid
--                         with ZERO client patching; 7109 is the documented
--                         fallback. Lives in creature_template_model (MAIN split
--                         schema), NOT a modelid1 column on creature_template.
--   level        1-80     (scaled live by the C++ on summon; the row itself just
--                          needs to be alive with valid base stats)
--   faction      14       "Monster" — hostile to all players (so it can be killed
--                          for the drop, and so the kill is credited as a creature
--                          kill that routes through OnPlayerCreatureKill).
--   speed_run    2.5      FAST — it is a treasure goblin; the party must chase.
--   HealthModifier 0.5    LOW HP — a glass piñata; dies quickly once cornered.
--   AIName       'SmartAI'  so the flee-on-aggro smart_script below drives it.
--   flags_extra  2        CREATURE_FLAG_EXTRA_NO_XP — the goblin grants no XP
--                          (its payout is the loot, handled in C++), and it must
--                          NOT itself be the Realm objective; the C++ matches the
--                          objective by entry, and 600420 is never an objective.
--   MovementType 0        stationary until it flees (the flee motion overrides it).
--   ScriptName   ''       no C++ creature script — the drop is handled by the
--                          player-kill hook in LoomManastorm.cpp, keyed on entry.
--
-- Idempotent: DELETE+INSERT on creature_template / creature_template_model /
-- smart_scripts, safe to re-apply (the DB updater re-runs changed base files).
-- MySQL 8.4 / AzerothCore MAIN schema (creature_template_model split).
-- ============================================================================

DELETE FROM `creature_template`       WHERE `entry`       = 600420;
DELETE FROM `creature_template_model` WHERE `CreatureID`  = 600420;
DELETE FROM `smart_scripts`           WHERE `entryorguid` = 600420 AND `source_type` = 0;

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
 (600420,0,0,0,0,0,
  'Greedy Goblin','Realm Treasure','',0,1,80,0,14,0,
  1.4,2.5,0,0,2000,2000,1,1,1,0,2048,0,0,7,0,0,
  0,0,0,0,0,0,'SmartAI',
  0,1,0.5,1,1,1,
  0,0,1,
  2,'',0);

-- display: stock green goblin model (Goblin Engineer 622). Sub-query keeps it
-- valid with zero client patching; 7109 is the documented literal fallback.
INSERT INTO `creature_template_model`
(`CreatureID`,`Idx`,`CreatureDisplayID`,`DisplayScale`,`Probability`,`VerifiedBuild`)
VALUES
 (600420,0,
  COALESCE((SELECT `CreatureDisplayID` FROM (SELECT `CreatureDisplayID` FROM `creature_template_model`
            WHERE `CreatureID` = 622 AND `Idx` = 0 LIMIT 1) x), 7109),
  1,1,0);

-- ---------------------------------------------------------------------------
-- Flee-on-aggro SmartAI. On entering combat (SMART_EVENT_AGGRO = 4) the goblin
-- turns on run mode (SMART_ACTION_SET_RUN = 59, param1 = 1) then flees away from
-- its attacker (SMART_ACTION_FLEE_FOR_ASSIST = 25, param1 = 1 "with emote"). This
-- is the correct flee-from-the-player action: FLEE_FOR_ASSIST calls
-- Creature::DoFleeToGetAssistance(), which seeks a nearby ally or, finding none
-- (a lone treasure goblin in a cleared room), SetControlled(FLEEING, victim) so it
-- bolts away from the party. We re-arm it every few seconds while in combat
-- (SMART_EVENT_UPDATE_IC = 0) so a single seek does not let it settle and turn to
-- fight — it keeps running until the party corners it or the ~60s C++
-- TEMPSUMMON_TIMED_DESPAWN expires.
-- (SMART_ACTION_FLEE (122) was rejected: its handler flees the TARGET from `me`,
--  and with target=self it would flee from its own position, not the player.)
-- smart_scripts column order (AzerothCore MAIN):
--   entryorguid, source_type, id, link, event_type, event_phase_mask,
--   event_chance, event_flags, event_param1..5, action_type, action_param1..6,
--   target_type, target_param1..4, target_x, target_y, target_z, target_o, comment
-- event_flags 1 = NOT_REPEATABLE (the aggro one-shot); the in-combat re-arm uses
-- the standard min/max repeat window (event_param1..4 = 2000,3000,2000,3000 ms).
-- ---------------------------------------------------------------------------
INSERT INTO `smart_scripts`
(`entryorguid`,`source_type`,`id`,`link`,`event_type`,`event_phase_mask`,`event_chance`,`event_flags`,
 `event_param1`,`event_param2`,`event_param3`,`event_param4`,`event_param5`,
 `action_type`,`action_param1`,`action_param2`,`action_param3`,`action_param4`,`action_param5`,`action_param6`,
 `target_type`,`target_param1`,`target_param2`,`target_param3`,`target_param4`,
 `target_x`,`target_y`,`target_z`,`target_o`,`comment`)
VALUES
 -- id 0: on aggro (once) -> turn on run mode, then (linked) flee.
 (600420,0,0,1,4,0,100,1, 0,0,0,0,0, 59,1,0,0,0,0,0, 1,0,0,0,0, 0,0,0,0,'Greedy Goblin - On Aggro - Set Run'),
 (600420,0,1,0,61,0,100,0, 0,0,0,0,0, 25,1,0,0,0,0,0, 1,0,0,0,0, 0,0,0,0,'Greedy Goblin - Linked - Flee For Assist'),
 -- id 2: in combat, every 2-3s -> keep fleeing (re-arm so it never turns to fight).
 (600420,0,2,0,0,0,100,0, 2000,3000,2000,3000,0, 25,0,0,0,0,0,0, 1,0,0,0,0, 0,0,0,0,'Greedy Goblin - In Combat - Keep Fleeing');
