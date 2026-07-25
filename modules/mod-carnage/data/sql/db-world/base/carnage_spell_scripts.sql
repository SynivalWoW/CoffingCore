-- CoffingQuest — mod-carnage
-- spell_script_names bindings: attach each Carnage spell ID to its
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
    241001, 241002, 241003, 241004, 241005, 241006, 241008, 241009, 241010,
    -- Rampage Mastery (all ranks)
    241311, 241312, 241313,
    -- Capstones / passives
    241121, 241122,
    241131, 241132, 241133,
    241181, 241182,
    241221, 241222, 241223, 241224, 241225,
    241007,
    241241, 241242, 241243,
    241271, 241272, 241273,
    241301, 241302, 241303,
    241073,
    241075,
    241251, 241252,
    241161, 241162,
    241321, 241322, 241323
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Carnage_core.cpp) =====
(241001, 'spell_cg_form'),
(241002, 'spell_cg_rending_claws'),       -- SpellScript half
(241002, 'spell_cg_rending_claws_aura'),  -- AuraScript half (bleed tick tracker)
(241003, 'spell_cg_bloodlust_frenzy'),
(241004, 'spell_cg_frenzy_buff'),
(241005, 'spell_cg_eviscerating_maul'),
(241006, 'spell_cg_blood_frenzy'),
(241008, 'spell_cg_bloodbath'),
(241009, 'spell_cg_warlords_command'),
(241010, 'spell_cg_primal_rampage'),
-- Rampage Mastery (241311-241313) — marker aura, all ranks
(241311, 'spell_cg_rampage_mastery'),
(241312, 'spell_cg_rampage_mastery'),
(241313, 'spell_cg_rampage_mastery'),

-- ===== Capstones / passives (Carnage_capstones.cpp) =====
-- Scent of Blood (241121-241122)
(241121, 'spell_cg_scent_of_blood'),
(241122, 'spell_cg_scent_of_blood'),
-- Deep Wounds (241131-241133)
(241131, 'spell_cg_deep_wounds'),
(241132, 'spell_cg_deep_wounds'),
(241133, 'spell_cg_deep_wounds'),
-- Battle Instincts (241181-241182)
(241181, 'spell_cg_battle_instincts'),
(241182, 'spell_cg_battle_instincts'),
-- Seismic Impact (241221-241225)
(241221, 'spell_cg_seismic_impact'),
(241222, 'spell_cg_seismic_impact'),
(241223, 'spell_cg_seismic_impact'),
(241224, 'spell_cg_seismic_impact'),
(241225, 'spell_cg_seismic_impact'),
-- Aftershock (241007) — single-rank capstone
(241007, 'spell_cg_aftershock'),
-- Sanguine Fortitude (241241-241243)
(241241, 'spell_cg_sanguine_fortitude'),
(241242, 'spell_cg_sanguine_fortitude'),
(241243, 'spell_cg_sanguine_fortitude'),
-- Unending Fury (241271-241273)
(241271, 'spell_cg_unending_fury'),
(241272, 'spell_cg_unending_fury'),
(241273, 'spell_cg_unending_fury'),
-- Undying Rage (241301-241303)
(241301, 'spell_cg_undying_rage'),
(241302, 'spell_cg_undying_rage'),
(241303, 'spell_cg_undying_rage'),
-- Mortal Wounds debuff (241073) — hidden helper
(241073, 'spell_cg_mortal_wounds_debuff'),
-- Blood Shield absorb (241075) — hidden helper
(241075, 'spell_cg_blood_shield_absorb'),
-- Crimson Rend (241251-241252) — marker aura
(241251, 'spell_cg_crimson_rend'),
(241252, 'spell_cg_crimson_rend'),
-- Taste for Blood (241161-241162) — marker aura
(241161, 'spell_cg_taste_for_blood'),
(241162, 'spell_cg_taste_for_blood'),
-- Apex Predator (241321-241323) — marker aura
(241321, 'spell_cg_apex_predator'),
(241322, 'spell_cg_apex_predator'),
(241323, 'spell_cg_apex_predator');
