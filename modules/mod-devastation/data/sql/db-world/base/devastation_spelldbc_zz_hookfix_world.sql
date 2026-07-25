-- CoffingQuest — mod-devastation: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Devastation (Warrior, dv)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   220002  spell_dv_molten_slam  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: v1 passive proc stub 'Sundering Blow': Attr 64, Dur 21, PTM 20/100, E0 aura 4 bp 29
--           now: active melee smash: E0 effect 121 on enemy, melee range, 6s CD; script adds Cinders DoT + detonation
--   220003  spell_dv_core  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 12s +15% phys buff 'Reckless Assault': Attr 0, Dur 29, E0 aura 79 bp 14 misc 1, no proc mask
--           now: core passive proc driver: E0 aura 4 DUMMY self; ProcTypeMask 0x4 DONE_MELEE_AUTO_ATTACK (per the in-source 'Requires DBC ProcFlags' note), 100%
--   220005  spell_dv_earth_render  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: v1 passive stub 'Battle Trance': Attr 64, Dur 21, E0 aura 4
--           now: active frontal cleave: E0 effect 121 on enemy + EffectChainTargets 3 (Cleave-845 pattern keeps the explicit target primary so the detonation gate GetHitUnit==GetExplTargetUnit works), melee range, 8s CD
--   220006  spell_dv_molten_breath  [OnEffectHitTarget E0 Name=2 (SCHOOL_DAMAGE)]
--           was: v1 passive proc stub 'Bloodthirst': Attr 64, Dur 21, PTM 20/100, E0 aura 4
--           now: active fire breath cone: E0 effect 2 Fire, cone-enemy 24, 10yd radius, base 250 (conservative), 10s CD (pattern = authored 205005 Wing Buffet cone)
--   220007  spell_dv_cataclysm_leap  [OnEffectHit EFFECT_1 Name=3 (DUMMY)]
--           was: v1 proc stub 'Reckoning': Attr 64, Dur 21, PTM 20/15%, E0 aura 4 bp 19
--           now: active leap: E0 effect 42 JUMP_DEST at dest location (script comment: 'DBC drives the JUMP'), E1 effect 3 DUMMY (script erupts + Lava Pool at GetExplTargetDest), Targets 0x40 dest-location, 30yd, 30s CD
--   220009  spell_dv_capstone  [AfterEffectApply + AfterEffectRemove + OnEffectPeriodic E0 AuraName=226]
--           was: v1 'Avatar of War': Dur 8, E0 aura 79 bp 19 misc 1 + E1 aura 87 bp -11 misc 127
--           now: Deathwing's Fury capstone: E0 aura 226 PERIODIC_DUMMY self, 1.5s ticks / 15s (10 smashes), 2min CD (Molten Mastery -CD hooks it later); E1 zeroed — the -30% DR now lives on 220078 cast by the script
--   220131  spell_dv_cinderflesh  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Warpath R1': E0 aura 79 bp 0 misc 1, no proc mask
--           now: R1: E0 aura 4 DUMMY self, amount 1 (=1% maxHP Fire reflect), ProcTypeMask 0x28 taken-melee, 100%
--   220132  spell_dv_cinderflesh  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Warpath R2': E0 aura 79 bp 1 misc 1
--           now: R2: amount 2 (=2% maxHP reflect), same proc shape
--   220133  spell_dv_cinderflesh  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Warpath R3': E0 aura 79 bp 2 misc 1
--           now: R3: amount 3 (=3% maxHP reflect), same proc shape
--   220161  spell_dv_magma_plating  [DoEffectCalcAmount E0 AuraName=87]
--           was: v1 'Cruelty R1': E0 aura 79 bp 0 misc 1
--           now: R1: E0 aura 87 MOD_DAMAGE_PERCENT_TAKEN -2 (misc 127 all schools), stored negative per script comment
--   220162  spell_dv_magma_plating  [DoEffectCalcAmount E0 AuraName=87]
--           was: v1 'Cruelty R2': E0 aura 79 bp 1 misc 1
--           now: R2: aura 87 -4, misc 127
--   220163  spell_dv_magma_plating  [DoEffectCalcAmount E0 AuraName=87]
--           was: v1 'Cruelty R3': E0 aura 79 bp 2 misc 1
--           now: R3: aura 87 -6, misc 127
--   220181  spell_dv_sundering_crack  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Thick Hide R1': E0 aura 137 bp 2 misc 2
--           now: R1: E0 aura 4 DUMMY self, amount 1 (script x4 = -4% armor via 220074), ProcTypeMask 0x4 done-melee-auto, 100%
--   220182  spell_dv_sundering_crack  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Thick Hide R2': E0 aura 137 bp 5 misc 2
--           now: R2: amount 2 (x4 = -8% armor), same proc shape
--   220191  spell_dv_crippling_cinders  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Battle Fury R1': E0 aura 29 bp 9 misc 0
--           now: R1: E0 aura 4 DUMMY self, amount 1 (10% slow chance), ProcTypeMask 0x51000 done harmful none/magic spell + periodic, 100%
--   220192  spell_dv_crippling_cinders  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Battle Fury R2': E0 aura 29 bp 19 misc 0
--           now: R2: amount 2 (20% chance), same proc shape
--   220193  spell_dv_crippling_cinders  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: v1 'Battle Fury R3': E0 aura 29 bp 29 misc 0
--           now: R3: amount 3 (30% chance), same proc shape
--   220211  spell_dv_tectonic_surge  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: v1 'Titan's Grip R1': E0 aura 29 bp 14 misc 0
--           now: R1: E0 aura 42 PROC_TRIGGER_SPELL -> 220075, amount 1 (33% on crit), ProcTypeMask 0x11014, 100%
--   220212  spell_dv_tectonic_surge  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: v1 'Titan's Grip R2': E0 aura 29 bp 29 misc 0
--           now: R2: amount 2 (66% on crit), same shape
--   220213  spell_dv_tectonic_surge  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: v1 'Titan's Grip R3': E0 aura 29 bp 44 misc 0
--           now: R3: amount 3 (99%~always on crit), same shape

