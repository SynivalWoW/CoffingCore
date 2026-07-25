-- =====================================================================
-- mod-dualclass : ACTIVATION NPC — WORLD DB
-- Target: acore_world (MySQL 8.0.46 — no MariaDB syntax)
-- =====================================================================
--
-- The player-facing Dual-Class binder. Appearance: the VOIDWALKER model
-- (user, 2026-07-17). Verified against the live world DB rather than guessed:
--   creature_template 1860 'Voidwalker' -> creature_template_model.CreatureDisplayID = 1132
--
-- NOTE this AC revision stores models in `creature_template_model`, NOT in the old
-- creature_template.modelid1..4 columns (those no longer exist here).
--
-- Entry 990010 was confirmed FREE (990001 is the Wardrobe Collector, which is being
-- retired with the Wardrobe).
--
-- The gossip/behaviour lives in ScriptName = 'npc_dualclass_activator'
-- (mod-dualclass/src/DualClassActivation.cpp). The NPC only OFFERS activation; the
-- attunement gate and the destructive wipe are enforced server-side there — the menu
-- is never trusted.
--
-- NOT SPAWNED by this script on purpose: placement is a designer decision. Spawn with
--   .npc add 990010
-- once you have picked a home for it.
-- ---------------------------------------------------------------------

SET @ENTRY   := 990010;
SET @DISPLAY := 1132;   -- Voidwalker (from creature_template 1860)

-- NOTE: this revision has NO `creature_template`.`scale` column (verified against the live
-- schema — an earlier draft included it and would have failed on apply). Display scale now
-- lives on creature_template_model.DisplayScale, set below.
DELETE FROM `creature_template` WHERE `entry` = @ENTRY;
INSERT INTO `creature_template`
  (`entry`, `name`, `subname`, `IconName`, `gossip_menu_id`, `minlevel`, `maxlevel`,
   `faction`, `npcflag`, `speed_walk`, `speed_run`, `rank`, `unit_class`,
   `unit_flags`, `type`, `type_flags`, `RegenHealth`, `MovementType`, `flags_extra`, `ScriptName`)
VALUES
  (@ENTRY, 'Voidbound Arbiter', 'Dual-Class', 'Speak', 0, 80, 80,   -- entry..maxlevel
   35, 1, 1, 1.14286, 1, 2,                                          -- faction, npcflag, speeds, rank, unit_class
   0, 8, 0, 1, 0, 2, 'npc_dualclass_activator');                     -- unit_flags, type, type_flags, RegenHealth, MovementType, flags_extra, ScriptName
-- faction 35    = friendly to everyone
-- npcflag 1     = GOSSIP
-- rank 1        = elite (cosmetic here)
-- unit_class 2  = paladin-ish stat template (irrelevant for a civilian gossip NPC)
-- type 8        = ELEMENTAL (fits a voidwalker); type_flags 0
-- flags_extra 2 = CREATURE_FLAG_EXTRA_CIVILIAN (not attackable, no aggro)

DELETE FROM `creature_template_model` WHERE `CreatureID` = @ENTRY;
INSERT INTO `creature_template_model`
  (`CreatureID`, `Idx`, `CreatureDisplayID`, `DisplayScale`, `Probability`, `VerifiedBuild`)
VALUES
  (@ENTRY, 0, @DISPLAY, 1, 1, 0);
