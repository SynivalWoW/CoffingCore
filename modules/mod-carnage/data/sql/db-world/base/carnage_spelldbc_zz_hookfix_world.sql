-- CoffingQuest — mod-carnage: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Carnage (Haranir, cg)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   241002  spell_cg_rending_claws + spell_cg_rending_claws_aura  [OnEffectHitTarget E0 Name=2 + OnEffectPeriodic EFFECT_1 AuraName=3]
--           was: stub: proc driver aura 4, mask 20 chance 100
--           now: active strike+bleed: E0 SCHOOL_DAMAGE base 100 conservative (script scales via SetHitDamage) + E1 aura 3 PERIODIC_DAMAGE bleed 3s tick / 12s base 50, Mechanic 15, CumulativeAura 3 (BASE bleed cap; Crimson Rend pushes to 4/5 via SetStackAmount which bypasses the DBC clamp — cap 5 in DBC would make the talent a no-op), melee range, DefenseType 2, no CD (spammable builder)
--   241003  spell_cg_bloodlust_frenzy  [OnEffectProc E0 AuraName=42 (+DoCheckProc bleed)]
--           was: stub: aura 4 DUMMY, no proc mask
--           now: passive proc driver: E0 aura 42 PROC_TRIGGER_SPELL -> 241004 Frenzy (script PreventDefaultAction()s and stacks it manually), ProcTypeMask 0x40010 (done periodic for bleed ticks + done melee-class spell for direct Rending Claws hits, which CheckProc accepts), 100%
--   241005  spell_cg_eviscerating_maul  [OnEffectHitTarget E0 Name=121]
--           was: stub: proc driver aura 4 misc 29, mask 20 chance 100
--           now: active weapon strike: E0 NORMALIZED_WEAPON_DMG on enemy, melee range, 6s CD (conservative; Relentless Assault 'resets Eviscerating Maul CD' implies one), DefenseType 2
--   241006  spell_cg_blood_frenzy  [OnEffectHitTarget E0 Name=10]
--           was: stub: proc driver aura 4, mask 20 chance 100
--           now: active self heal (Frenzy spender): E0 SPELL_EFFECT_HEAL self, bp0 0 (script SetHitHeal from stacks*5% max HP), 20s CD conservative (Aftershock's -2s CD list includes it)
--   241008  spell_cg_bloodbath  [AfterEffectApply+AfterEffectRemove E0 AuraName=4]
--           was: stub misnamed 'Savage Roar': aura 79 +15%, 12s
--           now: active self buff: E0 aura 4 DUMMY, 20s (buff window for the 3 empowered Rending Claws; charges live in CarnageMgr and the aura is script-removed when spent), 30s CD conservative (Aftershock CD list includes it)
--   241010  spell_cg_primal_rampage  [AfterEffectApply+OnEffectPeriodic E0 AuraName=226]
--           was: stub: aura 4 bp 50, 12s
--           now: capstone self aura: E0 aura 226 PERIODIC_DUMMY, 500ms ticks / 3s ('6 strikes over 3s'), 2min base CD (Rampage Mastery -10/20/30% CD mirrors Windsaber's Storm Surge whose R3 note = 84s off a 120s base)
--   241122  spell_cg_scent_of_blood  [OnEffectProc E0 AuraName=4 (+DoCheckProc crit bleed)]
--           was: stub: aura 137 stat pct +3 misc 2
--           now: E0 aura 4 DUMMY bp0 4 (heal % of max HP), ProcTypeMask 0x40000 done-periodic (CheckProc filters to crit bleeds), 100%
--   241132  spell_cg_deep_wounds  [OnEffectProc E0 AuraName=4 (+DoCheckProc crit)]
--           was: stub: aura 79 +2% misc 1
--           now: E0 aura 4 DUMMY bp0 2 (rank), ProcTypeMask 0x14 done-melee (Rending Claws/Maul now DefenseType 2 so ability crits count), 100%
--   241133  spell_cg_deep_wounds  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +4% misc 1
--           now: as 241132, bp0 3
--   241181  spell_cg_battle_instincts  [OnEffectProc E0 AuraName=4 (+DoCheckProc dodge/parry)]
--           was: stub misnamed 'Earthmother's Gift (Rank 1)': aura 138 haste +4
--           now: E0 aura 4 DUMMY bp0 1 (rank), ProcTypeMask 0x28 taken-melee (dodge/parry are taken-melee events; hitmask filtered in CheckProc), 100% (6s ICD in script)
--   241182  spell_cg_battle_instincts  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Earthmother's Gift (Rank 2)': aura 138 haste +8
--           now: as 241181, bp0 2
--   241221  spell_cg_seismic_impact  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Rampage Mastery (Rank 1)': aura 29 stam +10
--           now: E0 aura 4 DUMMY bp0 1 (rank; script rolls rank*5% then casts Shockwave 46968), ProcTypeMask 0x14, 100%
--   241222  spell_cg_seismic_impact  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Rampage Mastery (Rank 2)'
--           now: as 241221, bp0 2
--   241223  spell_cg_seismic_impact  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Rampage Mastery (Rank 3)'
--           now: as 241221, bp0 3
--   241224  spell_cg_seismic_impact  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Rampage Mastery (Rank 4)'
--           now: as 241221, bp0 4
--   241225  spell_cg_seismic_impact  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Rampage Mastery (Rank 5)'
--           now: as 241221, bp0 5
--   241241  spell_cg_sanguine_fortitude  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Ironbark Hide (Rank 1)': aura 137 +2 misc 2
--           now: E0 aura 4 DUMMY bp0 1 (rank; script syncs the 241074 HP buff), passive, no proc wiring
--   241242  spell_cg_sanguine_fortitude  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Ironbark Hide (Rank 2)'
--           now: as 241241, bp0 2
--   241243  spell_cg_sanguine_fortitude  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Ironbark Hide (Rank 3)'
--           now: as 241241, bp0 3
--   241271  spell_cg_unending_fury  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Primal Strength (Rank 1)': aura 29 stam +12
--           now: E0 aura 4 DUMMY bp0 1 (per-Frenzy-stack DR %; script mirrors onto 241076), passive
--   241272  spell_cg_unending_fury  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Primal Strength (Rank 2)'
--           now: as 241271, bp0 2
--   241273  spell_cg_unending_fury  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Primal Strength (Rank 3)'
--           now: as 241271, bp0 3
--   241301  spell_cg_undying_rage  [OnEffectProc E0 AuraName=4 (+DoCheckProc <20% HP)]
--           was: stub misnamed 'Apex Predator (Rank 1)': aura 29 stam +12 (Apex Predator's real ids are 241321-323)
--           now: E0 aura 4 DUMMY bp0 1 (rank), ProcTypeMask 0x100000 TAKEN_DAMAGE, 100%
--   241302  spell_cg_undying_rage  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Apex Predator (Rank 2)'
--           now: as 241301, bp0 2
--   241303  spell_cg_undying_rage  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Apex Predator (Rank 3)'
--           now: as 241301, bp0 3

-- 241002 spell_cg_rending_claws + spell_cg_rending_claws_aura
UPDATE `spell_dbc` SET `Attributes` = 0, `Mechanic` = 15, `DurationIndex` = 29, `CumulativeAura` = 3, `RangeIndex` = 2, `DefenseType` = 2, `Effect_1` = 2, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 99, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `Effect_2` = 6, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 49, `EffectAura_2` = 3, `EffectAuraPeriod_2` = 3000, `ImplicitTargetA_2` = 6, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 1 WHERE `ID` = 241002;
-- 241003 spell_cg_bloodlust_frenzy
UPDATE `spell_dbc` SET `Attributes` = 64, `DurationIndex` = 21, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 42, `EffectMiscValue_1` = 0, `EffectTriggerSpell_1` = 241004, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 262160, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241003;
-- 241005 spell_cg_eviscerating_maul
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 2, `RecoveryTime` = 6000, `DefenseType` = 2, `Effect_1` = 121, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 1 WHERE `ID` = 241005;
-- 241006 spell_cg_blood_frenzy
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RecoveryTime` = 20000, `Effect_1` = 10, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 1 WHERE `ID` = 241006;
-- 241008 spell_cg_bloodbath
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Bloodbath', `Attributes` = 0, `DurationIndex` = 18, `RecoveryTime` = 30000, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 1 WHERE `ID` = 241008;
-- 241010 spell_cg_primal_rampage
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 27, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 500, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 1 WHERE `ID` = 241010;
-- 241122 spell_cg_scent_of_blood
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 262144, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241122;
-- 241132 spell_cg_deep_wounds
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241132;
-- 241133 spell_cg_deep_wounds
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241133;
-- 241181 spell_cg_battle_instincts
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Battle Instincts (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 40, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241181;
-- 241182 spell_cg_battle_instincts
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Battle Instincts (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 40, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241182;
-- 241221 spell_cg_seismic_impact
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Seismic Impact (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241221;
-- 241222 spell_cg_seismic_impact
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Seismic Impact (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241222;
-- 241223 spell_cg_seismic_impact
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Seismic Impact (Rank 3)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241223;
-- 241224 spell_cg_seismic_impact
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Seismic Impact (Rank 4)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241224;
-- 241225 spell_cg_seismic_impact
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Seismic Impact (Rank 5)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 4, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241225;
-- 241241 spell_cg_sanguine_fortitude
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Sanguine Fortitude (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 241241;
-- 241242 spell_cg_sanguine_fortitude
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Sanguine Fortitude (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 241242;
-- 241243 spell_cg_sanguine_fortitude
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Sanguine Fortitude (Rank 3)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 241243;
-- 241271 spell_cg_unending_fury
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Unending Fury (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 241271;
-- 241272 spell_cg_unending_fury
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Unending Fury (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 241272;
-- 241273 spell_cg_unending_fury
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Unending Fury (Rank 3)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 241273;
-- 241301 spell_cg_undying_rage
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Undying Rage (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241301;
-- 241302 spell_cg_undying_rage
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Undying Rage (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241302;
-- 241303 spell_cg_undying_rage
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Undying Rage (Rank 3)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100, `SchoolMask` = 1 WHERE `ID` = 241303;
