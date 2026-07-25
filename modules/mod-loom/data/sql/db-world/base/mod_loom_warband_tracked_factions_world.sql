-- mod-loom — Warbands Phase 6/7: reputation-tracking registry (world DB, content-authored).
--
-- mod_loom_warband_tracked_factions : a faction_id present here has its standing mirrored
--   account-wide (ratchet-up-only). is_custom=1 rows are Phase 6 (CQ-authored factions);
--   is_custom=0 rows are stock Blizzard factions and are RESERVED for Phase 7 — do not add
--   is_custom=0 rows until that phase's PTR-verification pass is complete (see
--   COFFINGQUEST_WARBANDS_PLAN.md §3.4). Empty by default — a 2026-07-02 grep of every
--   module's SQL found zero custom factions defined anywhere in the codebase yet.
CREATE TABLE IF NOT EXISTS `mod_loom_warband_tracked_factions` (
  `faction_id`  INT UNSIGNED NOT NULL,
  `is_custom`   TINYINT(1)   NOT NULL DEFAULT 1,
  PRIMARY KEY (`faction_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
