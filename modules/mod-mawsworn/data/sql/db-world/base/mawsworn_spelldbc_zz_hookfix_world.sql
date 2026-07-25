-- CoffingQuest — mod-mawsworn: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Mawsworn (Death Knight, mw)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   225003  spell_mw_dominion  [OnEffectProc E0 AuraName 4]
--           was: v1 active 'Chained Smite': no attrs, 60s CD, 12s dur, E0 aura 79 (+20 shadow done)
--           now: passive proc driver: E0 aura 4 DUMMY self, ProcTypeMask 0x11014 (done melee auto+ability + done harmful spell = melee hits + rune-power spends), 100%
--   225009  spell_mw_maw_of_damnation  [AfterEffectApply+AfterEffectRemove+OnEffectPeriodic E0 AuraName 226]
--           was: v1 stub 'Maw of Domination': 15s dur, E0 aura 79 +15 / E1 aura 87 -11 / E2 aura 29 +30
--           now: E0 aura 226 PERIODIC_DUMMY self, 1s tick / 5s (28; '4s channel' comment, no verified 4s index), residual E1/E2 zeroed; ticks cast 225060 at the victim
--   225111  spell_mw_grave_strength  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+2% shadow done)
--           now: passive proc driver: E0 aura 4, bp0 1 (=1% heal knob read by GetAmount), ProcTypeMask 0x14 done-melee, 100%
--   225112  spell_mw_grave_strength  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+4% shadow done)
--           now: passive proc driver: E0 aura 4, bp0 2 (=2% heal), ProcTypeMask 0x14, 100%
--   225113  spell_mw_grave_strength  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+6% shadow done)
--           now: passive proc driver: E0 aura 4, bp0 3 (=3% heal), ProcTypeMask 0x14, 100%
--   225131  spell_mw_shadowed_resolve  [DoEffectCalcAmount E0 AuraName 87]
--           was: passive stat stub: E0 aura 137 (+2% stam)
--           now: E0 aura 87 MOD_DAMAGE_PERCENT_TAKEN self, misc 127 all schools, bp0 -2 (form-gated by script)
--   225132  spell_mw_shadowed_resolve  [DoEffectCalcAmount E0 AuraName 87]
--           was: passive stat stub: E0 aura 137 (+4% stam)
--           now: E0 aura 87 misc 127, bp0 -4
--   225133  spell_mw_shadowed_resolve  [DoEffectCalcAmount E0 AuraName 87]
--           was: passive stat stub: E0 aura 137 (+6% stam)
--           now: E0 aura 87 misc 127, bp0 -6
--   225151  spell_mw_tormentor  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+15 stat)
--           now: passive proc driver: E0 aura 4, bp0 1 (rank knob; script casts 225076 at rank*5 crit%), ProcTypeMask 0x14, 100%
--   225152  spell_mw_tormentor  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+30 stat)
--           now: passive proc driver: E0 aura 4, bp0 2, ProcTypeMask 0x14, 100%
--   225161  spell_mw_anguish  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+2% shadow done)
--           now: passive proc driver: E0 aura 4, bp0 4 (=4% AP knob), ProcTypeMask 0x14 done-melee, 100% (15% roll in script)
--   225162  spell_mw_anguish  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+4% shadow done)
--           now: passive proc driver: E0 aura 4, bp0 8, ProcTypeMask 0x14, 100%
--   225163  spell_mw_anguish  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+6% shadow done)
--           now: passive proc driver: E0 aura 4, bp0 12, ProcTypeMask 0x14, 100%
--   225201  spell_mw_mawforged_plate  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 137 (+2% stam)
--           now: passive proc driver: E0 aura 4, bp0 1 (rank; 10% shield chance), ProcTypeMask 0x100000 TAKEN_DAMAGE, 100%
--   225202  spell_mw_mawforged_plate  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 137 (+4% stam)
--           now: passive proc driver: E0 aura 4, bp0 2 (20% chance), ProcTypeMask 0x100000, 100%
--   225203  spell_mw_mawforged_plate  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 137 (+6% stam)
--           now: passive proc driver: E0 aura 4, bp0 3 (30% chance), ProcTypeMask 0x100000, 100%
--   225211  spell_mw_dreadlord_might  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+10 stat)
--           now: passive proc driver: E0 aura 4, bp0 1, ProcTypeMask 0x11014 (Dominion stack-building events), 100% (20% roll in script)
--   225212  spell_mw_dreadlord_might  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+20 stat)
--           now: passive proc driver: E0 aura 4, bp0 2, ProcTypeMask 0x11014, 100%
--   225213  spell_mw_dreadlord_might  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+30 stat)
--           now: passive proc driver: E0 aura 4, bp0 3, ProcTypeMask 0x11014, 100%
--   225221  spell_mw_shadow_glut  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+1% shadow done, bp0 0)
--           now: passive proc driver: E0 aura 4, bp0 1, ProcTypeMask 0x11014, 100% (old bp progression preserved)
--   225222  spell_mw_shadow_glut  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+2% shadow done, bp0 1)
--           now: passive proc driver: E0 aura 4, bp0 2, ProcTypeMask 0x11014, 100%
--   225223  spell_mw_shadow_glut  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+3% shadow done, bp0 2)
--           now: passive proc driver: E0 aura 4, bp0 3, ProcTypeMask 0x11014, 100%
--   225231  spell_mw_soul_reaper  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+10 stat)
--           now: passive proc driver: E0 aura 4, bp0 1, ProcTypeMask 0x14 done-melee, 100% (30% roll + hp gate in script)
--   225232  spell_mw_soul_reaper  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+20 stat)
--           now: passive proc driver: E0 aura 4, bp0 2, ProcTypeMask 0x14, 100%
--   225233  spell_mw_soul_reaper  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 (+30 stat)
--           now: passive proc driver: E0 aura 4, bp0 3, ProcTypeMask 0x14, 100%
--   225251  spell_mw_eternal_torment  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+1% shadow done, bp0 0)
--           now: E0 aura 4 DUMMY self periodic (1s, forced by CalcPeriodic), bp0 1 = str% per Dominion stack
--   225252  spell_mw_eternal_torment  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+2% shadow done, bp0 1)
--           now: E0 aura 4 self periodic 1s, bp0 2
--   225253  spell_mw_eternal_torment  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 79 (+3% shadow done, bp0 2)
--           now: E0 aura 4 self periodic 1s, bp0 3

