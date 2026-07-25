-- CoffingQuest — mod-voidbrute: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Void Brute (Warlock, vb)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   228002  spell_vb_void_smash  [OnEffectHitTarget E0 Name=121]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam, Attributes 64, DurationIndex 21
--           now: active Shadow weapon strike: E0 NORMALIZED_WEAPON_DMG on enemy, melee range, 6s CD (conservative; Shadow Weaving implies it is a CD ability), DefenseType 2 so it procs/gets checked as melee dmg class
--   228003  spell_vb_void_surge  [OnEffectProc E0 AuraName=4 (+DoCheckProc)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4, no proc mask
--           now: core passive Dread builder: E0 aura 4 DUMMY, ProcTypeMask 0x51014 (done melee auto+ability, done harmful none/magic spell, done periodic for Creeping Dread), 100%; CheckProc gates form/school/talent
--   228004  spell_vb_void_brand  [OnEffectHitTarget E0 Name=3]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam
--           now: active launcher: E0 SPELL_EFFECT_DUMMY on enemy, 30yd; script casts the 228072 DoT itself. 10s CD conservative (Shadow Weaving resets 'Void Brand's cooldown' -> it must have one)
--   228005  spell_vb_dread_drain_aura (+spell_vb_dread_drain OnCast)  [OnEffectPeriodic+AfterEffectRemove E0 AuraName=226]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam
--           now: channel-style drain on the enemy target: E0 aura 226 PERIODIC_DUMMY, 1s ticks / 3s (script comment: 'PERIODIC_DUMMY, ~3s, 1s ticks'), 30yd; damage+heal done in the tick handler. No channel attr (consistent with gen_gapfill's 205009 Deep Breath pattern)
--   228006  spell_vb_corrupting_howl  [OnEffectHitTarget E0 Name=2 (+AfterCast)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam
--           now: active PBAoE: E0 SCHOOL_DAMAGE, src-caster + src-area-enemy (22/15) 8yd (ERUPTION_RADIUS per script), small base 50 (script SetHitDamage overrides with AP/SP calc), 10s CD conservative
--   228009  spell_vb_voidheart_eruption_aura (+spell_vb_voidheart_eruption OnCast)  [OnEffectPeriodic+AfterEffectRemove E0 AuraName=226]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam
--           now: T7 capstone self aura: E0 aura 226 PERIODIC_DUMMY, 1s ticks / 5s (script says '~4s, 1s ticks'; 5s is the nearest verified DurationIndex), 2min CD (Void Mastery -10%/rank implies a long base CD; matches other tree capstones)
--   228171  spell_vb_shadowflame  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: aura 29 stam +4, no proc wiring
--           now: E0 aura 4 DUMMY, bp0 10 (proc chance read via aurEff->GetAmount), ProcTypeMask 0x14 done-melee, 100% (script rolls the chance + 1.5s ICD)
--   228172  spell_vb_shadowflame  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: aura 29 stam +8
--           now: as 228171, bp0 20
--   228173  spell_vb_shadowflame  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: aura 29 stam +12
--           now: as 228171, bp0 30
--   228201  spell_vb_soul_leech  [OnEffectProc E0 AuraName=4 (+DoCheckProc)]
--           was: passive stat stub: aura 29 stam +4
--           now: E0 aura 4 DUMMY, bp0 4, ProcTypeMask 0x51000 (done harmful none/magic spell + done periodic; CheckProc filters to Shadow school), 100%
--   228202  spell_vb_soul_leech  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: aura 29 stam +8
--           now: as 228201, bp0 8
--   228203  spell_vb_soul_leech  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: aura 29 stam +12
--           now: as 228201, bp0 12
--   228211  spell_vb_void_barrier  [OnEffectProc E0 AuraName=4 (+DoCheckProc)]
--           was: passive stat stub: aura 29 stam +4
--           now: E0 aura 4 DUMMY, bp0 1 (script: chance = rank*15, 10s ICD), ProcTypeMask 0x100000 TAKEN_DAMAGE (matches the in-source 'DBC ProcFlags: PROC_FLAG_TAKEN_DAMAGE' note), 100%
--   228212  spell_vb_void_barrier  [OnEffectProc E0 AuraName=4]
--           was: passive stat stub: aura 29 stam +8
--           now: as 228211, bp0 2
--   228231  spell_vb_dark_pact  [DoEffectCalcAmount+DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=87]
--           was: passive stat stub: aura 29 stam +4
--           now: E0 aura 87 MOD_DAMAGE_PERCENT_TAKEN misc 127 (all schools), bp0 +4 (script stores positive, negates when Dread>=3; period forced to 500ms in C++, no DBC period needed)
--   228232  spell_vb_dark_pact  [DoEffectCalcAmount+DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName=87]
--           was: passive stat stub: aura 29 stam +8
--           now: as 228231, bp0 +8

-- 228002 spell_vb_void_smash
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Void Smash', `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 2, `RecoveryTime` = 6000, `DefenseType` = 2, `Effect_1` = 121, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 32 WHERE `ID` = 228002;
-- 228003 spell_vb_void_surge
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Void Surge', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 331796, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228003;
-- 228004 spell_vb_void_brand
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Void Brand', `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `RecoveryTime` = 10000, `DefenseType` = 1, `Effect_1` = 3, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 32 WHERE `ID` = 228004;
-- 228005 spell_vb_dread_drain_aura (+spell_vb_dread_drain OnCast)
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Dread Drain', `Attributes` = 0, `DurationIndex` = 27, `RangeIndex` = 4, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 1000, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 32 WHERE `ID` = 228005;
-- 228006 spell_vb_corrupting_howl
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Corrupting Howl', `Attributes` = 0, `DurationIndex` = 0, `RecoveryTime` = 10000, `DefenseType` = 1, `Effect_1` = 2, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 49, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 22, `ImplicitTargetB_1` = 15, `EffectRadiusIndex_1` = 14, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 32 WHERE `ID` = 228006;
-- 228009 spell_vb_voidheart_eruption_aura (+spell_vb_voidheart_eruption OnCast)
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Voidheart Eruption', `Attributes` = 0, `DurationIndex` = 28, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 1000, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 0, `ProcChance` = 101, `SchoolMask` = 32 WHERE `ID` = 228009;
-- 228171 spell_vb_shadowflame
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Shadowflame Coating (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 9, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228171;
-- 228172 spell_vb_shadowflame
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Shadowflame Coating (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 19, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228172;
-- 228173 spell_vb_shadowflame
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Shadowflame Coating (Rank 3)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 29, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 20, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228173;
-- 228201 spell_vb_soul_leech
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Soul Leech (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 331776, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228201;
-- 228202 spell_vb_soul_leech
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Soul Leech (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 7, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 331776, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228202;
-- 228203 spell_vb_soul_leech
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Soul Leech (Rank 3)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 11, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 331776, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228203;
-- 228211 spell_vb_void_barrier
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Void Barrier (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228211;
-- 228212 spell_vb_void_barrier
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Void Barrier (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100, `SchoolMask` = 32 WHERE `ID` = 228212;
-- 228231 spell_vb_dark_pact
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Dark Pact (Rank 1)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 3, `EffectAura_1` = 87, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1, `SchoolMask` = 32 WHERE `ID` = 228231;
-- 228232 spell_vb_dark_pact
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Dark Pact (Rank 2)', `Effect_1` = 6, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 7, `EffectAura_1` = 87, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1, `SchoolMask` = 32 WHERE `ID` = 228232;
