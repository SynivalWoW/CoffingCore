-- CoffingQuest — mod-mawsworn
-- spell_script_names bindings: attach each Mawsworn spell ID to its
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
    -- Core abilities
    225001, 225002, 225003, 225005, 225006, 225009,
    -- Helper spells
    225070, 225072, 225075, 225076, 225077, 225078, 225079, 225080,
    -- Tier 1
    225101, 225102, 225103,
    225111, 225112, 225113,
    225121, 225122,
    -- Tier 2
    225131, 225132, 225133,
    225141, 225142, 225143,
    225151, 225152,
    225161, 225162, 225163,
    -- Tier 3
    225171, 225172, 225173,
    -- Tier 4
    225181, 225182, 225183,
    225191, 225192,
    225201, 225202, 225203,
    -- Tier 5
    225211, 225212, 225213,
    225221, 225222, 225223,
    225231, 225232, 225233,
    -- Tier 6
    225241, 225242, 225243,
    225251, 225252, 225253
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Mawsworn_core.cpp) =====
(225001, 'spell_mw_form'),
(225003, 'spell_mw_dominion'),
(225070, 'spell_mw_dominion_stack'),
(225002, 'spell_mw_soulrend'),
(225005, 'spell_mw_domination_chains'),
(225006, 'spell_mw_shadow_shackles'),
(225009, 'spell_mw_maw_of_damnation'),

-- ===== Capstones / passives (Mawsworn_capstones.cpp) =====
-- Runic Siphon DoT helper (225072)
(225072, 'spell_mw_runic_siphon_dot'),
-- Runic Siphon talent (225141-225143)
(225141, 'spell_mw_runic_siphon'),
(225142, 'spell_mw_runic_siphon'),
(225143, 'spell_mw_runic_siphon'),
-- Grave Strength (225111-225113)
(225111, 'spell_mw_grave_strength'),
(225112, 'spell_mw_grave_strength'),
(225113, 'spell_mw_grave_strength'),
-- Shadowed Resolve (225131-225133)
(225131, 'spell_mw_shadowed_resolve'),
(225132, 'spell_mw_shadowed_resolve'),
(225133, 'spell_mw_shadowed_resolve'),
-- Cruel Bindings (225101-225103) — marker aura
(225101, 'spell_mw_cruel_bindings'),
(225102, 'spell_mw_cruel_bindings'),
(225103, 'spell_mw_cruel_bindings'),
-- Plagued Chains talent (225121-225122) — marker aura
(225121, 'spell_mw_plagued_chains'),
(225122, 'spell_mw_plagued_chains'),
-- Plagued Chains disease (225075)
(225075, 'spell_mw_plague_chains_dot'),
-- Tormentor talent (225151-225152) — marker aura
(225151, 'spell_mw_tormentor'),
(225152, 'spell_mw_tormentor'),
-- Tormentor crit buff (225076)
(225076, 'spell_mw_tormentor_buff'),
-- Anguish (225161-225163)
(225161, 'spell_mw_anguish'),
(225162, 'spell_mw_anguish'),
(225163, 'spell_mw_anguish'),
-- Unyielding Grasp (225171-225173) — marker aura
(225171, 'spell_mw_unyielding_grasp'),
(225172, 'spell_mw_unyielding_grasp'),
(225173, 'spell_mw_unyielding_grasp'),
-- Dominating Will (225181-225183) — marker aura
(225181, 'spell_mw_dominating_will'),
(225182, 'spell_mw_dominating_will'),
(225183, 'spell_mw_dominating_will'),
-- Chains of Servitude (225191-225192) — marker aura
(225191, 'spell_mw_chains_servitude'),
(225192, 'spell_mw_chains_servitude'),
-- Maw-Forged Plate (225201-225203)
(225201, 'spell_mw_mawforged_plate'),
(225202, 'spell_mw_mawforged_plate'),
(225203, 'spell_mw_mawforged_plate'),
-- Maw-Forged shield (225077)
(225077, 'spell_mw_mawforged_shield'),
-- Dreadlord's Might (225211-225213)
(225211, 'spell_mw_dreadlord_might'),
(225212, 'spell_mw_dreadlord_might'),
(225213, 'spell_mw_dreadlord_might'),
-- Dreadlord's Might buff (225080)
(225080, 'spell_mw_dreadlord_buff'),
-- Shadow Glut (225221-225223)
(225221, 'spell_mw_shadow_glut'),
(225222, 'spell_mw_shadow_glut'),
(225223, 'spell_mw_shadow_glut'),
-- Soul Reaper (225231-225233)
(225231, 'spell_mw_soul_reaper'),
(225232, 'spell_mw_soul_reaper'),
(225233, 'spell_mw_soul_reaper'),
-- Soul Reaper nuke (225079)
(225079, 'spell_mw_soul_reaper_nuke'),
-- Dominator's Mastery (225241-225243) — marker aura (Capstone Mastery)
(225241, 'spell_mw_dominators_mastery'),
(225242, 'spell_mw_dominators_mastery'),
(225243, 'spell_mw_dominators_mastery'),
-- Eternal Torment talent (225251-225253) — marker aura
(225251, 'spell_mw_eternal_torment'),
(225252, 'spell_mw_eternal_torment'),
(225253, 'spell_mw_eternal_torment'),
-- Eternal Torment strength buff (225078)
(225078, 'spell_mw_eternal_torment_buff');
