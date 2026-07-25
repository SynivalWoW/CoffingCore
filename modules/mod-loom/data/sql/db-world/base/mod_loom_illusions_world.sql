-- mod-loom — Weapon Illusions catalog (AD-14). World DB.
--
-- An "illusion" is the standard WotLK visible weapon-enchant subfield:
--   illusion_id == SpellItemEnchantment.dbc id. The client renders the glow from
--   SpellItemEnchantment[id].ItemVisual -> ItemVisuals.dbc. No new DBC rows are
--   required for the v1 set — all 37 enchant ids below already exist in the
--   deployed SpellItemEnchantment.dbc (client MPQ + server DataDir/dbc).
--
-- v1 SOURCE OF TRUTH: the static C++ array g_illusionCatalog[] in
-- LoomCollections.cpp (37 marquee ids). This table is the OPTIONAL future
-- data-drive hook (design §1.4) — it is NOT consulted by the v1 server; it is
-- shipped pre-populated so the catalog can later be built from SQL without a
-- recompile, and to keep the canonical id->name list in version control.
--
-- No USE statement (dual acore_*/Acpb_* portability); MySQL 8.4-safe (no MariaDB
-- syntax). Idempotent: ON DUPLICATE KEY refreshes name/icon on re-import.

CREATE TABLE IF NOT EXISTS `mod_loom_illusions` (
  `illusion_id` INT UNSIGNED NOT NULL,                 -- = SpellItemEnchantment id
  `name`        VARCHAR(64)  NOT NULL,
  `icon`        VARCHAR(128) NOT NULL DEFAULT '',       -- UI texture (DBC has no icon column)
  PRIMARY KEY (`illusion_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `mod_loom_illusions` (illusion_id, name, icon) VALUES
  ( 803, 'Fiery Weapon',                   ''),
  (1894, 'Icy Weapon',                     ''),
  (1898, 'Lifestealing',                   ''),
  (1899, 'Unholy Weapon',                  ''),
  (1900, 'Crusader',                       ''),
  (2673, 'Mongoose',                       ''),
  (2674, 'Spellsurge',                     ''),
  (2675, 'Battlemaster',                   ''),
  (3225, 'Executioner',                    ''),
  (3239, 'Icebreaker Weapon',              ''),
  (3241, 'Lifeward',                       ''),
  (3251, 'Giantslaying',                   ''),
  (3273, 'Deathfrost',                     ''),
  ( 912, 'Demonslaying',                   ''),
  ( 249, 'Beastslaying',                   ''),
  ( 853, 'Elemental Slayer',               ''),
  (3247, 'Righteous',                      ''),
  (3322, 'Frozen Rune Weapon',             ''),
  (3364, 'Empower Rune Weapon',            ''),
  (3365, 'Rune of Swordshattering',        ''),
  (3366, 'Rune of Lichbane',               ''),
  (3367, 'Rune of Spellshattering',        ''),
  (3368, 'Rune of the Fallen Crusader',    ''),
  (3369, 'Rune of Cinderglacier',          ''),
  (3594, 'Rune of Swordbreaking',          ''),
  (3595, 'Rune of Spellbreaking',          ''),
  (3789, 'Berserking',                     ''),
  (3790, 'Black Magic',                    ''),
  (3847, 'Rune of the Stoneskin Gargoyle', ''),
  (3869, 'Blade Ward',                     ''),
  (3870, 'Blood Draining',                 ''),
  (3883, 'Rune of the Nerubian Carapace',  ''),
  (3341, 'Rune of Razorice',               ''),
  (3342, 'Rune of Razorice II',            ''),
  (3343, 'Rune of Razorice III',           ''),
  (3344, 'Rune of Razorice IV',            ''),
  (3370, 'Rune of Razorice V',             '')
ON DUPLICATE KEY UPDATE name = VALUES(name), icon = VALUES(icon);
