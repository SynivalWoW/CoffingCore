-- mod-loom Manastorm — characters DB schema
-- Two modes share these tables:
--   • Ser Coffington's Realm   — the original scaled outdoor boss run (Lv1+).
--   • Ser Coffington's Tower of Souls — endless Lv80 wave mode in Icecrown Citadel.

-- Per-character Manastorm currency balances (3.3.5a has no ModifyCurrency).
CREATE TABLE IF NOT EXISTS `character_manastorm_currency` (
    `guid`  int unsigned NOT NULL,
    `coins` int unsigned NOT NULL DEFAULT 0,  -- Ser Coffington's Coins (Realm)
    `bolts` int unsigned NOT NULL DEFAULT 0,  -- Soul-Shards (Tower of Souls)
    PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb3;

-- Per-character progress: max-completed Realm levels by group type, and the
-- highest Tower of Souls wave cleared.
CREATE TABLE IF NOT EXISTS `character_manastorm_progress` (
    `guid`           int unsigned NOT NULL,
    `max_solo`       int unsigned NOT NULL DEFAULT 0,
    `max_duo`        int unsigned NOT NULL DEFAULT 0,
    `max_trio`       int unsigned NOT NULL DEFAULT 0,
    `max_group`      int unsigned NOT NULL DEFAULT 0,
    `max_tower_wave` int unsigned NOT NULL DEFAULT 0,
    PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb3;

-- Stage-2 Realm checkpoints: every 5th Realm level cleared banks a resume point
-- for that group type. A death still ends the run, but the next entry's minimum
-- enterable level = checkpoint_level + 1, so the player resumes near where they
-- fell. Self-healed in LoomManastorm.cpp OnStartup (CREATE TABLE IF NOT EXISTS).
CREATE TABLE IF NOT EXISTS `character_manastorm_checkpoint` (
    `guid`             int unsigned NOT NULL,
    `group_type`       varchar(8)   NOT NULL,  -- solo / duo / trio / group
    `checkpoint_level` int unsigned NOT NULL DEFAULT 0,
    PRIMARY KEY (`guid`, `group_type`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Stage-4 in-run spell vendor ownership ledger (ACCOUNT-wide, like the Emporium
-- collection tables). A row = "this account has PURCHASED catalog spell N"; the
-- buy debits Coins/Soul-Shards (and the character_manastorm_currency ledger) and
-- inserts here. The CS 2404 loadout-set then requires the spell be PURCHASED (in
-- this table) rather than merely known, and OnEnter learns the slotted purchased
-- spells for the run. spell_catalog_id = mod_loom_manastorm_spells.id (world DB).
-- Self-healed in LoomManastorm.cpp OnStartup (CREATE TABLE IF NOT EXISTS).
CREATE TABLE IF NOT EXISTS `account_manastorm_spells` (
    `account`          int unsigned NOT NULL,
    `spell_catalog_id` int unsigned NOT NULL,  -- mod_loom_manastorm_spells.id
    `purchased_at`     timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`account`, `spell_catalog_id`),
    KEY `idx_account` (`account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
