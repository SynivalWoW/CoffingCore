-- CoffingQuest — mod-arrakoa
-- spell_script_names bindings: attach each Arrakoa spell ID to its C++
-- SpellScript / AuraScript class.  REQUIRED — without these rows the module's
-- scripts never run (RegisterSpellScript only registers the loader; the
-- spell_id -> ScriptName link lives in this table).
--
-- Multi-rank passives bind every rank to the one shared script (the script
-- scales its effect from the rank's BasePoints / probed rank at runtime).
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- Core abilities + form + core passive + capstone
    224001, 224002, 224003, 224005, 224006, 224007, 224009,
    -- T1
    224100, 224101, 224102,
    224103, 224104, 224105,
    -- T2
    224106, 224107, 224108,
    224109, 224110, 224111,
    224112, 224113, 224114,
    -- T3 (besides core passive)
    224115, 224116,
    224117, 224118,
    -- T4
    224119, 224120, 224121,
    224122, 224123, 224124,
    224125, 224126,
    -- T5
    224127, 224128, 224129,
    224130, 224131,
    224132, 224133, 224134,
    -- T6
    224135, 224136, 224137,
    224138, 224139, 224140,
    -- T7
    224141, 224142,
    224143, 224144
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core (Arrakoa_core.cpp) =====
(224001, 'spell_ak_dive'),    -- Sunfeather Dive
(224002, 'spell_ak_form'),    -- Aspect shapeshift (form-swap procs)
(224005, 'spell_ak_form'),    -- Shade  shapeshift (form-swap procs)
(224003, 'spell_ak_core'),    -- Solace & Shadow core passive (T3)
(224006, 'spell_ak_lance'),   -- Spirit Lance
(224007, 'spell_ak_nova'),    -- Shadow Nova

-- ===== Capstones / talents (Arrakoa_capstones.cpp) =====
-- T1 Feathered Resolve (224100-224102) — marker
(224100, 'spell_ak_resolve'),
(224101, 'spell_ak_resolve'),
(224102, 'spell_ak_resolve'),
-- T1 Solar Affinity (224103-224105)
(224103, 'spell_ak_solar_affinity'),
(224104, 'spell_ak_solar_affinity'),
(224105, 'spell_ak_solar_affinity'),
-- T2 Lunar Affinity (224106-224108)
(224106, 'spell_ak_lunar_affinity'),
(224107, 'spell_ak_lunar_affinity'),
(224108, 'spell_ak_lunar_affinity'),
-- T2 Radiant Plumage (224109-224111)
(224109, 'spell_ak_radiant_plumage'),
(224110, 'spell_ak_radiant_plumage'),
(224111, 'spell_ak_radiant_plumage'),
-- T2 Umbral Talons (224112-224114)
(224112, 'spell_ak_umbral_talons'),
(224113, 'spell_ak_umbral_talons'),
(224114, 'spell_ak_umbral_talons'),
-- T3 Twin Cresting (224115-224116) — marker (logic in core passive)
(224115, 'spell_ak_twin_cresting'),
(224116, 'spell_ak_twin_cresting'),
-- T3 Plumed Swiftness (224117-224118) — marker
(224117, 'spell_ak_plumed_swift'),
(224118, 'spell_ak_plumed_swift'),
-- T4 Feathered Duality (224119-224121) — marker (logic in form script)
(224119, 'spell_ak_duality'),
(224120, 'spell_ak_duality'),
(224121, 'spell_ak_duality'),
-- T4 Sunfire Mantle (224122-224124)
(224122, 'spell_ak_sunfire_mantle'),
(224123, 'spell_ak_sunfire_mantle'),
(224124, 'spell_ak_sunfire_mantle'),
-- T4 Piercing Gloom (224125-224126) — marker
(224125, 'spell_ak_piercing_gloom'),
(224126, 'spell_ak_piercing_gloom'),
-- T5 Equinox Veil (224127-224129)
(224127, 'spell_ak_equinox_veil'),
(224128, 'spell_ak_equinox_veil'),
(224129, 'spell_ak_equinox_veil'),
-- T5 Wingbeat Barrier (224130-224131) — marker (logic in dive script)
(224130, 'spell_ak_wingbeat_barrier'),
(224131, 'spell_ak_wingbeat_barrier'),
-- T5 Eclipsing Strikes (224132-224134) — marker (logic in nova script)
(224132, 'spell_ak_eclipsing_strikes'),
(224133, 'spell_ak_eclipsing_strikes'),
(224134, 'spell_ak_eclipsing_strikes'),
-- T6 Solstice Mastery (224135-224137) — CAPSTONE MASTERY marker
(224135, 'spell_ak_solstice_mastery'),
(224136, 'spell_ak_solstice_mastery'),
(224137, 'spell_ak_solstice_mastery'),
-- T6 Feathered Convalescence (224138-224140) — marker
(224138, 'spell_ak_convalescence'),
(224139, 'spell_ak_convalescence'),
(224140, 'spell_ak_convalescence'),
-- T7 Aspect of the Sunkeeper (224141-224142) — marker (probed by capstone)
(224141, 'spell_ak_sunkeeper'),
(224142, 'spell_ak_sunkeeper'),
-- T7 Shade of the Voidcaller (224143-224144) — marker (probed by capstone)
(224143, 'spell_ak_voidcaller'),
(224144, 'spell_ak_voidcaller'),
-- T7 Convergence (224009) — CAPSTONE
(224009, 'spell_ak_capstone');
