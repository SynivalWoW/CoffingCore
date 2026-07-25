-- CoffingQuest — mod-gronnwalker
-- spell_script_names bindings: attach each Gronnwalker spell ID to its
-- C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the
-- loader; the spell_id -> ScriptName link lives in this table).
--
-- Multi-rank talents bind every rank to the one shared script (the script
-- scales its effect from the rank ID / BasePoints at runtime), exactly like
-- mod-windsaber.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities + capstone
    203001, 203002, 203003, 203005, 203006, 203007, 203009,
    -- Hidden helpers
    203070, 203071, 203073, 203075,
    -- Crushing Blows
    203131, 203132, 203133,
    -- Savage Might
    203151, 203152, 203153, 203154, 203155,
    -- Gronnhide
    203101, 203102, 203103, 203104, 203105,
    -- Brutal Strength
    203111, 203112, 203113,
    -- Unbreakable
    203171, 203172, 203173,
    -- Gronn's Reflexes
    203181, 203182,
    -- Earthshaker
    203191, 203192, 203193, 203194, 203195,
    -- Titanic Momentum
    203201, 203202, 203203,
    -- Sanguine Hide
    203211, 203212, 203213,
    -- Colossal Reach
    203221, 203222, 203223,
    -- Cataclysm Mastery
    203231, 203232, 203233,
    -- Towering Build
    203241, 203242, 203243
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Gronnwalker_core.cpp) =====
(203001, 'spell_gw_form'),
(203003, 'spell_gw_mountainous_wrath'),
(203002, 'spell_gw_gronn_charge'),
(203007, 'spell_gw_boulder_toss'),
(203005, 'spell_gw_seismic_smash'),
(203006, 'spell_gw_primal_roar'),
(203009, 'spell_gw_gronns_fury'),

-- ===== Hidden helpers (Gronnwalker_capstones.cpp) =====
(203070, 'spell_gw_ground_quake'),
(203071, 'spell_gw_counterattack'),
(203073, 'spell_gw_crushing_bonus'),
(203075, 'spell_gw_sanguine_hp'),

-- ===== Crushing Blows (203131-203133) =====
(203131, 'spell_gw_crushing_blows'),
(203132, 'spell_gw_crushing_blows'),
(203133, 'spell_gw_crushing_blows'),

-- ===== Gronn's Reflexes (203181-203182) =====
(203181, 'spell_gw_gronns_reflexes'),
(203182, 'spell_gw_gronns_reflexes'),

-- ===== Earthshaker (203191-203195) =====
(203191, 'spell_gw_earthshaker'),
(203192, 'spell_gw_earthshaker'),
(203193, 'spell_gw_earthshaker'),
(203194, 'spell_gw_earthshaker'),
(203195, 'spell_gw_earthshaker'),

-- ===== Unbreakable (203171-203173) =====
(203171, 'spell_gw_unbreakable'),
(203172, 'spell_gw_unbreakable'),
(203173, 'spell_gw_unbreakable'),

-- ===== Gronnhide (203101-203105) — marker (armor%) =====
(203101, 'spell_gw_gronnhide'),
(203102, 'spell_gw_gronnhide'),
(203103, 'spell_gw_gronnhide'),
(203104, 'spell_gw_gronnhide'),
(203105, 'spell_gw_gronnhide'),

-- ===== Brutal Strength (203111-203113) — marker (AP%) =====
(203111, 'spell_gw_brutal_strength'),
(203112, 'spell_gw_brutal_strength'),
(203113, 'spell_gw_brutal_strength'),

-- ===== Savage Might (203151-203155) — marker (melee dmg%) =====
(203151, 'spell_gw_savage_might'),
(203152, 'spell_gw_savage_might'),
(203153, 'spell_gw_savage_might'),
(203154, 'spell_gw_savage_might'),
(203155, 'spell_gw_savage_might'),

-- ===== Titanic Momentum (203201-203203) — marker =====
(203201, 'spell_gw_titanic_momentum'),
(203202, 'spell_gw_titanic_momentum'),
(203203, 'spell_gw_titanic_momentum'),

-- ===== Sanguine Hide (203211-203213) — marker =====
(203211, 'spell_gw_sanguine_hide'),
(203212, 'spell_gw_sanguine_hide'),
(203213, 'spell_gw_sanguine_hide'),

-- ===== Colossal Reach (203221-203223) — marker =====
(203221, 'spell_gw_colossal_reach'),
(203222, 'spell_gw_colossal_reach'),
(203223, 'spell_gw_colossal_reach'),

-- ===== Cataclysm Mastery (203231-203233) — marker =====
(203231, 'spell_gw_cataclysm_mastery'),
(203232, 'spell_gw_cataclysm_mastery'),
(203233, 'spell_gw_cataclysm_mastery'),

-- ===== Towering Build (203241-203243) — marker =====
(203241, 'spell_gw_towering_build'),
(203242, 'spell_gw_towering_build'),
(203243, 'spell_gw_towering_build');
