-- mod-loom — Void storage (Ebonhold) per-character vault contents (characters DB).
--
-- loom_void_storage : flat entry+count vault, 10 tabs x 72 slots per character.
--   The AAM0x9 wire (SS 100) only carries item entry + count — enchants/random
--   suffix/durability cannot round-trip through the UI, so items are stored as
--   base items. Slot order is load-bearing: the client addresses items purely by
--   list position, so the server always reads ORDER BY slot. The CS 50
--   using/currentTab flag is session-only and never persisted here.
CREATE TABLE IF NOT EXISTS `loom_void_storage` (
  `guid`        INT UNSIGNED      NOT NULL,
  `tab`         TINYINT UNSIGNED  NOT NULL,
  `slot`        SMALLINT UNSIGNED NOT NULL,
  `item_entry`  INT UNSIGNED      NOT NULL,
  `count`       INT UNSIGNED      NOT NULL DEFAULT 1,
  PRIMARY KEY (`guid`, `tab`, `slot`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
