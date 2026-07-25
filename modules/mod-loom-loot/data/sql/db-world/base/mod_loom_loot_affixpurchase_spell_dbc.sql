-- ============================================================================
-- mod-loom-loot — AD-23 affix-purchase castable spells (spell_dbc)
--
-- Five item-target castable spells, one per affix tier. Each adds one affix to
-- the targeted item up to the item's tier affix cap, charging gold by tier. The
-- C++ SpellScript 'spell_loom_affix_purchase' (bound via spell_script_names in
-- mod_loom_loot_affixpurchase_spell_scripts.sql) does the cap-check, gold debit,
-- and affix add. The DBC effect itself is a HARMLESS no-op enchant (Effect 53,
-- EffectMiscValue 0) that the script suppresses with PreventHitDefaultEffect —
-- it exists only to give the client an item-target cursor (ImplicitTargetA 26).
--
--   600300  Tier 1 affix  (charged  25g in script)
--   600301  Tier 2 affix  (charged  50g)
--   600302  Tier 3 affix  (charged  75g)
--   600303  Tier 4 affix  (charged 100g)
--   600304  Tier 5 affix  (charged 200g)
--
-- CLONE-TEMPLATE SELECTION (idempotent + import-order-safe):
--   The original revision cloned from spell 11232 ("Arcane Mind"). On partially
--   imported deploys 11232 may be ABSENT — then the INSERT...SELECT produced
--   ZERO rows, leaving 600300-604 with no row (or a stale leftover row of some
--   other spell). The runtime then bound the EFFECT_0 SPELL_EFFECT_ENCHANT_ITEM
--   handler against a non-ENCHANT effect → "did not match dbc effect data"
--   warning + dead handler. We now pick the FIRST template id that actually
--   exists, preferring an ENCHANT_ITEM spell so Effect_1 is already 53 even if a
--   future column override is missed, and we FORCE the effect shape after the
--   clone. The override is applied to the live 600300-604 rows directly so the
--   shape is correct regardless of which template was used.
--
-- DELETE+INSERT for idempotency. No USE, no DELIMITER. Run against acore_world.
--
-- Forced column meanings (verified against acore_world.spell_dbc):
--   Effect_1          = 53 (SPELL_EFFECT_ENCHANT_ITEM) — harmless, suppressed
--   EffectAura_1      = 0  (NOT an aura effect; must not be 4/DUMMY)
--   EffectMiscValue_1 = 0  (enchant id irrelevant; script intercepts)
--   ImplicitTargetA_1 = 26 (TARGET_GAMEOBJECT_ITEM_TARGET) — item-target cursor
--   EquippedItemClass = -1 (no equip requirement on the CASTER)
--   Attributes        = 0  (a normal castable; NOT a hidden passive)
-- ============================================================================

DELETE FROM `spell_dbc` WHERE `ID` IN (600300, 600301, 600302, 600303, 600304);

-- Choose a clone template that EXISTS on this deploy. Prefer an ENCHANT_ITEM
-- spell (Effect_1 already 53), then the historical 11232, then any present row.
SET @loom_affixbuy_tpl := (
    SELECT `ID` FROM `spell_dbc`
    ORDER BY (`ID` = 68274) DESC,        -- known ENCHANT_ITEM ("Owen Test Recipe")
             (`Effect_1` = 53) DESC,     -- any other ENCHANT_ITEM spell
             (`ID` = 11232) DESC,        -- historical template
             `ID` ASC
    LIMIT 1
);

DROP TEMPORARY TABLE IF EXISTS `_loom_affixbuy_tpl`;
CREATE TEMPORARY TABLE `_loom_affixbuy_tpl` LIKE `spell_dbc`;

-- 600300 — Tier 1 affix purchase (25g)
INSERT INTO `_loom_affixbuy_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = @loom_affixbuy_tpl;
UPDATE `_loom_affixbuy_tpl` SET
    `ID` = 600300, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Imbue Affix (Tier 1)';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affixbuy_tpl`; DELETE FROM `_loom_affixbuy_tpl`;

-- 600301 — Tier 2 affix purchase (50g)
INSERT INTO `_loom_affixbuy_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = @loom_affixbuy_tpl;
UPDATE `_loom_affixbuy_tpl` SET
    `ID` = 600301, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Imbue Affix (Tier 2)';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affixbuy_tpl`; DELETE FROM `_loom_affixbuy_tpl`;

-- 600302 — Tier 3 affix purchase (75g)
INSERT INTO `_loom_affixbuy_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = @loom_affixbuy_tpl;
UPDATE `_loom_affixbuy_tpl` SET
    `ID` = 600302, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Imbue Affix (Tier 3)';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affixbuy_tpl`; DELETE FROM `_loom_affixbuy_tpl`;

-- 600303 — Tier 4 affix purchase (100g)
INSERT INTO `_loom_affixbuy_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = @loom_affixbuy_tpl;
UPDATE `_loom_affixbuy_tpl` SET
    `ID` = 600303, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Imbue Affix (Tier 4)';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affixbuy_tpl`; DELETE FROM `_loom_affixbuy_tpl`;

-- 600304 — Tier 5 affix purchase (200g)
INSERT INTO `_loom_affixbuy_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = @loom_affixbuy_tpl;
UPDATE `_loom_affixbuy_tpl` SET
    `ID` = 600304, `Attributes` = 0,
    `Effect_1` = 53, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 26, `EquippedItemClass` = -1,
    `Name_Lang_enUS` = 'Imbue Affix (Tier 5)';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affixbuy_tpl`; DELETE FROM `_loom_affixbuy_tpl`;

DROP TEMPORARY TABLE IF EXISTS `_loom_affixbuy_tpl`;
