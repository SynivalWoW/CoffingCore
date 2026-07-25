-- mod-loom — Item Attunement: PERSIST the forged tier of each attuned item (attune-once-keep).
--
-- account_loom_attunement(account_id,item_entry,progress) gains `forged_tier` = the HIGHEST forged
-- tier (0..8; PERM_ENCHANTMENT_SLOT sentinel value-100, Untiered..Sylestrial) ever seen for this
-- attuned entry. The LIVE stat dividend reads THIS persisted tier (not the carried live copy), so
-- vendoring/selling a forged item no longer drops its attunement back to the base 5% — the per-tier
-- dividend (5/7/9/11/13/15/20/22.5/25 %) sticks for good. Captured at the 100% completion path and
-- raised (never lowered) when a higher-forged copy of the same entry re-attunes.
--
-- Existing 100% rows backfill to forged_tier=0 (the DEFAULT) => base 5% until the player re-attunes
-- or (at login) the server opportunistically seeds the tier from a currently-carried copy.
--
-- Idempotent INFORMATION_SCHEMA-guarded ALTER (MySQL 8.4 — NOT MariaDB `ADD COLUMN IF NOT EXISTS`).
-- Self-healed at startup by LoomAttunement.cpp too; shipped here for clean installs. Must load AFTER
-- mod_loom_attunement_characters.sql (which CREATEs account_loom_attunement).

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'account_loom_attunement'
             AND COLUMN_NAME = 'forged_tier');
SET @q := IF(@c = 0,
    'ALTER TABLE `account_loom_attunement` ADD COLUMN `forged_tier` TINYINT UNSIGNED NOT NULL DEFAULT 0',
    'DO 0');
PREPARE st FROM @q; EXECUTE st; DEALLOCATE PREPARE st;
