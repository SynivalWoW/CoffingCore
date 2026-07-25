-- mod-loom — one-time cleanup of GHOST starting-spell grants (world DB).
-- WHY: playercreateinfo_spell_custom was seeded with vanilla/TBC-era spell ids that DO NOT exist in the
-- 3.3.5 Spell.dbc store (weapon proficiencies, racials, shaman/hunter skills). The core grants them at
-- character creation, fails the lookup, and logs "Player::addSpell: Non-existed in SpellStore spell #X"
-- for every new character. They are no-ops (nothing is actually learned), so deleting them changes no
-- gameplay — it only stops the spam at the source. Pairs with mod_loom_addspell_cleanup_characters.sql
-- (which scrubs the same ids from existing characters).
-- Dialect: MySQL 8.4. UNQUALIFIED table name (no db prefix, no USE) -> portable across acore_world /
-- acoreptr_world / Acpb_world. DELETE is idempotent (re-run = no-op).
--
-- Confirmed ghosts (verified 2026-06-12 vs out/patchcq_next/DBFilesClient/Spell.dbc, 52,188 records,
-- and present in playercreateinfo_spell_custom per the live-DB dump):
--   hunter (classmask 4):  27015, 27018, 27020
--   shaman (classmask 64): 2870, 8166, 25485, 25577, 25587, 25908
--   troll racial seed:     20554  ('Berserking' — real 3.3.5 id is 26297; core already grants it)
--   universal proficiency: 229    ('Universal - Polearms' — weapon-skill spells were removed in WotLK)
DELETE FROM `playercreateinfo_spell_custom`
 WHERE `Spell` IN (27015,27018,27020,2870,8166,25485,25577,25587,25908,20554,229,
                   26993,26999,610203,600105);
