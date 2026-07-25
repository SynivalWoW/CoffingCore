-- CoffingQuest — mod-huntmaster
-- spell_script_names bindings: attach each Huntmaster spell ID to its
-- C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the
-- loader; the spell_id -> ScriptName link lives in this table).
--
-- NOTE: the capstone scripts (_rN) implement bonuses that exist ONLY at
-- the final rank, so each binds to its single final-rank spell ID — NOT
-- to lower ranks (those grant base stats via DBC alone).  The pet AI
-- (npc_hm_extra_pet) and the PlayerScript/UnitScript classes are bound
-- elsewhere (creature_template.ScriptName / global registration) and do
-- not belong in this table.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core
    202001, 202002, 202003, 202005, 202006, 202007, 202009,
    -- Capstones (final rank only)
    202105, 202113, 202122, 202133, 202143, 202155, 202165, 202173,
    202182, 202193, 202203, 202242, 202253, 202263, 202282, 202303,
    202323, 202332,
    -- Triple Pet
    202213
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Huntmaster_core.cpp) =====
(202001, 'spell_hm_predator'),
(202002, 'spell_hm_pack_leader'),
(202003, 'spell_hm_prey_drive'),
(202005, 'spell_hm_kill_command'),
(202006, 'spell_hm_coordinated_strike'),
(202007, 'spell_hm_wild_fury'),
(202009, 'spell_hm_alpha_strike'),

-- ===== Capstones — final rank only (Huntmaster_capstones.cpp) =====
(202105, 'spell_hm_keen_senses_r5'),      -- Keen Senses R5
(202113, 'spell_hm_tracker_r3'),          -- Tracker's Instinct R3
(202122, 'spell_hm_survivalist_r2'),      -- Survivalist's Edge R2
(202133, 'spell_hm_pack_tactics_r3'),     -- Pack Tactics R3
(202143, 'spell_hm_hunting_party_r3'),    -- Hunting Party R3
(202155, 'spell_hm_lethal_shots_r5'),     -- Lethal Shots R5
(202165, 'spell_hm_apex_pred_r5'),        -- Azeroth's Apex Predator R5
(202173, 'spell_hm_coord_assault_r3'),    -- Coordinated Assault R3
(202182, 'spell_hm_bestial_bond_r2'),     -- Bestial Bond R2
(202193, 'spell_hm_quick_reflexes_r3'),   -- Quick Reflexes R3
(202203, 'spell_hm_marksman_r3'),         -- Marksman's Precision R3
(202242, 'spell_hm_ferocious_insp_r2'),   -- Ferocious Inspiration R2
(202253, 'spell_hm_endurance_r3'),        -- Endurance Training R3
(202263, 'spell_hm_master_tact_r3'),      -- Master Tactician R3
(202282, 'spell_hm_thrill_r2'),           -- Thrill of the Hunt R2
(202303, 'spell_hm_spirit_bond_r3'),      -- Spirit Bond R3
(202323, 'spell_hm_apex_predator_r3'),    -- Apex Predator R3
(202332, 'spell_hm_symbiotic_r2'),        -- Symbiotic Bond R2

-- ===== Triple Pet (Huntmaster_triple_pet.cpp) =====
(202213, 'spell_hm_imp_pack_leader_r3');  -- Improved Pack Leader R3
