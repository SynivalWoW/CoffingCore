-- ============================================================================
-- mod-loom — PLAYER-CREATED personal companions (un-GM-locked create path).
-- ----------------------------------------------------------------------------
-- Each row is a custom companion a NORMAL PLAYER created from the Companions
-- panel (pick a whitelisted model + name -> Create). LoomCompanions.cpp
-- runtime-registers a creature_template per row (band 620000-629999) so the
-- companion is summonable, and lists it ONLY in the creating character's roster.
--
--   * entry   = runtime creature_template id (620000-629999), allocated MAX+1.
--   * guid    = OWNER character guid low. A personal companion is only ever
--               visible / selectable / summonable / deletable by this character.
--   * display = chosen CreatureDisplayInfo id (validated against the server-side
--               whitelist + the DBC at create time; never trusted blindly).
--   * name    = sanitized display label (no ';' ':' '|' / control chars).
--
-- The wire companion_id the client sends is PERSONAL_ID_BASE (1000000) + (entry -
-- 620000), so personal companions never collide with the curated catalog ids.
--
-- The module also CREATE TABLE IF NOT EXISTS-es this at startup
-- (LoomCompanions.cpp LoadPersonalCompanions), so the feature is never dead even
-- if this file isn't applied — this file just makes the schema explicit.
--
-- Idempotent (CREATE IF NOT EXISTS only — never wipes player data). MySQL 8.4,
-- NO USE, unqualified table name (portable acore_*/acoreptr_*).
-- ============================================================================

CREATE TABLE IF NOT EXISTS `character_loom_personal_companion` (
  `entry`   INT UNSIGNED NOT NULL,                       -- runtime creature_template id (620000-629999)
  `guid`    INT UNSIGNED NOT NULL,                       -- owner character guid low
  `display` INT UNSIGNED NOT NULL DEFAULT 0,             -- chosen CreatureDisplayInfo id
  `name`    VARCHAR(48)  NOT NULL DEFAULT 'Companion',   -- sanitized display name
  PRIMARY KEY (`entry`),
  KEY `idx_owner` (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
