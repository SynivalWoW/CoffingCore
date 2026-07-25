-- CoffingQuest — mod-voidbrute
-- spell_script_names bindings: attach each scripted Void Brute spell ID to
-- its C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the loader;
-- the spell_id -> ScriptName link lives in this table).
--
-- Multi-rank talents that carry C++ logic bind EVERY rank to the one shared
-- script; the script scales its effect from the rank's BasePoints / stack
-- count at runtime.  Pure-DBC passives (Void-Touched, Brutish Vigor, Unholy
-- Sinew, Creeping Dread, Dread Harvest, Virulent Brand, Shadow Weaving,
-- Engulfing-Dread talent, Relentless Void, Voidheart talent gate) need NO row
-- here — their behaviour is entirely DBC aura effects.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities + helpers with scripts
    228001, 228002, 228003, 228004, 228005, 228006, 228009,
    228072, 228075, 228076,
    -- Malevolence (228151-228153)
    228151, 228152, 228153,
    -- Shadowflame Coating (228171-228173)
    228171, 228172, 228173,
    -- Soul Leech (228201-228203)
    228201, 228202, 228203,
    -- Void Barrier talent (228211-228212)
    228211, 228212,
    -- Dark Pact (228231-228232)
    228231, 228232,
    -- Void Mastery (228241-228243)
    228241, 228242, 228243
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (VoidBrute_core.cpp) =====
(228001, 'spell_vb_form'),
(228003, 'spell_vb_void_surge'),
(228002, 'spell_vb_void_smash'),
(228004, 'spell_vb_void_brand'),
(228072, 'spell_vb_void_brand_dot'),
(228005, 'spell_vb_dread_drain'),        -- SpellScript half (cast: consume bar)
(228005, 'spell_vb_dread_drain_aura'),   -- AuraScript half (channel ticks)
(228006, 'spell_vb_corrupting_howl'),

-- ===== Capstones / talents (VoidBrute_capstones.cpp) =====
-- Voidheart Eruption capstone (228009): SpellScript + channel AuraScript
(228009, 'spell_vb_voidheart_eruption'),
(228009, 'spell_vb_voidheart_eruption_aura'),
-- Helper auras
(228075, 'spell_vb_void_barrier_shield'),
(228076, 'spell_vb_engulfing_dread'),
-- Malevolence (228151-228153) — marker read by Void Smash
(228151, 'spell_vb_malevolence'),
(228152, 'spell_vb_malevolence'),
(228153, 'spell_vb_malevolence'),
-- Shadowflame Coating (228171-228173)
(228171, 'spell_vb_shadowflame'),
(228172, 'spell_vb_shadowflame'),
(228173, 'spell_vb_shadowflame'),
-- Soul Leech (228201-228203)
(228201, 'spell_vb_soul_leech'),
(228202, 'spell_vb_soul_leech'),
(228203, 'spell_vb_soul_leech'),
-- Void Barrier talent (228211-228212)
(228211, 'spell_vb_void_barrier'),
(228212, 'spell_vb_void_barrier'),
-- Dark Pact (228231-228232)
(228231, 'spell_vb_dark_pact'),
(228232, 'spell_vb_dark_pact'),
-- Void Mastery (228241-228243) — marker read by capstone tick
(228241, 'spell_vb_void_mastery'),
(228242, 'spell_vb_void_mastery'),
(228243, 'spell_vb_void_mastery');
