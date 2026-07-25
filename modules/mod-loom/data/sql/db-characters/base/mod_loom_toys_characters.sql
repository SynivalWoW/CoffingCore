-- ============================================================================
-- mod-loom — Vanity Collection: Account-wide Toy ownership ledger
-- ============================================================================
-- Track which CURATED toys the account has collected (toy items purchased from
-- the Emporium (cat 6) or earned from loot/Manastorm/challenges).
-- The LoomVanity aggregator reads this table + the Emporium catalog (cat 6)
-- to build the owned/unowned grid. Delivered via AddItem(entry,1) +
-- INSERT IGNORE into this table; the buyer right-clicks the item to use the toy.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `account_loom_toys` (
  `account`      INT UNSIGNED      NOT NULL,    -- account.id
  `item_entry`   INT UNSIGNED      NOT NULL,    -- the toy item entry (cosmetic_id from mod_loom_emporium_catalog cat 6)
  PRIMARY KEY (`account`,`item_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Idempotent seed: none at schema time. Records are created on acquisition
-- (Emporium purchase + loot hooks in LoomVanity.cpp CollectVanityItem()).
-- The Emporium purchase path (LoomEmporium.cpp DeliverCosmetic) also
-- INSERT IGNOREs here for cosmetic_type='toy'.

-- NOTES:
-- - The curated toy universe = mod_loom_emporium_catalog WHERE category=6.
-- - The client grid shows ALL catalog entries when opened; this table marks
--   the owned subset (entry:owned = 1). Unowned rows (not in table) = 0.
-- - Mounts are tracked separately via account_loom_mounts (LoomMounts.cpp).
-- - Companions are tracked separately via account_loom_companions.