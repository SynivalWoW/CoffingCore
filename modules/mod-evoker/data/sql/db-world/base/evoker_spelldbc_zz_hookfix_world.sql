-- CoffingQuest — mod-evoker: spell_dbc hook-shape fixes (zz: loads after gap-fill)
-- Tree: Evoker (Mage, ev)
-- Corrective UPDATEs for pre-existing OLD-GENERATION spell_dbc rows
-- (generic "Worldsoul Node" stat stubs / v1 passive placeholders) whose
-- effect shape did not match the C++ script's Register() hooks
-- (worldserver boot: "did not match dbc effect data", ws_verify_final.log).
-- Smallest targeted column change per spell; names/bp kept where they
-- still encode the talent's design knob. Authored 2026-07-02 from the
-- module C++ (src/) — one entry per spell:
--
--   205110  spell_ev_obsidian_scales  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +4
--           now: E0 aura 4 DUMMY proc driver, ProcTypeMask 0x100000 TAKEN_DAMAGE, 100% (script rolls 10% + form gate)
--   205111  spell_ev_obsidian_scales  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +8
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x100000, 100% (script rolls 20%)
--   205112  spell_ev_obsidian_scales  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +12
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x100000, 100% (script rolls 30%)
--   205160  spell_ev_living_flame  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +4
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x50000 done-harmful-magic+periodic, 100% (script gates Fire school + crit; DoT applies 205078)
--   205161  spell_ev_living_flame  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +8
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x50000, 100%
--   205162  spell_ev_living_flame  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +12
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x50000, 100%
--   205180  spell_ev_mending_flames  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +4
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x50000 done-harmful-magic+periodic, 100% (script heals lowest-HP ally via 205074)
--   205181  spell_ev_mending_flames  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +8
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x50000, 100%
--   205220  spell_ev_permeating_chill  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +4
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x50000 done-harmful-magic+periodic, 100% (script applies 205079 at -25)
--   205221  spell_ev_permeating_chill  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +8
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x50000, 100% (script applies 205079 at -50)
--   205250  spell_ev_hover  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +4
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x11000 harmful-spell-cast (matches the authored Essence 205003 convention), 100% (script: form gate, 50% roll, 8s ICD)
--   205251  spell_ev_hover  [OnEffectProc E0 AuraName=4]
--           was: Worldsoul stat stub: E0 aura 29 MOD_STAT stam +8
--           now: E0 aura 4 DUMMY, ProcTypeMask 0x11000, 100% (R2: no roll, 8s ICD)

-- 205110 spell_ev_obsidian_scales
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Obsidian Scales (Rank 1)', `ProcTypeMask` = 1048576, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205110;
-- 205111 spell_ev_obsidian_scales
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Obsidian Scales (Rank 2)', `ProcTypeMask` = 1048576, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205111;
-- 205112 spell_ev_obsidian_scales
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Obsidian Scales (Rank 3)', `ProcTypeMask` = 1048576, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205112;
-- 205160 spell_ev_living_flame
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Living Flame (Rank 1)', `ProcTypeMask` = 327680, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205160;
-- 205161 spell_ev_living_flame
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Living Flame (Rank 2)', `ProcTypeMask` = 327680, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205161;
-- 205162 spell_ev_living_flame
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Living Flame (Rank 3)', `ProcTypeMask` = 327680, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205162;
-- 205180 spell_ev_mending_flames
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Mending Flames (Rank 1)', `ProcTypeMask` = 327680, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205180;
-- 205181 spell_ev_mending_flames
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Mending Flames (Rank 2)', `ProcTypeMask` = 327680, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205181;
-- 205220 spell_ev_permeating_chill
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Permeating Chill (Rank 1)', `ProcTypeMask` = 327680, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205220;
-- 205221 spell_ev_permeating_chill
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Permeating Chill (Rank 2)', `ProcTypeMask` = 327680, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205221;
-- 205250 spell_ev_hover
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Hover (Rank 1)', `ProcTypeMask` = 69632, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205250;
-- 205251 spell_ev_hover
UPDATE `spell_dbc` SET `Name_Lang_enUS` = 'Hover (Rank 2)', `ProcTypeMask` = 69632, `ProcChance` = 100, `EffectAura_1` = 4, `EffectBasePoints_1` = 0, `EffectMiscValue_1` = 0, `EffectDieSides_1` = 1 WHERE `ID` = 205251;
