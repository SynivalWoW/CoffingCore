-- mod-loom — Full Character Names per-character state (characters DB).
--
-- loom_full_names : the RPHeaven-style full name (First / Middle / Last) a
--   character entered via the CoffingQuest_FullName addon (CS 2941). Each part
--   is validated server-side (LoomFullNames.cpp) to 1-15 letters plus ' and -;
--   `middle` may be empty. The whole table is periodically exported to the
--   char-select glue cache (fullnames_export/fullnames_cache.lua).
CREATE TABLE IF NOT EXISTS `loom_full_names` (
  `guid`    INT UNSIGNED NOT NULL,
  `first`   VARCHAR(15)  NOT NULL DEFAULT '',
  `middle`  VARCHAR(15)  NOT NULL DEFAULT '',
  `last`    VARCHAR(15)  NOT NULL DEFAULT '',
  `updated` TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
