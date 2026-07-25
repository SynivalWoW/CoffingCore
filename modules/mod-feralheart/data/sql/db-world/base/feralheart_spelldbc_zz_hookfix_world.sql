-- CoffingQuest — mod-feralheart: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Feralheart (Druid, fh)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   221002  spell_fh_rake  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: Worldsoul stat stub: Attr 64, Dur 21, E0 aura 29 (stam +4)
--           now: active bleed builder: E0 effect 121 on enemy, melee range; script applies 221070/221071 + Bloodscent
--   221003  spell_fh_core  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 (stam +4), no proc mask
--           now: Bloodscent core passive: E0 aura 4 DUMMY self; ProcTypeMask 0x40014 = DONE_MELEE_AUTO_ATTACK|DONE_SPELL_MELEE_DMG_CLASS|DONE_PERIODIC exactly per the in-source 'Requires DBC ProcFlags' note, 100%
--   221005  spell_fh_pounce  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: Worldsoul stat stub: Attr 64, Dur 21, E0 aura 29
--           now: active leap opener: E0 effect 121 on enemy + E1 effect 96 CHARGE (script comment: 'DBC drives the leap (CHARGE)'), 20yd, 10s CD; script adds stun 221072
--   221006  spell_fh_ferocious_bite  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: Worldsoul stat stub: Attr 64, Dur 21, E0 aura 29
--           now: active finisher: E0 effect 121 on enemy, melee range; script scales GetHitDamage by consumed Bloodscent/empower
--   221009  spell_fh_apex_predator  [AfterEffectApply + AfterEffectRemove + OnEffectPeriodic E0 AuraName=226]
--           was: Worldsoul stat stub: Attr 64, Dur 21, E0 aura 29
--           now: Apex Predator capstone: E0 aura 226 PERIODIC_DUMMY self, 1s ticks / 6s ('a 6s pursuit' = 6 strikes), 2min CD (Apex Mastery -CD hooks it later)
--   221151  spell_fh_thick_hide  [DoEffectCalcAmount E0 AuraName=87]
--           was: Worldsoul stat stub R1: E0 aura 29 bp 3 misc 2
--           now: R1: E0 aura 87 MOD_DAMAGE_PERCENT_TAKEN -3, misc 127 all schools
--   221152  spell_fh_thick_hide  [DoEffectCalcAmount E0 AuraName=87]
--           was: Worldsoul stat stub R2: E0 aura 29 bp 7 misc 2
--           now: R2: aura 87 -6, misc 127
--   221153  spell_fh_thick_hide  [DoEffectCalcAmount E0 AuraName=87]
--           was: Worldsoul stat stub R3: E0 aura 29 bp 11 misc 2
--           now: R3: aura 87 -9, misc 127
--   221171  spell_fh_predatory_swiftness  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R1: E0 aura 29 bp 3 misc 2
--           now: R1: E0 aura 4 DUMMY self, amount 1 (10% of bleed tick healed), ProcTypeMask 0x40000 DONE_PERIODIC, 100%
--   221172  spell_fh_predatory_swiftness  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R2: E0 aura 29 bp 7 misc 2
--           now: R2: amount 2 (20%), same proc shape
--   221173  spell_fh_predatory_swiftness  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R3: E0 aura 29 bp 11 misc 2
--           now: R3: amount 3 (30%), same proc shape
--   221191  spell_fh_thrash  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R1: E0 aura 29 bp 3 misc 2
--           now: R1: E0 aura 4 DUMMY self, amount 1 (33% chance), ProcTypeMask 0x14 done-melee, 100%
--   221192  spell_fh_thrash  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R2: E0 aura 29 bp 7 misc 2
--           now: R2: amount 2 (66%), same shape
--   221193  spell_fh_thrash  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R3: E0 aura 29 bp 11 misc 2
--           now: R3: amount 3 (99%), same shape
--   221194  spell_fh_thrash  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R4: E0 aura 29 bp 15 misc 2
--           now: R4: amount 4 (script x33 clamps to 100%), same shape
--   221195  spell_fh_thrash  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R5: E0 aura 29 bp 19 misc 2
--           now: R5: amount 5 (clamps to 100%), same shape
--   221201  spell_fh_bloodfrenzy  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R1: E0 aura 29 bp 3 misc 2
--           now: R1: E0 aura 4 DUMMY self, amount 1 (4 energy/crit), ProcTypeMask 0x1014, 100%
--   221202  spell_fh_bloodfrenzy  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R2: E0 aura 29 bp 7 misc 2
--           now: R2: amount 2 (8 energy), same shape
--   221203  spell_fh_bloodfrenzy  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R3: E0 aura 29 bp 11 misc 2
--           now: R3: amount 3 (12 energy), same shape
--   221211  spell_fh_primal_instinct  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R1: E0 aura 29 bp 3 misc 2
--           now: R1: E0 aura 4 DUMMY self, amount 1 (+3% crit via 221080), ProcTypeMask 0x1014, 100%
--   221212  spell_fh_primal_instinct  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R2: E0 aura 29 bp 7 misc 2
--           now: R2: amount 2 (+6% crit), same shape
--   221213  spell_fh_primal_instinct  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub R3: E0 aura 29 bp 11 misc 2
--           now: R3: amount 3 (+9% crit), same shape

