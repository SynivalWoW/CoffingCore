-- mod-loom — Loot Filter RULES: per-character first-match-wins rule list gating the AUTO-LOOT path
-- (LoomLootRules.cpp, CS 73 / SS 120). Order of evaluation = ascending rule_id (reorder renumbers).
-- Self-healed at startup by LoomLootRules.cpp; shipped here for clean installs. No USE statement.
CREATE TABLE IF NOT EXISTS `loom_loot_filter_rules` (
  `guid`           INT UNSIGNED     NOT NULL,                -- character low guid
  `rule_id`        INT UNSIGNED     NOT NULL,                -- per-character id; ascending = match order
  `enabled`        TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `zone_id`        INT UNSIGNED     NOT NULL DEFAULT 0,      -- 0 = everywhere, else AreaTable zone id
  `action`         TINYINT UNSIGNED NOT NULL DEFAULT 0,      -- 0 = loot, 1 = don't loot (skip)
  `quality_min`    TINYINT UNSIGNED NOT NULL DEFAULT 0,      -- 0..7 (Poor..Heirloom)
  `quality_max`    TINYINT UNSIGNED NOT NULL DEFAULT 7,
  `item_class`     SMALLINT         NOT NULL DEFAULT -1,     -- -1 = any, else ItemTemplate.Class
  `item_subclass`  SMALLINT         NOT NULL DEFAULT -1,     -- -1 = any, else ItemTemplate.SubClass
  `name_substring` VARCHAR(64)      NOT NULL DEFAULT '',     -- '' = any; case-insensitive contains
  `bind_type`      TINYINT          NOT NULL DEFAULT -1,     -- -1 = any, else Bonding (0 none/1 BoP/2 BoE/3 BoU/4 quest)
  `label`          VARCHAR(48)      NOT NULL DEFAULT '',     -- display name in the rule list
  PRIMARY KEY (`guid`, `rule_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
