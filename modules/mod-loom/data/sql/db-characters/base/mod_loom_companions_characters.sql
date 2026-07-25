-- ============================================================================
-- mod-loom — Vanity Collection: Account-wide Companion ownership ledger
-- ============================================================================
-- Track which CURATED companions the account has collected (companion items
-- purchased from the Emporium (cat 7) or earned from loot/Manastorm).
-- The LoomVanity aggregator reads this table + the Emporium catalog (cat 7)
-- to build the owned/unowned grid. Delivered via AddItem(entry,1) +
-- INSERT IGNORE into this table; the buyer right-clicks the item to learn
-- the pet (spellid_1 = 55884 generic "Learn Companion").
-- ============================================================================

CREATE TABLE IF NOT EXISTS `account_loom_companions` (
  `account`      INT UNSIGNED      NOT NULL,    -- account.id
  `item_entry`   INT UNSIGNED      NOT NULL,    -- the companion item entry (cosmetic_id from mod_loom_emporium_catalog cat 7)
  PRIMARY KEY (`account`,`item_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Guarded migration from any legacy mod_reagent_bank_account is NOT needed
-- (companions are a distinct feature, no legacy table to migrate).

-- Idempotent seed: none at schema time. Records are created on acquisition
-- (Emporium purchase + loot hooks in LoomVanity.cpp CollectVanityItem()).
-- The Emporium purchase path (LoomEmporium.cpp DeliverCosmetic) also
-- INSERT IGNOREs here for cosmetic_type='companion'.

-- NOTES:
-- - The curated companion universe = mod_loom_emporium_catalog WHERE category=7.
-- - The client grid shows ALL catalog entries when opened; this table marks
--   the owned subset (entry:owned = 1). Unowned rows (not in table) = 0.
-- - No schema migration expected; if a legacy table existed it would have
--   a different name and would be migrated by a dedicated script.
-- - Mounts are tracked separately via account_loom_mounts (LoomMounts.cpp).
-- - Toys are tracked separately via account_loom_toys.