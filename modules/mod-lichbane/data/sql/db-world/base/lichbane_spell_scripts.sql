-- CoffingQuest — mod-lichbane
-- spell_script_names bindings: attach each Lichbane spell ID to its
-- C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the loader;
-- the spell_id -> ScriptName link lives in this table, and the ScriptName
-- MUST equal the C++ class name, e.g. 'spell_lb_form').
--
-- Multi-rank talents bind EVERY rank to the one shared script; the script
-- scales its effect from that rank's BasePoints (stored as the aura's stack
-- amount) at runtime.
--
-- Pure-DBC talents carry NO row here (their whole effect is a DBC aura):
--   Frostfever Mastery  (226101-226105)  +frost/shadow damage %
--   Necrotic Resilience (226111-226113)  -damage taken %
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities + helper(s)
    226001, 226002, 226003, 226005, 226006, 226007, 226009, 226071,
    -- Glacial Spike (T3)
    226121, 226122,
    -- Permafrost (T4) + slow helper
    226131, 226132, 226133, 226072,
    -- Unholy Vigor (T4)
    226141, 226142, 226143, 226144, 226145,
    -- Soul Harvest (T5)
    226151, 226152, 226153,
    -- Deathchill (T5)
    226161, 226162, 226163,
    -- Bone Shield Mastery (T5)
    226171, 226172, 226173,
    -- Empowered Rime — Mastery (T6)
    226181, 226182, 226183,
    -- Chillblains (T6) + AoE slow helper
    226191, 226192, 226193, 226073,
    -- Necrotic Aegis (T6)
    226201, 226202, 226203,
    -- Eternal Frost (T7)
    226211, 226212, 226213, 226214, 226215
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Lichbane_core.cpp) =====
(226001, 'spell_lb_form'),
(226003, 'spell_lb_rime_conduit'),
(226002, 'spell_lb_frost_lance'),
(226005, 'spell_lb_shadow_reaper'),
(226006, 'spell_lb_bone_armor'),
(226071, 'spell_lb_bone_shield_buff'),
(226007, 'spell_lb_howling_blast'),
(226009, 'spell_lb_soul_reaper'),

-- ===== Capstones / passives (Lichbane_capstones.cpp) =====
-- Glacial Spike (226121-226122)
(226121, 'spell_lb_glacial_spike'),
(226122, 'spell_lb_glacial_spike'),
-- Permafrost (226131-226133)
(226131, 'spell_lb_permafrost'),
(226132, 'spell_lb_permafrost'),
(226133, 'spell_lb_permafrost'),
-- Permafrost slow debuff (226072) — hidden helper
(226072, 'spell_lb_permafrost_slow'),
-- Unholy Vigor (226141-226145)
(226141, 'spell_lb_unholy_vigor'),
(226142, 'spell_lb_unholy_vigor'),
(226143, 'spell_lb_unholy_vigor'),
(226144, 'spell_lb_unholy_vigor'),
(226145, 'spell_lb_unholy_vigor'),
-- Soul Harvest (226151-226153) — marker; logic in PlayerScript
(226151, 'spell_lb_soul_harvest'),
(226152, 'spell_lb_soul_harvest'),
(226153, 'spell_lb_soul_harvest'),
-- Deathchill (226161-226163)
(226161, 'spell_lb_deathchill'),
(226162, 'spell_lb_deathchill'),
(226163, 'spell_lb_deathchill'),
-- Bone Shield Mastery (226171-226173) — marker; read by Bone Armor
(226171, 'spell_lb_bone_mastery'),
(226172, 'spell_lb_bone_mastery'),
(226173, 'spell_lb_bone_mastery'),
-- Empowered Rime — Mastery (226181-226183) — marker; CD via DBC, effect via core
(226181, 'spell_lb_empowered_rime'),
(226182, 'spell_lb_empowered_rime'),
(226183, 'spell_lb_empowered_rime'),
-- Chillblains (226191-226193)
(226191, 'spell_lb_chillblains'),
(226192, 'spell_lb_chillblains'),
(226193, 'spell_lb_chillblains'),
-- Chillblains AoE slow (226073) — hidden helper
(226073, 'spell_lb_chillblains_aoe'),
-- Necrotic Aegis (226201-226203)
(226201, 'spell_lb_necrotic_aegis'),
(226202, 'spell_lb_necrotic_aegis'),
(226203, 'spell_lb_necrotic_aegis'),
-- Eternal Frost (226211-226215)
(226211, 'spell_lb_eternal_frost'),
(226212, 'spell_lb_eternal_frost'),
(226213, 'spell_lb_eternal_frost'),
(226214, 'spell_lb_eternal_frost'),
(226215, 'spell_lb_eternal_frost');
