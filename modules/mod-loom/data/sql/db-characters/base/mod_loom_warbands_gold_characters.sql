-- mod-loom — Warbands account-wide gold ledger + Realm Bank tab-unlock state (characters DB).
--
-- account_loom_warband_gold : one row per account, BIGINT copper balance. Deposits/
--   withdraws move copper between this ledger and the acting character's own
--   Player::ModifyMoney — see LoomWarbands.cpp for the ordering discipline (withdraw
--   debits the ledger before crediting the character, to fail toward "gold lost" over
--   "gold duped" if the server dies mid-transaction). lifetime_deposited (2026-07-03)
--   is a monotonic total (never decremented by withdrawals) — feeds the "Warband
--   Treasurer" achievement (10001, 10,000g lifetime), which `copper` alone can't
--   answer since it goes up AND down.
--
-- account_loom_warband_bank_tabs : one row per account, how many of the 5 Realm Bank
--   tabs have been purchased. Default 0 (2026-07-03: tab 1 now costs gold too, per
--   the locked 200g-base/+25%-per-tab curve — no free tab). Read by LoomRealmBank.cpp's
--   tab-access gate.
CREATE TABLE IF NOT EXISTS `account_loom_warband_gold` (
  `account_id`  INT UNSIGNED  NOT NULL,
  `copper`      BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `lifetime_deposited` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `account_loom_warband_bank_tabs` (
  `account_id`     INT UNSIGNED     NOT NULL,
  `tabs_unlocked`  TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
