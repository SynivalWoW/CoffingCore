-- CoffingQuest — mod-ursoc ("Ursoc's Fury" Druid 4th tree)
-- spell_script_names bindings: attach each scripted spell ID to its
-- C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the
-- loader; the spell_id -> ScriptName link lives in this table).
--
-- Multi-rank passives bind every rank to the one shared script (the
-- script scales its effect from the rank's aura amount at runtime).  The
-- Claws of Ursoc form binds TWO AuraScripts (one for the shapeshift
-- lifecycle, one for the "damage taken" Primal Rage proc).
--
-- NOTE: two talents carry NO script binding on purpose —
--   * Aggravate (222130-222132): pure DBC +Thunderclap-damage passive;
--     its rank is read by spell_ur_thunderclap via Ursoc::GetRank().
--   * Vicious Cycle (222190-222192): pure DBC marker; its rank is read
--     by spell_ur_core (Primal Rage) via Ursoc::GetRank().
-- They are normal applied auras, so GetAura/GetRank find them without a
-- ScriptName.  Likewise the flat helper auras 222004(stack has a marker),
-- 222070/222071/222072/222074/222077/222078/222079 are DBC-only.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities / core passive / capstone
    222001, 222002, 222003, 222004, 222005, 222006, 222007, 222009,
    -- Hidden helpers that carry scripts
    222073, 222075, 222076,
    -- Multi-rank passive / proc talents that carry scripts
    222100, 222101, 222102, 222103, 222104,   -- Thick Hide
    222110, 222111, 222112, 222113,            -- Bloodletting
    222150, 222151,                            -- Furious Regeneration
    222140, 222141, 222142,                    -- Iron Fur
    222160, 222161, 222162,                    -- Reactive Strikes
    222180, 222181, 222182,                    -- Rend and Tear
    222210, 222211, 222212, 222213,            -- Gore
    222220, 222221, 222222,                    -- Bloodthirsty
    222240, 222241, 222242, 222243, 222244,    -- Ursoc's Endurance
    222250, 222251, 222252                     -- Mastery: Primal Fury
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Ursoc_core.cpp) =====
(222001, 'spell_ur_form'),            -- shapeshift lifecycle
(222001, 'spell_ur_form_taken'),      -- Primal Rage "damage taken" proc
(222003, 'spell_ur_core'),            -- Primal Rage "damage dealt" proc
(222004, 'spell_ur_stack'),           -- Primal Rage stacking aura (marker)
(222002, 'spell_ur_savage_maul'),     -- active 1
(222005, 'spell_ur_thunderclap'),     -- active 2
(222006, 'spell_ur_guardians_wrath'), -- active 3
(222007, 'spell_ur_pulverize'),       -- active 4

-- ===== Capstone / passives (Ursoc_capstones.cpp) =====
(222009, 'spell_ur_rage_of_ursoc'),   -- capstone retaliation engine
(222075, 'spell_ur_rage_retaliate'),  -- shared retaliation strike (helper)
(222073, 'spell_ur_iron_fur_absorb'), -- Iron Fur absorb shield (helper)
(222076, 'spell_ur_gore_buff'),       -- Gore marker buff (helper)

-- Thick Hide (222100-222104) — marker (DBC armor% per rank)
(222100, 'spell_ur_thick_hide'),
(222101, 'spell_ur_thick_hide'),
(222102, 'spell_ur_thick_hide'),
(222103, 'spell_ur_thick_hide'),
(222104, 'spell_ur_thick_hide'),
-- Bloodletting (222110-222113) — marker (DBC bleed-damage% per rank)
(222110, 'spell_ur_bloodletting'),
(222111, 'spell_ur_bloodletting'),
(222112, 'spell_ur_bloodletting'),
(222113, 'spell_ur_bloodletting'),
-- Furious Regeneration (222150-222151) — marker (DBC +max-health% per rank)
(222150, 'spell_ur_furious_regen'),
(222151, 'spell_ur_furious_regen'),
-- Iron Fur (222140-222142) — proc (absorb shield on taking a hit)
(222140, 'spell_ur_iron_fur'),
(222141, 'spell_ur_iron_fur'),
(222142, 'spell_ur_iron_fur'),
-- Reactive Strikes (222160-222162) — proc (retaliate on avoid)
(222160, 'spell_ur_reactive_strikes'),
(222161, 'spell_ur_reactive_strikes'),
(222162, 'spell_ur_reactive_strikes'),
-- Rend and Tear (222180-222182) — marker (DBC +bleed crit/damage)
(222180, 'spell_ur_rend_and_tear'),
(222181, 'spell_ur_rend_and_tear'),
(222182, 'spell_ur_rend_and_tear'),
-- Gore (222210-222213) — proc (grant next-Maul Gore buff)
(222210, 'spell_ur_gore'),
(222211, 'spell_ur_gore'),
(222212, 'spell_ur_gore'),
(222213, 'spell_ur_gore'),
-- Bloodthirsty (222220-222222) — marker (logic read by Guardian's Wrath)
(222220, 'spell_ur_bloodthirsty'),
(222221, 'spell_ur_bloodthirsty'),
(222222, 'spell_ur_bloodthirsty'),
-- Ursoc's Endurance (222240-222244) — gated -damage-taken%
(222240, 'spell_ur_endurance'),
(222241, 'spell_ur_endurance'),
(222242, 'spell_ur_endurance'),
(222243, 'spell_ur_endurance'),
(222244, 'spell_ur_endurance'),
-- Mastery: Primal Fury (222250-222252) — marker (DBC CD/effect modifier)
(222250, 'spell_ur_mastery'),
(222251, 'spell_ur_mastery'),
(222252, 'spell_ur_mastery');
