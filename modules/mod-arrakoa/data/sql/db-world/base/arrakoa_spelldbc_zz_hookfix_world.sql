-- CoffingQuest — mod-arrakoa: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Arrakoa (Priest, ak)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   224103  spell_ak_solar_affinity  [DoEffectCalcAmount E0 AuraName 136]
--           was: passive stat stub 'Arcane Channel (Rank 1)': E0 aura 79 MOD_DAMAGE_PERCENT_DONE misc 64 (arcane +3%)
--           now: E0 aura 136 MOD_HEALING_DONE_PERCENT +3% (Aspect-gated by script CalcAmount)
--   224104  spell_ak_solar_affinity  [DoEffectCalcAmount E0 AuraName 136]
--           was: passive stat stub 'Arcane Channel (Rank 2)': E0 aura 79 misc 64 (+6%)
--           now: E0 aura 136 MOD_HEALING_DONE_PERCENT +6% (Aspect-gated)
--   224105  spell_ak_solar_affinity  [DoEffectCalcAmount E0 AuraName 136]
--           was: passive stat stub 'Arcane Channel (Rank 3)': E0 aura 79 misc 64 (+9%)
--           now: E0 aura 136 MOD_HEALING_DONE_PERCENT +9% (Aspect-gated)
--   224106  spell_ak_lunar_affinity  [DoEffectCalcAmount E0 AuraName 79]
--           was: stale proc stub 'Glimpse of Fate': E0 aura 4, ProcTypeMask 0x4000000, ProcChance 100
--           now: E0 aura 79 MOD_DAMAGE_PERCENT_DONE misc 32 (Shadow) +3% (Shade-gated by script); proc columns cleared
--   224107  spell_ak_lunar_affinity  [DoEffectCalcAmount E0 AuraName 79]
--           was: passive stat stub 'Holy Insight (Rank 1)': E0 aura 135 MOD_HEALING_DONE +4
--           now: E0 aura 79 misc 32 (Shadow) +6% (Shade-gated)
--   224108  spell_ak_lunar_affinity  [DoEffectCalcAmount E0 AuraName 79]
--           was: passive stat stub 'Holy Insight (Rank 2)': E0 aura 135 +8
--           now: E0 aura 79 misc 32 (Shadow) +9% (Shade-gated)
--   224110  spell_ak_radiant_plumage  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub 'Whispered Wisdom (Rank 1)': E0 aura 57 MOD_SPELL_CRIT_CHANCE +3, no proc mask
--           now: E0 aura 4 DUMMY proc driver, bp 20 (=proc chance R2), ProcTypeMask 0x44400 done-heals+periodic, 100%
--   224111  spell_ak_radiant_plumage  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub 'Whispered Wisdom (Rank 2)': E0 aura 57 +6, no proc mask
--           now: E0 aura 4 DUMMY proc driver, bp 30 (=proc chance R3), ProcTypeMask 0x44400, 100%
--   224112  spell_ak_umbral_talons  [OnEffectProc E0 AuraName 4]
--           was: stat stub 'Radiant Conduit (Rank 1)': E0 aura 13 MOD_DAMAGE_DONE misc 66 +12, stray E1 aura 10 MOD_THREAT
--           now: E0 aura 4 DUMMY proc driver, bp 10 (=proc chance R1), ProcTypeMask 0x51014 done-damage, 100%; stray E1 cleared
--   224113  spell_ak_umbral_talons  [OnEffectProc E0 AuraName 4]
--           was: stat stub 'Radiant Conduit (Rank 2)': E0 aura 13 +24, stray E1 aura 10
--           now: E0 aura 4 DUMMY proc driver, bp 20 (R2), ProcTypeMask 0x51014, 100%; stray E1 cleared
--   224114  spell_ak_umbral_talons  [OnEffectProc E0 AuraName 4]
--           was: stat stub 'Radiant Conduit (Rank 3)': E0 aura 13 +36, stray E1 aura 10
--           now: E0 aura 4 DUMMY proc driver, bp 30 (R3), ProcTypeMask 0x51014, 100%; stray E1 cleared
--   224123  spell_ak_sunfire_mantle  [OnEffectProc E0 AuraName 4]
--           was: stat stub 'Prophetic Surge (Rank 1)': E0 aura 13 misc 66 +20, stray E1 aura 10, no proc mask
--           now: E0 aura 4 DUMMY proc driver, bp 30 (=proc chance R2), ProcTypeMask 0x100000 TAKEN_DAMAGE, 100%; stray E1 cleared
--   224124  spell_ak_sunfire_mantle  [OnEffectProc E0 AuraName 4]
--           was: stat stub 'Prophetic Surge (Rank 2)': E0 aura 13 +40, stray E1 aura 10, no proc mask
--           now: E0 aura 4 DUMMY proc driver, bp 45 (R3), ProcTypeMask 0x100000, 100%; stray E1 cleared
--   224128  spell_ak_equinox_veil  [DoEffectCalcPeriodic + OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub 'Empowered Light (Rank 1)': E0 aura 79 misc 2 (holy dmg +5%)
--           now: E0 aura 4 PERIODIC-capable DUMMY, 1s watcher tick, bp 8 (=haste pct R2)
--   224129  spell_ak_equinox_veil  [DoEffectCalcPeriodic + OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub 'Empowered Light (Rank 2)': E0 aura 79 misc 2 (+10%)
--           now: E0 aura 4 PERIODIC-capable DUMMY, 1s watcher tick, bp 12 (=haste pct R3)

-- 224103 spell_ak_solar_affinity
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 136, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2 WHERE `ID` = 224103;
-- 224104 spell_ak_solar_affinity
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 136, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 5 WHERE `ID` = 224104;
-- 224105 spell_ak_solar_affinity
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 136, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 8 WHERE `ID` = 224105;
-- 224106 spell_ak_lunar_affinity
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 79, `EffectMiscValue_1` = 32, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `ProcTypeMask` = 0, `ProcChance` = 101 WHERE `ID` = 224106;
-- 224107 spell_ak_lunar_affinity
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 79, `EffectMiscValue_1` = 32, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 5 WHERE `ID` = 224107;
-- 224108 spell_ak_lunar_affinity
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 79, `EffectMiscValue_1` = 32, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 8 WHERE `ID` = 224108;
-- 224110 spell_ak_radiant_plumage
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 19, `ProcTypeMask` = 279552, `ProcChance` = 100 WHERE `ID` = 224110;
-- 224111 spell_ak_radiant_plumage
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 29, `ProcTypeMask` = 279552, `ProcChance` = 100 WHERE `ID` = 224111;
-- 224112 spell_ak_umbral_talons
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 9, `ProcTypeMask` = 331796, `ProcChance` = 100, `Effect_2` = 0, `EffectAura_2` = 0, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 0 WHERE `ID` = 224112;
-- 224113 spell_ak_umbral_talons
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 19, `ProcTypeMask` = 331796, `ProcChance` = 100, `Effect_2` = 0, `EffectAura_2` = 0, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 0 WHERE `ID` = 224113;
-- 224114 spell_ak_umbral_talons
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 29, `ProcTypeMask` = 331796, `ProcChance` = 100, `Effect_2` = 0, `EffectAura_2` = 0, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 0 WHERE `ID` = 224114;
-- 224123 spell_ak_sunfire_mantle
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 29, `ProcTypeMask` = 1048576, `ProcChance` = 100, `Effect_2` = 0, `EffectAura_2` = 0, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 0 WHERE `ID` = 224123;
-- 224124 spell_ak_sunfire_mantle
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 44, `ProcTypeMask` = 1048576, `ProcChance` = 100, `Effect_2` = 0, `EffectAura_2` = 0, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 0 WHERE `ID` = 224124;
-- 224128 spell_ak_equinox_veil
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 7, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 224128;
-- 224129 spell_ak_equinox_veil
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 11, `EffectAuraPeriod_1` = 1000 WHERE `ID` = 224129;

-- Extended 2026-07-02 (second pass): dead-proc-mask fixes.  These three rows
-- bind AuraScript proc handlers (OnEffectProc) but shipped with proc columns
-- that can never fire -- ProcTypeMask 0 / ProcChance 101 (224003, 224122), or
-- a mask whose only matching events the script's CheckProc rejects (224109).
-- Masks mirror this file's own rank-2/3 fixes (224110/224111 = 0x44400,
-- 224123/224124 = 0x100000) and the umbral-talons done-damage mask (0x51014):
--
--   224003  spell_ak_core  [DoCheckProc + OnEffectProc E0 AuraName 4]
--           was: old stub 'Mind Spear': E0 aura 4 but ProcTypeMask 0 / ProcChance 101 (dead), Attributes 0
--           now: core-passive proc driver: ProcTypeMask 0x55414 = 349204 (0x44400 done-heals+periodic
--           for Aspect | 0x51014 done-damage for Shade -- the union of the two sibling conventions;
--           ranged/wand done flags omitted to match umbral talons), ProcChance 100, Attributes 64
--           passive like its fixed siblings
--   224109  spell_ak_radiant_plumage  [DoCheckProc + OnEffectProc E0 AuraName 4]
--           was: old stub 'Inevitable End': ProcTypeMask 0x10000 done-NEGATIVE-magic with bp 14 (=15%);
--           CheckProc requires a HEAL event, so no event matching that mask can ever pass (dead),
--           and 15% is not a rank-1 design value (10/20/30)
--           now: ProcTypeMask 0x44400 = 279552 done-heals+periodic (= the 224110/224111 fix),
--           ProcChance 100, bp 9 (=10% proc chance, R1)
--   224122  spell_ak_sunfire_mantle  [DoCheckProc + OnEffectProc E0 AuraName 4]
--           was: old stub 'Visions of Power': ProcTypeMask 0 / ProcChance 101 (dead), bp 0
--           now: ProcTypeMask 0x100000 = 1048576 TAKEN_DAMAGE (= the 224123/224124 fix),
--           ProcChance 100, bp 14 (=15% proc chance, R1 of 15/30/45)

-- 224003 spell_ak_core
UPDATE `spell_dbc` SET `Attributes` = 64, `ProcTypeMask` = 349204, `ProcChance` = 100, `EffectDieSides_1` = 1 WHERE `ID` = 224003;
-- 224109 spell_ak_radiant_plumage
UPDATE `spell_dbc` SET `ProcTypeMask` = 279552, `ProcChance` = 100, `EffectBasePoints_1` = 9, `EffectDieSides_1` = 1 WHERE `ID` = 224109;
-- 224122 spell_ak_sunfire_mantle
UPDATE `spell_dbc` SET `ProcTypeMask` = 1048576, `ProcChance` = 100, `EffectBasePoints_1` = 14, `EffectDieSides_1` = 1 WHERE `ID` = 224122;