-- 220002 spell_dv_molten_slam
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `ProcTypeMask` = 0, `ProcChance` = 101, `RangeIndex` = 2, `RecoveryTime` = 6000, `Effect_1` = 121, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6 WHERE `ID` = 220002;
-- 220003 spell_dv_core
UPDATE `spell_dbc` SET `Attributes` = 64, `DurationIndex` = 21, `ProcTypeMask` = 4, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220003;
-- 220005 spell_dv_earth_render
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `ProcChance` = 101, `RangeIndex` = 2, `RecoveryTime` = 8000, `Effect_1` = 121, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `EffectChainTargets_1` = 3 WHERE `ID` = 220005;
-- 220006 spell_dv_molten_breath
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `ProcTypeMask` = 0, `ProcChance` = 101, `RecoveryTime` = 10000, `Effect_1` = 2, `EffectAura_1` = 0, `EffectBasePoints_1` = 249, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 24, `EffectRadiusIndex_1` = 13, `SchoolMask` = 4 WHERE `ID` = 220006;
-- 220007 spell_dv_cataclysm_leap
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `ProcTypeMask` = 0, `ProcChance` = 101, `RangeIndex` = 4, `RecoveryTime` = 30000, `Targets` = 64, `Effect_1` = 42, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 87, `Effect_2` = 3, `EffectDieSides_2` = 1, `ImplicitTargetA_2` = 87, `SchoolMask` = 4 WHERE `ID` = 220007;
-- 220009 spell_dv_capstone
UPDATE `spell_dbc` SET `DurationIndex` = 8, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1500, `ImplicitTargetA_1` = 1, `Effect_2` = 0, `EffectAura_2` = 0, `EffectBasePoints_2` = 0, `EffectMiscValue_2` = 0, `ImplicitTargetA_2` = 0, `SchoolMask` = 4 WHERE `ID` = 220009;
-- 220131 spell_dv_cinderflesh
UPDATE `spell_dbc` SET `ProcTypeMask` = 40, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220131;
-- 220132 spell_dv_cinderflesh
UPDATE `spell_dbc` SET `ProcTypeMask` = 40, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220132;
-- 220133 spell_dv_cinderflesh
UPDATE `spell_dbc` SET `ProcTypeMask` = 40, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 2, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220133;
-- 220161 spell_dv_magma_plating
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectBasePoints_1` = -3, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 220161;
-- 220162 spell_dv_magma_plating
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectBasePoints_1` = -5, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 220162;
-- 220163 spell_dv_magma_plating
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectBasePoints_1` = -7, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 220163;
-- 220181 spell_dv_sundering_crack
UPDATE `spell_dbc` SET `ProcTypeMask` = 4, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220181;
-- 220182 spell_dv_sundering_crack
UPDATE `spell_dbc` SET `ProcTypeMask` = 4, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220182;
-- 220191 spell_dv_crippling_cinders
UPDATE `spell_dbc` SET `ProcTypeMask` = 331776, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220191;
-- 220192 spell_dv_crippling_cinders
UPDATE `spell_dbc` SET `ProcTypeMask` = 331776, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220192;
-- 220193 spell_dv_crippling_cinders
UPDATE `spell_dbc` SET `ProcTypeMask` = 331776, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 2, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220193;
-- 220211 spell_dv_tectonic_surge
UPDATE `spell_dbc` SET `ProcTypeMask` = 69652, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 220075, `EffectBasePoints_1` = 0, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220211;
-- 220212 spell_dv_tectonic_surge
UPDATE `spell_dbc` SET `ProcTypeMask` = 69652, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 220075, `EffectBasePoints_1` = 1, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220212;
-- 220213 spell_dv_tectonic_surge
UPDATE `spell_dbc` SET `ProcTypeMask` = 69652, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 220075, `EffectBasePoints_1` = 2, `EffectDieSides_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 220213;
