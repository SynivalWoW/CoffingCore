-- mod-loom — Rune Ember wallet (characters DB)
-- One row per character. `lifetime` is the banked, spendable Rune Ember pool
-- (capped by Loom.Embers.MaxLifetime); spendable is derived at runtime as
-- lifetime - committed, where committed is the sum of the character's
-- allocated skill-tree node costs (owned by the skill-tree system).
-- `pending` holds earned-but-not-yet-banked embers (Loom.Embers.RequireBanking);
-- banking — free on prestige or for a 0.1% gold toll — moves pending -> lifetime.
CREATE TABLE IF NOT EXISTS `character_loom_embers` (
  `guid`           INT UNSIGNED      NOT NULL,
  `lifetime`       BIGINT UNSIGNED   NOT NULL DEFAULT 0,
  `pending`        BIGINT UNSIGNED   NOT NULL DEFAULT 0,
  `max_permanent`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Migrate pre-banking installs: add `pending` if an older table lacks it.
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()
           AND TABLE_NAME = 'character_loom_embers' AND COLUMN_NAME = 'pending');
SET @d := IF(@c = 0,
  'ALTER TABLE `character_loom_embers` ADD COLUMN `pending` BIGINT UNSIGNED NOT NULL DEFAULT 0 AFTER `lifetime`',
  'DO 0');
PREPARE _s FROM @d; EXECUTE _s; DEALLOCATE PREPARE _s;

-- ── ACCOUNT-WIDE wallet (the source of truth from the Next Journey relaunch) ──
-- The Rune Ember wallet is now account-wide: you earn/bank/spend one shared pool
-- across all of an account's characters (LoomEconomy resolves guid -> account).
-- The per-character `character_loom_embers` rows above are kept ONLY as the source
-- for the one-time fold below (and for rollback); the server reads/writes this table.
CREATE TABLE IF NOT EXISTS `account_loom_embers` (
  `account`        INT UNSIGNED      NOT NULL,
  `lifetime`       BIGINT UNSIGNED   NOT NULL DEFAULT 0,
  `pending`        BIGINT UNSIGNED   NOT NULL DEFAULT 0,
  `max_permanent`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- One-time fold: give each account its BEST per-character values. Idempotent —
-- GREATEST against the existing account row means a re-run never lowers a value
-- and never double-counts. Legacy char rows are intentionally NOT deleted.
INSERT INTO `account_loom_embers` (account, lifetime, pending, max_permanent)
SELECT c.account, MAX(e.lifetime), MAX(e.pending), MAX(e.max_permanent)
FROM `character_loom_embers` e
JOIN `characters` c ON c.guid = e.guid
GROUP BY c.account
ON DUPLICATE KEY UPDATE
  lifetime      = GREATEST(`account_loom_embers`.lifetime,      VALUES(lifetime)),
  pending       = GREATEST(`account_loom_embers`.pending,       VALUES(pending)),
  max_permanent = GREATEST(`account_loom_embers`.max_permanent, VALUES(max_permanent));
