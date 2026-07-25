-- mod-loom-loot — GM chat command registrations (acore_world.command)
-- Mirrors the SEC levels in LoomLootCommandScript (loom_loot_commandscript.cpp).
-- security: 0=Player, 1=Moderator, 2=GameMaster, 3=Administrator.
--
-- NOTE: we do NOT (re)insert the bare 'loom' root row here — mod-loom owns it.
-- The chat-command loader merges sub-tables sharing the 'loom' root token, so
-- 'loom loottier' coexists with mod-loom's 'loom prestige'/'loom hardcore'.
-- These rows only supply help text + the DB security override for our leaves.
--
-- Idempotent: DELETE the exact names first, then INSERT. Re-runnable. No USE.

DELETE FROM `command` WHERE `name` IN ('loom loottier', 'loomloot', 'loomloot settier');
INSERT INTO `command` (`name`, `security`, `help`) VALUES
('loom loottier',   2, 'Syntax: .loom loottier <tier 0-5> [target]\nForce a rarity tier (and a fresh affix roll for that tier) onto an equipped item. target = a shift-clicked item (its link is matched against your equipped gear) OR a bare equipment slot 0-18; defaults to main hand (15). Affects your selected player, else yourself.'),
('loomloot',        2, 'mod-loom-loot GM command group.'),
('loomloot settier',2, 'Syntax: .loomloot settier <tier 0-5> [slot 0-18] [playerName]\nLegacy alias of .loom loottier. Force a rarity tier onto an equipped slot (default main hand 15) on a named player, your selected player, or yourself.');
