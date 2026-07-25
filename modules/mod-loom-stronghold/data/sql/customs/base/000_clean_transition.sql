-- ============================================================================
-- mod-loom-stronghold — CLEAN TRANSITION (applies FIRST: 000_)
--
-- Drops the legacy `gv_*` tables left by the pre-rename "mod-guild-village"
-- module so the rebranded `loom_stronghold_*` schema (001_…026_) applies onto a
-- clean slate. Targets the configured customs schema (LoomStronghold.Database.Name,
-- default `customs`).
--
-- ⚠ WIPES all pre-rename guild-base state: treasuries, upgrades, production,
--   expeditions, quests, teleport points, and the legacy customs update-tracker.
--   This is intentional for the rename ("clean transition"). The rebranded
--   tracking table (loom_stronghold_updates) also starts empty, so the customs
--   updater treats the rig as a fresh install and re-applies every base file.
-- ============================================================================
DROP TABLE IF EXISTS `customs`.`gv_guild_quests`;
DROP TABLE IF EXISTS `customs`.`gv_quest_creature_multi`;
DROP TABLE IF EXISTS `customs`.`gv_quest_catalog`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_member_watch`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_active`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_loot`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_requirements`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_mission_cost`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_gear_catalog`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_catalog`;
DROP TABLE IF EXISTS `customs`.`gv_expedition_guild`;
DROP TABLE IF EXISTS `customs`.`gv_production_upgrade`;
DROP TABLE IF EXISTS `customs`.`gv_production_catalog`;
DROP TABLE IF EXISTS `customs`.`gv_production_active`;
DROP TABLE IF EXISTS `customs`.`gv_teleport_back`;
DROP TABLE IF EXISTS `customs`.`gv_teleport_player`;
DROP TABLE IF EXISTS `customs`.`gv_teleport_menu`;
DROP TABLE IF EXISTS `customs`.`gv_loot`;
DROP TABLE IF EXISTS `customs`.`gv_upgrade_poi`;
DROP TABLE IF EXISTS `customs`.`gv_upgrade_catalog`;
DROP TABLE IF EXISTS `customs`.`gv_upgrades`;
DROP TABLE IF EXISTS `customs`.`gv_expansion_gameobjects`;
DROP TABLE IF EXISTS `customs`.`gv_expansion_creatures`;
DROP TABLE IF EXISTS `customs`.`gv_gameobject_template`;
DROP TABLE IF EXISTS `customs`.`gv_creature_template`;
DROP TABLE IF EXISTS `customs`.`gv_currency`;
DROP TABLE IF EXISTS `customs`.`gv_guild`;
DROP TABLE IF EXISTS `customs`.`gv_updates`;
