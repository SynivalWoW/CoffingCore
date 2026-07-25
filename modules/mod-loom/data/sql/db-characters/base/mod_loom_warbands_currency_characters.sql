-- mod-loom — Warbands Phase 3: account-wide currency ledger (characters DB).
--
-- account_loom_warband_currency : one row per (account, currency_key). Only keys
--   present in world.mod_loom_warband_currency_defs are ever sent to the client
--   (LoomWarbands.cpp::SendCurrencyState) — a row for a since-unregistered key is
--   left in place (inert) rather than deleted.
CREATE TABLE IF NOT EXISTS `account_loom_warband_currency` (
  `account_id`     INT UNSIGNED  NOT NULL,
  `currency_key`   VARCHAR(32)   NOT NULL,
  `amount`         BIGINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`, `currency_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
