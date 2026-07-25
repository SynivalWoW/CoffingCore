-- mod-loom — Priest "Oracle" (tab 524) apex FORM node-rank grant.
-- ---------------------------------------------------------------------------
-- The Oracle tree's node layout is GENERATED from the client Talent.dbc by
-- _tools/build_worldsoul_trees.py into mod_loom_worldsoul_trees_world.sql, which
-- DELETEs every node_id >= 9000000 and re-inserts. That generator only knows the
-- Talent.dbc rank spells, so the Arrakoa Aspect form spell (224010, authored by
-- out/gen_oracle_spells.py into mod_loom_oracle_world.sql) is NOT yet attached to
-- any node. This file attaches it as RANK 2 of the apex node 9005933 (which grants
-- Mind Spear 224003 as rank 1), so the apex node grants both the signature nuke
-- and the Arrakoa Aspect shapeshift.
--
-- The 'zz_' filename prefix sorts AFTER 'worldsoul' on the DB-updater's filename
-- path, so this additive rank survives the worldsoul DELETE+INSERT (same pattern
-- as mod_loom_zz_gronnwalker_world.sql / mod_loom_zz_shadow_world.sql). Idempotent:
-- scoped DELETE of (node 9005933, rank 2) then re-INSERT. NOT a DBC change — the
-- form's model is wired in SpellShapeshiftForm.dbc row 110 -> display 80017 ->
-- Creature\arakkoa2\arakkoa2.m2 (already packed in patch-t). FORM_ARRAKOA_HEALER
-- (110) already exists in the core enum (no recompile).

DELETE FROM `mod_loom_skilltree_node_ranks` WHERE `node_id` = 9005933 AND `rank` = 2;
INSERT INTO `mod_loom_skilltree_node_ranks` (`node_id`,`rank`,`spell_id`,`cost`) VALUES
(9005933,2,224010,6000);
