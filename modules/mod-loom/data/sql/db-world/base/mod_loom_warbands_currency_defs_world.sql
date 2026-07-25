-- mod-loom — Warbands Phase 3: currency registry (world DB, content-authored).
--
-- mod_loom_warband_currency_defs : a currency becomes "Warbandable" by having a
--   row here. Empty by default — seeding actual currencies is a content-authoring
--   task, separate from the engine (see COFFINGQUEST_WARBANDS_PLAN.md §3.3). Add
--   rows here to introduce a new account-shared currency; no code change needed.
CREATE TABLE IF NOT EXISTS `mod_loom_warband_currency_defs` (
  `currency_key`   VARCHAR(32)  NOT NULL,
  `display_name`   VARCHAR(64)  NOT NULL,
  `icon`           VARCHAR(128) NOT NULL DEFAULT '',
  PRIMARY KEY (`currency_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
