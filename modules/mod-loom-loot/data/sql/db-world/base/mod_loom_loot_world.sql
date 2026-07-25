-- ============================================================================
-- mod-loom-loot — World DB schema and data (affix pools)
--
-- Target database: acore_world (standard AzerothCore default)
-- Portable SQL: no USE statements, no hardcoded database names, no DELIMITER
-- blocks, no procedures.
--
-- This file is the single source of truth for the affix pool tables. Their
-- column layout (statType / magMin / magMax / namePattern / w_*) is what the
-- compiled module queries (see src/mod_loom_loot.cpp). The tables are rebuilt
-- with DROP + CREATE so this file authoritatively owns the schema even if an
-- older/incompatible definition created them first; data is loaded via REPLACE
-- so the whole file stays re-runnable.
--
-- The Loom marker/cosmetic spells (spell_dbc 60010, 60011, 600100-600108) are
-- created separately and robustly in mod_loom_loot_spell_dbc.sql (clone-from-
-- template pattern). They are intentionally NOT defined here to avoid a second,
-- fragile partial-column definition of the same rows.
--
-- TIER WEIGHTS: the weight columns are the 9 'forged' tiers — w_normal +
-- w_titanforged .. w_sylestrial (8 forged). The compiled loader reads them as
-- f[5+t] for t in 0..LOOM_TIER_MAX-1 (9 columns), so the column ORDER below is
-- a hard contract with src/mod_loom_loot.cpp.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Affix prefix pool (hand-authored named prefixes)
-- ----------------------------------------------------------------------------

