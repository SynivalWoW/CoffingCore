-- ============================================================================
-- mod-loom — Companions (Option C): per-character selected companion
-- ============================================================================
-- Stores which lightweight summoned guardian ally each CHARACTER has chosen
-- (LoomCompanions.cpp). This is the active-companion CHOICE only — the live
-- summon is a TempSummon that is re-created on demand (REQUEST_COMPANION_SUMMON)
-- and dismissed on logout; it is NOT persisted as a live creature.
--
-- Distinct from account_loom_companions (mod_loom_companions_characters.sql),
-- which is the Vanity collection OWNERSHIP ledger for curated cosmetic pets.
--
-- companion_id = the catalog id in LoomCompanions.cpp g_catalog (NOT a creature
-- entry). Default 1 = the first catalog entry ("Loyal Wolf").
--
-- The server also CREATE TABLE IF NOT EXISTS this at startup
-- (LoomCompanionsWorldScript::OnBeforeConfigLoad); this file makes it explicit
-- and ships the schema through the SQL updater.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `character_loom_companion` (
  `guid`         INT UNSIGNED NOT NULL,             -- characters.guid
  `companion_id` INT UNSIGNED NOT NULL DEFAULT 1,   -- LoomCompanions.cpp g_catalog id
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
