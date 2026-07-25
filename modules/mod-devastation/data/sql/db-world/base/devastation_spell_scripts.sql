-- CoffingQuest — mod-devastation
-- spell_script_names bindings: attach each Devastation spell ID to its
-- C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the
-- loader; the spell_id -> ScriptName link lives in this table).
--
-- Multi-rank passives bind every rank to the one shared script (the
-- script scales its effect from the rank's BasePoints at runtime).
--
-- Pure-DBC passives are intentionally NOT listed here:
--   Molten Might (220101-220105)        — flat +dmg% stat aura (DBC)
--   Blazing Armor (220111-220113)       — flat +armor% stat aura (DBC)
--   Burning Rage (220141-220143)        — read by spell_dv_core (no own script)
--   Incinerating Strikes (220221-220225)— read by spell_dv_molten_breath / +fire% (DBC)
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities / helpers
    220001, 220002, 220003, 220004, 220005, 220006, 220007, 220009,
    220070, 220071, 220074, 220076, 220078,
    -- Cinderflesh (220131-220133)
    220131, 220132, 220133,
    -- Magma Plating (220161-220163)
    220161, 220162, 220163,
    -- Searing Rage (220171-220175)
    220171, 220172, 220173, 220174, 220175,
    -- Sundering Crack (220181-220182)
    220181, 220182,
    -- Crippling Cinders (220191-220193)
    220191, 220192, 220193,
    -- Tectonic Surge (220211-220213)
    220211, 220212, 220213,
    -- Molten Mastery (220241-220243)
    220241, 220242, 220243,
    -- Worldbreaker (220261-220263)
    220261, 220262, 220263
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Devastation_core.cpp) =====
(220001, 'spell_dv_form'),
(220003, 'spell_dv_core'),
(220004, 'spell_dv_stack'),
(220002, 'spell_dv_molten_slam'),
(220005, 'spell_dv_earth_render'),
(220006, 'spell_dv_molten_breath'),
(220007, 'spell_dv_cataclysm_leap'),
(220009, 'spell_dv_capstone'),

-- ===== Helpers (Devastation_capstones.cpp) =====
(220070, 'spell_dv_molten_armor'),
(220074, 'spell_dv_sunder_debuff'),
(220071, 'spell_dv_cinder_dot'),
(220076, 'spell_dv_lava_pool'),
(220078, 'spell_dv_elementium_dr'),

-- ===== Talent passives (Devastation_capstones.cpp) =====
-- Cinderflesh (220131-220133)
(220131, 'spell_dv_cinderflesh'),
(220132, 'spell_dv_cinderflesh'),
(220133, 'spell_dv_cinderflesh'),
-- Magma Plating (220161-220163)
(220161, 'spell_dv_magma_plating'),
(220162, 'spell_dv_magma_plating'),
(220163, 'spell_dv_magma_plating'),
-- Searing Rage (220171-220175) — marker, read by spell_dv_stack
(220171, 'spell_dv_searing_rage'),
(220172, 'spell_dv_searing_rage'),
(220173, 'spell_dv_searing_rage'),
(220174, 'spell_dv_searing_rage'),
(220175, 'spell_dv_searing_rage'),
-- Sundering Crack (220181-220182)
(220181, 'spell_dv_sundering_crack'),
(220182, 'spell_dv_sundering_crack'),
-- Crippling Cinders (220191-220193)
(220191, 'spell_dv_crippling_cinders'),
(220192, 'spell_dv_crippling_cinders'),
(220193, 'spell_dv_crippling_cinders'),
-- Tectonic Surge (220211-220213)
(220211, 'spell_dv_tectonic_surge'),
(220212, 'spell_dv_tectonic_surge'),
(220213, 'spell_dv_tectonic_surge'),
-- Molten Mastery (220241-220243) — Capstone Mastery marker (DBC modifiers)
(220241, 'spell_dv_molten_mastery'),
(220242, 'spell_dv_molten_mastery'),
(220243, 'spell_dv_molten_mastery'),
-- Worldbreaker (220261-220263) — marker, read by core/leap
(220261, 'spell_dv_worldbreaker'),
(220262, 'spell_dv_worldbreaker'),
(220263, 'spell_dv_worldbreaker');
