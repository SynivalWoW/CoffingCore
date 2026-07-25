-- ============================================================================
-- mod-loom-loot — CoffingQuest Crafting Suite (WS5) item_template + item_dbc
--
-- ITEM ID RANGE: 710000 - 710999  (clear of mod-flightmaster-whistle's 70000)
--
-- Partial-column INSERTs are safe: no item_template column is NOT NULL without
-- a default (verified against acore_world). Every custom item also gets an
-- item_dbc row so the 3.3.5 client can render it (it is absent from the client
-- Item.dbc otherwise).
--
-- Learning-tome format (validated by ObjectMgr.cpp:3604):
--     spellid_1 = 483 (built-in "Learning"), spelltrigger_1 = 0 (ON_USE)
--     spellid_2 = <recipe/marker spell>,     spelltrigger_2 = 6 (LEARN_SPELL_ID)
--   NOTE: trigger 6 is ONLY valid in this slot-2 format; it is rejected in
--   slot 1 (ObjectMgr.cpp:3671). This is the working Blizzard-canonical layout.
--
-- Display IDs reused from existing items: 1102 (book), 811 (scroll).
-- ============================================================================

DELETE FROM `item_template` WHERE `entry` BETWEEN 710000 AND 710999;
DELETE FROM `item_dbc`      WHERE `ID`    BETWEEN 710000 AND 710999;

-- ----------------------------------------------------------------------------
-- 1) Craft-Doubler tome (710001) — teaches passive marker spell 610001.
--    class 9 (Recipe) so it reads as a learnable tome; Quality 4 (Epic).
-- ----------------------------------------------------------------------------
INSERT INTO `item_template`
    (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`Flags`,`BuyCount`,`BuyPrice`,`SellPrice`,
     `InventoryType`,`AllowableClass`,`AllowableRace`,`ItemLevel`,`RequiredLevel`,`maxcount`,`stackable`,
     `bonding`,`spellid_1`,`spelltrigger_1`,`spellid_2`,`spelltrigger_2`,`description`,`Material`,`sheath`)
VALUES
    (710001, 9, 8, 'Tome of the Loom Artisan''s Multiplication', 1102, 4, 64, 1, 50000, 12500,
     0, -1, -1, 80, 1, 1, 1,
     1, 483, 0, 610001, 6,
     'Teaches you the passive Loom Artisan''s Multiplication: your crafts yield double output, with a chance to refund reagents.', 7, 0);

-- ----------------------------------------------------------------------------
-- 2) Recipe products (710200-710207) — the trade goods the recipes create.
--    class 7 (Trade Goods), stackable.
-- ----------------------------------------------------------------------------
INSERT INTO `item_template`
    (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`BuyCount`,`BuyPrice`,`SellPrice`,
     `InventoryType`,`ItemLevel`,`maxcount`,`stackable`,`Material`,`description`)
VALUES
    (710200, 7, 1, 'Loom-Forged Plate Fragment', 6303, 3, 1, 0, 500, 0, 80, 0, 200, 6, 'A Loom-tempered plate fragment used in advanced armorsmithing.'),
    (710201, 7, 6, 'Loom-Stitched Hide Patch',   6831, 3, 1, 0, 500, 0, 80, 0, 200, 6, 'A supple Loom-treated hide patch.'),
    (710202, 7, 1, 'Loom-Brewed Elixir Base',    6664, 3, 1, 0, 500, 0, 80, 0, 200, 6, 'A volatile alchemical base infused with Loom essence.'),
    (710203, 7, 5, 'Loom-Woven Cloth Bolt',      6549, 3, 1, 0, 500, 0, 80, 0, 200, 6, 'A bolt of shimmering Loom-woven cloth.'),
    (710204, 7, 1, 'Loom-Geared Component',      4357, 3, 1, 0, 500, 0, 80, 0, 200, 6, 'A precision component humming with Loom energy.'),
    (710205, 7, 12,'Loom-Charged Dust',          37339,3, 1, 0, 500, 0, 80, 0, 200, 6, 'Enchanting dust crackling with Loom resonance.'),
    (710206, 7, 4, 'Loom-Cut Gem',               36919,3, 1, 0, 500, 0, 80, 0, 200, 6, 'A flawlessly Loom-cut gemstone.'),
    (710207, 7, 1, 'Loom-Inked Glyph Sheet',     39501,3, 1, 0, 500, 0, 80, 0, 200, 6, 'A parchment inked with Loom-bound glyphs.');

