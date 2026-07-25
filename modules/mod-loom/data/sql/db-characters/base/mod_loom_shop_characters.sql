-- mod-loom — account Donation Points balance (characters DB).
--
-- account_loom_dp : ACCOUNT-wide premium shop currency ("DP"). All prices in
--   the world `mod_loom_shop` catalog are denominated in DP. Rows are created
--   lazily at login/first use by LoomShop.cpp; top-ups are an out-of-band
--   concern (web shop / GM): UPDATE account_loom_dp SET dp = dp + N WHERE ...
CREATE TABLE IF NOT EXISTS `account_loom_dp` (
  `account` INT UNSIGNED NOT NULL,
  `dp`      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
