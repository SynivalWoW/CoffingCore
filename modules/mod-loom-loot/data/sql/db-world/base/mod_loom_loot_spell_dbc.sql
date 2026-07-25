--
-- mod-loom-loot — CoffingQuest
-- Idempotent regeneration of the 11 Loom marker/cosmetic spells.
--
-- Why clone-from-template instead of a 234-column INSERT:
--   spell_dbc carries 234 columns on this build and many are NOT NULL without a
--   usable default, so a partial or hand-authored row INSERT is fragile. Cloning
--   the proven template (spell 11232, Arcane Mind) copies every column verbatim
--   regardless of how many exist, then we override only the handful of named
--   fields that matter. This is the established 11232-template pattern.
--
-- Idempotency: DELETE the target IDs first, then INSERT. DELETE+INSERT (not
-- INSERT IGNORE) guarantees a correct, deterministic row whether the IDs are
-- absent, present, or present-but-stale. Re-runnable.
--
-- 60010 Botanist's Insight  : herbalism gather skill-check bypass marker
-- 60011 Skinner's Edge       : skinning skill-check bypass marker
-- 600100-600108 Loom cosmetics: hidden passive flavor markers, one per forged
--                tier (Titanforged..Sylestrial => Loom Resonance I..VIII)
--
-- Attributes 67174464 = SPELL_ATTR0_PASSIVE | hidden client/aura bits.
--

DELETE FROM `spell_dbc` WHERE `ID` IN (60010, 60011, 600100, 600101, 600102, 600103, 600104, 600105, 600106, 600107, 600108);

DROP TEMPORARY TABLE IF EXISTS `_loom_spell_tpl`;
CREATE TEMPORARY TABLE `_loom_spell_tpl` LIKE `spell_dbc`;

-- 60010 — Botanist's Insight
INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 60010, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Botanist''s Insight';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

-- 60011 — Skinner's Edge
INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 60011, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Skinner''s Edge';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

-- 600100..600108 — Loom cosmetic passives (hidden flavor markers).
-- GetLoomPassiveForTier(tier) = 600100 + tier, so tier 1 (Titanforged) -> 600101
-- .. tier 8 (Sylestrial) -> 600108. 600100 is the Normal-tier base marker.
INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600100, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600101, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Titanforged';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600102, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Lightforged';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600103, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Warforged';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600104, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Doomforged';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600105, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Loomforged';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600106, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Synforged';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600107, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Ramforged';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

INSERT INTO `_loom_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 11232;
UPDATE `_loom_spell_tpl` SET
    `ID` = 600108, `Attributes` = 67174464,
    `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Loom Resonance: Sylestrial';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_spell_tpl`;
DELETE FROM `_loom_spell_tpl`;

DROP TEMPORARY TABLE IF EXISTS `_loom_spell_tpl`;
