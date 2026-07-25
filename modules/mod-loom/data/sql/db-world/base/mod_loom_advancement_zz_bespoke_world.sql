-- mod-loom — Advancement: BESPOKE CLASS TREES (R2-12).
-- Registers the 14 shipped/compiled CoffingQuest bespoke "4th tree" modules as
-- discoverable Advancement categories AFTER WitchKnight (cat 94), so each tree
-- lists in the Character Advancement panel on the Talents tab.
--
-- LOAD ORDER (apply_world.sql): this file MUST run AFTER
-- mod_loom_advancement_world_dedup.sql. The dedup transform resets is_talent=0
-- for every entry NOT in its own whitelist; if these rows were placed in the base
-- catalog the dedup would clear their is_talent flag and mis-route the trees to
-- the Spells tab. Running here (post-dedup) makes the flag stick.
--
-- Idempotent / MySQL-8.4-safe / numbers-and-literals only (NO spell_dbc rows here,
-- so the 234-field rule does not apply). DELETE+INSERT on the entry/spell rows and
-- INSERT .. ON DUPLICATE KEY UPDATE on the categories keep re-runs convergent.
--
-- Each tree gets ONE representative root node (entry_id 990000-990013, a clean
-- block far above the base catalog's max id 137890 — verified collision-free).
-- The node's spell (Spells[1]) is the module's REAL root spell (e.g. 240001
-- "Windsaber Form"); where that spell is already in the deployed Spell.dbc the
-- client resolves its name/icon, otherwise it degrades gracefully to the entry
-- name. Real per-node grids are added when each mod-* tree's full data is merged.
SET NAMES utf8mb4;

-- 1) Categories 95-108 (after WitchKnight 94), grouped by class for readability.
INSERT INTO `mod_loom_advancement_categories` (category_id,name,icon) VALUES
  -- Hunter
  ( 95,'Huntmaster',   'Ability_Hunter_BeastTaming'),
  -- Warrior
  ( 96,'Gronnwalker',  'Ability_Warrior_InnerRage'),
  ( 97,'Devastation',  'Ability_Warrior_BloodFrenzy'),
  -- Mage
  ( 98,'Evoker',       'INV_Misc_Head_Dragon_Black'),
  -- Druid
  ( 99,'Windsaber',    'Ability_Druid_CatForm'),
  (100,'Carnage',      'Ability_Druid_Ravage'),
  (101,'Feralheart',   'Ability_Druid_CatForm'),
  (102,'Ursoc''s Fury', 'Ability_Druid_Berserk'),
  (103,'Elune''s Wrath','Spell_Nature_StarFall'),
  -- Priest
  (104,'Arrakoa',      'Spell_Holy_GuardianSpirit'),
  -- Death Knight
  (105,'Mawsworn',     'Spell_DeathKnight_ClassIcon'),
  (106,'Lichbane',     'Spell_Shadow_RaiseDead'),
  -- Shaman
  (107,'Ascendance',   'Spell_Fire_Elemental_Totem'),
  -- Warlock
  (108,'Void Brute',   'Spell_Shadow_SeedOfDestruction')
ON DUPLICATE KEY UPDATE name=VALUES(name),icon=VALUES(icon);

-- 2) One representative root entry per tree (quality 4 = Legendary, is_talent=1
--    so CatOnTab routes the category to the Talents tab). entry_id block 990000+.
DELETE FROM `mod_loom_advancement_entry_spells` WHERE `entry_id` BETWEEN 990000 AND 990013;
DELETE FROM `mod_loom_advancement_entries`       WHERE `entry_id` BETWEEN 990000 AND 990013;

INSERT INTO `mod_loom_advancement_entries`
  (entry_id,name,category,quality,`row`,`col`,max_rank,ae_cost,te_cost,class_point_cost,is_talent) VALUES
  (990000,'Huntmaster',    95,4,0,0,1,0,0,0,1),
  (990001,'Gronnwalker',   96,4,0,0,1,0,0,0,1),
  (990002,'Devastation',   97,4,0,0,1,0,0,0,1),
  (990003,'Evoker',        98,4,0,0,1,0,0,0,1),
  (990004,'Windsaber',     99,4,0,0,1,0,0,0,1),
  (990005,'Carnage',      100,4,0,0,1,0,0,0,1),
  (990006,'Feralheart',   101,4,0,0,1,0,0,0,1),
  (990007,'Ursoc''s Fury', 102,4,0,0,1,0,0,0,1),
  (990008,'Elune''s Wrath',103,4,0,0,1,0,0,0,1),
  (990009,'Arrakoa',      104,4,0,0,1,0,0,0,1),
  (990010,'Mawsworn',     105,4,0,0,1,0,0,0,1),
  (990011,'Lichbane',     106,4,0,0,1,0,0,0,1),
  (990012,'Ascendance',   107,4,0,0,1,0,0,0,1),
  (990013,'Void Brute',   108,4,0,0,1,0,0,0,1);

-- 3) Bind each root node to its module's REAL root spell (lowest spell id in the
--    module's spell_script_names block). The client resolves name/icon from
--    Spell.dbc where present, else falls back to the entry name above.
INSERT INTO `mod_loom_advancement_entry_spells` (entry_id,`rank`,spell_id) VALUES
  (990000,1,202001),   -- Huntmaster (Hunter)
  (990001,1,203001),   -- Gronnwalker (Warrior)
  (990002,1,220001),   -- Devastation (Warrior)
  (990003,1,205001),   -- Evoker (Mage)
  (990004,1,240001),   -- Windsaber (Druid)  — "Windsaber Form" (in deployed Spell.dbc)
  (990005,1,241001),   -- Carnage (Druid)    — "Carnage Form"   (in deployed Spell.dbc)
  (990006,1,221001),   -- Feralheart (Druid)
  (990007,1,222001),   -- Ursoc's Fury (Druid)
  (990008,1,223001),   -- Elune's Wrath (Druid)
  (990009,1,224001),   -- Arrakoa (Priest)
  (990010,1,225001),   -- Mawsworn (Death Knight)
  (990011,1,226001),   -- Lichbane (Death Knight)
  (990012,1,227001),   -- Ascendance (Shaman)
  (990013,1,228001);   -- Void Brute (Warlock)
