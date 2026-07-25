-- CoffingQuest — mod-elune: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Elune's Wrath (Druid, el)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   223131  spell_el_starsurge  [OnEffectHitTarget E0 Name=2 (SCHOOL_DAMAGE)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE nuke (mirror of gapfill 223002 Starsurge): E0 effect 2 Arcane 250 base on enemy, 30yd, 6s CD
--   223191  spell_el_wrath_of_elune  [AfterEffectApply + OnEffectPeriodic E0 AuraName=226]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE beam (mirror of gapfill 223005 Wrath of Elune): E0 aura 226 PERIODIC_DUMMY self, 1s tick / 6s, 15s CD
--   223221  spell_el_starfall  [OnEffectPeriodic E0 AuraName=226]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE star rain (mirror of gapfill 223006 Starfall): E0 aura 226 PERIODIC_DUMMY self, 1s tick / 10s, 60s CD
--   223231  spell_el_moonfire  [OnEffectHitTarget E0 Name=2 (SCHOOL_DAMAGE)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: ACTIVE bolt (mirror of gapfill 223007 Moonfire): E0 effect 2 Arcane 150 base on enemy, 30yd; DoT lives on 223071
--   223271  spell_el_celestial_alignment  [AfterEffectApply + AfterEffectRemove E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: CAPSTONE (mirror of gapfill 223009 Celestial Alignment): E0 aura 4 DUMMY self, 20s, 3min CD (Lunar Mastery SPELLMOD trims CD / extends duration)
--   223161  spell_el_eclipse_tide  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver (mirror of gapfill 223003): E0 aura 4 DUMMY self; ProcTypeMask 0x50000, 100%
--   223141  spell_el_genesis  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 4 DUMMY, amount=1 (heal 10% of tick); ProcTypeMask 0x40000 DONE_PERIODIC, 100%
--   223142  spell_el_genesis  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: amount=2 (20%); ProcTypeMask 0x40000, 100%
--   223143  spell_el_genesis  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: amount=3 (30%); ProcTypeMask 0x40000, 100%
--   223151  spell_el_natures_grace  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 42 PROC_TRIGGER_SPELL -> 223075, amount=1 (33% chance); ProcTypeMask 0x11000 done harmful spell, 100%
--   223152  spell_el_natures_grace  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: aura 42 -> 223075, amount=2 (66%); ProcTypeMask 0x11000, 100%
--   223153  spell_el_natures_grace  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: aura 42 -> 223075, amount=3 (100%); ProcTypeMask 0x11000, 100%
--   223171  spell_el_moonkin_aura  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 4 DUMMY, amount=1 (1% base mana); ProcTypeMask 0x11000 done harmful spell (crit gate in CheckProc), 100%
--   223172  spell_el_moonkin_aura  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: amount=2 (2%); ProcTypeMask 0x11000, 100%
--   223173  spell_el_moonkin_aura  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: amount=3 (3%); ProcTypeMask 0x11000, 100%
--   223181  spell_el_owlkin_frenzy  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 42 PROC_TRIGGER_SPELL -> 223074, amount=1 (15% chance); ProcTypeMask 0x100000 TAKEN_DAMAGE, 100%
--   223182  spell_el_owlkin_frenzy  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: aura 42 -> 223074, amount=2 (30%); ProcTypeMask 0x100000, 100%
--   223183  spell_el_owlkin_frenzy  [DoCheckProc + OnEffectProc E0 AuraName=42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: aura 42 -> 223074, amount=3 (45%); ProcTypeMask 0x100000, 100%
--   223211  spell_el_sunfire  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 4 DUMMY, amount=1 (50% on Moonfire crit); ProcTypeMask 0x11000 done harmful spell, 100%
--   223212  spell_el_sunfire  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: amount=2 (100%); ProcTypeMask 0x11000, 100%
--   223241  spell_el_celestial_focus  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver R1: E0 aura 4 DUMMY, amount=1 (5% daze); E1 aura 57 +1% spell crit; ProcTypeMask 0x11000, 100%
--   223242  spell_el_celestial_focus  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver R2: amount=2 (10% daze); E1 aura 57 +2% crit; ProcTypeMask 0x11000, 100%
--   223243  spell_el_celestial_focus  [DoCheckProc + OnEffectProc E0 AuraName=4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver R3: amount=3 (15% daze); E1 aura 57 +3% crit; ProcTypeMask 0x11000, 100%

-- 223131 spell_el_starsurge
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `RecoveryTime` = 6000, `Effect_1` = 2, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 249, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `SchoolMask` = 64 WHERE `ID` = 223131;
-- 223191 spell_el_wrath_of_elune
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 32, `RecoveryTime` = 15000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 1000, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 8 WHERE `ID` = 223191;
-- 223221 spell_el_starfall
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 1, `RecoveryTime` = 60000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 1000, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 64 WHERE `ID` = 223221;
-- 223231 spell_el_moonfire
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `Effect_1` = 2, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 149, `EffectAura_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6, `SchoolMask` = 64 WHERE `ID` = 223231;
-- 223271 spell_el_celestial_alignment
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 18, `RecoveryTime` = 180000, `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `SchoolMask` = 64 WHERE `ID` = 223271;
-- 223161 spell_el_eclipse_tide
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 327680, `ProcChance` = 100 WHERE `ID` = 223161;
-- 223141 spell_el_genesis
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 262144, `ProcChance` = 100 WHERE `ID` = 223141;
-- 223142 spell_el_genesis
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 262144, `ProcChance` = 100 WHERE `ID` = 223142;
-- 223143 spell_el_genesis
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 262144, `ProcChance` = 100 WHERE `ID` = 223143;
-- 223151 spell_el_natures_grace
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 223075, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223151;
-- 223152 spell_el_natures_grace
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 223075, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223152;
-- 223153 spell_el_natures_grace
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 223075, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223153;
-- 223171 spell_el_moonkin_aura
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223171;
-- 223172 spell_el_moonkin_aura
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223172;
-- 223173 spell_el_moonkin_aura
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223173;
-- 223181 spell_el_owlkin_frenzy
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 223074, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 223181;
-- 223182 spell_el_owlkin_frenzy
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 223074, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 223182;
-- 223183 spell_el_owlkin_frenzy
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 223074, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 1048576, `ProcChance` = 100 WHERE `ID` = 223183;
-- 223211 spell_el_sunfire
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223211;
-- 223212 spell_el_sunfire
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223212;
-- 223241 spell_el_celestial_focus
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `Effect_2` = 6, `EffectAura_2` = 57, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 0, `ImplicitTargetA_2` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223241;
-- 223242 spell_el_celestial_focus
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 1, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `Effect_2` = 6, `EffectAura_2` = 57, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 1, `ImplicitTargetA_2` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223242;
-- 223243 spell_el_celestial_focus
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `Effect_2` = 6, `EffectAura_2` = 57, `EffectDieSides_2` = 1, `EffectBasePoints_2` = 2, `ImplicitTargetA_2` = 1, `ProcTypeMask` = 69632, `ProcChance` = 100 WHERE `ID` = 223243;
