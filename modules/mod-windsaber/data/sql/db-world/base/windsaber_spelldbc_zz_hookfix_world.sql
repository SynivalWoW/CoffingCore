-- CoffingQuest — mod-windsaber: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Windsaber (Haranir/Druid, ws)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   240002  spell_ws_windstrike  [OnEffectHitTarget E0 Name=121]
--           was: stub: E0 aura 79 MOD_DAMAGE_PERCENT_DONE +8, 3s dur
--           now: active weapon strike: E0 NORMALIZED_WEAPON_DMG on enemy, melee range, 6s CD (conservative; Relentless Gale 'resets Windstrike CD' implies one), DefenseType 2 so Shredding Gale/Savage Gusts proc masks see it.  NOTE: comment says 'DBC handles base 150% weapon damage' but the hook demands effect 121 which is flat-only -> authored at 100% normalized + bp0 0
--   240003  spell_ws_gale_force  [OnEffectProc E0 AuraName=42]
--           was: stub misnamed 'Zephyr Rush': E0 aura 31, 3s dur, Attributes 0
--           now: passive proc driver: E0 aura 42 PROC_TRIGGER_SPELL -> 240004 (script PreventDefaultAction()s and stacks 240004 itself), ProcTypeMask 0x14 done-melee, ProcChance 10 (script has no roll; '10% chance' per comment, matches the old-gen Gale Force row)
--   240005  spell_ws_zephyr_rush  [OnEffectHitTarget EFFECT_1 Name=2]
--           was: stub misnamed 'Gale Force': E0 aura 4 passive proc driver
--           now: active dash: E0 SPELL_EFFECT_CHARGE(96) to enemy ('DBC drives the CHARGE effect' per comment) + E1 SCHOOL_DAMAGE Nature AoE at the target (53/16, 8yd), base 200 conservative; 15s CD (Wind's Favor -3/-6s implies a CD comfortably above 6s)
--   240006  spell_ws_windfury_claws  [OnEffectProc E0 AuraName=42]
--           was: stub: aura 4 DUMMY, mask 20, chance 20 (old row had the right proc wiring, wrong aura)
--           now: imbue passive: E0 aura 42 PROC_TRIGGER_SPELL -> 240060 ('DBC has PROC_TRIGGER_SPELL -> 200060' per comment; script overrides to fire it twice), ProcTypeMask 0x14, ProcChance 20 preserved from the old row (base Windfury proc rate)
--   240007  spell_ws_elemental_convergence_aura (+spell_ws_elemental_convergence AfterCast)  [AfterEffectApply+OnEffectPeriodic E0 AuraName=226]
--           was: stub misnamed 'Storm Surge': passive aura 4/29
--           now: active self aura: E0 aura 226 PERIODIC_DUMMY, 1s ticks / 5s ('4s channel, 1s ticks' per comment; 5s = nearest verified DurationIndex; no channel attr, consistent with gen_gapfill periodic actives)
--   240008  spell_ws_vortex  [OnEffectHit E0 Name=3]
--           was: stub misnamed 'Tempest Gale': passive aura 4
--           now: ground-targeted active: E0 SPELL_EFFECT_DUMMY at TARGET_DEST_DEST(87), Targets 0x40 DEST_LOCATION so GetExplTargetDest() is non-null, 30yd, 20s CD conservative (AoE pull+DoT)
--   240009  spell_ws_storm_surge  [AfterEffectApply+AfterEffectRemove+OnEffectPeriodic E0 AuraName=226]
--           was: stub misnamed 'Eye of the Hurricane': passive aura 4
--           now: capstone self aura: E0 aura 226 PERIODIC_DUMMY, 500ms ticks / 3s ('6 strikes over 3s'), 2min base CD (Tempest Mastery note: R3 = '84s CD' = 120s * 0.7)
--   240112  spell_ws_primal_gust  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +6% misc 8
--           now: E0 aura 4 DUMMY bp0 10 (chance read via GetAmount), ProcTypeMask 0x14, 100% (script rolls + form-gates)
--   240113  spell_ws_primal_gust  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +9% misc 8
--           now: as 240112, bp0 15
--   240131  spell_ws_howling_winds  [OnEffectProc E0 AuraName=42 (+DoCheckProc crit)]
--           was: stub: aura 4 bp 15, mask 20 chance 100
--           now: E0 aura 42 PROC_TRIGGER_SPELL -> 240070, bp0 33 (script rolls GetAmount), ProcTypeMask 0x14, 100%
--   240132  spell_ws_howling_winds  [OnEffectProc E0 AuraName=42]
--           was: stub: aura 52 crit stat
--           now: as 240131, bp0 66
--   240133  spell_ws_howling_winds  [OnEffectProc E0 AuraName=42]
--           was: stub: aura 52 crit stat
--           now: as 240131, bp0 100
--   240182  spell_ws_shredding_gale  [OnEffectProc E0 AuraName=4 (+DoCheckProc Windstrike crit)]
--           was: stub: aura 79 +4% misc 8
--           now: E0 aura 4 DUMMY bp0 2 (rank; script applies rank*4% armor debuff via 240071), ProcTypeMask 0x14 (in-source comment names DONE_SPELL_MELEE_DMG_CLASS; Windstrike now has DefenseType 2), 100%
--   240192  spell_ws_typhoon_slash  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +2% misc 8
--           now: E0 aura 4 DUMMY bp0 2 (rank), ProcTypeMask 0x14, 100% (script form-gates and cleaves)
--   240193  spell_ws_typhoon_slash  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +4%
--           now: as 240192, bp0 3
--   240194  spell_ws_typhoon_slash  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +6%
--           now: as 240192, bp0 4
--   240195  spell_ws_typhoon_slash  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +8%
--           now: as 240192, bp0 5
--   240212  spell_ws_storms_embrace  [OnEffectProc E0 AuraName=4 (+DoCheckProc nature)]
--           was: stub: aura 79 +2% misc 8
--           now: E0 aura 4 DUMMY bp0 10, ProcTypeMask 0x51000 (done harmful none/magic spell + periodic; CheckProc filters Nature school), 100%
--   240213  spell_ws_storms_embrace  [OnEffectProc E0 AuraName=4]
--           was: stub: aura 79 +4%
--           now: as 240212, bp0 15
--   240241  spell_ws_gust_barrier  [OnEffectProc E0 AuraName=4 (+DoCheckProc)]
--           was: stub misnamed 'Gathering Squall (Rank 1)': aura 29 stam +20
--           now: E0 aura 4 DUMMY bp0 1 (rank), ProcTypeMask 0x100000 TAKEN_DAMAGE, 100% (script rolls rank*10% + 10s ICD)
--   240242  spell_ws_gust_barrier  [OnEffectProc E0 AuraName=4]
--           was: stub misnamed 'Gathering Squall (Rank 2)': aura 29 stam +40
--           now: as 240241, bp0 2
--   240291  spell_ws_eternal_tempest  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Galewind Mastery (Rank 1)': aura 79 +3% misc 8
--           now: E0 aura 4 DUMMY bp0 1 (haste per Gale Force stack; script mirrors it onto 240076), passive, no proc wiring needed
--   240292  spell_ws_eternal_tempest  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Galewind Mastery (Rank 2)': aura 79 +6%
--           now: as 240291, bp0 2
--   240293  spell_ws_eternal_tempest  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=4]
--           was: stub misnamed 'Galewind Mastery (Rank 3)': aura 79 +9%
--           now: as 240291, bp0 3