DROP TABLE IF EXISTS `loom_loot_affix_prefix`;
CREATE TABLE `loom_loot_affix_prefix` (
  `id`          INT UNSIGNED NOT NULL,
  `name`        VARCHAR(64)  NOT NULL DEFAULT '',
  `statType`    TINYINT UNSIGNED NOT NULL DEFAULT 0
                COMMENT 'ITEM_MOD_* enum value (3=Agility, 4=Strength, 5=Intellect, 6=Spirit, 7=Stamina, 38=AttackPower)',
  `magMin`        INT NOT NULL DEFAULT 0,
  `magMax`        INT NOT NULL DEFAULT 0,
  `w_normal`      SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_titanforged` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_lightforged` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_warforged`   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_doomforged`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_loomforged`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_synforged`   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_ramforged`   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_sylestrial`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  -- B2 effect fields (kept AFTER the 9 weight columns so the loader's f[5+t] weight
  -- loop is undisturbed). 0 = naming-only affix (the default for every stat affix).
  `grant_spell_id` INT UNSIGNED NOT NULL DEFAULT 0
                COMMENT 'carrier/marker spell the LoomAffixEffects dispatcher applies on equip (0 = none)',
  `effect_kind`    TINYINT UNSIGNED NOT NULL DEFAULT 0
                COMMENT 'LoomAffixEffectKind: 0=none, 1=double_shot, 2=spell_effectiveness',
  `max_pct`        SMALLINT UNSIGNED NOT NULL DEFAULT 0
                COMMENT 'effect strength at rank 8; per-rank = max_pct/8 * rank',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- Affix suffix pool (procedural, name pattern + grade appended at runtime)
-- ----------------------------------------------------------------------------

DROP TABLE IF EXISTS `loom_loot_affix_suffix`;
CREATE TABLE `loom_loot_affix_suffix` (
  `id`          INT UNSIGNED NOT NULL,
  `namePattern` VARCHAR(64)  NOT NULL DEFAULT '' COMMENT 'e.g. "of Power" - grade I..VIII appended at display',
  `statType`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `magMin`        INT NOT NULL DEFAULT 0,
  `magMax`        INT NOT NULL DEFAULT 0,
  `w_normal`      SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_titanforged` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_lightforged` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_warforged`   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_doomforged`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_loomforged`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_synforged`   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_ramforged`   SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `w_sylestrial`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  -- B2 effect fields (see prefix table comment above).
  `grant_spell_id` INT UNSIGNED NOT NULL DEFAULT 0,
  `effect_kind`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `max_pct`        SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- Prefix data (30 entries; tier weights distribute availability)
-- ----------------------------------------------------------------------------

-- Weight columns (forged tiers, ascending):
--   normal, titanforged, lightforged, warforged, doomforged, loomforged, synforged, ramforged, sylestrial
REPLACE INTO `loom_loot_affix_prefix`
  (`id`,`name`,`statType`,`magMin`,`magMax`,
   `w_normal`,`w_titanforged`,`w_lightforged`,`w_warforged`,`w_doomforged`,`w_loomforged`,`w_synforged`,`w_ramforged`,`w_sylestrial`) VALUES
  ( 1, 'Sturdy',  7,  3,  8,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 2, 'Quick',  3,  3,  8,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 3, 'Mighty',  4,  3,  8,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 4, 'Clever',  5,  3,  8,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 5, 'Devoted',  6,  3,  8,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 6, 'Tempered',  7,  4, 10,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 7, 'Honed',  4,  5, 12,   0,  0, 90, 90, 74, 61, 50, 41, 33),
  ( 8, 'Fortified',  7,  5, 12,   0,  0, 90, 90, 74, 61, 50, 41, 33),
  ( 9, 'Veteran''s',  4,  6, 14,   0,  0, 90, 90, 74, 61, 50, 41, 33),
  (10, 'Adept''s',  5,  6, 14,   0,  0,  0, 90, 90, 74, 61, 50, 41),
  (11, 'Vital',  7,  6, 14,   0,  0,  0, 90, 90, 74, 61, 50, 41),
  (12, 'Striking', 38, 10, 30,   0,  0,  0, 80, 64, 51, 41, 33, 26),
  (13, 'Whispering',  5,  8, 18,   0,  0,  0, 80, 64, 51, 41, 33, 26),
  (14, 'Echoing',  6,  8, 18,   0,  0,  0,  0, 80, 64, 51, 41, 33),
  (15, 'Resonant',  5,  8, 18,   0,  0,  0,  0, 80, 64, 51, 41, 33),
  (16, 'Woven',  7,  8, 18,   0,  0,  0,  0, 80, 64, 51, 41, 33),
  (17, 'Ascendant',  4, 10, 22,   0,  0,  0,  0, 70, 55, 43, 33, 26),
  (18, 'Radiant',  6, 10, 22,   0,  0,  0,  0,  0, 70, 55, 43, 33),
  (19, 'Empyrean',  5, 10, 22,   0,  0,  0,  0,  0, 70, 55, 43, 33),
  (20, 'Sundered',  4, 12, 26,   0,  0,  0,  0,  0, 70, 55, 43, 33),
  (21, 'Luminous',  5, 12, 28,   0,  0,  0,  0,  0,  0, 60, 46, 35),
  (22, 'Coruscating',  6, 12, 28,   0,  0,  0,  0,  0,  0, 60, 46, 35),
  (23, 'Starwoven',  3, 12, 28,   0,  0,  0,  0,  0,  0, 60, 46, 35),
  (24, 'Veilbound',  7, 14, 30,   0,  0,  0,  0,  0,  0, 60, 46, 35),
  (25, 'Synforged',  4, 16, 34,   0,  0,  0,  0,  0,  0, 60, 46, 35),
  (26, 'Ramza''s',  4, 18, 38,   0,  0,  0,  0,  0,  0,  0, 25, 55),
  (27, 'Ramza-bound',  5, 18, 38,   0,  0,  0,  0,  0,  0,  0, 25, 55),
  (28, 'Ramza-blessed',  6, 18, 38,   0,  0,  0,  0,  0,  0,  0, 25, 55),
  (29, 'Sylestral',  3, 20, 42,   0,  0,  0,  0,  0,  0,  0,  0, 25),
  (30, 'Sylestrforged', 38, 30, 70,   0,  0,  0,  0,  0,  0,  0,  0, 25);

-- ----------------------------------------------------------------------------
-- Suffix data (procedural pool)
-- ----------------------------------------------------------------------------

-- Weight columns (forged tiers, ascending):
--   normal, titanforged, lightforged, warforged, doomforged, loomforged, synforged, ramforged, sylestrial
REPLACE INTO `loom_loot_affix_suffix`
  (`id`,`namePattern`,`statType`,`magMin`,`magMax`,
   `w_normal`,`w_titanforged`,`w_lightforged`,`w_warforged`,`w_doomforged`,`w_loomforged`,`w_synforged`,`w_ramforged`,`w_sylestrial`) VALUES
  ( 1, 'of Power',  4,  4, 12,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 2, 'of the Wind',  3,  4, 12,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 3, 'of Insight',  5,  4, 12,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 4, 'of Resolve',  6,  4, 12,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 5, 'of Vitality',  7,  4, 12,   0,100,100, 84, 71, 59, 50, 42, 35),
  ( 6, 'of the Tide', 38,  8, 24,   0,  0,  0, 80, 64, 51, 41, 33, 26),
  ( 7, 'of Endurance',  7,  8, 20,   0,  0,  0, 80, 64, 51, 41, 33, 26),
  ( 8, 'of Mastery',  4,  8, 20,   0,  0,  0, 80, 64, 51, 41, 33, 26),
  ( 9, 'of the Loom',  5, 10, 26,   0,  0,  0,  0,  0, 70, 55, 43, 33),
  (10, 'of Ramza',  4, 14, 32,   0,  0,  0,  0,  0,  0,  0, 25, 55),
  (11, 'of the Sylestral',  7, 16, 36,   0,  0,  0,  0,  0,  0,  0,  0, 25);

-- ----------------------------------------------------------------------------
-- B2 EFFECT affixes (proc / percent) — statType 0 + mag 0 so they carry NO stat
-- (their whole value is the scripted effect). effect_kind/grant_spell_id/max_pct
-- drive the LoomAffixEffects dispatcher. Weighted on the 8 forged tiers only
-- (Normal items never roll affixes). Starting rank = item forged tier.
--   max_pct is the strength at rank 8; per-rank = max_pct/8 * rank. TUNE HERE
--   (data, no recompile): Double Shot 40 => 5%/rank proc (40% at rank 8); Spell
--   Effectiveness 100 => +12.5%/rank spell dmg+heal+duration (+100% at rank 8).
-- ----------------------------------------------------------------------------
REPLACE INTO `loom_loot_affix_prefix`
  (`id`,`name`,`statType`,`magMin`,`magMax`,
   `w_normal`,`w_titanforged`,`w_lightforged`,`w_warforged`,`w_doomforged`,`w_loomforged`,`w_synforged`,`w_ramforged`,`w_sylestrial`,
   `grant_spell_id`,`effect_kind`,`max_pct`) VALUES
  (40, 'Double Shot', 0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,   611000, 1, 40);

-- ROLE affixes (2026-07-18) — 2 per role. Passive percent auras + the Wrath proc; statType 0.
--   DPS: Vicious (+% dmg done) / Wrathful (proc arcane burst)
--   TANK: Stalwart (-% dmg taken) / Fortified (+% max HP)
--   HEALER: Blessed (+% healing done) / Renewing (+% healing received)
REPLACE INTO `loom_loot_affix_prefix`
  (`id`,`name`,`statType`,`magMin`,`magMax`,
   `w_normal`,`w_titanforged`,`w_lightforged`,`w_warforged`,`w_doomforged`,`w_loomforged`,`w_synforged`,`w_ramforged`,`w_sylestrial`,
   `grant_spell_id`,`effect_kind`,`max_pct`) VALUES
  (50, 'Vicious',   0, 0, 0,   0, 25, 25, 25, 25, 25, 25, 25, 25,   611020, 10, 25),
  (51, 'Wrathful',  0, 0, 0,   0, 25, 25, 25, 25, 25, 25, 25, 25,   611025, 11, 15),
  (52, 'Stalwart',  0, 0, 0,   0, 25, 25, 25, 25, 25, 25, 25, 25,   611021, 12, 20),
  (53, 'Fortified', 0, 0, 0,   0, 25, 25, 25, 25, 25, 25, 25, 25,   611022, 13, 30),
  (54, 'Blessed',   0, 0, 0,   0, 25, 25, 25, 25, 25, 25, 25, 25,   611023, 14, 30),
  (55, 'Renewing',  0, 0, 0,   0, 25, 25, 25, 25, 25, 25, 25, 25,   611024, 15, 25);

REPLACE INTO `loom_loot_affix_suffix`
  (`id`,`namePattern`,`statType`,`magMin`,`magMax`,
   `w_normal`,`w_titanforged`,`w_lightforged`,`w_warforged`,`w_doomforged`,`w_loomforged`,`w_synforged`,`w_ramforged`,`w_sylestrial`,
   `grant_spell_id`,`effect_kind`,`max_pct`) VALUES
  (40, 'of Spell Effectiveness', 0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,   611001, 2, 100),
  -- B2 dual-class affixes (inert unless dual-classed; share off-class-stat carrier 611002).
  -- "of the Twinsoul": FLAT off-class key stat.  max_pct = stat at rank 8 (per-rank = /8 * rank).
  (41, 'of the Twinsoul',        0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,   611002, 3,  80),
  -- "of Convergence": +X% of your primary key stat, granted as the off-class stat.
  (42, 'of Convergence',         0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,   611002, 4,  20),
  -- "of Farcasting" (Farcaster's Standard): +yards to your combo-buff proximity radius.
  -- No carrier spell — mod-dualclass's ScanForSource reads it directly (effect_kind 5).
  (43, 'of Farcasting',          0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,        0, 5,  40),
  -- "of Crossfire": proc chance (max_pct at rank 8) to free-cast a random dual-class signature.
  (44, 'of Crossfire',           0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,   611004, 6,  20),
  -- "Resonant" (Resonant Banner): +% to your broadcast combo-buff value. No carrier spell —
  -- mod-dualclass's ScanForSource reads it and scales the applied buff (effect_kind 7).
  (45, 'of Resonance',           0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,        0, 7,  50),
  -- "Sigil of the Second Self": -% cost & cooldown of your dual-class signature abilities.
  (46, 'of the Second Self',     0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,   611006, 8,  25),
  -- "Mercurial Reserve": proc chance to refund a signature's resource cost.
  (47, 'of Mercurial Reserve',   0, 0, 0,   0, 20, 20, 20, 20, 20, 20, 20, 20,   611007, 9,  30),
  -- "of Twin Banners" (capstone): while a combo buff is toggled, ALSO project the OTHER slot's
  -- banner at reduced potency. No carrier — ScanForSource reads it (effect_kind 16). max_pct 30
  -- scales the second banner's potency band (rank 8 => 70% of base; floored ~44% at rank 1).
  (48, 'of Twin Banners',        0, 0, 0,   0,  6,  6,  6,  6,  6,  6,  6,  6,        0, 16, 30),
  -- "Panoply of the Combo" (SET): escalating +% damage & healing done per equipped Panoply piece,
  -- only while dual-classed. Carrier 611027 (dmg%+heal%); dispatcher sums pieces and escalates
  -- (+20%/piece past the first), capped 60%. max_pct 20 => 3 pieces reach the cap.
  (49, 'of the Panoply',         0, 0, 0,   0,  6,  6,  6,  6,  6,  6,  6,  6,   611027, 17, 20);
