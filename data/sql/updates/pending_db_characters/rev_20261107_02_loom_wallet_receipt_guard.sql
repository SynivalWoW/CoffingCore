ALTER TABLE `loom_progress_wallet`
  ADD COLUMN `last_debit_id` CHAR(32) CHARACTER SET `ascii` COLLATE `ascii_bin` NULL DEFAULT NULL
    COMMENT 'Transaction-local guard linking a conditional wallet debit to its receipt'
    AFTER `spent_xp`;
