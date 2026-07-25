-- Loom Reagent Bank (account-wide). Characters DB. Auto-applied by the module SQL system.
-- Creates the store and one-time migrates the retired third-party mod_reagent_bank_account, if present.

CREATE TABLE IF NOT EXISTS `account_loom_reagent_bank` (
  `account_id` INT UNSIGNED NOT NULL,
  `item_entry` INT UNSIGNED NOT NULL,
  `subclass`   INT UNSIGNED NOT NULL DEFAULT 0,
  `count`      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`, `item_entry`),
  KEY `idx_acct_sub` (`account_id`, `subclass`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- One-time consolidating migration: copy the old per-character / per-account reagent rows into the new
-- account-keyed store. Runs ONLY when the old table exists AND the new store is still empty (idempotent;
-- re-running is a no-op). Char-scoped old rows (account_id = 0) resolve their account via characters.guid.
-- No deprecated VALUES(); the GROUP BY consolidates duplicates into the empty target.
SET @has_old := (SELECT COUNT(*) FROM information_schema.TABLES
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'mod_reagent_bank_account');
SET @is_empty := (SELECT CASE WHEN COUNT(*) = 0 THEN 1 ELSE 0 END FROM `account_loom_reagent_bank`);
SET @mig := IF(@has_old > 0 AND @is_empty = 1,
  'INSERT INTO `account_loom_reagent_bank` (`account_id`, `item_entry`, `subclass`, `count`)
   SELECT m.acct, m.item_entry, m.item_subclass, SUM(m.amount)
   FROM (SELECT CASE WHEN o.account_id > 0 THEN o.account_id ELSE c.account END AS acct,
                o.item_entry, o.item_subclass, o.amount
         FROM `mod_reagent_bank_account` o
         LEFT JOIN `characters` c ON c.guid = o.guid) m
   WHERE m.acct > 0
   GROUP BY m.acct, m.item_entry, m.item_subclass',
  'DO 0');
PREPARE _mig FROM @mig;
EXECUTE _mig;
DEALLOCATE PREPARE _mig;
