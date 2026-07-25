-- mod-loom — Hardcore-4 dungeon progress (characters DB, account-keyed).
-- Records each Classic→Northrend 5-man dungeon an account has cleared while on
-- Hardcore 3 (torment tier 4). Once all required dungeons are cleared, Hardcore 4
-- (tier 5) unlocks — see LoomTorment.cpp. The required set is auto-derived from
-- the server's own LFG data (instance_encounters final bosses on 5-man maps), so
-- no dungeon list is seeded here; this table only tracks completions.
CREATE TABLE IF NOT EXISTS `account_loom_hardcore_dungeon` (
  `account` INT UNSIGNED NOT NULL,
  `map_id`  INT UNSIGNED NOT NULL,
  PRIMARY KEY (`account`, `map_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