-- ----------------------------------------------------------------------------
-- 3) Recipe tomes (710300-710307) — each teaches one recipe spell 610200-610207.
--    class 9 (Recipe), subclass matches the profession so it filters correctly.
--      710300 Blacksmithing (subclass 4) -> 610200
--      710301 Leatherworking (subclass 5) -> 610201
--      710302 Alchemy        (subclass 6) -> 610202   (subclass per Recipe.dbc family)
--      710303 Tailoring      (subclass 2) -> 610203
--      710304 Engineering    (subclass 3) -> 610204
--      710305 Enchanting     (subclass 8) -> 610205
--      710306 Jewelcrafting  (subclass 10)-> 610206
--      710307 Inscription    (subclass 11)-> 610207
-- ----------------------------------------------------------------------------
INSERT INTO `item_template`
    (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`Flags`,`BuyCount`,`BuyPrice`,`SellPrice`,
     `InventoryType`,`AllowableClass`,`AllowableRace`,`ItemLevel`,`RequiredLevel`,
     `RequiredSkill`,`RequiredSkillRank`,`maxcount`,`stackable`,`bonding`,
     `spellid_1`,`spelltrigger_1`,`spellid_2`,`spelltrigger_2`,`description`,`Material`,`sheath`)
VALUES
    (710300, 9, 4,  'Schematic: Loom-Forged Plate Fragment', 1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 164, 1, 1, 1, 0, 483,0,610200,6, 'Teaches you to forge a Loom-Forged Plate Fragment.', 7, 0),
    (710301, 9, 5,  'Pattern: Loom-Stitched Hide Patch',     1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 165, 1, 1, 1, 0, 483,0,610201,6, 'Teaches you to stitch a Loom-Stitched Hide Patch.', 7, 0),
    (710302, 9, 6,  'Recipe: Loom-Brewed Elixir Base',       1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 171, 1, 1, 1, 0, 483,0,610202,6, 'Teaches you to brew a Loom-Brewed Elixir Base.', 7, 0),
    (710303, 9, 2,  'Pattern: Loom-Woven Cloth Bolt',        1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 197, 1, 1, 1, 0, 483,0,610203,6, 'Teaches you to weave a Loom-Woven Cloth Bolt.', 7, 0),
    (710304, 9, 3,  'Schematic: Loom-Geared Component',      1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 202, 1, 1, 1, 0, 483,0,610204,6, 'Teaches you to assemble a Loom-Geared Component.', 7, 0),
    (710305, 9, 8,  'Formula: Loom-Charged Dust',            1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610205,6, 'Teaches you to charge Loom-Charged Dust.', 7, 0),
    (710306, 9, 10, 'Design: Loom-Cut Gem',                  1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 755, 1, 1, 1, 0, 483,0,610206,6, 'Teaches you to cut a Loom-Cut Gem.', 7, 0),
    (710307, 9, 11, 'Technique: Loom-Inked Glyph Sheet',     1102, 3, 64, 1, 4000, 1000, 0, -1, -1, 80, 1, 773, 1, 1, 1, 0, 483,0,610207,6, 'Teaches you to scribe a Loom-Inked Glyph Sheet.', 7, 0);

-- ----------------------------------------------------------------------------
-- 4) Quality-tier consumables (710600-710607) — per profession.
--    Use-spell 610600 (+25%) or 610601 (+50%); ScriptName intercepts the use.
--    class 0 (Consumable). The ScriptName makes mod-item-upgrade's
--    item_quality_tier_low/high OnUse fire.
--      Odd id = +50% (high), even id = +25% (low) for variety per profession.
-- ----------------------------------------------------------------------------
INSERT INTO `item_template`
    (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`Flags`,`BuyCount`,`BuyPrice`,`SellPrice`,
     `InventoryType`,`AllowableClass`,`AllowableRace`,`ItemLevel`,`RequiredLevel`,`maxcount`,`stackable`,`bonding`,
     `spellid_1`,`spelltrigger_1`,`spellcharges_1`,`description`,`ScriptName`,`Material`,`sheath`)
