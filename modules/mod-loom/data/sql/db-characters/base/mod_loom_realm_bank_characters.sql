-- mod-loom — Realm Bank (R2-15) account-wide item vault contents (characters DB).
--
-- account_loom_realm_bank : flat entry+count vault, account-keyed so every
--   character on one account shares the same 5 Realm tabs x 72 slots. Mirrors the
--   per-character loom_void_storage shape exactly, swapping the guid PK column for
--   account_id. The AAM0x9 wire (SS 105) only carries item entry + count —
--   enchants/random suffix/durability cannot round-trip through the UI, so items
--   are stored as base items. Slot order is load-bearing: the client addresses
--   items purely by list position, so the server always reads ORDER BY slot. The
--   CS 53 using/currentTab flag is session-only and never persisted here.
--
--   Two characters on the same account cannot collide because the account_id is
--   part of the primary key (LoomCollections account-wide pattern). v1 deposit is
--   GM-only via `.realmbank add <itemId> <count>` — there is no client deposit
--   opcode (retrieve-only, exactly like void storage v1).
CREATE TABLE IF NOT EXISTS `account_loom_realm_bank` (
  `account_id`  INT UNSIGNED      NOT NULL,
  `tab`         TINYINT UNSIGNED  NOT NULL,
  `slot`        SMALLINT UNSIGNED NOT NULL,
  `item_entry`  INT UNSIGNED      NOT NULL,
  `count`       INT UNSIGNED      NOT NULL DEFAULT 1,
  PRIMARY KEY (`account_id`, `tab`, `slot`),
  KEY `idx_account` (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
