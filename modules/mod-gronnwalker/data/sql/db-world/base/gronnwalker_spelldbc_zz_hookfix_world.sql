-- CoffingQuest — mod-gronnwalker: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Gronnwalker (Warrior, gw)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   203002  spell_gw_gronn_charge  [OnEffectHitTarget E0 Name=3 (SPELL_EFFECT_DUMMY)]
--           was: old stub 'Shield Discipline': passive-ish proc row (Attr 64, ProcTypeMask 72/100, DurIdx 21, E0 aura 4)
--           now: active leap-charge: E0 DUMMY on enemy (script slam binds here), E1 CHARGE(96), E2 aura 33 MOD_DECREASE_SPEED -50% 5s (header: 'DBC drives the CHARGE (leap) + a 50% snare'), 30yd, 15s CD conservative
--   203003  spell_gw_mountainous_wrath  [OnEffectProc E0 AuraName=4 (SPELL_AURA_DUMMY)]
--           was: old stub 'Shield Wall': timed buff (DurIdx 29) E0 aura 87 -30% taken
--           now: core passive proc driver: E0 aura 4 DUMMY self; ProcTypeMask 0x100004 (DONE_MELEE_AUTO_ATTACK|TAKEN_DAMAGE per the in-source DBC note), 100%
--   203005  spell_gw_seismic_smash  [OnEffectHitTarget E0 Name=121 (NORMALIZED_WEAPON_DMG)]
--           was: old stub 'Vengeful Resolve': passive proc row (Attr 64, ProcTypeMask 72/100, E0 aura 4)
--           now: active melee slam: E0 effect 121 normalized weapon dmg on enemy + E1 aura 12 MOD_STUN AoE at the target (53/16, 8yd) 3s (header: 'DBC handles the AoE stun (EFFECT_1 area)'), melee range, 10s CD conservative
--   203007  spell_gw_boulder_toss  [OnEffectHitTarget E0 Name=2 (SCHOOL_DAMAGE)]
--           was: old stub 'Riposte': passive proc row (Attr 64, ProcTypeMask 72/100, E0 aura 4 bp 24)
--           now: active ranged boulder: E0 effect 2 SCHOOL_DAMAGE on enemy, base 250 conservative (script reads GetHitDamage for the 5-Wrath double + Colossal splash), 30yd, 8s CD conservative
--   203009  spell_gw_gronns_fury  [OnEffectApply + OnEffectPeriodic E0 AuraName=226 (PERIODIC_DUMMY)]
--           was: old stub 'Battle Standard': E0 aura 4 bp 39, infinite duration
--           now: capstone channel-buff: E0 aura 226 PERIODIC_DUMMY self, 500ms ticks (core comment 'PERIODIC_DUMMY, 500ms ticks') / 6s (=12 smashes, duration unspecified — conservative), 2min CD conservative
--   203131  spell_gw_crushing_blows  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Shield Mastery (Rank 1)': E0 aura 50 bp 1, no proc mask
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x4 done-melee-auto (per in-source DBC note), 100% (script rolls 33%)
--   203132  spell_gw_crushing_blows  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Shield Mastery (Rank 2)': E0 aura 50 bp 3, no proc mask
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x4, 100% (script rolls 66%)
--   203133  spell_gw_crushing_blows  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Shield Mastery (Rank 3)': E0 aura 50 bp 5, no proc mask
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x4, 100% (script rolls 100%)
--   203171  spell_gw_unbreakable  [DoEffectCalcAmount E0 AuraName=87 (MOD_DAMAGE_PERCENT_TAKEN)]
--           was: old stub 'Bulwark (Rank 1)': E0 aura 29 MOD_STAT stam +50
--           now: passive: E0 aura 87 misc 127 (all schools) -3% taken; script zeroes it out of form
--   203172  spell_gw_unbreakable  [DoEffectCalcAmount E0 AuraName=87]
--           was: old stub 'Bulwark (Rank 2)': E0 aura 29 MOD_STAT stam +100
--           now: passive: E0 aura 87 misc 127 -6% taken (form-gated by script)
--   203173  spell_gw_unbreakable  [DoEffectCalcAmount E0 AuraName=87]
--           was: old stub 'Bulwark (Rank 3)': E0 aura 29 MOD_STAT stam +150
--           now: passive: E0 aura 87 misc 127 -9% taken (form-gated by script)
--   203181  spell_gw_gronns_reflexes  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Vigilance (Rank 1)': E0 aura 47 bp 2, no proc mask
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x28 taken-melee, 100% (script gates dodge/block + 6s ICD)
--   203182  spell_gw_gronns_reflexes  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Vigilance (Rank 2)': E0 aura 47 bp 5, no proc mask
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x28 taken-melee, 100%
--   203191  spell_gw_earthshaker  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Iron Will (Rank 1)': E0 aura 22 bp 50 misc 1, no proc mask
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x14 done-melee, 100% (script rolls 5%)
--   203192  spell_gw_earthshaker  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Iron Will (Rank 2)': E0 aura 22 bp 100 misc 1
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x14, 100% (script rolls 10%)
--   203193  spell_gw_earthshaker  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Iron Will (Rank 3)': E0 aura 22 bp 150 misc 1
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x14, 100% (script rolls 15%)
--   203194  spell_gw_earthshaker  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Iron Will (Rank 4)': E0 aura 22 bp 200 misc 1
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x14, 100% (script rolls 20%)
--   203195  spell_gw_earthshaker  [OnEffectProc E0 AuraName=4]
--           was: old stub 'Iron Will (Rank 5)': E0 aura 22 bp 250 misc 1
--           now: passive proc driver: E0 aura 4 DUMMY, ProcTypeMask 0x14, 100% (script rolls 25%)