VALUES
    (710600, 0, 0, 'Loom Tempering Solvent (Lesser)',  811, 3, 0, 1, 0, 1000, 0, -1, -1, 80, 1, 100, 20, 0, 610600, 0, 1, 'Use on an equipped item to raise all its stats, weapon damage, and speed by 25%.', 'item_quality_tier_low',  6, 0),
    (710601, 0, 0, 'Loom Tempering Solvent (Greater)', 811, 4, 0, 1, 0, 5000, 0, -1, -1, 80, 1, 100, 20, 0, 610601, 0, 1, 'Use on an equipped item to raise all its stats, weapon damage, and speed by 50%.', 'item_quality_tier_high', 6, 0),
    -- Per-profession flavored copies (mechanically identical; let each profession craft one).
    (710602, 0, 0, 'Blacksmith''s Quality Tempering',  811, 3, 0, 1, 0, 1000, 0, -1, -1, 80, 1, 100, 20, 0, 610600, 0, 1, 'Use on an equipped item to raise all its stats, weapon damage, and speed by 25%.', 'item_quality_tier_low',  6, 0),
    (710603, 0, 0, 'Alchemist''s Quality Reagent',     811, 4, 0, 1, 0, 5000, 0, -1, -1, 80, 1, 100, 20, 0, 610601, 0, 1, 'Use on an equipped item to raise all its stats, weapon damage, and speed by 50%.', 'item_quality_tier_high', 6, 0),
    (710604, 0, 0, 'Engineer''s Calibration Kit',      811, 3, 0, 1, 0, 1000, 0, -1, -1, 80, 1, 100, 20, 0, 610600, 0, 1, 'Use on an equipped item to raise all its stats, weapon damage, and speed by 25%.', 'item_quality_tier_low',  6, 0),
    (710605, 0, 0, 'Jewelcrafter''s Quality Polish',   811, 4, 0, 1, 0, 5000, 0, -1, -1, 80, 1, 100, 20, 0, 610601, 0, 1, 'Use on an equipped item to raise all its stats, weapon damage, and speed by 50%.', 'item_quality_tier_high', 6, 0);

-- ----------------------------------------------------------------------------
-- 5) Affix -> craftable enchant items (710700-710707) — per profession.
--    Use-spell 610700-610707 are real ENCHANT_ITEM casts (item-target). The
--    enchantment ids (7001-7008) must exist in SpellItemEnchantment.dbc (see
--    docs). class 0 (Consumable / enchant scroll style).
-- ----------------------------------------------------------------------------
INSERT INTO `item_template`
    (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`Flags`,`BuyCount`,`BuyPrice`,`SellPrice`,
     `InventoryType`,`AllowableClass`,`AllowableRace`,`ItemLevel`,`RequiredLevel`,`maxcount`,`stackable`,`bonding`,
     `spellid_1`,`spelltrigger_1`,`spellcharges_1`,`description`,`Material`,`sheath`)
