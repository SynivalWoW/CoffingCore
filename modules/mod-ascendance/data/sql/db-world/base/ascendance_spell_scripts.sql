-- CoffingQuest — mod-ascendance
-- spell_script_names bindings: attach each Ascendance spell ID to its
-- C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the
-- class with the loader; the spell_id -> ScriptName link lives here).
--
-- Multi-rank talents bind every rank to the one shared script (the script
-- scales its effect from the rank's BasePoints / stack count at runtime).
-- The single-rank "learner" spells that teach an active ability share that
-- active's script so the empower logic runs regardless of which spell id
-- the client actually casts.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities + passives
    227001, 227002, 227003, 227004, 227005, 227006, 227007, 227009,
    -- Core / active learner rank spells
    227143, 227193, 227202, 227213, 227243, 227293,
    -- Capstone Mastery (Ascendant Flow)
    227231, 227232, 227233,
    -- Kindled Power
    227101, 227102, 227103, 227104, 227105,
    -- Flowing Spirit
    227111, 227112, 227113,
    -- Conduit of Flame
    227121, 227122, 227123, 227124, 227125,
    -- Static Charge
    227131, 227132, 227133, 227134, 227135,
    -- Resonance
    227151, 227152, 227153, 227154, 227155,
    -- Tidal Mastery
    227146, 227147,
    -- Glacial Spike
    227161, 227162, 227163,
    -- Molten Skin
    227171, 227172, 227173,
    -- Elemental Bulwark
    227181, 227182,
    -- Maelstrom Surge
    227221, 227222, 227223,
    -- Elemental Fury
    227251, 227252,
    -- Hidden helper auras with calc logic
    227076, 227077
)
-- scope to THIS module's bindings: 227009 also carries mod-loom's
-- 'loom_spell_ascended_form' SpellScript (mod_loom_perk_form_world.sql);
-- an unscoped DELETE here wiped it whenever this file applied last.
AND `ScriptName` LIKE 'spell\_as\_%';

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Ascendance_core.cpp) =====
(227001, 'spell_as_form'),
(227003, 'spell_as_core'),
(227143, 'spell_as_core'),            -- Elemental Overload learner rank
(227004, 'spell_as_overload_stack'),
(227002, 'spell_as_ability1'),        -- Lava Surge
(227193, 'spell_as_ability1'),        -- Lava Surge learner rank
(227005, 'spell_as_ability2'),        -- Tidal Wave
(227202, 'spell_as_ability2'),        -- Tidal Wave learner rank
(227006, 'spell_as_ability3'),        -- Storm Barrage
(227213, 'spell_as_ability3'),        -- Storm Barrage learner rank
(227007, 'spell_as_ability4'),        -- Searing Totemic Bolt
(227243, 'spell_as_ability4'),        -- Searing Totemic Bolt learner rank

-- ===== Capstone + Mastery + passives (Ascendance_capstones.cpp) =====
(227009, 'spell_as_capstone'),        -- Ascendance (T7)
(227293, 'spell_as_capstone'),        -- Ascendance learner rank
-- Ascendant Flow (Capstone Mastery, T6) — marker
(227231, 'spell_as_ascendant_flow'),
(227232, 'spell_as_ascendant_flow'),
(227233, 'spell_as_ascendant_flow'),
-- Kindled Power (T1) — marker
(227101, 'spell_as_kindled_power'),
(227102, 'spell_as_kindled_power'),
(227103, 'spell_as_kindled_power'),
(227104, 'spell_as_kindled_power'),
(227105, 'spell_as_kindled_power'),
-- Flowing Spirit (T1) — marker
(227111, 'spell_as_flowing_spirit'),
(227112, 'spell_as_flowing_spirit'),
(227113, 'spell_as_flowing_spirit'),
-- Conduit of Flame (T2) — marker
(227121, 'spell_as_conduit_flame'),
(227122, 'spell_as_conduit_flame'),
(227123, 'spell_as_conduit_flame'),
(227124, 'spell_as_conduit_flame'),
(227125, 'spell_as_conduit_flame'),
-- Static Charge (T2) — crit→haste proc
(227131, 'spell_as_static_charge'),
(227132, 'spell_as_static_charge'),
(227133, 'spell_as_static_charge'),
(227134, 'spell_as_static_charge'),
(227135, 'spell_as_static_charge'),
-- Resonance (T3) — marker
(227151, 'spell_as_resonance'),
(227152, 'spell_as_resonance'),
(227153, 'spell_as_resonance'),
(227154, 'spell_as_resonance'),
(227155, 'spell_as_resonance'),
-- Tidal Mastery (T3) — marker
(227146, 'spell_as_tidal_mastery'),
(227147, 'spell_as_tidal_mastery'),
-- Glacial Spike (T4) — marker
(227161, 'spell_as_glacial_spike'),
(227162, 'spell_as_glacial_spike'),
(227163, 'spell_as_glacial_spike'),
-- Molten Skin (T4) — periodic absorb proc
(227171, 'spell_as_molten_skin'),
(227172, 'spell_as_molten_skin'),
(227173, 'spell_as_molten_skin'),
-- Elemental Bulwark (T4) — marker
(227181, 'spell_as_elemental_bulwark'),
(227182, 'spell_as_elemental_bulwark'),
-- Maelstrom Surge (T5) — marker
(227221, 'spell_as_maelstrom_surge'),
(227222, 'spell_as_maelstrom_surge'),
(227223, 'spell_as_maelstrom_surge'),
-- Elemental Fury (T6) — marker
(227251, 'spell_as_elemental_fury'),
(227252, 'spell_as_elemental_fury'),
-- Hidden helper auras with calc logic
(227076, 'spell_as_static_haste'),
(227077, 'spell_as_frost_slow');
