-- ============================================================================
-- mod-loom — Mythic+ keystone CONFIG  (world DB: affixes + per-level scaling)
-- ============================================================================
-- Consumed by LoomMythicPlus.cpp (LoadCatalog):
--   mod_loom_mplus_affixes(affix_id, name)
--     Affix NAMES are string-matched LITERALLY in code — they must be EXACTLY
--     'Fortified','Tyrannical','Bolstering','Sanguine','Raging','Necrotic'.
--     Only Fortified / Tyrannical / Bolstering have live mechanics in v1;
--     Sanguine / Raging / Necrotic are flagged on the run (and shown by the
--     client) but their spell behaviours are a documented remaining-depth item.
--   mod_loom_mplus_scaling(level, hp_pct, dmg_pct, affix1..affix3)
--     One row per keystone level. hp_pct/dmg_pct are straight MULTIPLIERS
--     applied to creature max health / melee damage in OnCreatureAddWorld
--     (1.0 = unchanged). affixN are mod_loom_mplus_affixes ids; 0 = none.
--     Curve: hp 1.08^(level-1), dmg 1.05^(level-1) — gentler damage growth for
--     3.3.5 toolkits. Affixes: 1 at +2, 2 at +4, 3 at +7 (rotating schedule:
--     even levels Fortified, odd Tyrannical; minor affixes rotate B/S/R/N).
-- Dungeon roster + encounters live in mod_loom_mplus_dungeons_world.sql.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `mod_loom_mplus_affixes` (
  `affix_id` INT UNSIGNED NOT NULL,
  `name`     VARCHAR(32)  NOT NULL DEFAULT '',
  PRIMARY KEY (`affix_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `mod_loom_mplus_scaling` (
  `level`   INT UNSIGNED NOT NULL,
  `hp_pct`  FLOAT        NOT NULL DEFAULT 1,
  `dmg_pct` FLOAT        NOT NULL DEFAULT 1,
  `affix1`  INT UNSIGNED NOT NULL DEFAULT 0,
  `affix2`  INT UNSIGNED NOT NULL DEFAULT 0,
  `affix3`  INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_mplus_affixes`;
INSERT INTO `mod_loom_mplus_affixes` (`affix_id`, `name`) VALUES
  (1, 'Fortified'),
  (2, 'Tyrannical'),
  (3, 'Bolstering'),
  (4, 'Sanguine'),
  (5, 'Raging'),
  (6, 'Necrotic');

DELETE FROM `mod_loom_mplus_scaling`;
INSERT INTO `mod_loom_mplus_scaling` (`level`, `hp_pct`, `dmg_pct`, `affix1`, `affix2`, `affix3`) VALUES
  ( 2, 1.080, 1.050, 1, 0, 0),
  ( 3, 1.166, 1.103, 2, 0, 0),
  ( 4, 1.260, 1.158, 1, 3, 0),
  ( 5, 1.360, 1.216, 2, 4, 0),
  ( 6, 1.469, 1.276, 1, 5, 0),
  ( 7, 1.587, 1.340, 2, 6, 4),
  ( 8, 1.714, 1.407, 1, 3, 5),
  ( 9, 1.851, 1.477, 2, 4, 6),
  (10, 1.999, 1.551, 1, 5, 3),
  (11, 2.159, 1.629, 2, 6, 4),
  (12, 2.332, 1.710, 1, 3, 5),
  (13, 2.518, 1.796, 2, 4, 6),
  (14, 2.720, 1.886, 1, 5, 3),
  (15, 2.937, 1.980, 2, 6, 4),
  (16, 3.172, 2.079, 1, 3, 5),
  (17, 3.426, 2.183, 2, 4, 6),
  (18, 3.700, 2.292, 1, 5, 3),
  (19, 3.996, 2.407, 2, 6, 4),
  (20, 4.316, 2.527, 1, 3, 5),
  (21, 4.661, 2.653, 2, 4, 6),
  (22, 5.034, 2.786, 1, 5, 3),
  (23, 5.437, 2.925, 2, 6, 4),
  (24, 5.871, 3.072, 1, 3, 5),
  (25, 6.341, 3.225, 2, 4, 6),
  (26, 6.848, 3.386, 1, 5, 3),
  (27, 7.396, 3.556, 2, 6, 4),
  (28, 7.988, 3.733, 1, 3, 5),
  (29, 8.627, 3.920, 2, 4, 6),
  (30, 9.317, 4.116, 1, 5, 3);
