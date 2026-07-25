-- ============================================================================
-- mod-loom-loot — CoffingQuest Crafting Suite (WS5) spell_dbc
--
-- Clone-from-template (spell 11232 "Arcane Mind") pattern, identical to
-- mod_loom_loot_spell_dbc.sql: copy every column verbatim, override only the
-- named fields. DELETE+INSERT for idempotency. No USE, no DELIMITER.
--
-- PRECONDITION (same as mod_loom_loot_spell_dbc.sql): row 11232 must exist in
-- the `spell_dbc` override table on the target DB. AzerothCore's `spell_dbc` is
-- a sparse override of the binary Spell.dbc; on a fully-imported deploy 11232 is
-- present. If your target's `spell_dbc` does NOT contain 11232, import it first
-- (or change the template ID below to any spell row that IS present). The
-- INSERT...SELECT silently produces no rows if the template is missing, so
-- verify the spells exist after applying (SELECT ID FROM spell_dbc WHERE ID
-- BETWEEN 610000 AND 610999;).
--
-- SPELL ID RANGE: 610000 - 610999  (clear of 60010/60011 and 600100-600105)
--
--   610001            Craft-Doubler marker passive ("Loom Artisan's Multiplication")
--   610200 - 610207   CREATE_ITEM recipe spells, one per profession (effect 24)
--   610300 - 610307   (reserved) explicit LEARN_SPELL wrappers — NOT USED:
--                     tomes use the canonical 483-in-slot-1 / recipe-in-slot-2
--                     learning format (ObjectMgr.cpp:3604), so a separate
--                     learn-spell is unnecessary. Range reserved to avoid reuse.
--   610600 / 610601   Quality-tier consumable use-spells (item-target cursor)
--   610700 - 610707   Affix -> craftable-enchant ENCHANT_ITEM apply spells
--
-- Column meanings used below (verified against acore_world.spell_dbc):
--   Effect_1            = SPELL_EFFECT_*  (6=APPLY_AURA, 24=CREATE_ITEM, 53=ENCHANT_ITEM)
--   EffectAura_1        = aura type when Effect_1=6 (4 = SPELL_AURA_DUMMY/none-visible)
--   EffectItemType_1    = item entry created by CREATE_ITEM
--   EffectDieSides_1/EffectBasePoints_1 = count math (die=1,base=0 -> create 1)
--   EffectMiscValue_1   = enchant id for ENCHANT_ITEM (value irrelevant — the
--                         OnUse item-script intercepts before the spell resolves)
--   ImplicitTargetA_1   = 1 (TARGET_UNIT_CASTER) for self/learn/create,
--                         26 (TARGET_GAMEOBJECT_ITEM_TARGET) for item-target casts
--   EquippedItemClass   = -1 (no equip requirement)
--   Attributes          = 67174464 for hidden passives (matches Loom markers)
-- ============================================================================

DELETE FROM `spell_dbc` WHERE `ID` IN (
    610001,
    610200,610201,610202,610203,610204,610205,610206,610207,
    610600,610601,
    610700,610701,610702,610703,610704,610705,610706,610707
);

DROP TEMPORARY TABLE IF EXISTS `_loomcraft_tpl`;
CREATE TEMPORARY TABLE `_loomcraft_tpl` LIKE `spell_dbc`;

-- ---------------------------------------------------------------------------
-- 610001 — Craft-Doubler marker passive
-- ---------------------------------------------------------------------------
INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET
    `ID` = 610001, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Artisan''s Multiplication';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

-- ---------------------------------------------------------------------------
-- 610200-610207 — CREATE_ITEM recipe spells (one craftable per profession).
-- Each creates 1 of its product item. The SkillLineAbility.dbc link (which
-- makes the recipe appear in the profession spellbook and gives skill-ups) is
-- DOCUMENTED separately in docs/CoffingQuest_Crafting_SkillLineAbility.md and
-- is NOT created here (binary DBC pass).
--   610200 Blacksmithing -> 710200 'Loom-Forged Plate Fragment'
--   610201 Leatherworking -> 710201 'Loom-Stitched Hide Patch'
--   610202 Alchemy        -> 710202 'Loom-Brewed Elixir Base'
--   610203 Tailoring      -> 710203 'Loom-Woven Cloth Bolt'
--   610204 Engineering    -> 710204 'Loom-Geared Component'
--   610205 Enchanting     -> 710205 'Loom-Charged Dust'
--   610206 Jewelcrafting  -> 710206 'Loom-Cut Gem'
--   610207 Inscription    -> 710207 'Loom-Inked Glyph Sheet'
-- ---------------------------------------------------------------------------
INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610200, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710200, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Forge Loom-Forged Plate Fragment';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610201, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710201, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Stitch Loom-Stitched Hide Patch';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610202, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710202, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Brew Loom-Brewed Elixir Base';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610203, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710203, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Weave Loom-Woven Cloth Bolt';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610204, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710204, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Assemble Loom-Geared Component';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610205, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710205, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Charge Loom-Charged Dust';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610206, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710206, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Cut Loom-Cut Gem';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610207, `Attributes` = 0,
    `Effect_1` = 24, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1,
    `EffectItemType_1` = 710207, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Scribe Loom-Inked Glyph Sheet';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

