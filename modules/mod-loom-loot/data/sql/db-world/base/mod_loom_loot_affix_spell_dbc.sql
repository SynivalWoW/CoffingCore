-- ============================================================================
-- mod-loom-loot — B2 affix EFFECT spells (spell_dbc overrides) — SELF-CONTAINED
--
-- IMPORTANT (2026-07-18 fix): this server's `spell_dbc` is a SPARSE custom-override
-- table; stock spells like 11232/3044 are NOT in it, so the old clone-from-11232
-- pattern silently inserted ZERO rows and left every B2 effect affix inert. We now
-- author the base carrier 611000 as an EXPLICIT full-column INSERT (a verbatim copy
-- of the proven live 250072 "Double Shot" perk carrier), then clone 611001/611002/
-- 611010 FROM 611000 — which is guaranteed present because we just inserted it in
-- this same file. Depends on nothing external.
--
--   611000  Double Shot        — passive DUMMY proc carrier (ranged ProcTypeMask 320).
--   611001  Spell Effectiveness — passive +%dmg(magic) / +%heal / +duration marker.
--   611002  Twinsoul           — passive 3x MOD_STAT (STR/AGI/INT) for dual-class off-stat.
--   611010  Double Shot (shot) — instant ranged WEAPON_DAMAGE fired on proc.
--
-- Run against `acore_world`. Dual-target the client Spell.dbc separately (cosmetic).
-- ============================================================================

DELETE FROM `spell_dbc` WHERE `ID` IN (611000, 611001, 611002, 611004, 611006, 611007, 611010,
    611020, 611021, 611022, 611023, 611024, 611025, 611026, 611027);

