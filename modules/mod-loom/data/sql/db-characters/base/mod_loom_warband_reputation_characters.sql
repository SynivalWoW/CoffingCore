-- mod-loom — Warbands Phase 6/7: account-wide reputation ledger (characters DB).
--
-- account_loom_warband_reputation : one row per (account, faction). Ratchet-up-only —
--   a standing change on any character upserts GREATEST(existing, new); login syncs any
--   character whose own standing is behind the ledger UP to match, never down.
CREATE TABLE IF NOT EXISTS `account_loom_warband_reputation` (
  `account_id`  INT UNSIGNED NOT NULL,
  `faction_id`  INT UNSIGNED NOT NULL,
  `standing`    INT          NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`, `faction_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