VALUES
    (710700, 0, 0, 'Loom Sigil of Strength',         811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610700, 0, 1, 'Permanently etches a Strength affix onto a piece of gear.', 6, 0),
    (710701, 0, 0, 'Loom Sigil of Agility',          811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610701, 0, 1, 'Permanently etches an Agility affix onto a piece of gear.', 6, 0),
    (710702, 0, 0, 'Loom Sigil of Intellect',        811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610702, 0, 1, 'Permanently etches an Intellect affix onto a piece of gear.', 6, 0),
    (710703, 0, 0, 'Loom Sigil of Spirit',           811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610703, 0, 1, 'Permanently etches a Spirit affix onto a piece of gear.', 6, 0),
    (710704, 0, 0, 'Loom Sigil of Stamina',          811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610704, 0, 1, 'Permanently etches a Stamina affix onto a piece of gear.', 6, 0),
    (710705, 0, 0, 'Loom Sigil of Attack Power',     811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610705, 0, 1, 'Permanently etches an Attack Power affix onto a piece of gear.', 6, 0),
    (710706, 0, 0, 'Loom Sigil of Critical Strike',  811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610706, 0, 1, 'Permanently etches a Critical Strike affix onto a piece of gear.', 6, 0),
    (710707, 0, 0, 'Loom Sigil of Haste',            811, 3, 0, 1, 0, 800, 0, -1, -1, 80, 1, 100, 20, 0, 610707, 0, 1, 'Permanently etches a Haste affix onto a piece of gear.', 6, 0);

-- ----------------------------------------------------------------------------
-- 6) Tomes that teach the affix-enchant craft + quality-consumable craft.
--    These let each profession LEARN to craft the sigils/solvents. Because the
--    sigils/solvents are themselves "use" items (not CREATE_ITEM products), the
--    craft spells that PRODUCE them are documented in the recipe SQL below
--    (mod_loom_craft_recipes.sql) — the tomes here teach those create spells.
--    (Defined in mod_loom_craft_recipes.sql to keep the create-item recipes and
--    their teaching tomes together.)
-- ----------------------------------------------------------------------------

-- ----------------------------------------------------------------------------
-- item_dbc rows (client render records) for every custom item above.
-- ClassID/SubclassID mirror item_template; DisplayInfoID mirrors displayid;
-- InventoryType 0; SheatheType 0.
-- ----------------------------------------------------------------------------
INSERT INTO `item_dbc` (`ID`,`ClassID`,`SubclassID`,`Sound_Override_Subclassid`,`Material`,`DisplayInfoID`,`InventoryType`,`SheatheType`) VALUES
    (710001, 9, 8, -1, 7, 1102, 0, 0),
    (710200, 7, 1, -1, 6, 6303, 0, 0),
    (710201, 7, 6, -1, 6, 6831, 0, 0),
    (710202, 7, 1, -1, 6, 6664, 0, 0),
    (710203, 7, 5, -1, 6, 6549, 0, 0),
    (710204, 7, 1, -1, 6, 4357, 0, 0),
    (710205, 7, 12,-1, 6, 37339,0, 0),
    (710206, 7, 4, -1, 6, 36919,0, 0),
    (710207, 7, 1, -1, 6, 39501,0, 0),
    (710300, 9, 4, -1, 7, 1102, 0, 0),
    (710301, 9, 5, -1, 7, 1102, 0, 0),
    (710302, 9, 6, -1, 7, 1102, 0, 0),
    (710303, 9, 2, -1, 7, 1102, 0, 0),
    (710304, 9, 3, -1, 7, 1102, 0, 0),
    (710305, 9, 8, -1, 7, 1102, 0, 0),
    (710306, 9, 10,-1, 7, 1102, 0, 0),
    (710307, 9, 11,-1, 7, 1102, 0, 0),
    (710600, 0, 0, -1, 6, 811, 0, 0),
    (710601, 0, 0, -1, 6, 811, 0, 0),
    (710602, 0, 0, -1, 6, 811, 0, 0),
    (710603, 0, 0, -1, 6, 811, 0, 0),
    (710604, 0, 0, -1, 6, 811, 0, 0),
    (710605, 0, 0, -1, 6, 811, 0, 0),
    (710700, 0, 0, -1, 6, 811, 0, 0),
    (710701, 0, 0, -1, 6, 811, 0, 0),
    (710702, 0, 0, -1, 6, 811, 0, 0),
    (710703, 0, 0, -1, 6, 811, 0, 0),
    (710704, 0, 0, -1, 6, 811, 0, 0),
    (710705, 0, 0, -1, 6, 811, 0, 0),
    (710706, 0, 0, -1, 6, 811, 0, 0),
    (710707, 0, 0, -1, 6, 811, 0, 0);
