-- New characters keep 255 until the first-login Normal/Torment choice is made.
-- Existing characters are treated as already chosen so they are not prompted.
ALTER TABLE `characters`
    ADD COLUMN `loom_torment_choice` TINYINT UNSIGNED NOT NULL DEFAULT 255 AFTER `loom_torment_tier`;

UPDATE `characters` SET `loom_torment_choice` = 1 WHERE `loom_torment_choice` = 255;