-- 611000 — Double Shot carrier: EXPLICIT full-column row (verbatim 250072 + new id/desc).
INSERT INTO `spell_dbc` (`ID`,`Category`,`DispelType`,`Mechanic`,`Attributes`,`AttributesEx`,`AttributesEx2`,`AttributesEx3`,`AttributesEx4`,`AttributesEx5`,`AttributesEx6`,`AttributesEx7`,`ShapeshiftMask`,`unk_320_2`,`ShapeshiftExclude`,`unk_320_3`,`Targets`,`TargetCreatureType`,`RequiresSpellFocus`,`FacingCasterFlags`,`CasterAuraState`,`TargetAuraState`,`ExcludeCasterAuraState`,`ExcludeTargetAuraState`,`CasterAuraSpell`,`TargetAuraSpell`,`ExcludeCasterAuraSpell`,`ExcludeTargetAuraSpell`,`CastingTimeIndex`,`RecoveryTime`,`CategoryRecoveryTime`,`InterruptFlags`,`AuraInterruptFlags`,`ChannelInterruptFlags`,`ProcTypeMask`,`ProcChance`,`ProcCharges`,`MaxLevel`,`BaseLevel`,`SpellLevel`,`DurationIndex`,`PowerType`,`ManaCost`,`ManaCostPerLevel`,`ManaPerSecond`,`ManaPerSecondPerLevel`,`RangeIndex`,`Speed`,`ModalNextSpell`,`CumulativeAura`,`Totem_1`,`Totem_2`,`Reagent_1`,`Reagent_2`,`Reagent_3`,`Reagent_4`,`Reagent_5`,`Reagent_6`,`Reagent_7`,`Reagent_8`,`ReagentCount_1`,`ReagentCount_2`,`ReagentCount_3`,`ReagentCount_4`,`ReagentCount_5`,`ReagentCount_6`,`ReagentCount_7`,`ReagentCount_8`,`EquippedItemClass`,`EquippedItemSubclass`,`EquippedItemInvTypes`,`Effect_1`,`Effect_2`,`Effect_3`,`EffectDieSides_1`,`EffectDieSides_2`,`EffectDieSides_3`,`EffectRealPointsPerLevel_1`,`EffectRealPointsPerLevel_2`,`EffectRealPointsPerLevel_3`,`EffectBasePoints_1`,`EffectBasePoints_2`,`EffectBasePoints_3`,`EffectMechanic_1`,`EffectMechanic_2`,`EffectMechanic_3`,`ImplicitTargetA_1`,`ImplicitTargetA_2`,`ImplicitTargetA_3`,`ImplicitTargetB_1`,`ImplicitTargetB_2`,`ImplicitTargetB_3`,`EffectRadiusIndex_1`,`EffectRadiusIndex_2`,`EffectRadiusIndex_3`,`EffectAura_1`,`EffectAura_2`,`EffectAura_3`,`EffectAuraPeriod_1`,`EffectAuraPeriod_2`,`EffectAuraPeriod_3`,`EffectMultipleValue_1`,`EffectMultipleValue_2`,`EffectMultipleValue_3`,`EffectChainTargets_1`,`EffectChainTargets_2`,`EffectChainTargets_3`,`EffectItemType_1`,`EffectItemType_2`,`EffectItemType_3`,`EffectMiscValue_1`,`EffectMiscValue_2`,`EffectMiscValue_3`,`EffectMiscValueB_1`,`EffectMiscValueB_2`,`EffectMiscValueB_3`,`EffectTriggerSpell_1`,`EffectTriggerSpell_2`,`EffectTriggerSpell_3`,`EffectPointsPerCombo_1`,`EffectPointsPerCombo_2`,`EffectPointsPerCombo_3`,`EffectSpellClassMaskA_1`,`EffectSpellClassMaskA_2`,`EffectSpellClassMaskA_3`,`EffectSpellClassMaskB_1`,`EffectSpellClassMaskB_2`,`EffectSpellClassMaskB_3`,`EffectSpellClassMaskC_1`,`EffectSpellClassMaskC_2`,`EffectSpellClassMaskC_3`,`SpellVisualID_1`,`SpellVisualID_2`,`SpellIconID`,`ActiveIconID`,`SpellPriority`,`Name_Lang_enUS`,`Name_Lang_enGB`,`Name_Lang_koKR`,`Name_Lang_frFR`,`Name_Lang_deDE`,`Name_Lang_enCN`,`Name_Lang_zhCN`,`Name_Lang_enTW`,`Name_Lang_zhTW`,`Name_Lang_esES`,`Name_Lang_esMX`,`Name_Lang_ruRU`,`Name_Lang_ptPT`,`Name_Lang_ptBR`,`Name_Lang_itIT`,`Name_Lang_Unk`,`Name_Lang_Mask`,`NameSubtext_Lang_enUS`,`NameSubtext_Lang_enGB`,`NameSubtext_Lang_koKR`,`NameSubtext_Lang_frFR`,`NameSubtext_Lang_deDE`,`NameSubtext_Lang_enCN`,`NameSubtext_Lang_zhCN`,`NameSubtext_Lang_enTW`,`NameSubtext_Lang_zhTW`,`NameSubtext_Lang_esES`,`NameSubtext_Lang_esMX`,`NameSubtext_Lang_ruRU`,`NameSubtext_Lang_ptPT`,`NameSubtext_Lang_ptBR`,`NameSubtext_Lang_itIT`,`NameSubtext_Lang_Unk`,`NameSubtext_Lang_Mask`,`Description_Lang_enUS`,`Description_Lang_enGB`,`Description_Lang_koKR`,`Description_Lang_frFR`,`Description_Lang_deDE`,`Description_Lang_enCN`,`Description_Lang_zhCN`,`Description_Lang_enTW`,`Description_Lang_zhTW`,`Description_Lang_esES`,`Description_Lang_esMX`,`Description_Lang_ruRU`,`Description_Lang_ptPT`,`Description_Lang_ptBR`,`Description_Lang_itIT`,`Description_Lang_Unk`,`Description_Lang_Mask`,`AuraDescription_Lang_enUS`,`AuraDescription_Lang_enGB`,`AuraDescription_Lang_koKR`,`AuraDescription_Lang_frFR`,`AuraDescription_Lang_deDE`,`AuraDescription_Lang_enCN`,`AuraDescription_Lang_zhCN`,`AuraDescription_Lang_enTW`,`AuraDescription_Lang_zhTW`,`AuraDescription_Lang_esES`,`AuraDescription_Lang_esMX`,`AuraDescription_Lang_ruRU`,`AuraDescription_Lang_ptPT`,`AuraDescription_Lang_ptBR`,`AuraDescription_Lang_itIT`,`AuraDescription_Lang_Unk`,`AuraDescription_Lang_Mask`,`ManaCostPct`,`StartRecoveryCategory`,`StartRecoveryTime`,`MaxTargetLevel`,`SpellClassSet`,`SpellClassMask_1`,`SpellClassMask_2`,`SpellClassMask_3`,`MaxTargets`,`DefenseType`,`PreventionType`,`StanceBarOrder`,`EffectChainAmplitude_1`,`EffectChainAmplitude_2`,`EffectChainAmplitude_3`,`MinFactionID`,`MinReputation`,`RequiredAuraVision`,`RequiredTotemCategoryID_1`,`RequiredTotemCategoryID_2`,`RequiredAreasID`,`SchoolMask`,`RuneCostID`,`SpellMissileID`,`PowerDisplayID`,`EffectBonusMultiplier_1`,`EffectBonusMultiplier_2`,`EffectBonusMultiplier_3`,`SpellDescriptionVariableID`,`SpellDifficultyID`) VALUES
(611000,0,0,0,64,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,0,0,0,0,0,320,100,0,0,0,0,21,0,0,0,0,0,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,-1,0,0,6,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,0,0,0,0,0,0,0,0,4,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,0,0,'Double Shot',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,16712190,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,16712190,'Your ranged attacks have a chance to immediately fire one free additional shot.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,16712190,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,16712190,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,0,0,0,0,0,0,0,0);

DROP TEMPORARY TABLE IF EXISTS `_loom_affix_spell_tpl`;
CREATE TEMPORARY TABLE `_loom_affix_spell_tpl` LIKE `spell_dbc`;

-- 611001 — Spell Effectiveness: clone 611000, drop the proc, make it a passive aura carrying
-- +%dmg (magic schools, misc 126) / +%heal / a DUMMY duration marker. Amounts set live.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611001, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 6, `Effect_3` = 6,
    `EffectAura_1` = 79, `EffectAura_2` = 136, `EffectAura_3` = 4,
    `EffectMiscValue_1` = 126, `EffectMiscValue_2` = 0, `EffectMiscValue_3` = 0,
    `EffectBasePoints_1` = 0, `EffectBasePoints_2` = 0, `EffectBasePoints_3` = 0,
    `EffectDieSides_1` = 0, `EffectDieSides_2` = 0, `EffectDieSides_3` = 0,
    `ImplicitTargetA_1` = 1, `ImplicitTargetA_2` = 1, `ImplicitTargetA_3` = 1,
    `Name_Lang_enUS` = 'Spell Effectiveness',
    `Description_Lang_enUS` = 'Increases your spell damage, healing done, and aura durations.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611002 — Twinsoul: clone 611000, drop the proc, three MOD_STAT (aura 29) effects
-- EFFECT_0=STR(misc0)/EFFECT_1=AGI(misc1)/EFFECT_2=INT(misc3). Dispatcher sets the match.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611002, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 6, `Effect_3` = 6,
    `EffectAura_1` = 29, `EffectAura_2` = 29, `EffectAura_3` = 29,
    `EffectMiscValue_1` = 0, `EffectMiscValue_2` = 1, `EffectMiscValue_3` = 3,
    `EffectBasePoints_1` = 0, `EffectBasePoints_2` = 0, `EffectBasePoints_3` = 0,
    `EffectDieSides_1` = 0, `EffectDieSides_2` = 0, `EffectDieSides_3` = 0,
    `ImplicitTargetA_1` = 1, `ImplicitTargetA_2` = 1, `ImplicitTargetA_3` = 1,
    `Name_Lang_enUS` = 'Twinsoul',
    `Description_Lang_enUS` = 'While dual-classed, grants a portion of your off-class''s key attribute.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611006 — Sigil of the Second Self: clone 611000, drop the proc, two ADD_PCT_MODIFIER
-- (aura 108) effects — EFFECT_0 misc 14 = SPELLMOD_COST, EFFECT_1 misc 11 = SPELLMOD_COOLDOWN.
-- Amounts set live (−X%) by the dispatcher; force-affected onto signatures by the
-- DualClass_SigilScript GlobalScript.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611006, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 6, `Effect_3` = 0,
    `EffectAura_1` = 108, `EffectAura_2` = 108, `EffectAura_3` = 0,
    `EffectMiscValue_1` = 14, `EffectMiscValue_2` = 11, `EffectMiscValue_3` = 0,
    `EffectBasePoints_1` = 0, `EffectBasePoints_2` = 0,
    `EffectDieSides_1` = 0, `EffectDieSides_2` = 0,
    `ImplicitTargetA_1` = 1, `ImplicitTargetA_2` = 1,
    `Name_Lang_enUS` = 'Sigil of the Second Self',
    `Description_Lang_enUS` = 'Reduces the cost and cooldown of your dual-class signature abilities.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611007 — Mercurial Reserve proc carrier: clone 611000 (DUMMY proc), retarget to offensive
-- abilities (ProcTypeMask 69904, same as Crossfire) — its AuraScript refunds a signature's cost.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611007, `ProcTypeMask` = 69904, `ProcChance` = 100,
    `Name_Lang_enUS` = 'Mercurial Reserve',
    `Description_Lang_enUS` = 'Your dual-class signature abilities have a chance to refund their resource cost.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611004 — Crossfire proc carrier: clone 611000 (DUMMY proc) but retarget the proc to
-- OFFENSIVE ABILITIES: ProcTypeMask 69904 = DONE spell melee(0x10)+ranged(0x100)+none-neg
-- (0x1000)+magic-neg(0x10000). Script rolls the rank-scaled chance + free-casts a signature.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611004, `ProcTypeMask` = 69904, `ProcChance` = 100,
    `Name_Lang_enUS` = 'Crossfire',
    `Description_Lang_enUS` = 'Your offensive abilities have a chance to free-cast one of your dual-class signature abilities.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611010 — the free shot: clone 611000, make it an ACTIVE instant ranged weapon hit
-- (Effect 58 = WEAPON_DAMAGE, DefenseType 3 = ranged). Cast triggered on the proc target.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611010, `Attributes` = 0, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 58, `Effect_2` = 0, `Effect_3` = 0,
    `EffectAura_1` = 0, `EffectAura_2` = 0, `EffectAura_3` = 0,
    `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0, `EffectMiscValue_1` = 0,
    `ImplicitTargetA_1` = 6, `DefenseType` = 3,
    `Name_Lang_enUS` = 'Double Shot',
    `Description_Lang_enUS` = 'A free additional ranged shot.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611020 — Vicious (passive percent carrier, aura 79); amount set live.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611020, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 0, `Effect_3` = 0,
    `EffectAura_1` = 79, `EffectAura_2` = 0, `EffectAura_3` = 0,
    `EffectMiscValue_1` = 127, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `ImplicitTargetA_1` = 1,
    `Name_Lang_enUS` = 'Vicious', `Description_Lang_enUS` = 'Increases the damage you deal.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611021 — Stalwart (passive percent carrier, aura 87); amount set live.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611021, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 0, `Effect_3` = 0,
    `EffectAura_1` = 87, `EffectAura_2` = 0, `EffectAura_3` = 0,
    `EffectMiscValue_1` = 127, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `ImplicitTargetA_1` = 1,
    `Name_Lang_enUS` = 'Stalwart', `Description_Lang_enUS` = 'Reduces the damage you take.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611022 — Fortified (passive percent carrier, aura 133); amount set live.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611022, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 0, `Effect_3` = 0,
    `EffectAura_1` = 133, `EffectAura_2` = 0, `EffectAura_3` = 0,
    `EffectMiscValue_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `ImplicitTargetA_1` = 1,
    `Name_Lang_enUS` = 'Fortified', `Description_Lang_enUS` = 'Increases your maximum health.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611023 — Blessed (passive percent carrier, aura 136); amount set live.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611023, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 0, `Effect_3` = 0,
    `EffectAura_1` = 136, `EffectAura_2` = 0, `EffectAura_3` = 0,
    `EffectMiscValue_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `ImplicitTargetA_1` = 1,
    `Name_Lang_enUS` = 'Blessed', `Description_Lang_enUS` = 'Increases your healing done.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611024 — Renewing (passive percent carrier, aura 118); amount set live.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611024, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 0, `Effect_3` = 0,
    `EffectAura_1` = 118, `EffectAura_2` = 0, `EffectAura_3` = 0,
    `EffectMiscValue_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 0,
    `ImplicitTargetA_1` = 1,
    `Name_Lang_enUS` = 'Renewing', `Description_Lang_enUS` = 'Increases the healing you receive.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611025 — Wrath proc carrier (DUMMY, on dealing damage: melee/ranged autos + offensive abilities).
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611025, `ProcTypeMask` = 69972, `ProcChance` = 100,
    `Name_Lang_enUS` = 'Wrath',
    `Description_Lang_enUS` = 'Your attacks have a chance to unleash an arcane burst.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;
-- 611026 — Wrath burst: instant arcane SCHOOL_DAMAGE (scales with spell power) fired on proc.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611026, `Attributes` = 0, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 2, `Effect_2` = 0, `Effect_3` = 0,
    `EffectAura_1` = 0, `EffectBasePoints_1` = 800, `EffectDieSides_1` = 0, `EffectMiscValue_1` = 0,
    `ImplicitTargetA_1` = 6, `SchoolMask` = 64,
    `Name_Lang_enUS` = 'Arcane Burst', `Description_Lang_enUS` = 'A burst of arcane damage.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

-- 611027 — Panoply of the Combo (dual-class SET): passive +% damage done (all schools, misc 127)
-- + +% healing done (aura 136). Both amounts set live to the escalated set value.
INSERT INTO `_loom_affix_spell_tpl` SELECT * FROM `spell_dbc` WHERE `ID` = 611000;
UPDATE `_loom_affix_spell_tpl` SET
    `ID` = 611027, `ProcTypeMask` = 0, `ProcChance` = 0,
    `Effect_1` = 6, `Effect_2` = 6, `Effect_3` = 0,
    `EffectAura_1` = 79, `EffectAura_2` = 136, `EffectAura_3` = 0,
    `EffectMiscValue_1` = 127, `EffectMiscValue_2` = 0,
    `EffectBasePoints_1` = 0, `EffectBasePoints_2` = 0, `EffectDieSides_1` = 0, `EffectDieSides_2` = 0,
    `ImplicitTargetA_1` = 1, `ImplicitTargetA_2` = 1,
    `Name_Lang_enUS` = 'Panoply of the Combo',
    `Description_Lang_enUS` = 'Your equipped Panoply pieces grant escalating damage and healing while dual-classed.';
INSERT INTO `spell_dbc` SELECT * FROM `_loom_affix_spell_tpl`;
DELETE FROM `_loom_affix_spell_tpl`;

DROP TEMPORARY TABLE IF EXISTS `_loom_affix_spell_tpl`;

-- Bind the proc carriers to their AuraScripts (WITHOUT this the RegisterSpellScript no-ops).
DELETE FROM `spell_script_names` WHERE `spell_id` IN (611000, 611004, 611007, 611025);
INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
(611000, 'spell_loom_affix_double_shot'),
(611004, 'spell_loom_affix_crossfire'),
(611007, 'spell_loom_affix_mercurial'),
(611025, 'spell_loom_affix_wrath');
