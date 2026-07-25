-- ============================================================================
-- mod-loom — world-data fixes (server.log cleanliness + 4th-tree forms)
-- ============================================================================
-- Idempotent; safe to re-apply (the updater re-runs changed base files).

-- 1) 4th-tree shapeshift forms (103-115): clear per-race overrides so each form
--    shows its OWN CreatureDisplayID from SpellShapeshiftForm.dbc (the custom
--    models staged for the client MPQ). Also drop invalid-race rows (0 / >21).
--    Guarded: player_shapeshift_model comes from the shapeshift system and may
--    not exist on a bare AC — skip cleanly if so (don't halt the DB updater).
SET @t := (SELECT COUNT(*) FROM information_schema.TABLES
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'player_shapeshift_model');
SET @d := IF(@t > 0,
  'DELETE FROM `player_shapeshift_model` WHERE `ShapeshiftID` IN (103,104,105,106,107,108,109,110,111,112,113,114,115) OR `RaceID` = 0 OR `RaceID` > 21',
  'DO 0');
PREPARE _s FROM @d; EXECUTE _s; DEALLOCATE PREPARE _s;

-- 2) Clear deprecated IMMUNITY_KNOCKBACK (0x40000000) on CoffingQuest NPCs.
UPDATE `creature_template` SET `flags_extra` = `flags_extra` & ~0x40000000
  WHERE `entry` IN (133700, 133701);

-- 3) Zero missing-loot refs on the summoned tree bosses.
UPDATE `creature_template` SET `lootid` = 0
  WHERE `entry` IN (987400, 987401, 987408, 987411);

-- 4) spell_group stack-rule warning fix: stock AC aggregation groups 1025/1125/1126
--    span different stat-auras, so rule 3 (EXCLUSIVE_SAME_EFFECT) can't resolve a
--    shared aura. Their sub-groups already use rule 4 (EXCLUSIVE_HIGHEST); align.
UPDATE `spell_group_stack_rules` SET `stack_rule` = 4 WHERE `group_id` IN (1025, 1125, 1126);

-- Ser Coffington (133700) + companion NPC (133701): strip the deprecated
-- flags_extra bit IMMUNITY_KNOCKBACK (0x40000000) the core now warns about
-- (knockback immunity migrated to the creature_immunities system). Idempotent.
UPDATE `creature_template` SET `flags_extra` = `flags_extra` & ~0x40000000
WHERE `entry` IN (133700, 133701) AND (`flags_extra` & 0x40000000) <> 0;
