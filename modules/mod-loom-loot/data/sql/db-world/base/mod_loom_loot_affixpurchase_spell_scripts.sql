-- ============================================================================
-- mod-loom-loot — AD-23 affix-purchase spell_script_names bindings
--
-- REQUIRED. Binds each affix-purchase spell id (600300-600304) to the C++
-- SpellScript class 'spell_loom_affix_purchase'. Without these rows the
-- RegisterSpellScript(spell_loom_affix_purchase) call in
-- loom_loot_affixpurchase.cpp registers the class with the loader but the
-- spell_id -> ScriptName link never exists, so the script SILENTLY NO-OPS on
-- cast (no cap-check, no gold debit, no affix add).
--
-- DELETE+INSERT for idempotency / re-runnability. No USE, no DELIMITER.
-- Run against `acore_world`.
-- ============================================================================

DELETE FROM `spell_script_names` WHERE `spell_id` IN (600300, 600301, 600302, 600303, 600304);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
(600300, 'spell_loom_affix_purchase'),   -- Tier 1 affix  (25g)
(600301, 'spell_loom_affix_purchase'),   -- Tier 2 affix  (50g)
(600302, 'spell_loom_affix_purchase'),   -- Tier 3 affix  (75g)
(600303, 'spell_loom_affix_purchase'),   -- Tier 4 affix  (100g)
(600304, 'spell_loom_affix_purchase');   -- Tier 5 affix  (200g)
