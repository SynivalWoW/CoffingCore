-- CoffingQuest — mod-elune
-- spell_script_names bindings for the "Elune's Wrath" Druid 4th tree.
-- Attaches each scripted spell ID to its C++ SpellScript/AuraScript class.
-- REQUIRED — without these rows the module's scripts never run
-- (RegisterSpellScript only registers the loader; the spell_id -> ScriptName
-- link lives in this table).
--
-- Multi-rank passives bind every rank to the one shared script (the script
-- scales its effect from the rank's BasePoints / stack amount at runtime).
-- Active abilities bind BOTH the canonical ability id and the talent rank id
-- that learns it, so either entry point runs the same logic.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities + helpers
    223001, 223002, 223003, 223004, 223005, 223006, 223007, 223009,
    223076,
    -- Talent rank spells that carry scripts
    223105, 223113, 223125,
    223131, 223143, 223153,
    223161, 223173, 223183,
    223191, 223203, 223212,
    223221, 223231, 223243,
    223255, 223263,
    223271,
    223101, 223102, 223103, 223104,
    223111, 223112,
    223121, 223122, 223123, 223124,
    223141, 223142,
    223151, 223152,
    223171, 223172,
    223181, 223182,
    223201, 223202,
    223211,
    223241, 223242,
    223251, 223252, 223253, 223254,
    223261, 223262
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Elune_core.cpp) =====
(223001, 'spell_el_form'),
(223004, 'spell_el_eclipse'),
-- Eclipse Tide core passive (base id + rank)
(223003, 'spell_el_eclipse_tide'),
(223161, 'spell_el_eclipse_tide'),
-- Starsurge active (base id + rank)
(223002, 'spell_el_starsurge'),
(223131, 'spell_el_starsurge'),
-- Moonfire active (base id + rank)
(223007, 'spell_el_moonfire'),
(223231, 'spell_el_moonfire'),
-- Wrath of Elune channel (base id + rank)
(223005, 'spell_el_wrath_of_elune'),
(223191, 'spell_el_wrath_of_elune'),
-- Starfall active (base id + rank)
(223006, 'spell_el_starfall'),
(223221, 'spell_el_starfall'),

-- ===== Capstones / passives (Elune_capstones.cpp) =====
-- Nature's Grace (223151-223153)
(223151, 'spell_el_natures_grace'),
(223152, 'spell_el_natures_grace'),
(223153, 'spell_el_natures_grace'),
-- Owlkin Frenzy (223181-223183)
(223181, 'spell_el_owlkin_frenzy'),
(223182, 'spell_el_owlkin_frenzy'),
(223183, 'spell_el_owlkin_frenzy'),
-- Moonkin Aura (223171-223173)
(223171, 'spell_el_moonkin_aura'),
(223172, 'spell_el_moonkin_aura'),
(223173, 'spell_el_moonkin_aura'),
-- Genesis (223141-223143)
(223141, 'spell_el_genesis'),
(223142, 'spell_el_genesis'),
(223143, 'spell_el_genesis'),
-- Sunfire (223211-223212)
(223211, 'spell_el_sunfire'),
(223212, 'spell_el_sunfire'),
-- Celestial Focus (223241-223243)
(223241, 'spell_el_celestial_focus'),
(223242, 'spell_el_celestial_focus'),
(223243, 'spell_el_celestial_focus'),
-- Lunar Guidance (223101-223105) — marker
(223101, 'spell_el_lunar_guidance'),
(223102, 'spell_el_lunar_guidance'),
(223103, 'spell_el_lunar_guidance'),
(223104, 'spell_el_lunar_guidance'),
(223105, 'spell_el_lunar_guidance'),
-- Gale Winds (223201-223203) — marker (read by Starfall)
(223201, 'spell_el_gale_winds'),
(223202, 'spell_el_gale_winds'),
(223203, 'spell_el_gale_winds'),
-- Moonfury (223251-223255) — marker
(223251, 'spell_el_moonfury'),
(223252, 'spell_el_moonfury'),
(223253, 'spell_el_moonfury'),
(223254, 'spell_el_moonfury'),
(223255, 'spell_el_moonfury'),
-- Lunar Mastery (223261-223263) — capstone Mastery marker
(223261, 'spell_el_lunar_mastery'),
(223262, 'spell_el_lunar_mastery'),
(223263, 'spell_el_lunar_mastery'),
-- Celestial Alignment capstone (base id + rank)
(223009, 'spell_el_celestial_alignment'),
(223271, 'spell_el_celestial_alignment'),
-- Lunar Shield absorb helper (223076)
(223076, 'spell_el_lunar_shield');
