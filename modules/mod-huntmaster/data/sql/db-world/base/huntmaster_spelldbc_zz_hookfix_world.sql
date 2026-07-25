-- CoffingQuest — mod-huntmaster: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Huntmaster (Hunter, hm)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   202001  spell_hm_predator  [OnEffectProc+AfterEffectRemove E0 AuraName 42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive aspect: E0 aura 42 PROC_TRIGGER_SPELL -> 202060 (script intercepts + cycles 202060/61/62); procs on done ranged auto+ability
--   202002  spell_hm_pack_leader  [Apply+Remove+DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive aspect: E0 aura 4 DUMMY; script drives its own 2s periodic (CalcPeriodic) and casts 202070 on allies
--   202003  spell_hm_prey_drive  [OnEffectProc E0 AuraName 42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4
--           now: passive proc driver: E0 aura 42 -> triggers 202004 (script PreventDefaultAction()s and stacks 202004 manually); done ranged, 100%
--   202005  spell_hm_kill_command  [OnEffectHitTarget E0 Name 2 (SpellScript)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4, passive/self
--           now: active strike: E0 effect 2 SCHOOL_DAMAGE on enemy, base 200 (core comment: 'DBC has SCHOOL_DAMAGE with base 200 (stored 199)'; script overwrites with 200% pet AP), 30yd, 30s CD (conservative — Pack Tactics -2s/pet-crit and Apex-on-reset only matter with a real CD)
--   202006  spell_hm_coordinated_strike  [OnEffectHitTarget E0 Name 121 (SpellScript)]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4, passive/self
--           now: active strike: E0 effect 121 NORMALIZED_WEAPON_DMG on enemy (bp0=0, template convention; the '120% weapon dmg' flavour is approximated — pet half is script-dealt), 30yd so the hunter can use it at range, 10s CD (conservative; Thrill of the Hunt resets it)
--   202007  spell_hm_wild_fury  [AfterEffectApply+AfterEffectRemove E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4, permanent
--           now: active 10s self buff (core comment: 'for 10s'): E0 aura 4 DUMMY; script buffs pet (202071) + sets the guaranteed-proc flag; 60s CD (conservative; Thrill of the Hunt resets it)
--   202009  spell_hm_alpha_strike  [Apply+Remove+OnEffectPeriodic E0 AuraName 226]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +4, permanent
--           now: active channel-style self aura: E0 aura 226 PERIODIC_DUMMY, 500ms period / 3s (core comment: '500ms ticks, 6 shots over 3s'), 2min CD (51-pt capstone, conservative)
--   202105  spell_hm_keen_senses_r5  [AfterEffectApply+AfterEffectRemove E0 AuraName 138]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +20
--           now: passive talent: E0 aura 138 MOD_MELEE_HASTE +5 self (R5 of 5 -> 1%/rank, conservative; the real R5 payoff is the scripted 202081 ArP helper)
--   202113  spell_hm_tracker_r3  [AfterEffectRemove+DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 54]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive talent: E0 aura 54 MOD_HIT_CHANCE +3 self (R3 of 3 -> 1%/rank, conservative); script adds its own 2s periodic to mirror +hit to the pet via 202079
--   202122  spell_hm_survivalist_r2  [AfterEffectApply+AfterEffectRemove E0 AuraName 137]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive talent: E0 aura 137 MOD_TOTAL_STAT_PERCENTAGE misc 2 (Stamina) +6% (R2 of 2 -> 3%/rank, WotLK-Survivalist-scale, conservative); script adds the 202080 crit helper
--   202133  spell_hm_pack_tactics_r3  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver: E0 aura 4 DUMMY; CheckProc filters to pet crits, handler shaves 2s off Kill Command CD; mask = done melee+ranged (340), 100%
--   202143  spell_hm_hunting_party_r3  [OnEffectProc E0 AuraName 42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver: E0 aura 42 -> triggers 57669 Replenishment (script does NOT PreventDefaultAction, so the default trigger must be real; 57669 is the stock WotLK Hunting Party/Replenishment payload) + handler heals pet 1% max HP; done ranged, 100%
--   202155  spell_hm_lethal_shots_r5  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +20
--           now: passive proc driver: E0 aura 4 DUMMY; CheckProc filters to crits, handler applies the 202072 bleed (10% of crit over 6s); done ranged, 100%
--   202165  spell_hm_apex_pred_r5  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +20
--           now: passive talent: E0 aura 4 DUMMY; script forces a 1s periodic keep-alive (real pet-proc logic lives in hm_apex_pred_unit_script)
--   202182  spell_hm_bestial_bond_r2  [AfterEffectRemove+DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive talent: E0 aura 4 DUMMY; script 2s periodic mirrors 15% player armor to pet via 202082
--   202193  spell_hm_quick_reflexes_r3  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver: E0 aura 4 DUMMY; CheckProc filters PROC_HIT_DODGE (dodge only happens on taken melee -> mask 40), handler casts 202074 speed buff; 100%
--   202203  spell_hm_marksman_r3  [OnEffectProc E0 AuraName 79]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive talent + proc driver: E0 aura 79 MOD_DAMAGE_PERCENT_DONE misc 1 (physical/ranged) +3% (R3 of 3 -> 1%/rank, conservative); CheckProc rolls the 5% double-damage; done ranged, 100%
--   202213  spell_hm_imp_pack_leader_r3  [AfterEffectApply+AfterEffectRemove E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive talent: E0 aura 4 DUMMY; Apply summons the 2 extra pack pets (NPC 800100), Remove despawns them
--   202242  spell_hm_ferocious_insp_r2  [AfterEffectApply E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive talent: E0 aura 4 DUMMY; Apply touches party movement speed
--   202253  spell_hm_endurance_r3  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive talent: E0 aura 4 DUMMY; script 500ms periodic watches pet CC and casts 202073 immunity (30s ICD)
--   202263  spell_hm_master_tact_r3  [OnEffectProc E0 AuraName 42]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive proc driver: E0 aura 42 with EffectTriggerSpell 0 (no PreventDefaultAction, but the module defines no base 'crit buff' spell to trigger — trigger 0 is silently skipped by the core while OnEffectProc still fires and casts the 202075 haste helper); done ranged, 100%
--   202282  spell_hm_thrill_r2  [OnEffectProc E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive proc driver: E0 aura 4 DUMMY; CheckProc requires DamageInfo + dead victim, so mask = done damage (melee 20 + ranged 320 + harmful spell 69632 = 69972) rather than PROC_FLAG_KILL (kill events carry no DamageInfo and would never pass CheckProc); 100%
--   202303  spell_hm_spirit_bond_r3  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive talent: E0 aura 4 DUMMY; script 2s periodic converts pet overheal into a PW:S(47753) absorb
--   202323  spell_hm_apex_predator_r3  [DoEffectCalcPeriodic+OnEffectPeriodic E0 AuraName 4]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +12
--           now: passive talent: E0 aura 4 DUMMY; script 1s periodic detects KC off-cooldown and applies the 202077 Apex marker
--   202332  spell_hm_symbiotic_r2  [DoEffectCalcAmount+OnEffectAbsorb E0 AuraName 69]
--           was: passive stat stub: E0 aura 29 MOD_STAT stam +8
--           now: passive cheat-death: E0 aura 69 SCHOOL_ABSORB misc 127 (all schools), bp0 0 (CalcAmount forces -1 = unlimited); Absorb handler eats lethal hits and transfers to pet, 3min ICD via 202078

-- 202001 spell_hm_predator
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 202060, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 320, `ProcChance` = 100 WHERE `ID` = 202001;
-- 202002 spell_hm_pack_leader
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202002;
-- 202003 spell_hm_prey_drive
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 202004, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 320, `ProcChance` = 100 WHERE `ID` = 202003;
-- 202005 spell_hm_kill_command
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `RecoveryTime` = 30000, `Effect_1` = 2, `EffectAura_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 199, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6 WHERE `ID` = 202005;
-- 202006 spell_hm_coordinated_strike
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 0, `RangeIndex` = 4, `RecoveryTime` = 10000, `Effect_1` = 121, `EffectAura_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 6 WHERE `ID` = 202006;
-- 202007 spell_hm_wild_fury
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 1, `RecoveryTime` = 60000, `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202007;
-- 202009 spell_hm_alpha_strike
UPDATE `spell_dbc` SET `Attributes` = 0, `DurationIndex` = 27, `RecoveryTime` = 120000, `Effect_1` = 6, `EffectAura_1` = 226, `EffectAuraPeriod_1` = 500, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202009;
-- 202105 spell_hm_keen_senses_r5
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 138, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 4, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202105;
-- 202113 spell_hm_tracker_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 54, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202113;
-- 202122 spell_hm_survivalist_r2
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 137, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 5, `EffectMiscValue_1` = 2, `ImplicitTargetA_1` = 1 WHERE `ID` = 202122;
-- 202133 spell_hm_pack_tactics_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 340, `ProcChance` = 100 WHERE `ID` = 202133;
-- 202143 spell_hm_hunting_party_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 57669, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 320, `ProcChance` = 100 WHERE `ID` = 202143;
-- 202155 spell_hm_lethal_shots_r5
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 320, `ProcChance` = 100 WHERE `ID` = 202155;
-- 202165 spell_hm_apex_pred_r5
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202165;
-- 202182 spell_hm_bestial_bond_r2
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202182;
-- 202193 spell_hm_quick_reflexes_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 40, `ProcChance` = 100 WHERE `ID` = 202193;
-- 202203 spell_hm_marksman_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 79, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 2, `EffectMiscValue_1` = 1, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 320, `ProcChance` = 100 WHERE `ID` = 202203;
-- 202213 spell_hm_imp_pack_leader_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202213;
-- 202242 spell_hm_ferocious_insp_r2
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202242;
-- 202253 spell_hm_endurance_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202253;
-- 202263 spell_hm_master_tact_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 42, `EffectTriggerSpell_1` = 0, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 320, `ProcChance` = 100 WHERE `ID` = 202263;
-- 202282 spell_hm_thrill_r2
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1, `ProcTypeMask` = 69972, `ProcChance` = 100 WHERE `ID` = 202282;
-- 202303 spell_hm_spirit_bond_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202303;
-- 202323 spell_hm_apex_predator_r3
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 4, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `ImplicitTargetA_1` = 1 WHERE `ID` = 202323;
-- 202332 spell_hm_symbiotic_r2
UPDATE `spell_dbc` SET `Effect_1` = 6, `EffectAura_1` = 69, `EffectDieSides_1` = 1, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 127, `ImplicitTargetA_1` = 1 WHERE `ID` = 202332;