-- 240002 spell_ws_windstrike
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 2, `RecoveryTime` = 6000, `DefenseType` = 2, `Effect_1` = 121, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 1 WHERE `ID` = 240002;
-- 240003 spell_ws_gale_force
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Gale Force', `Attributes` = 64, `DurationIndex` = 21, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 42, `EffectMiscValue_1` = 0, `EffectTriggerSpell_1` = 240004, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 10, `SchoolMask` = 8 WHERE `ID` = 240003;
-- 240005 spell_ws_zephyr_rush
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Zephyr Rush', `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `RecoveryTime` = 15000, `DefenseType` = 1, `Effect_1` = 96, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `Effect_2` = 2, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 199, `ImplicitTargetA_2` = 53, `ImplicitTargetB_2` = 16, `EffectRadiusIndex_2` = 14, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 8 WHERE `ID` = 240005;
-- 240006 spell_ws_windfury_claws
UPDATE `spell_dbc` SET `Attributes` = 64, `DurationIndex` = 21, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 42, `EffectMiscValue_1` = 0, `EffectTriggerSpell_1` = 240060, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 20, `SchoolMask` = 8 WHERE `ID` = 240006;
-- 240007 spell_ws_elemental_convergence_aura (+spell_ws_elemental_convergence AfterCast)
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Elemental Convergence', `Attributes` = 0, `DurationIndex` = 28, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 1000, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 8 WHERE `ID` = 240007;
-- 240008 spell_ws_vortex
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Vortex', `Attributes` = 0, `DurationIndex` = 0, `Targets` = 64, `RangeIndex` = 4, `RecoveryTime` = 20000, `Effect_1` = 3, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 87, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 8 WHERE `ID` = 240008;
-- 240009 spell_ws_storm_surge
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Storm Surge', `Attributes` = 0, `DurationIndex` = 27, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 500, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 8 WHERE `ID` = 240009;
-- 240112 spell_ws_primal_gust
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 9, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240112;
-- 240113 spell_ws_primal_gust
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 14, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240113;
-- 240131 spell_ws_howling_winds
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 32, `EffectAura_1` = 42, `EffectMiscValue_1` = 0, `EffectTriggerSpell_1` = 240070, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240131;
-- 240132 spell_ws_howling_winds
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 65, `EffectAura_1` = 42, `EffectMiscValue_1` = 0, `EffectTriggerSpell_1` = 240070, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240132;
-- 240133 spell_ws_howling_winds
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 99, `EffectAura_1` = 42, `EffectMiscValue_1` = 0, `EffectTriggerSpell_1` = 240070, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240133;
-- 240182 spell_ws_shredding_gale
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240182;
-- 240192 spell_ws_typhoon_slash
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240192;
-- 240193 spell_ws_typhoon_slash
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240193;
-- 240194 spell_ws_typhoon_slash
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240194;
-- 240195 spell_ws_typhoon_slash
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 4, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240195;
-- 240212 spell_ws_storms_embrace
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 9, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 331776, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240212;
-- 240213 spell_ws_storms_embrace
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 14, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 331776, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240213;
-- 240241 spell_ws_gust_barrier
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Gust Barrier (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240241;
-- 240242 spell_ws_gust_barrier
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Gust Barrier (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100, `SchoolMask` = 8 WHERE `ID` = 240242;
-- 240291 spell_ws_eternal_tempest
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Eternal Tempest (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 8 WHERE `ID` = 240291;
-- 240292 spell_ws_eternal_tempest
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Eternal Tempest (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 8 WHERE `ID` = 240292;
-- 240293 spell_ws_eternal_tempest
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Eternal Tempest (Rank 3)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 8 WHERE `ID` = 240293;
