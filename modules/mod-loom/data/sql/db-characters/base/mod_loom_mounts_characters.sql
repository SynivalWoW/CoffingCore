-- ============================================================================
-- mod-loom — Vanity Collection: Account-wide Mount spell ownership ledger
-- ============================================================================
-- Track which MOUNT SPELLS the account has learned (SKILL_MOUNTS, id 777).
-- The LoomVanity aggregator reads this table to build the owned mounts grid.
-- Mounts are learned via item use (AddItem + OnUse teaches the ride spell)
-- or GM "Grant All Mounts" (opcode 2604). LoomMounts.cpp manages this table.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `account_loom_mounts` (
  `account`      INT UNSIGNED      NOT NULL,    -- account.id
  `spell_id`     INT UNSIGNED      NOT NULL,    -- the mount spell id (spell id 777 or specific ride spells)
  PRIMARY KEY (`account`,`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Idempotent seed: none at schema time. Records are created when a mount
-- spell is learned (LoomMounts.cpp OnPlayerLearnSpell) or granted via
-- GM opcode 2604 (REQUEST_MOUNT_GRANT_ALL).

-- NOTES:
-- - The mount universe for the Vanity grid = this table's spell_ids.
-- - Client resolves name/icon via GetSpellInfo(spell_id).
-- - Distinct from account_loom_emporium_mounts (should the Emporium ever
--   sell mounts directly in category 5 — currently disabled).
-- - Companions in account_loom_companions (item entries).
-- - Toys in account_loom_toys (item entries).