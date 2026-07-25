-- CoffingQuest — mod-windsaber
-- spell_script_names bindings: attach each Windsaber spell ID to its
-- C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the
-- loader; the spell_id -> ScriptName link lives in this table).
--
-- Multi-rank passives bind every rank to the one shared script (the
-- script scales its effect from the rank's BasePoints at runtime).
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core
    240001, 240002, 240003, 240004, 240005, 240006, 240007, 240008, 240009,
    -- Capstones / passives
    240111, 240112, 240113,
    240131, 240132, 240133,
    240191, 240192, 240193, 240194, 240195,
    240211, 240212, 240213,
    240073,
    240241, 240242,
    240261, 240262,
    240291, 240292, 240293,
    240171, 240172, 240173,
    240311, 240312, 240313,
    240221, 240222,
    240181, 240182,
    240071,
    240301, 240302,
    240251, 240252, 240253, 240254, 240255
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Windsaber_core.cpp) =====
(240001, 'spell_ws_form'),
(240002, 'spell_ws_windstrike'),
(240003, 'spell_ws_gale_force'),
(240004, 'spell_ws_gale_force_buff'),
(240005, 'spell_ws_zephyr_rush'),
(240006, 'spell_ws_windfury_claws'),
(240007, 'spell_ws_elemental_convergence'),       -- SpellScript half
(240007, 'spell_ws_elemental_convergence_aura'),  -- AuraScript half (channel ticks)
(240008, 'spell_ws_vortex'),
(240009, 'spell_ws_storm_surge'),

-- ===== Capstones / passives (Windsaber_capstones.cpp) =====
-- Primal Gust (240111-240113)
(240111, 'spell_ws_primal_gust'),
(240112, 'spell_ws_primal_gust'),
(240113, 'spell_ws_primal_gust'),
-- Howling Winds (240131-240133)
(240131, 'spell_ws_howling_winds'),
(240132, 'spell_ws_howling_winds'),
(240133, 'spell_ws_howling_winds'),
-- Typhoon Slash (240191-240195)
(240191, 'spell_ws_typhoon_slash'),
(240192, 'spell_ws_typhoon_slash'),
(240193, 'spell_ws_typhoon_slash'),
(240194, 'spell_ws_typhoon_slash'),
(240195, 'spell_ws_typhoon_slash'),
-- Storm's Embrace (240211-240213)
(240211, 'spell_ws_storms_embrace'),
(240212, 'spell_ws_storms_embrace'),
(240213, 'spell_ws_storms_embrace'),
-- Cyclone Fury buff (240073) — hidden helper
(240073, 'spell_ws_cyclone_fury_buff'),
-- Gust Barrier (240241-240242)
(240241, 'spell_ws_gust_barrier'),
(240242, 'spell_ws_gust_barrier'),
-- Wind's Favor (240261-240262) — marker aura
(240261, 'spell_ws_winds_favor'),
(240262, 'spell_ws_winds_favor'),
-- Eternal Tempest (240291-240293)
(240291, 'spell_ws_eternal_tempest'),
(240292, 'spell_ws_eternal_tempest'),
(240293, 'spell_ws_eternal_tempest'),
-- Eye of the Storm (240171-240173)
(240171, 'spell_ws_eye_of_storm'),
(240172, 'spell_ws_eye_of_storm'),
(240173, 'spell_ws_eye_of_storm'),
-- Tempest Mastery (240311-240313) — marker aura
(240311, 'spell_ws_tempest_mastery'),
(240312, 'spell_ws_tempest_mastery'),
(240313, 'spell_ws_tempest_mastery'),
-- Maelstrom Prowess (240221-240222) — marker aura
(240221, 'spell_ws_maelstrom_prowess'),
(240222, 'spell_ws_maelstrom_prowess'),
-- Shredding Gale talent (240181-240182)
(240181, 'spell_ws_shredding_gale'),
(240182, 'spell_ws_shredding_gale'),
-- Shredding Gale debuff (240071) — hidden helper
(240071, 'spell_ws_shredding_gale_debuff'),
-- Wind Walker (240301-240302) — marker aura
(240301, 'spell_ws_wind_walker'),
(240302, 'spell_ws_wind_walker'),
-- Stormcaller's Wrath (240251-240255) — marker aura
(240251, 'spell_ws_stormcaller'),
(240252, 'spell_ws_stormcaller'),
(240253, 'spell_ws_stormcaller'),
(240254, 'spell_ws_stormcaller'),
(240255, 'spell_ws_stormcaller');