-- 225003 spell_mw_dominion
UPDATE `spell_dbc` SET `Attributes` = 64, `DurationIndex` = 21, `RecoveryTime` = 0, `ProcTypeMask` = 69652, `ProcChance` = 100, `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 225003;
-- 225009 spell_mw_maw_of_damnation
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 28, `Effect_1` = 6, `EffectAura_1` = 226, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `ImplicitTargetA_1` = 1, `Effect_2` = 0, `EffectAura_2` = 0, `EffectDieSides_2` = 0, `EffectBasePoints_2` = 0, `EffectMiscValue_2` = 0, `ImplicitTargetA_2` = 0, `Effect_3` = 0, `EffectAura_3` = 0, `EffectDieSides_3` = 0, `EffectBasePoints_3` = 0, `EffectMiscValue_3` = 0, `ImplicitTargetA_3` = 0 WHERE `ID` = 225009;
-- 225111 spell_mw_grave_strength
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225111;
-- 225112 spell_mw_grave_strength
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225112;
-- 225113 spell_mw_grave_strength
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225113;
-- 225131 spell_mw_shadowed_resolve
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -3, `EffectMiscValue_1` = 127 WHERE `ID` = 225131;
-- 225132 spell_mw_shadowed_resolve
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -5, `EffectMiscValue_1` = 127 WHERE `ID` = 225132;
-- 225133 spell_mw_shadowed_resolve
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 87, `EffectDieSides_1` = 1, `EffectBasePoints_1` = -7, `EffectMiscValue_1` = 127 WHERE `ID` = 225133;
-- 225151 spell_mw_tormentor
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225151;
-- 225152 spell_mw_tormentor
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225152;
-- 225161 spell_mw_anguish
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225161;
-- 225162 spell_mw_anguish
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 7, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225162;
-- 225163 spell_mw_anguish
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 11, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225163;
-- 225201 spell_mw_mawforged_plate
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 225201;
-- 225202 spell_mw_mawforged_plate
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 225202;
-- 225203 spell_mw_mawforged_plate
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 225203;
-- 225211 spell_mw_dreadlord_might
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69652, `ProcChance` = 100 WHERE `ID` = 225211;
-- 225212 spell_mw_dreadlord_might
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69652, `ProcChance` = 100 WHERE `ID` = 225212;
-- 225213 spell_mw_dreadlord_might
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69652, `ProcChance` = 100 WHERE `ID` = 225213;
-- 225221 spell_mw_shadow_glut
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69652, `ProcChance` = 100 WHERE `ID` = 225221;
-- 225222 spell_mw_shadow_glut
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69652, `ProcChance` = 100 WHERE `ID` = 225222;
-- 225223 spell_mw_shadow_glut
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69652, `ProcChance` = 100 WHERE `ID` = 225223;
-- 225231 spell_mw_soul_reaper
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225231;
-- 225232 spell_mw_soul_reaper
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225232;
-- 225233 spell_mw_soul_reaper
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 20, `ProcChance` = 100 WHERE `ID` = 225233;
-- 225251 spell_mw_eternal_torment
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 225251;
-- 225252 spell_mw_eternal_torment
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 225252;
-- 225253 spell_mw_eternal_torment
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 225253;
