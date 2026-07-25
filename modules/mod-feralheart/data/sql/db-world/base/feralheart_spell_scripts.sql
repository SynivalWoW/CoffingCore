-- CoffingQuest — mod-feralheart
-- spell_script_names bindings: attach each scripted Feralheart spell ID to
-- its C++ SpellScript/AuraScript class.  REQUIRED — without these rows the
-- module's scripts never run (RegisterSpellScript only registers the loader;
-- the spell_id -> ScriptName link lives in this table).
--
-- Multi-rank passives bind every rank to the one shared script (the script
-- scales its effect from the rank's BasePoints / stack count at runtime).
--
-- Pure-DBC marker talents (Tear Wounds, Bloodletting, Rending Bite,
-- Frenzied Regeneration) and most helper auras are read via TalentRank/
-- CastCustomSpell and intentionally have NO row here.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core (Feralheart_core.cpp)
    221001, 221002, 221003, 221004, 221005, 221006, 221007, 221009,
    -- Capstones / passives (Feralheart_capstones.cpp)
    221171, 221172, 221173,                     -- Predatory Swiftness
    221191, 221192, 221193, 221194, 221195,     -- Thrash
    221201, 221202, 221203,                     -- Bloodfrenzy
    221211, 221212, 221213,                     -- Primal Instinct
    221076,                                     -- Thrash bleed helper
    221077,                                     -- Swift Heal helper
    221151, 221152, 221153,                     -- Thick Hide
    221241, 221242, 221243,                     -- Apex Mastery
    221101, 221102, 221103, 221104, 221105,     -- Sharp Claws
    221251, 221252                              -- Unbridled Ferocity
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Feralheart_core.cpp) =====
(221001, 'spell_fh_form'),
(221002, 'spell_fh_rake'),
(221003, 'spell_fh_core'),
(221004, 'spell_fh_stack'),
(221005, 'spell_fh_pounce'),
(221006, 'spell_fh_ferocious_bite'),
(221007, 'spell_fh_primal_fury'),
(221009, 'spell_fh_apex_predator'),

-- ===== Capstones / passives (Feralheart_capstones.cpp) =====
-- Predatory Swiftness (221171-221173)
(221171, 'spell_fh_predatory_swiftness'),
(221172, 'spell_fh_predatory_swiftness'),
(221173, 'spell_fh_predatory_swiftness'),
-- Thrash (221191-221195)
(221191, 'spell_fh_thrash'),
(221192, 'spell_fh_thrash'),
(221193, 'spell_fh_thrash'),
(221194, 'spell_fh_thrash'),
(221195, 'spell_fh_thrash'),
-- Bloodfrenzy (221201-221203)
(221201, 'spell_fh_bloodfrenzy'),
(221202, 'spell_fh_bloodfrenzy'),
(221203, 'spell_fh_bloodfrenzy'),
-- Primal Instinct (221211-221213)
(221211, 'spell_fh_primal_instinct'),
(221212, 'spell_fh_primal_instinct'),
(221213, 'spell_fh_primal_instinct'),
-- Thrash bleed helper (221076)
(221076, 'spell_fh_thrash_bleed'),
-- Swift Heal helper (221077)
(221077, 'spell_fh_swift_heal'),
-- Thick Hide (221151-221153)
(221151, 'spell_fh_thick_hide'),
(221152, 'spell_fh_thick_hide'),
(221153, 'spell_fh_thick_hide'),
-- Apex Mastery (221241-221243) — marker
(221241, 'spell_fh_apex_mastery'),
(221242, 'spell_fh_apex_mastery'),
(221243, 'spell_fh_apex_mastery'),
-- Sharp Claws (221101-221105) — marker
(221101, 'spell_fh_sharp_claws'),
(221102, 'spell_fh_sharp_claws'),
(221103, 'spell_fh_sharp_claws'),
(221104, 'spell_fh_sharp_claws'),
(221105, 'spell_fh_sharp_claws'),
-- Unbridled Ferocity (221251-221252) — marker
(221251, 'spell_fh_unbridled'),
(221252, 'spell_fh_unbridled');