-- ---------------------------------------------------------------------------
-- 610600 / 610601 — Quality-tier consumable use-spells.
-- Effect 53 (ENCHANT_ITEM) with ImplicitTargetA_1 = 26 makes the client show
-- the item-target cursor. The OnUse item-script (item_quality_tier_low/high in
-- mod-item-upgrade) intercepts and applies the tier BEFORE the spell resolves,
-- so the enchant id (EffectMiscValue_1) is intentionally a harmless 0.
--   610600 -> +25% tier consumable use
--   610601 -> +50% tier consumable use
-- ---------------------------------------------------------------------------
INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610600, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Apply Lesser Quality Tier';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610601, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Apply Greater Quality Tier';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

-- ---------------------------------------------------------------------------
-- 610700-610707 — Affix -> craftable-enchant ENCHANT_ITEM apply spells.
-- These are real SPELL_EFFECT_ENCHANT_ITEM spells: EffectMiscValue_1 points at
-- a SpellItemEnchantment.dbc id (DOCUMENTED in the SkillLineAbility/enchantment
-- markdown; the .dbc rows are added in the binary pass). ImplicitTargetA_1 = 26
-- so the craftable enchant item targets a piece of gear.
--   610700 Strength affix   (enchantment id 7001 — see docs)
--   610701 Agility affix    (7002)
--   610702 Intellect affix  (7003)
--   610703 Spirit affix     (7004)
--   610704 Stamina affix    (7005)
--   610705 Attack Power affix(7006)
--   610706 Crit rating affix (7007)
--   610707 Haste rating affix(7008)
-- ---------------------------------------------------------------------------
INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610700, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7001, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Strength';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610701, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7002, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Agility';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610702, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7003, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Intellect';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610703, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7004, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Spirit';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610704, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7005, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Stamina';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610705, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7006, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Attack Power';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610706, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7007, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Critical Strike';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

INSERT INTO `_loomcraft_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loomcraft_tpl` SET `ID` = 610707, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 7008, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Enchant: Haste';
INSERT INTO `spell_dbc` SELECT * FROM `_loomcraft_tpl`; DELETE FROM `_loomcraft_tpl`;

DROP TEMPORARY TABLE IF EXISTS `_loomcraft_tpl`;

-- ============================================================================
-- Reagents for the 8 recipe spells (610200-610207).
-- Reagents live in spell_dbc.Reagent_N / ReagentCount_N. Applied via UPDATE so
-- this stays re-runnable. Reagent item entries are stock low-level trade goods
-- guaranteed to exist (verified). Tune freely.
--   610200 Blacksmithing : 4x Copper Bar (2840)
--   610201 Leatherworking: 2x Linen Cloth (2589) + 1x Silverleaf (765)
--   610202 Alchemy       : 2x Silverleaf (765) + 1x Leaded Vial (3372)
--   610203 Tailoring     : 4x Linen Cloth (2589)
--   610204 Engineering   : 2x Copper Bar (2840) + 2x Rough Blasting Powder (4357)
--   610205 Enchanting    : 4x Strange Dust (10940)
--   610206 Jewelcrafting : 3x Copper Ore (2770)
--   610207 Inscription   : 3x Strange Dust (10940) + 1x Linen Cloth (2589)
-- ============================================================================
UPDATE `spell_dbc` SET `Reagent_1`=2840, `ReagentCount_1`=4 WHERE `ID`=610200;
UPDATE `spell_dbc` SET `Reagent_1`=2589, `ReagentCount_1`=2, `Reagent_2`=765,  `ReagentCount_2`=1 WHERE `ID`=610201;
UPDATE `spell_dbc` SET `Reagent_1`=765,  `ReagentCount_1`=2, `Reagent_2`=3372, `ReagentCount_2`=1 WHERE `ID`=610202;
UPDATE `spell_dbc` SET `Reagent_1`=2589, `ReagentCount_1`=4 WHERE `ID`=610203;
UPDATE `spell_dbc` SET `Reagent_1`=2840, `ReagentCount_1`=2, `Reagent_2`=4357, `ReagentCount_2`=2 WHERE `ID`=610204;
UPDATE `spell_dbc` SET `Reagent_1`=10940,`ReagentCount_1`=4 WHERE `ID`=610205;
UPDATE `spell_dbc` SET `Reagent_1`=2770, `ReagentCount_1`=3 WHERE `ID`=610206;
UPDATE `spell_dbc` SET `Reagent_1`=10940,`ReagentCount_1`=3, `Reagent_2`=2589, `ReagentCount_2`=1 WHERE `ID`=610207;
