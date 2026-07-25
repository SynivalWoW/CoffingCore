-- mod-loom — Warbands Phase 5: Warbound Until Equipped instanced storage (characters DB).
--
-- account_loom_warband_instanced : the account-wide store for unbound Warbound items
--   while they haven't been equipped yet. Deliberately a SEPARATE table from
--   account_loom_realm_bank — Realm Bank's VaultItem is entry+count only and would
--   silently strip enchant/gem/random-property/durability data on deposit. This table
--   carries all of it, so a player's investment (enchants, gems) survives the round trip.
CREATE TABLE IF NOT EXISTS `account_loom_warband_instanced` (
  `account_id`    INT UNSIGNED      NOT NULL,
  `slot`          SMALLINT UNSIGNED NOT NULL,
  `item_entry`    INT UNSIGNED      NOT NULL,
  `enchant_id`    INT UNSIGNED      NOT NULL DEFAULT 0,
  `gem1`          INT UNSIGNED      NOT NULL DEFAULT 0,
  `gem2`          INT UNSIGNED      NOT NULL DEFAULT 0,
  `gem3`          INT UNSIGNED      NOT NULL DEFAULT 0,
  `random_prop`   INT               NOT NULL DEFAULT 0,
  `durability`    INT UNSIGNED      NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`, `slot`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
