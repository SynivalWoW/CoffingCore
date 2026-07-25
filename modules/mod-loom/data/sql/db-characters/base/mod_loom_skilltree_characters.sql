-- mod-loom — skill-tree loadouts (characters DB)
-- Each character can save multiple named Paragon loadouts; one is active.
-- Per-loadout node ranks store the allocated rank of each node. Committed
-- Rune Embers = sum of the active loadout's node rank costs (computed at
-- runtime from mod_loom_skilltree_node_ranks); spendable = wallet.lifetime -
-- committed (see character_loom_embers).
CREATE TABLE IF NOT EXISTS `character_loom_skilltree_loadouts` (
  `guid`       INT UNSIGNED     NOT NULL,
  `loadout_id` INT UNSIGNED     NOT NULL,
  `name`       VARCHAR(64)      NOT NULL DEFAULT 'Loadout',
  `is_active`  TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `loadout_id`),
  KEY `idx_active` (`guid`, `is_active`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_skilltree_ranks` (
  `guid`       INT UNSIGNED     NOT NULL,
  `loadout_id` INT UNSIGNED     NOT NULL,
  `node_id`    INT UNSIGNED     NOT NULL,
  `rank`       TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `loadout_id`, `node_id`),
  KEY `idx_guid_loadout` (`guid`, `loadout_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ── ACCOUNT-WIDE Worldsoul (tree-0, req_class=0) allocations ─────────────────
-- The shared Worldsoul tree (node_id < 9000000) is now account-wide: allocate once,
-- every character on the account inherits it (LoomSkillTree overlays these ranks into
-- each loadout). The class 4th/5th-trees (node_id >= 9000000) stay PER-CHARACTER in
-- character_loom_skilltree_ranks above.
CREATE TABLE IF NOT EXISTS `account_loom_skilltree_worldsoul` (
  `account` INT UNSIGNED     NOT NULL,
  `node_id` INT UNSIGNED     NOT NULL,
  `rank`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account`, `node_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- One-time fold: per account, the MAX rank any character allocated for each tree-0
-- node. Idempotent (GREATEST on duplicate; legacy char rows kept). Class nodes excluded.
INSERT INTO `account_loom_skilltree_worldsoul` (account, node_id, `rank`)
SELECT c.account, r.node_id, MAX(r.`rank`)
FROM `character_loom_skilltree_ranks` r
JOIN `characters` c ON c.guid = r.guid
WHERE r.node_id < 9000000
GROUP BY c.account, r.node_id
ON DUPLICATE KEY UPDATE `rank` = GREATEST(`account_loom_skilltree_worldsoul`.`rank`, VALUES(`rank`));

-- ── Purge: AC serverside-spell collision (node spells 100001/100100/100101/100102 → 105xxx) ──
-- Before the remap, allocating nodes 7/48/49/50 called learnSpell() with ids that
-- collide with AzerothCore's own serverside spell_dbc rows ("Drain Soul increased
-- damage" etc.), persisting them into character_spell. ApplyBuildSpells reconciles
-- only over spell ids present in mod_loom_skilltree_node_ranks, so after the remap
-- the stale spells are never unlearned — purge them here. Players never legitimately
-- know these serverside spells, so the DELETE is safe and idempotent; the 105xxx
-- replacements re-apply from the active loadout on next login.
DELETE FROM `character_spell` WHERE `spell` IN (100001,100100,100101,100102);
DELETE FROM `character_aura`  WHERE `spell` IN (100001,100100,100101,100102);