-- 203002 spell_gw_gronn_charge
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Gronn Charge', `Attributes` = 0, `ProcTypeMask` = 0, `ProcChance` = 101, `DurationIndex` = 28, `RecoveryTime` = 15000, `RangeIndex` = 4, `Effect_1` = 3, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `ImplicitTargetA_1` = 6, `Effect_2` = 96, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 6, `Effect_3` = 6, `EffectAura_3` = 33, `EffectDieSides_3` = 1, `EffectBasePoints_3` = -51, `ImplicitTargetA_3` = 6, `SchoolMask` = 1 WHERE `ID` = 203002;
-- 203003 spell_gw_mountainous_wrath
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Mountainous Wrath', `Attributes` = 64, `DurationIndex` = 21, `ProcTypeMask` = 1048580, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 203003;
-- 203005 spell_gw_seismic_smash
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Seismic Smash', `Attributes` = 0, `ProcTypeMask` = 0, `ProcChance` = 101, `DurationIndex` = 27, `RecoveryTime` = 10000, `RangeIndex` = 2, `Effect_1` = 121, `EffectAura_1` = 0, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `ImplicitTargetA_1` = 6, `Effect_2` = 6, `EffectAura_2` = 12, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 53, `ImplicitTargetB_2` = 16, `EffectRadiusIndex_2` = 14, `SchoolMask` = 1 WHERE `ID` = 203005;
-- 203007 spell_gw_boulder_toss
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Boulder Toss', `Attributes` = 0, `ProcTypeMask` = 0, `ProcChance` = 101, `DurationIndex` = 0, `RecoveryTime` = 8000, `RangeIndex` = 4, `Effect_1` = 2, `EffectAura_1` = 0, `EffectBasePoints_1` = 249, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `ImplicitTargetA_1` = 6, `SchoolMask` = 1 WHERE `ID` = 203007;
-- 203009 spell_gw_gronns_fury
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Gronn''s Fury', `DurationIndex` = 32, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 500, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `ImplicitTargetA_1` = 1, `SchoolMask` = 1 WHERE `ID` = 203009;
-- 203131 spell_gw_crushing_blows
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Crushing Blows (Rank 1)', `ProcTypeMask` = 4, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203131;
-- 203132 spell_gw_crushing_blows
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Crushing Blows (Rank 2)', `ProcTypeMask` = 4, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203132;
-- 203133 spell_gw_crushing_blows
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Crushing Blows (Rank 3)', `ProcTypeMask` = 4, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203133;
-- 203171 spell_gw_unbreakable
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Unbreakable (Rank 1)', `EffectAura_1` = 87, `EffectMiscValue_1` = 127, `EffectBasePoints_1` = -4, `EffectDieSides_1` = 1 WHERE `ID` = 203171;
-- 203172 spell_gw_unbreakable
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Unbreakable (Rank 2)', `EffectAura_1` = 87, `EffectMiscValue_1` = 127, `EffectBasePoints_1` = -7, `EffectDieSides_1` = 1 WHERE `ID` = 203172;
-- 203173 spell_gw_unbreakable
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Unbreakable (Rank 3)', `EffectAura_1` = 87, `EffectMiscValue_1` = 127, `EffectBasePoints_1` = -10, `EffectDieSides_1` = 1 WHERE `ID` = 203173;
-- 203181 spell_gw_gronns_reflexes
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Gronn''s Reflexes (Rank 1)', `ProcTypeMask` = 40, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203181;
-- 203182 spell_gw_gronns_reflexes
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Gronn''s Reflexes (Rank 2)', `ProcTypeMask` = 40, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203182;
-- 203191 spell_gw_earthshaker
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Earthshaker (Rank 1)', `ProcTypeMask` = 20, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203191;
-- 203192 spell_gw_earthshaker
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Earthshaker (Rank 2)', `ProcTypeMask` = 20, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203192;
-- 203193 spell_gw_earthshaker
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Earthshaker (Rank 3)', `ProcTypeMask` = 20, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203193;
-- 203194 spell_gw_earthshaker
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Earthshaker (Rank 4)', `ProcTypeMask` = 20, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203194;
-- 203195 spell_gw_earthshaker
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Earthshaker (Rank 5)', `ProcTypeMask` = 20, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 203195;
