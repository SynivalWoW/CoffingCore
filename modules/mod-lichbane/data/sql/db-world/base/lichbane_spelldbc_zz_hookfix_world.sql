-- CoffingQuest — mod-lichbane: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Lichbane (Death Knight, lb)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   226002  spell_lb_frost_lance  [OnEffectHitTarget E0 Name 2]
--           was: Worldsoul stat stub: passive, E0 aura 29 (+4 stat)
--           now: active frost nuke: effect 2 SCHOOL_DAMAGE on enemy, 30yd, base 250 (conservative), no CD; script adds Rime/shatter
--   226003  spell_lb_rime_conduit  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: passive proc driver: E0 aura 4 DUMMY self, ProcTypeMask 0x11000 done harmful spell, 100% (frost/shadow gate in CheckProc)
--   226005  spell_lb_shadow_reaper  [OnEffectHitTarget E0 Name 2]
--           was: Worldsoul stat stub: passive, E0 aura 29 (+4 stat)
--           now: active shadow execute: effect 2 on enemy, 30yd, base 300 (conservative), 6s CD; execute/shatter math in script
--   226007  spell_lb_howling_blast  [OnEffectHitTarget E0 Name 2]
--           was: Worldsoul stat stub: passive, E0 aura 29 (+4 stat)
--           now: active frost AoE: effect 2, dest-target AoE (53/16, 10yd), 30yd, base 200, 8s CD; shatter x2 in script
--   226009  spell_lb_soul_reaper  [AfterEffectApply+AfterEffectRemove+OnEffectPeriodic E0 AuraName 226]
--           was: Worldsoul stat stub: passive, E0 aura 29 (+4 stat)
--           now: capstone: E0 aura 226 PERIODIC_DUMMY self, 1s tick / 5s (28; '4s channel' comment, no verified 4s index), 120s CD
--   226121  spell_lb_glacial_spike  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: passive proc driver: E0 aura 4, bp0 1 (rank; 50% chance), ProcTypeMask 0x11000 done harmful spell, 100%
--   226122  spell_lb_glacial_spike  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+8 stat)
--           now: passive proc driver: E0 aura 4, bp0 2 (100% chance), ProcTypeMask 0x11000, 100%
--   226131  spell_lb_permafrost  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: passive proc driver: E0 aura 4, bp0 1 (12% slow chance), ProcTypeMask 0x11000, 100%
--   226132  spell_lb_permafrost  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+8 stat)
--           now: passive proc driver: E0 aura 4, bp0 2 (24%), ProcTypeMask 0x11000, 100%
--   226133  spell_lb_permafrost  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+12 stat)
--           now: passive proc driver: E0 aura 4, bp0 3 (36%), ProcTypeMask 0x11000, 100%
--   226141  spell_lb_unholy_vigor  [DoEffectCalcAmount E0 AuraName 133]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: E0 aura 133 MOD_INCREASE_HEALTH_PERCENT self, bp0 2 (form-gated by script)
--   226142  spell_lb_unholy_vigor  [DoEffectCalcAmount E0 AuraName 133]
--           was: Worldsoul stat stub: E0 aura 29 (+8 stat)
--           now: E0 aura 133, bp0 4
--   226143  spell_lb_unholy_vigor  [DoEffectCalcAmount E0 AuraName 133]
--           was: Worldsoul stat stub: E0 aura 29 (+12 stat)
--           now: E0 aura 133, bp0 6
--   226144  spell_lb_unholy_vigor  [DoEffectCalcAmount E0 AuraName 133]
--           was: Worldsoul stat stub: E0 aura 29 (+16 stat)
--           now: E0 aura 133, bp0 8
--   226145  spell_lb_unholy_vigor  [DoEffectCalcAmount E0 AuraName 133]
--           was: Worldsoul stat stub: E0 aura 29 (+20 stat)
--           now: E0 aura 133, bp0 10
--   226161  spell_lb_deathchill  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: E0 aura 4 DUMMY self periodic (1s, forced by CalcPeriodic), bp0 1 (rank; 5% crit mirror)
--   226162  spell_lb_deathchill  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+8 stat)
--           now: E0 aura 4 self periodic 1s, bp0 2 (10% crit)
--   226163  spell_lb_deathchill  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+12 stat)
--           now: E0 aura 4 self periodic 1s, bp0 3 (15% crit)
--   226191  spell_lb_chillblains  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: passive proc driver: E0 aura 4, bp0 1 (33% AoE-slow chance on shatter), ProcTypeMask 0x11000, 100%
--   226192  spell_lb_chillblains  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+8 stat)
--           now: passive proc driver: E0 aura 4, bp0 2 (66%), ProcTypeMask 0x11000, 100%
--   226193  spell_lb_chillblains  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+12 stat)
--           now: passive proc driver: E0 aura 4, bp0 3 (100%), ProcTypeMask 0x11000, 100%
--   226201  spell_lb_necrotic_aegis  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: passive proc driver: E0 aura 4, bp0 1 (10% shield chance), ProcTypeMask 0x100000 TAKEN_DAMAGE, 100%
--   226202  spell_lb_necrotic_aegis  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+8 stat)
--           now: passive proc driver: E0 aura 4, bp0 2 (20%), ProcTypeMask 0x100000, 100%
--   226203  spell_lb_necrotic_aegis  [OnEffectProc E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+12 stat)
--           now: passive proc driver: E0 aura 4, bp0 3 (30%), ProcTypeMask 0x100000, 100%
--   226211  spell_lb_eternal_frost  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+4 stat)
--           now: E0 aura 4 self periodic 1s (bp0 1 = haste%/stack) + E1 aura 79 misc 48 (+1% frost+shadow done, per script comment)
--   226212  spell_lb_eternal_frost  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+8 stat)
--           now: E0 aura 4 self periodic 1s (bp0 2) + E1 aura 79 misc 48 (+2%)
--   226213  spell_lb_eternal_frost  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+12 stat)
--           now: E0 aura 4 self periodic 1s (bp0 3) + E1 aura 79 misc 48 (+3%)
--   226214  spell_lb_eternal_frost  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+16 stat)
--           now: E0 aura 4 self periodic 1s (bp0 4) + E1 aura 79 misc 48 (+4%)
--   226215  spell_lb_eternal_frost  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: Worldsoul stat stub: E0 aura 29 (+20 stat)
--           now: E0 aura 4 self periodic 1s (bp0 5) + E1 aura 79 misc 48 (+5%)

