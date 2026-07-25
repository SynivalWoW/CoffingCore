-- ============================================================================
-- mod-loom-loot — CoffingQuest Crafting Suite (WS5)
-- Recipes that PRODUCE the quality-tier consumables (710600-710605) and the
-- affix sigils (710700-710707), plus the tomes that teach those recipes.
--
-- These are ordinary CREATE_ITEM spells (effect 24) — the produced item is the
-- "use" consumable/sigil. Each is keyed to a profession via its documented
-- SkillLineAbility.dbc row (see docs/CoffingQuest_Crafting_SkillLineAbility.md).
--
-- SPELL ID RANGE (within the suite's 610000-610999):
--   610400-610405  CREATE_ITEM -> quality-tier consumables (710600-710605)
--   610410-610417  CREATE_ITEM -> affix sigils (710700-710707)
-- ITEM ID RANGE (tomes, within 710000-710999):
--   710400-710405  tomes teaching 610400-610405
--   710410-710417  tomes teaching 610410-610417
--
-- Run order: AFTER mod_loom_craft_spell_dbc.sql and mod_loom_craft_items.sql
-- (those create the produced items 710600-710707 referenced as EffectItemType).
-- ============================================================================

DELETE FROM `spell_dbc` WHERE `ID` IN (
    610400,610401,610402,610403,610404,610405,
    610410,610411,610412,610413,610414,610415,610416,610417
);
DELETE FROM `item_template` WHERE `entry` BETWEEN 710400 AND 710499;
DELETE FROM `item_dbc`      WHERE `ID`    BETWEEN 710400 AND 710499;

DROP TEMPORARY TABLE IF EXISTS `_loomcraft_rtpl`;
CREATE TEMPORARY TABLE `_loomcraft_rtpl` LIKE `spell_dbc`;

-- ---- helper macro-ish blocks: each creates 1 of the target consumable ----

-- 610400 -> 710600 (Lesser solvent)    : Blacksmithing/Engineering style mats
INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610400, `Attributes`=0,
    `Effect_1`=24, `EffectAura_1`=0, `EffectBasePoints_1`=0, `EffectDieSides_1`=1,
    `EffectItemType_1`=710600, `ImplicitTargetA_1`=1, `EquippedItemClass`=-1,
    `Reagent_1`=2840, `ReagentCount_1`=4,
    `Name_Lang_enUS`='Mix Loom Tempering Solvent (Lesser)';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

-- 610401 -> 710601 (Greater solvent)
INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610401, `Attributes`=0,
    `Effect_1`=24, `EffectAura_1`=0, `EffectBasePoints_1`=0, `EffectDieSides_1`=1,
    `EffectItemType_1`=710601, `ImplicitTargetA_1`=1, `EquippedItemClass`=-1,
    `Reagent_1`=765, `ReagentCount_1`=4, `Reagent_2`=3372, `ReagentCount_2`=2,
    `Name_Lang_enUS`='Mix Loom Tempering Solvent (Greater)';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

-- 610402 -> 710602 (Blacksmith's Quality Tempering)
INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610402, `Attributes`=0,
    `Effect_1`=24, `EffectAura_1`=0, `EffectBasePoints_1`=0, `EffectDieSides_1`=1,
    `EffectItemType_1`=710602, `ImplicitTargetA_1`=1, `EquippedItemClass`=-1,
    `Reagent_1`=2840, `ReagentCount_1`=6,
    `Name_Lang_enUS`='Forge Blacksmith''s Quality Tempering';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

-- 610403 -> 710603 (Alchemist's Quality Reagent)
INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610403, `Attributes`=0,
    `Effect_1`=24, `EffectAura_1`=0, `EffectBasePoints_1`=0, `EffectDieSides_1`=1,
    `EffectItemType_1`=710603, `ImplicitTargetA_1`=1, `EquippedItemClass`=-1,
    `Reagent_1`=765, `ReagentCount_1`=6, `Reagent_2`=3372, `ReagentCount_2`=3,
    `Name_Lang_enUS`='Brew Alchemist''s Quality Reagent';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

-- 610404 -> 710604 (Engineer's Calibration Kit)
INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610404, `Attributes`=0,
    `Effect_1`=24, `EffectAura_1`=0, `EffectBasePoints_1`=0, `EffectDieSides_1`=1,
    `EffectItemType_1`=710604, `ImplicitTargetA_1`=1, `EquippedItemClass`=-1,
    `Reagent_1`=4357, `ReagentCount_1`=4, `Reagent_2`=2840, `ReagentCount_2`=2,
    `Name_Lang_enUS`='Assemble Engineer''s Calibration Kit';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

-- 610405 -> 710605 (Jewelcrafter's Quality Polish)
INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610405, `Attributes`=0,
    `Effect_1`=24, `EffectAura_1`=0, `EffectBasePoints_1`=0, `EffectDieSides_1`=1,
    `EffectItemType_1`=710605, `ImplicitTargetA_1`=1, `EquippedItemClass`=-1,
    `Reagent_1`=2770, `ReagentCount_1`=5,
    `Name_Lang_enUS`='Polish Jewelcrafter''s Quality Polish';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

-- 610410-610417 -> affix sigils 710700-710707 (Enchanting/Inscription style)
INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610410, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710700, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Strength';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610411, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710701, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Agility';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610412, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710702, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Intellect';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610413, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710703, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Spirit';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610414, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710704, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Stamina';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610415, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710705, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Attack Power';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610416, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710706, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Critical Strike';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

INSERT INTO `_loomcraft_rtpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_rtpl` SET `ID`=610417, `Attributes`=0, `Effect_1`=24, `EffectAura_1`=0,
    `EffectBasePoints_1`=0, `EffectDieSides_1`=1, `EffectItemType_1`=710707, `ImplicitTargetA_1`=1,
    `EquippedItemClass`=-1, `Reagent_1`=10940, `ReagentCount_1`=3, `Name_Lang_enUS`='Etch Loom Sigil of Haste';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_rtpl`; DELETE FROM `_loomcraft_rtpl`;

DROP TEMPORARY TABLE IF EXISTS `_loomcraft_rtpl`;

-- ----------------------------------------------------------------------------
-- Tomes teaching the consumable/sigil CREATE recipes (learning format).
--   710400-710405  -> teach 610400-610405 (consumables)
--   710410-710417  -> teach 610410-610417 (sigils)
-- subclass mirrors the intended profession so the Recipe filter shows correctly.
-- ----------------------------------------------------------------------------
INSERT INTO `item_template`
    (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`Flags`,`BuyCount`,`BuyPrice`,`SellPrice`,
     `InventoryType`,`AllowableClass`,`AllowableRace`,`ItemLevel`,`RequiredLevel`,
     `RequiredSkill`,`RequiredSkillRank`,`maxcount`,`stackable`,`bonding`,
     `spellid_1`,`spelltrigger_1`,`spellid_2`,`spelltrigger_2`,`description`,`Material`,`sheath`)
VALUES
    (710400, 9, 4,  'Schematic: Loom Tempering Solvent (Lesser)',  1102, 3, 64, 1, 5000, 1250, 0, -1, -1, 80, 1, 164, 1, 1, 1, 0, 483,0,610400,6, 'Teaches you to mix a Lesser Loom Tempering Solvent.', 7, 0),
    (710401, 9, 6,  'Recipe: Loom Tempering Solvent (Greater)',    1102, 4, 64, 1, 8000, 2000, 0, -1, -1, 80, 1, 171, 1, 1, 1, 0, 483,0,610401,6, 'Teaches you to mix a Greater Loom Tempering Solvent.', 7, 0),
    (710402, 9, 4,  'Schematic: Blacksmith''s Quality Tempering',  1102, 3, 64, 1, 5000, 1250, 0, -1, -1, 80, 1, 164, 1, 1, 1, 0, 483,0,610402,6, 'Teaches you to forge Blacksmith''s Quality Tempering.', 7, 0),
    (710403, 9, 6,  'Recipe: Alchemist''s Quality Reagent',        1102, 4, 64, 1, 8000, 2000, 0, -1, -1, 80, 1, 171, 1, 1, 1, 0, 483,0,610403,6, 'Teaches you to brew Alchemist''s Quality Reagent.', 7, 0),
    (710404, 9, 3,  'Schematic: Engineer''s Calibration Kit',      1102, 3, 64, 1, 5000, 1250, 0, -1, -1, 80, 1, 202, 1, 1, 1, 0, 483,0,610404,6, 'Teaches you to assemble an Engineer''s Calibration Kit.', 7, 0),
    (710405, 9, 10, 'Design: Jewelcrafter''s Quality Polish',      1102, 4, 64, 1, 8000, 2000, 0, -1, -1, 80, 1, 755, 1, 1, 1, 0, 483,0,610405,6, 'Teaches you to polish a Jewelcrafter''s Quality Polish.', 7, 0),
    (710410, 9, 8,  'Formula: Loom Sigil of Strength',             1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610410,6, 'Teaches you to etch a Loom Sigil of Strength.', 7, 0),
    (710411, 9, 8,  'Formula: Loom Sigil of Agility',              1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610411,6, 'Teaches you to etch a Loom Sigil of Agility.', 7, 0),
    (710412, 9, 8,  'Formula: Loom Sigil of Intellect',            1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610412,6, 'Teaches you to etch a Loom Sigil of Intellect.', 7, 0),
    (710413, 9, 8,  'Formula: Loom Sigil of Spirit',               1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610413,6, 'Teaches you to etch a Loom Sigil of Spirit.', 7, 0),
    (710414, 9, 11, 'Technique: Loom Sigil of Stamina',            1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 773, 1, 1, 1, 0, 483,0,610414,6, 'Teaches you to etch a Loom Sigil of Stamina.', 7, 0),
    (710415, 9, 11, 'Technique: Loom Sigil of Attack Power',       1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 773, 1, 1, 1, 0, 483,0,610415,6, 'Teaches you to etch a Loom Sigil of Attack Power.', 7, 0),
    (710416, 9, 11, 'Technique: Loom Sigil of Critical Strike',    1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 773, 1, 1, 1, 0, 483,0,610416,6, 'Teaches you to etch a Loom Sigil of Critical Strike.', 7, 0),
    (710417, 9, 11, 'Technique: Loom Sigil of Haste',              1102, 3, 64, 1, 6000, 1500, 0, -1, -1, 80, 1, 773, 1, 1, 1, 0, 483,0,610417,6, 'Teaches you to etch a Loom Sigil of Haste.', 7, 0);

INSERT INTO `item_dbc` (`ID`,`ClassID`,`SubclassID`,`Sound_Override_Subclassid`,`Material`,`DisplayInfoID`,`InventoryType`,`SheatheType`) VALUES
    (710400, 9, 4, -1, 7, 1102, 0, 0),
    (710401, 9, 6, -1, 7, 1102, 0, 0),
    (710402, 9, 4, -1, 7, 1102, 0, 0),
    (710403, 9, 6, -1, 7, 1102, 0, 0),
    (710404, 9, 3, -1, 7, 1102, 0, 0),
    (710405, 9, 10,-1, 7, 1102, 0, 0),
    (710410, 9, 8, -1, 7, 1102, 0, 0),
    (710411, 9, 8, -1, 7, 1102, 0, 0),
    (710412, 9, 8, -1, 7, 1102, 0, 0),
    (710413, 9, 8, -1, 7, 1102, 0, 0),
    (710414, 9, 11,-1, 7, 1102, 0, 0),
    (710415, 9, 11,-1, 7, 1102, 0, 0),
    (710416, 9, 11,-1, 7, 1102, 0, 0),
    (710417, 9, 11,-1, 7, 1102, 0, 0);
