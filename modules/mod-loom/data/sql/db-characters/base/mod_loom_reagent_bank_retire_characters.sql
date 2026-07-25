-- mod-loom — RETIRE the old account Reagent Bank into the Resource Bank (account_loom_vault).
-- =============================================================================================
-- The Loom Resource Bank (account_loom_vault, LoomResourceBank.cpp) is the successor store: pet
-- auto-loot routes crafting mats there, and it holds ANY stackable item — a superset of the old
-- 15-category Reagent Bank (account_loom_reagent_bank, LoomReagentBank.cpp). This migration copies
-- the player items still sitting in the old reagent bank into the vault so nothing is lost when the
-- reagent bank's client access points are removed.
--
-- PROPERTIES (hard requirements):
--   * NON-DESTRUCTIVE — the source table account_loom_reagent_bank is NEVER read-modified or dropped;
--     its rows are left exactly as-is (a safety copy). Only the vault is written.
--   * IDEMPOTENT — a per-(account,item) marker table (account_loom_reagent_migrated) records what has
--     already been folded in, so re-running this file migrates nothing twice (no count double-up).
--   * MERGE-SAFE — the vault PK is (account_id,item_entry); an item already present in the vault has the
--     reagent count ADDED to it (ON DUPLICATE KEY UPDATE), never overwritten.
--   * CLASS-CORRECT — the vault buckets by true item_class/subclass, so we resolve those from
--     item_template (the reagent bank folded GEMs into subclass 4 and never stored item_class). The
--     world DB name differs per realm (acore_world / acoreptr_world), so we look it up dynamically and
--     fall back to the reagent row's own subclass + class 7 (trade goods) if the lookup can't be done.
--
-- No USE statement (dual acore_*/acoreptr_* portability). Run against the CHARACTERS database.

-- 0) Guard the target + source tables so this file is safe in any apply order / on a fresh install.
CREATE TABLE IF NOT EXISTS `account_loom_vault` (
  `account_id` INT UNSIGNED NOT NULL,
  `item_entry` INT UNSIGNED NOT NULL,
  `item_class` INT UNSIGNED NOT NULL DEFAULT 0,
  `subclass`   INT UNSIGNED NOT NULL DEFAULT 0,
  `count`      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`,`item_entry`),
  KEY `idx_acct_class` (`account_id`,`item_class`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `account_loom_reagent_bank` (
  `account_id` INT UNSIGNED NOT NULL,
  `item_entry` INT UNSIGNED NOT NULL,
  `subclass`   INT UNSIGNED NOT NULL DEFAULT 0,
  `count`      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`,`item_entry`),
  KEY `idx_acct_sub` (`account_id`,`subclass`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Idempotency ledger: one row per (account,item) that has been folded into the vault by THIS migration.
CREATE TABLE IF NOT EXISTS `account_loom_reagent_migrated` (
  `account_id` INT UNSIGNED NOT NULL,
  `item_entry` INT UNSIGNED NOT NULL,
  `count`      INT UNSIGNED NOT NULL DEFAULT 0,   -- the amount this migration added (audit trail)
  `migrated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`account_id`,`item_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- 1) Resolve the matching world DB on THIS server so we can read true item_class/subclass.
--    Prefer an acore*_world schema; tolerate its absence (then we fall back to reagent values).
SET @world_db := (
  SELECT SCHEMA_NAME FROM information_schema.SCHEMATA
  WHERE SCHEMA_NAME LIKE '%\_world' ESCAPE '\\'
  ORDER BY (SCHEMA_NAME = CONCAT(SUBSTRING_INDEX(DATABASE(), '_', 1), '_world')) DESC,
           SCHEMA_NAME
  LIMIT 1);

-- 2) Build the migration as dynamic SQL. We migrate ONLY (account,item) pairs not already in the
--    ledger. item_class/subclass come from item_template when the world DB is known, else fall back.
SET @join_world := (@world_db IS NOT NULL);

SET @sql := IF(@join_world,
  CONCAT(
    'INSERT INTO `account_loom_vault` (`account_id`,`item_entry`,`item_class`,`subclass`,`count`) ',
    'SELECT r.account_id, r.item_entry, COALESCE(it.class, 7), COALESCE(it.subclass, r.subclass), r.count ',
    'FROM `account_loom_reagent_bank` r ',
    'LEFT JOIN `', @world_db, '`.`item_template` it ON it.entry = r.item_entry ',
    'LEFT JOIN `account_loom_reagent_migrated` m ON m.account_id = r.account_id AND m.item_entry = r.item_entry ',
    'WHERE r.count > 0 AND m.account_id IS NULL ',
    'ON DUPLICATE KEY UPDATE `count` = `account_loom_vault`.`count` + VALUES(`count`)'
  ),
  CONCAT(
    'INSERT INTO `account_loom_vault` (`account_id`,`item_entry`,`item_class`,`subclass`,`count`) ',
    'SELECT r.account_id, r.item_entry, 7, r.subclass, r.count ',
    'FROM `account_loom_reagent_bank` r ',
    'LEFT JOIN `account_loom_reagent_migrated` m ON m.account_id = r.account_id AND m.item_entry = r.item_entry ',
    'WHERE r.count > 0 AND m.account_id IS NULL ',
    'ON DUPLICATE KEY UPDATE `count` = `account_loom_vault`.`count` + VALUES(`count`)'
  ));
PREPARE _mig FROM @sql;
EXECUTE _mig;
DEALLOCATE PREPARE _mig;

-- 3) Stamp the ledger for every pair we just folded in (so a re-run is a no-op). Uses the SAME guard
--    (not-yet-in-ledger AND count>0) as the insert above, so the two stay in lock-step.
INSERT INTO `account_loom_reagent_migrated` (`account_id`,`item_entry`,`count`)
SELECT r.account_id, r.item_entry, r.count
FROM `account_loom_reagent_bank` r
LEFT JOIN `account_loom_reagent_migrated` m
       ON m.account_id = r.account_id AND m.item_entry = r.item_entry
WHERE r.count > 0 AND m.account_id IS NULL
ON DUPLICATE KEY UPDATE `count` = `account_loom_reagent_migrated`.`count`;
