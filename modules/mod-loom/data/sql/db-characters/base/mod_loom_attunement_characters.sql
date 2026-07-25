-- mod-loom — Item Attunement: account-wide per-item attunement progress (0..100; 100 = attuned).
-- Self-healed at startup by LoomAttunement.cpp; shipped here for clean installs. No USE statement.
-- `forged_tier` = highest forged tier (0..8) ever seen for this attuned entry; the LIVE dividend
-- reads it (attune-once-keep) so vendoring a forged copy never drops the bonus. See
-- mod_loom_attunement_tier_characters.sql for the matching guarded ALTER on existing installs.
CREATE TABLE IF NOT EXISTS `account_loom_attunement` (
  `account_id`  INT UNSIGNED NOT NULL,
  `item_entry`  INT UNSIGNED NOT NULL,
  `progress`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `forged_tier` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`,`item_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
