-- Bind each wallet operation to the rank it paid for. A replayed operation id
-- can no longer buy a different entry or rank of the same price. Databases
-- created after the base migration already carry every object, so each step is
-- conditional and the file is safe to apply once more.
SELECT IF(
    EXISTS(SELECT 1 FROM `information_schema`.`COLUMNS`
        WHERE `TABLE_SCHEMA` = DATABASE()
        AND `TABLE_NAME` = 'loom_secondary_purchase'
        AND `COLUMN_NAME` = 'operation_id'),
    'DO 0',
    'ALTER TABLE `loom_secondary_purchase` ADD COLUMN `operation_id` CHAR(32) CHARACTER SET `ascii` COLLATE `ascii_bin` NULL') INTO @loom_operation_column;
PREPARE loom_stmt FROM @loom_operation_column;
EXECUTE loom_stmt;
DEALLOCATE PREPARE loom_stmt;

SELECT IF(
    EXISTS(SELECT 1 FROM `information_schema`.`STATISTICS`
        WHERE `TABLE_SCHEMA` = DATABASE()
        AND `TABLE_NAME` = 'loom_secondary_purchase'
        AND `INDEX_NAME` = 'uq_loom_secondary_purchase_operation'),
    'DO 0',
    'ALTER TABLE `loom_secondary_purchase` ADD UNIQUE KEY `uq_loom_secondary_purchase_operation` (`operation_id`)') INTO @loom_operation_key;
PREPARE loom_stmt FROM @loom_operation_key;
EXECUTE loom_stmt;
DEALLOCATE PREPARE loom_stmt;

-- A base created before 2026-12-07 lacks created_at and keys ranks together
-- with build_id, so a build change could replay an owned rank. Add the column,
-- then replace the old key only when the data is already unique under the new
-- key; duplicate ranks need manual reconciliation and are left untouched.
-- Older databases also keep their unnamed CHECK constraints; they are stricter
-- than the named checks in the current base and do not block this swap. Apply
-- this file with the worldserver stopped: the duplicate pre-check and the key
-- swap are not atomic against live inserts.
SELECT IF(
    EXISTS(SELECT 1 FROM `information_schema`.`COLUMNS`
        WHERE `TABLE_SCHEMA` = DATABASE()
        AND `TABLE_NAME` = 'loom_secondary_purchase'
        AND `COLUMN_NAME` = 'created_at'),
    'DO 0',
    'ALTER TABLE `loom_secondary_purchase` ADD COLUMN `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP') INTO @loom_created_column;
PREPARE loom_stmt FROM @loom_created_column;
EXECUTE loom_stmt;
DEALLOCATE PREPARE loom_stmt;

SELECT IF(
    EXISTS(SELECT 1 FROM `information_schema`.`STATISTICS`
        WHERE `TABLE_SCHEMA` = DATABASE()
        AND `TABLE_NAME` = 'loom_secondary_purchase'
        AND `INDEX_NAME` = 'uq_loom_secondary_owned_rank'),
    1, 0) INTO @loom_has_old_rank_key;
SELECT IF(
    EXISTS(SELECT 1 FROM `information_schema`.`STATISTICS`
        WHERE `TABLE_SCHEMA` = DATABASE()
        AND `TABLE_NAME` = 'loom_secondary_purchase'
        AND `INDEX_NAME` = 'uq_loom_secondary_purchase_rank'),
    1, 0) INTO @loom_has_new_rank_key;
SELECT IF(
    EXISTS(SELECT 1 FROM `loom_secondary_purchase` AS `a`
        JOIN `loom_secondary_purchase` AS `b`
            ON `a`.`guid` = `b`.`guid`
            AND `a`.`secondary_class` = `b`.`secondary_class`
            AND `a`.`source_class` = `b`.`source_class`
            AND `a`.`entry_id` = `b`.`entry_id`
            AND `a`.`rank_no` = `b`.`rank_no`
            AND `a`.`sequence_id` < `b`.`sequence_id`),
    1, 0) INTO @loom_duplicate_ranks;
SELECT CASE
    WHEN @loom_has_old_rank_key > 0 AND @loom_has_new_rank_key = 0 AND @loom_duplicate_ranks = 0
        THEN 'ALTER TABLE `loom_secondary_purchase` DROP INDEX `uq_loom_secondary_owned_rank`, ADD UNIQUE KEY `uq_loom_secondary_purchase_rank` (`guid`,`secondary_class`,`source_class`,`entry_id`,`rank_no`)'
    WHEN @loom_has_old_rank_key > 0 AND @loom_has_new_rank_key > 0
        THEN 'ALTER TABLE `loom_secondary_purchase` DROP INDEX `uq_loom_secondary_owned_rank`'
    ELSE 'DO 0'
END INTO @loom_sql;
PREPARE loom_stmt FROM @loom_sql;
EXECUTE loom_stmt;
DEALLOCATE PREPARE loom_stmt;
