-- ============================================================================
-- mod-loom — Reagent Bank: private invisible Auction House auctioneer
-- ----------------------------------------------------------------------------
-- creature_template 600410 is summoned (TempSummon, timed despawn) on top of the
-- player when they press "open AH" in the Reagent Bank panel (LoomReagentBank.cpp
-- OnOpenAH). The core's Player::GetNPCIfCanInteractWith then accepts it because it
-- is in the same map, alive, neutral (reaction > unfriendly), carries the
-- UNIT_NPC_FLAG_AUCTIONEER flag, and sits at distance 0 (< INTERACTION_DISTANCE).
-- WorldSession::SendAuctionHello resolves the auction house from the creature's
-- faction (35 -> Neutral -> house 7), so nothing is hardcoded on the C++ side.
--
--   entry      600410   (CoffingQuest custom NPC range; companions use 600400-2)
--   faction    35       "Friendly" — friendly to ALL players/factions, so the
--                       reaction check passes for both Alliance and Horde, and the
--                       faction has neither A/H mask -> Neutral auction house.
--   npcflag    2097152  UNIT_NPC_FLAG_AUCTIONEER (0x00200000) — REQUIRED by the
--                       interact check.
--   unit_flags 33554434 UNIT_FLAG_NON_ATTACKABLE (0x2) | UNIT_FLAG_NOT_SELECTABLE
--                       (0x02000000) — non-targetable, non-attackable.
--   display    11686    stock 3.3.5a invisible "Invisible Stalker" — renders
--                       nothing. Lives in creature_template_model (MAIN split
--                       schema), NOT a modelid1 column on creature_template.
--   minlevel=maxlevel=80 so it is alive with valid stats; MovementType 0
--   (stationary); flags_extra 2 (NO_XP); RegenHealth 1; no AI / no script.
--
-- Idempotent: DELETE+INSERT, safe to re-apply (DB updater re-runs changed base
-- files). MySQL 8.4 / AzerothCore MAIN schema (creature_template_model split).
-- ============================================================================

DELETE FROM `creature_template`       WHERE `entry`      = 600410;
DELETE FROM `creature_template_model` WHERE `CreatureID` = 600410;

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
 (600410,0,0,0,0,0,
  'Loom Auctioneer','Reagent Bank','',0,80,80,0,35,2097152,
  1,1.14286,0,0,2000,2000,1,1,1,33554434,2048,0,0,0,0,0,
  0,0,0,0,0,0,'',
  0,1,1,1,1,1,
  0,0,1,
  2,'',0);

INSERT INTO `creature_template_model`
(`CreatureID`,`Idx`,`CreatureDisplayID`,`DisplayScale`,`Probability`,`VerifiedBuild`)
VALUES
 (600410,0,11686,1,1,0);