-- 226002 spell_lb_frost_lance
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `Effect_1` = 2, `EffectAura_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 249, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `SchoolMask` = 16 WHERE `ID` = 226002;
-- 226003 spell_lb_rime_conduit
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226003;
-- 226005 spell_lb_shadow_reaper
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `RecoveryTime` = 6000, `Effect_1` = 2, `EffectAura_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 299, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `SchoolMask` = 32 WHERE `ID` = 226005;
-- 226007 spell_lb_howling_blast
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `RecoveryTime` = 8000, `Effect_1` = 2, `EffectAura_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 199, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 53, `ImplicitTargetB_1` = 16, `EffectRadiusIndex_1` = 13, `SchoolMask` = 16 WHERE `ID` = 226007;
-- 226009 spell_lb_soul_reaper
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 28, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `ImplicitTargetA_1` = 1, `SchoolMask` = 32 WHERE `ID` = 226009;
-- 226121 spell_lb_glacial_spike
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226121;
-- 226122 spell_lb_glacial_spike
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226122;
-- 226131 spell_lb_permafrost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226131;
-- 226132 spell_lb_permafrost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226132;
-- 226133 spell_lb_permafrost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226133;
-- 226141 spell_lb_unholy_vigor
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 133, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0 WHERE `ID` = 226141;
-- 226142 spell_lb_unholy_vigor
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 133, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectMiscValue_1` = 0 WHERE `ID` = 226142;
-- 226143 spell_lb_unholy_vigor
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 133, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 5, `EffectMiscValue_1` = 0 WHERE `ID` = 226143;
-- 226144 spell_lb_unholy_vigor
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 133, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 7, `EffectMiscValue_1` = 0 WHERE `ID` = 226144;
-- 226145 spell_lb_unholy_vigor
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 133, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 9, `EffectMiscValue_1` = 0 WHERE `ID` = 226145;
-- 226161 spell_lb_deathchill
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 226161;
-- 226162 spell_lb_deathchill
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 226162;
-- 226163 spell_lb_deathchill
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 226163;
-- 226191 spell_lb_chillblains
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226191;
-- 226192 spell_lb_chillblains
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226192;
-- 226193 spell_lb_chillblains
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 226193;
-- 226201 spell_lb_necrotic_aegis
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 226201;
-- 226202 spell_lb_necrotic_aegis
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 226202;
-- 226203 spell_lb_necrotic_aegis
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 226203;
-- 226211 spell_lb_eternal_frost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `Effect_2` = 6, `EffectAura_2` = 79, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 0, `EffectMiscValue_2` = 48, `ImplicitTargetA_2` = 1 WHERE `ID` = 226211;
-- 226212 spell_lb_eternal_frost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `Effect_2` = 6, `EffectAura_2` = 79, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 1, `EffectMiscValue_2` = 48, `ImplicitTargetA_2` = 1 WHERE `ID` = 226212;
-- 226213 spell_lb_eternal_frost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `Effect_2` = 6, `EffectAura_2` = 79, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 2, `EffectMiscValue_2` = 48, `ImplicitTargetA_2` = 1 WHERE `ID` = 226213;
-- 226214 spell_lb_eternal_frost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `Effect_2` = 6, `EffectAura_2` = 79, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 3, `EffectMiscValue_2` = 48, `ImplicitTargetA_2` = 1 WHERE `ID` = 226214;
-- 226215 spell_lb_eternal_frost
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 4, `EffectMiscValue_1` = 0, `EffectAuraPeriod_1` = 1000, `Effect_2` = 6, `EffectAura_2` = 79, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 4, `EffectMiscValue_2` = 48, `ImplicitTargetA_2` = 1 WHERE `ID` = 226215;
