-- ============================================================================
-- mod-loom-loot — Affix Collection (account-wide gold-unlock store)
--
-- Target database: acore_characters (standard AzerothCore default)
--
-- Account-wide affix unlock store. Key is (account, affixId) where affixId is
-- the catalog key = kind*1000 + poolId (prefix 1-30 stay 1-30, suffix mapped to
-- 1001-1010). Unlocking an affix is a one-time account-wide gold purchase;
-- applying an owned affix to gear is free up to the item's tier cap.
--
-- This file is an IDEMPOTENT mirror of LoomAffix_EnsureSchema() (which creates
-- the table at runtime on every boot). It ships so fresh installs have the
-- table from the base SQL too. MySQL 8.4 safe: CREATE TABLE IF NOT EXISTS only,
-- no USE, no MariaDB-only syntax. The collected_at additive column is healed at
-- runtime by EnsureSchema's INFORMATION_SCHEMA-guarded ALTER on older realms.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `account_loom_affixes` (
  `account`      INT UNSIGNED NOT NULL,
  `affixId`      INT UNSIGNED NOT NULL COMMENT 'catalog key = kind*1000 + poolId',
  `collected_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`account`, `affixId`),
  KEY `idx_account` (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
