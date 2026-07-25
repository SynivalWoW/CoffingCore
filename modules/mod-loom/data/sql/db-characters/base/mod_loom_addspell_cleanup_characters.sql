-- mod-loom — one-time cleanup of ORPHANED learned spells (characters DB).
-- WHY: worldserver logs "Player::addSpell: Non-existed in SpellStore spell #X" on every login for
-- characters that carry character_spell rows whose spell id is absent from the current Spell.dbc
-- store. The core already skips these (no gameplay effect) but re-logs them each login. This deletes
-- the inert rows so the spam stops. Idempotent: re-running is a no-op once the rows are gone.
-- Dialect: MySQL 8.4. Tables are UNQUALIFIED (no db prefix, no USE) so the auto-updater applies this
-- against whatever characters DB it is connected to (acore_characters / acoreptr_characters / Acpb_characters).
--
-- Buckets audited 2026-06-12 against out/patchcq_next/DBFilesClient/Spell.dbc (52,188 records):
--   pet ability ranks (not in 3.3.5 store): 27015, 27018, 27020
--   retail ability ranks (not in 3.3.5 store): 229, 2870, 8166, 20554, 25485, 25577, 25587, 25908
--   custom id broadly granted via a STALE world-side grant (see out/diagnose_600104.sql): 600104
--   phantom CoA custom id (sibling of 600104; no backing Spell.dbc record, learns nothing): 600105
DELETE FROM `character_spell`
 WHERE `spell` IN (27015,27018,27020,229,2870,8166,20554,25485,25577,25587,25908,600104,600105,
                   26993,26999,610203);

-- Also clear them from action bars (raw spell-id slots), where present.
DELETE FROM `character_action`
 WHERE `action` IN (27015,27018,27020,229,2870,8166,20554,25485,25577,25587,25908,600104,600105,
                    26993,26999,610203)
   AND `type` = 0;
