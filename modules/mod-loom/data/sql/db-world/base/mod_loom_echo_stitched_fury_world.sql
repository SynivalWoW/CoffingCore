-- mod-loom — Stitched Fury support: link Stitched Leech (200615) to Stitched Frenzy (200614).
-- From the CoffingQuest_Echoes bundle (echo_stitched_fury.sql). The echo-engine ROWS for 200613
-- (HOLD_LOW_HP) + 200615 (5% leech, k_proc=0.05) are folded into mod_loom_echo_effects via the
-- generator (echo_specs_4 -> gen_echo_effects_from_specs.py); only the core spell_linked_spell glue
-- lives here. type=2 = apply spell_effect aura while spell_trigger aura is present (removed together).
--
-- ⚠ STILL NEEDS A Spell.dbc OVERLAY EDIT (client + server, NOT in any SQL — see report):
--   200614 "Stitched Frenzy": infinite duration (DurationIndex 21) + 3 effects — Aura 192 haste,
--          Aura 79 (misc 127) damage%, Aura 42 PROC_TRIGGER_SPELL -> 39182 Windfury (ProcChance 25,
--          ProcFlags = melee swing). The HOLD_LOW_HP echo holds it <25% HP, releases >=80%.
--   200615 "Stitched Leech": ProcFlags = DONE_HIT (spell+melee) so the echo PROC path fires.
INSERT IGNORE INTO `spell_linked_spell` (`spell_trigger`,`spell_effect`,`type`,`comment`) VALUES
 (200614, 200615, 2, 'Stitched Frenzy applies Stitched Leech while active');
