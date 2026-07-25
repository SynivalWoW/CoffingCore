-- mod-loom — Mystic Enchants v2 Phase 3: per-enchant crafted-tier column.
--
-- account_loom_mystic_known(account,spell_id,stacks) gains `tier` = the highest tier the
-- account has CRAFTED for this enchant (the Mystic Catalyst ceiling). Default 1 — every
-- owned enchant starts craftable at tier 1 (matches the implicit Phase-2 behavior). Mystic
-- Catalyst tier-up raises it +1 up to min(5, UnlockedTier); Mystic Essence target-craft
-- inserts new enchants at tier 1. Socketing (OnApply) independently clamps the applied tier
-- to UnlockedTier AND to this crafted tier, so .tier is the authoritative craft ceiling.
--
-- Idempotent INFORMATION_SCHEMA-guarded ALTER (MySQL 8.4 — NOT MariaDB `ADD COLUMN IF NOT
-- EXISTS`). Existing rows backfill to 1 via the DEFAULT. Must load AFTER
-- mod_loom_mystic_enchants_characters.sql (which CREATEs account_loom_mystic_known).

SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'account_loom_mystic_known'
             AND COLUMN_NAME = 'tier');
SET @q := IF(@c = 0,
    'ALTER TABLE `account_loom_mystic_known` ADD COLUMN `tier` TINYINT UNSIGNED NOT NULL DEFAULT 1',
    'DO 0');
PREPARE st FROM @q; EXECUTE st; DEALLOCATE PREPARE st;

-- Defense-in-depth: me_socketed.locked is provisioned in the Phase-2 CREATE TABLE, so fresh
-- installs already have it. But guarantee it exists regardless of when me_socketed was first
-- created (the Phase-3 server unconditionally SELECTs/UPDATEs `locked`; a missing column would
-- fail every SendSlots/OnApply/OnDestroy/OnLockToggle and silently defeat the lock guard).
SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'me_socketed'
             AND COLUMN_NAME = 'locked');
SET @q := IF(@c = 0,
    'ALTER TABLE `me_socketed` ADD COLUMN `locked` TINYINT UNSIGNED NOT NULL DEFAULT 0',
    'DO 0');
PREPARE st FROM @q; EXECUTE st; DEALLOCATE PREPARE st;