-- 221002 spell_fh_rake
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `ProcChance` = 101, `RangeIndex` = 2, `Effect_1` = 121, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6 WHERE `ID` = 221002;
-- 221003 spell_fh_core
UPDATE `spell_dbc` SET `ProcTypeMask` = 262164, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221003;
-- 221005 spell_fh_pounce
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `ProcChance` = 101, `RangeIndex` = 3, `RecoveryTime` = 10000, `Effect_1` = 121, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `Effect_2` = 96, `EffectDieSides_2` = 1, `ImplicitTargetA_2` = 6 WHERE `ID` = 221005;
-- 221006 spell_fh_ferocious_bite
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `ProcChance` = 101, `RangeIndex` = 2, `Effect_1` = 121, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6 WHERE `ID` = 221006;
-- 221009 spell_fh_apex_predator
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 32, `RecoveryTime` = 120000, `ProcChance` = 101, `Effect_1` = 6, `EffectAura_1` = 226, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `ImplicitTargetA_1` = 1 WHERE `ID` = 221009;
-- 221151 spell_fh_thick_hide
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectBasePoints_1` = -4, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 221151;
-- 221152 spell_fh_thick_hide
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectBasePoints_1` = -7, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 221152;
-- 221153 spell_fh_thick_hide
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectBasePoints_1` = -10, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 221153;
-- 221171 spell_fh_predatory_swiftness
UPDATE `spell_dbc` SET `ProcTypeMask` = 262144, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221171;
-- 221172 spell_fh_predatory_swiftness
UPDATE `spell_dbc` SET `ProcTypeMask` = 262144, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221172;
-- 221173 spell_fh_predatory_swiftness
UPDATE `spell_dbc` SET `ProcTypeMask` = 262144, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 2, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221173;
-- 221191 spell_fh_thrash
UPDATE `spell_dbc` SET `ProcTypeMask` = 20, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221191;
-- 221192 spell_fh_thrash
UPDATE `spell_dbc` SET `ProcTypeMask` = 20, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221192;
-- 221193 spell_fh_thrash
UPDATE `spell_dbc` SET `ProcTypeMask` = 20, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 2, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221193;
-- 221194 spell_fh_thrash
UPDATE `spell_dbc` SET `ProcTypeMask` = 20, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 3, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221194;
-- 221195 spell_fh_thrash
UPDATE `spell_dbc` SET `ProcTypeMask` = 20, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 4, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221195;
-- 221201 spell_fh_bloodfrenzy
UPDATE `spell_dbc` SET `ProcTypeMask` = 4116, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221201;
-- 221202 spell_fh_bloodfrenzy
UPDATE `spell_dbc` SET `ProcTypeMask` = 4116, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221202;
-- 221203 spell_fh_bloodfrenzy
UPDATE `spell_dbc` SET `ProcTypeMask` = 4116, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 2, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221203;
-- 221211 spell_fh_primal_instinct
UPDATE `spell_dbc` SET `ProcTypeMask` = 4116, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221211;
-- 221212 spell_fh_primal_instinct
UPDATE `spell_dbc` SET `ProcTypeMask` = 4116, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221212;
-- 221213 spell_fh_primal_instinct
UPDATE `spell_dbc` SET `ProcTypeMask` = 4116, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 2, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 221213;
