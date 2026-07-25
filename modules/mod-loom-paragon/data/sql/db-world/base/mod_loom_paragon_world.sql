-- LoomParagon — world-DB changes (rebuild on the Design System model)
-- Apply to: world database
--
-- The procedural graph means the old 50-board / 750-node grid data is no longer
-- used. The Runic Archive NPC (entry 99996) keeps its gossip, but now its only
-- job is to open the in-game addon board via an AIO trigger (handled in
-- LoomParagon_Server.lua / Eluna gossip), instead of rendering text menus.

-- Remove grid-era board geometry (graph is generated procedurally now).
DROP TABLE IF EXISTS `paragon_board_nodes`;
-- `paragon_boards` and `paragon_glyphs` headers may be repurposed later; left intact.

-- Keep the Runic Archive creature template (99996) as-is. If you want the NPC to
-- auto-open the board, add an Eluna gossip hook in lua_scripts that calls:
--    AIO.Handle(player, "LoomParagon", "OpenBoard")   -- (optional convenience)
-- For Phase 1 the player simply types /paragon.

-- ── Bespoke node procs (Phase 4) ─────────────────────────────────────────────
-- Maps a graph node to a real in-game aura applied while the node is allocated.
-- node_id 'w{wedge}_k{idx}' = a keystone; 'w{wedge}_n{idx}' = a notable.
-- Wedge order per class matches CLASS_SPECS in ParagonGraph.lua (wedge 0 = the
-- class's first spec). The C++ engine loads this at startup and AddAura()s it.
-- This is the CONTENT HOOK: assign your own (incl. custom DBC) spell ids per node.
CREATE TABLE IF NOT EXISTS `mod_loom_paragon_node_spells` (
  `class_id` TINYINT UNSIGNED NOT NULL,
  `node_id`  VARCHAR(32)      NOT NULL,
  `spell_id` INT UNSIGNED     NOT NULL,
  PRIMARY KEY (`class_id`, `node_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Starter set — real, low-risk WotLK auras as working illustrations (their icons
-- come for free). Replace/extend with tuned or custom spells.
INSERT INTO `mod_loom_paragon_node_spells` (class_id, node_id, spell_id) VALUES
  (1,  'w0_k0', 6673),   -- Warrior / Arms keystone   -> Battle Shout (AP)
  (2,  'w0_k0', 465),    -- Paladin / Holy keystone   -> Devotion Aura (armor)
  (3,  'w0_k0', 13165),  -- Hunter  / Beast keystone  -> Aspect of the Hawk
  (8,  'w0_k0', 1459),   -- Mage    / Arcane keystone -> Arcane Intellect (INT)
  (11, 'w0_k0', 1126)    -- Druid   / Balance keystone-> Mark of the Wild
ON DUPLICATE KEY UPDATE spell_id = VALUES(spell_id);

-- ── Guild Hub Curator NPC (entry 99011) ──────────────────────────────────────
-- Gossip NPC handled by CreatureScript 'npc_loom_guild_hub_curator'. Model is
-- copied from the Spirit Healer (entry 6491, present in every world DB) so this
-- is turnkey; swap CreatureDisplayID later if you want a different look.
DELETE FROM `creature_template` WHERE `entry` = 99011;
INSERT INTO `creature_template`
  (`entry`, `name`, `subname`, `minlevel`, `maxlevel`, `faction`, `npcflag`, `unit_class`, `type`, `flags_extra`, `ScriptName`)
VALUES
  (99011, 'Hub Curator', 'LoomParagon', 80, 80, 35, 1, 1, 7, 2, 'npc_loom_guild_hub_curator');

DELETE FROM `creature_template_model` WHERE `CreatureID` = 99011;
INSERT INTO `creature_template_model` (`CreatureID`, `Idx`, `CreatureDisplayID`, `DisplayScale`, `Probability`)
  SELECT 99011, 0, `CreatureDisplayID`, 1, 1 FROM `creature_template_model` WHERE `CreatureID` = 6491 LIMIT 1;

-- Spawn it where you like in-game:  .npc add 99011
