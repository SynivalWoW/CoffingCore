-- Hero becomes the fixed secondary class. Normal pairs move their spec and
-- purchase rows to secondary 10 and clear the old build key. Receipts outside
-- the new manifest are retained as legacy grants. Hero-primary characters are
-- intentionally excluded: secondary 10 is impossible for primary 10 under the
-- existing check constraint, so those rows stay hidden and grandfathered.
START TRANSACTION;

INSERT INTO `loom_secondary_talent_spec` (`guid`, `secondary_class`, `spec_id`, `revision`)
SELECT `s`.`guid`, 10, `s`.`spec_id`, `s`.`revision`
FROM `loom_secondary_talent_spec` AS `s`
JOIN `loom_dual_class` AS `d` ON `d`.`guid` = `s`.`guid` AND `d`.`secondary_class` = `s`.`secondary_class`
WHERE `d`.`primary_class` <> 10 AND `d`.`secondary_class` <> 10
ON DUPLICATE KEY UPDATE
  `spec_id` = VALUES(`spec_id`),
  `revision` = GREATEST(`loom_secondary_talent_spec`.`revision`, VALUES(`revision`));

DELETE `s`
FROM `loom_secondary_talent_spec` AS `s`
JOIN `loom_dual_class` AS `d` ON `d`.`guid` = `s`.`guid`
WHERE `d`.`primary_class` <> 10 AND `d`.`secondary_class` <> 10
  AND `s`.`secondary_class` = `d`.`secondary_class`;

-- A character can already own Hero-secondary purchases from an earlier build.
-- An exact rank duplicate is already granted by the Hero row, so the old copy
-- is removed before the remaining rows move to secondary 10. The rank key is
-- the ownership key; the existing Hero row wins if the spells differ.
DELETE `p`
FROM `loom_secondary_purchase` AS `p`
JOIN `loom_dual_class` AS `d` ON `d`.`guid` = `p`.`guid`
JOIN `loom_secondary_purchase` AS `h` ON `h`.`guid` = `p`.`guid`
  AND `h`.`secondary_class` = 10
  AND `h`.`source_class` = `p`.`source_class`
  AND `h`.`entry_id` = `p`.`entry_id`
  AND `h`.`rank_no` = `p`.`rank_no`
WHERE `d`.`primary_class` <> 10 AND `d`.`secondary_class` <> 10
  AND `p`.`secondary_class` = `d`.`secondary_class`;

-- Renumber every remaining old row above the existing Hero rows. The shift
-- moves them out of the final range before they take their new sequence, so
-- the sequence updates cannot collide with each other.
DROP TEMPORARY TABLE IF EXISTS `loom_hero_purchase_order`;
CREATE TEMPORARY TABLE `loom_hero_purchase_order` (
  `guid` INT UNSIGNED NOT NULL,
  `secondary_class` TINYINT UNSIGNED NOT NULL,
  `sequence_id` INT UNSIGNED NOT NULL,
  `new_sequence_id` INT UNSIGNED NOT NULL,
  PRIMARY KEY (`guid`, `secondary_class`, `sequence_id`)
) ENGINE=InnoDB;

INSERT INTO `loom_hero_purchase_order`
SELECT `p`.`guid`, `p`.`secondary_class`, `p`.`sequence_id`,
       `h`.`max_sequence` + ROW_NUMBER() OVER (PARTITION BY `p`.`guid` ORDER BY `p`.`sequence_id`)
FROM `loom_secondary_purchase` AS `p`
JOIN `loom_dual_class` AS `d` ON `d`.`guid` = `p`.`guid`
JOIN (
  SELECT `guid`, COALESCE(MAX(`sequence_id`), 0) AS `max_sequence`
  FROM `loom_secondary_purchase`
  WHERE `secondary_class` = 10
  GROUP BY `guid`
) AS `h` ON `h`.`guid` = `p`.`guid`
WHERE `d`.`primary_class` <> 10 AND `d`.`secondary_class` <> 10
  AND `p`.`secondary_class` = `d`.`secondary_class`;

UPDATE `loom_secondary_purchase` AS `p`
JOIN `loom_hero_purchase_order` AS `o`
  ON `o`.`guid` = `p`.`guid` AND `o`.`secondary_class` = `p`.`secondary_class`
  AND `p`.`sequence_id` = `o`.`sequence_id`
SET `p`.`sequence_id` = `p`.`sequence_id` + 1000000;

UPDATE `loom_secondary_purchase` AS `p`
JOIN `loom_hero_purchase_order` AS `o`
  ON `o`.`guid` = `p`.`guid` AND `o`.`secondary_class` = `p`.`secondary_class`
  AND `p`.`sequence_id` = `o`.`sequence_id` + 1000000
SET `p`.`sequence_id` = `o`.`new_sequence_id`;

DROP TEMPORARY TABLE `loom_hero_purchase_order`;

UPDATE `loom_secondary_purchase` AS `p`
JOIN `loom_dual_class` AS `d` ON `d`.`guid` = `p`.`guid`
SET `p`.`secondary_class` = 10, `p`.`build_id` = 0
WHERE `d`.`primary_class` <> 10 AND `d`.`secondary_class` <> 10
  AND `p`.`secondary_class` = `d`.`secondary_class`;

UPDATE `loom_dual_class`
SET `secondary_class` = 10, `revision` = `revision` + 1
WHERE `primary_class` <> 10 AND `secondary_class` <> 10;

-- Existing Hero-secondary rows and migrated rows use the shared build.
-- Hero-primary rows are excluded so their receipts stay untouched. Keep this
-- idempotent because the migration runner may replay a completed file.
UPDATE `loom_secondary_purchase` AS `p`
JOIN `loom_dual_class` AS `d` ON `d`.`guid` = `p`.`guid` AND `d`.`secondary_class` = `p`.`secondary_class`
SET `p`.`build_id` = 0
WHERE `d`.`primary_class` <> 10 AND `d`.`secondary_class` = 10;

COMMIT;
