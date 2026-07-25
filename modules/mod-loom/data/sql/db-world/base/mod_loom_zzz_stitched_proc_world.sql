-- mod-loom — Stitched Leech (200615) spell_proc OVERRIDE.
-- The generated mod_loom_zz_spell_proc_world.sql carries 200615 with ProcFlags=2 (PROC_FLAG_KILL — its
-- stale custom_spells ProcTypeMask), so the leech would only proc on a KILL. The redesign procs on
-- DAMAGE DONE. This loads AFTER (zzz_ > zz_) and rewrites 200615 with the done-damage mask 69652
-- (0x11014 = melee-auto + melee-class spell + none-neg + magic-neg), mirroring the 200615 Spell.dbc
-- ProcTypeMask in mod_loom_echo_dbc_overrides_world.sql. SpellPhaseMask=2 is required (69652 carries
-- REQ_SPELL_PHASE bits); Chance=100 — the echo engine's k_proc=0.05 does the actual 5% self-heal.
-- spell_proc loads at worldserver STARTUP — RESTART (or `.reload spell_proc`) after import.
DELETE FROM `spell_proc` WHERE `SpellId` = 200615;
INSERT INTO `spell_proc`
  (`SpellId`,`SchoolMask`,`SpellFamilyName`,`SpellFamilyMask0`,`SpellFamilyMask1`,`SpellFamilyMask2`,`ProcFlags`,`SpellTypeMask`,`SpellPhaseMask`,`HitMask`,`AttributesMask`,`DisableEffectsMask`,`ProcsPerMinute`,`Chance`,`Cooldown`,`Charges`) VALUES
  (200615,0,0,0,0,0,69652,0,2,0,0,0,0,100,0,0);
