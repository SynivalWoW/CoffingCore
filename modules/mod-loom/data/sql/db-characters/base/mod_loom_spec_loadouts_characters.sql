-- mod-loom — 5 reserved spec loadouts (characters DB)
--
-- The skill-tree loadout tables (mod_loom_skilltree_characters.sql) already store
-- multiple named loadouts per character keyed by (guid, loadout_id), with one
-- is_active. This migration formalises FIVE RESERVED SPEC SLOTS per character:
-- loadout_id 1..5 are the spec slots. Each holds a FULL unified tree build (the
-- shared account-wide Worldsoul tree-0 is overlaid by the server on top of every
-- slot's per-character class ranks; see LoomSkillTree.cpp), is renamable, and is
-- switched in-place via the spec dropdown (CS REQUEST_APPLY_SPECS -> the slot's
-- loadout_id) or REQUEST_RENAME_SPEC for a name change.
--
-- Mapping is now 1:1 (spec slot N == loadout_id N), not ordinal position, so
-- deleting/renaming a slot can never re-index the others. The server seeds any
-- missing reserved rows on login as a safety net; this file seeds them once for
-- the existing character base so the dropdown is fully populated immediately.
--
-- MySQL 8.4 safe: no USE; CREATE ... IF NOT EXISTS already present in the
-- skilltree base file (this migration only INSERTs reserved rows). Idempotent.

-- Seed the five reserved spec rows for every existing character that lacks them.
-- Default names "Spec 1".."Spec 5"; players rename via REQUEST_RENAME_SPEC.
-- The first reserved slot (1) is made active only if the character currently has
-- NO active loadout, so we never override a player's current selection.
INSERT INTO `character_loom_skilltree_loadouts` (`guid`, `loadout_id`, `name`, `is_active`)
SELECT c.`guid`, s.`slot`, CONCAT('Spec ', s.`slot`), 0
FROM `characters` c
JOIN (SELECT 1 AS `slot` UNION ALL SELECT 2 UNION ALL SELECT 3
      UNION ALL SELECT 4 UNION ALL SELECT 5) s
LEFT JOIN `character_loom_skilltree_loadouts` lo
       ON lo.`guid` = c.`guid` AND lo.`loadout_id` = s.`slot`
WHERE lo.`guid` IS NULL;

-- Ensure every character has exactly one active reserved slot. If none of a
-- character's loadouts is active, activate reserved slot 1.
UPDATE `character_loom_skilltree_loadouts` t
JOIN (
    SELECT g.`guid`
    FROM (SELECT DISTINCT `guid` FROM `character_loom_skilltree_loadouts`) g
    LEFT JOIN `character_loom_skilltree_loadouts` a
           ON a.`guid` = g.`guid` AND a.`is_active` = 1
    WHERE a.`guid` IS NULL
) need ON need.`guid` = t.`guid`
SET t.`is_active` = 1
WHERE t.`loadout_id` = 1;
