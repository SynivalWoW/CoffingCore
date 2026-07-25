-- CoffingQuest — mod-ursoc: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Ursoc's Fury (Druid, ur)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   222002  spell_ur_savage_maul  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE melee strike: E0 effect 121 normalized weapon dmg +150 flat on enemy, melee range, 6s CD (in-source note asks 220% weapon; effect 121 bp is a flat add, so conservative flat bonus + the script's empower x2 carries the burst)
--   222003  spell_ur_core  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver: E0 aura 4 DUMMY self; ProcTypeMask 0x14 done melee auto+ability (per the in-source DBC note 'DONE_MELEE_AUTO_ATTACK | DONE_SPELL_MELEE_DMG_CLASS'), 100%
--   222005  spell_ur_thunderclap  [OnCast + OnEffectHitTarget E0 Name=2 (SCHOOL_DAMAGE)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE frontal AoE: E0 effect 2 physical, cone-enemy (24) 8yd, base 200; E1 aura 138 MOD_MELEE_HASTE -10% attack-speed slow 5s (the in-source note: 'plus an attack-speed slow (DBC aura on EFFECT_1)'), 8s CD
--   222006  spell_ur_guardians_wrath  [OnEffectApply + OnEffectPeriodic E0 AuraName=226 (PERIODIC_DUMMY)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE self aura: E0 aura 226 PERIODIC_DUMMY, 1s ticks / 5s (in-source note says '4s channel, 1s amplitude'; 4s has no verified DurationIndex, 28=5s is the closest; script does dmg+heal per tick itself), 15s CD
--   222007  spell_ur_pulverize  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE melee finisher: E0 effect 121 normalized weapon dmg +100 flat on enemy, melee range, 8s CD (in-source 180% weapon note -> conservative flat, script adds +20%/bleed)
--   222009  spell_ur_rage_of_ursoc  [OnEffectApply + AfterEffectRemove + OnEffectPeriodic E0 AuraName=226]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: CAPSTONE 10s self aura: E0 aura 226 PERIODIC_DUMMY, 1s ticks / 10s; bp0=50 (script reads aurEff->GetAmount() as the per-tick AP coefficient x100, default 50); 2min CD (conservative; Mastery: Primal Fury -10%/rank CD mods it)
--   222140  spell_ur_iron_fur  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 4 DUMMY, amount=1 (chance=1*15%); ProcTypeMask 0x100000 TAKEN_DAMAGE, 100%
--   222141  spell_ur_iron_fur  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: amount=2 (chance 30%); ProcTypeMask 0x100000, 100%
--   222142  spell_ur_iron_fur  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: amount=3 (chance 45%); ProcTypeMask 0x100000, 100%
--   222160  spell_ur_reactive_strikes  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 4 DUMMY, amount=1 (20% weapon retaliate); ProcTypeMask 0x28 taken-melee, 100%
--   222161  spell_ur_reactive_strikes  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: amount=2 (35% weapon); ProcTypeMask 0x28, 100%
--   222162  spell_ur_reactive_strikes  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: amount=3 (50% weapon); ProcTypeMask 0x28, 100%
--   222210  spell_ur_gore  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 4 DUMMY, amount=1 (Gore rank); ProcTypeMask 0x4 done-melee-auto, 100% (script rolls its own 15%)
--   222211  spell_ur_gore  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: amount=2; ProcTypeMask 0x4, 100%
--   222212  spell_ur_gore  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: amount=3; ProcTypeMask 0x4, 100%
--   222213  spell_ur_gore  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +16
--           now: passive proc driver R4: amount=4; ProcTypeMask 0x4, 100%
--   222240  spell_ur_endurance  [DoEffectCalcAmount E0 AuraName=87]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive R1: E0 aura 87 MOD_DAMAGE_PERCENT_TAKEN misc 127 self, -2% (form-gated by the script)
--   222241  spell_ur_endurance  [DoEffectCalcAmount E0 AuraName=87]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive R2: aura 87 misc 127, -4%
--   222242  spell_ur_endurance  [DoEffectCalcAmount E0 AuraName=87]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive R3: aura 87 misc 127, -6%
--   222243  spell_ur_endurance  [DoEffectCalcAmount E0 AuraName=87]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +16
--           now: passive R4: aura 87 misc 127, -8%
--   222244  spell_ur_endurance  [DoEffectCalcAmount E0 AuraName=87]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +20
--           now: passive R5: aura 87 misc 127, -10%

-- 222002 spell_ur_savage_maul
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 2, `RecoveryTime` = 6000, `Effect_1` = 121, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 149, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `SchoolMask` = 1 WHERE `ID` = 222002;
-- 222003 spell_ur_core
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 222003;
-- 222005 spell_ur_thunderclap
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 28, `RecoveryTime` = 8000, `Effect_1` = 2, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 199, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 24, `EffectRadiusIndex_1` = 14, `Effect_2` = 6, `EffectDieSides_2` = 1, `EffectBasePoints_2` = -11, `EffectAura_2` = 138, `ImplicitTargetA_2` = 24, `EffectRadiusIndex_2` = 14, `SchoolMask` = 1 WHERE `ID` = 222005;
-- 222006 spell_ur_guardians_wrath
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 28, `RecoveryTime` = 15000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 1000, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 222006;
-- 222007 spell_ur_pulverize
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 2, `RecoveryTime` = 8000, `Effect_1` = 121, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 99, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `SchoolMask` = 1 WHERE `ID` = 222007;
-- 222009 spell_ur_rage_of_ursoc
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 1, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 1000, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 49, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 222009;
-- 222140 spell_ur_iron_fur
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 222140;
-- 222141 spell_ur_iron_fur
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 222141;
-- 222142 spell_ur_iron_fur
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 222142;
-- 222160 spell_ur_reactive_strikes
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 40, `ProcChance` = 100 WHERE `ID` = 222160;
-- 222161 spell_ur_reactive_strikes
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 40, `ProcChance` = 100 WHERE `ID` = 222161;
-- 222162 spell_ur_reactive_strikes
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 40, `ProcChance` = 100 WHERE `ID` = 222162;
-- 222210 spell_ur_gore
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 4, `ProcChance` = 100 WHERE `ID` = 222210;
-- 222211 spell_ur_gore
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 4, `ProcChance` = 100 WHERE `ID` = 222211;
-- 222212 spell_ur_gore
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 4, `ProcChance` = 100 WHERE `ID` = 222212;
-- 222213 spell_ur_gore
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 4, `ProcChance` = 100 WHERE `ID` = 222213;
-- 222240 spell_ur_endurance
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -3, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 222240;
-- 222241 spell_ur_endurance
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -5, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 222241;
-- 222242 spell_ur_endurance
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -7, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 222242;
-- 222243 spell_ur_endurance
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -9, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 222243;
-- 222244 spell_ur_endurance
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -11, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 222244;
