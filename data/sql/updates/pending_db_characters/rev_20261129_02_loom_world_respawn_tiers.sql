-- Outdoor tier timers are not dungeon instances. The original CHECK (tier = 1)
-- rejected every Torment II-X row. Recreate the transient timer table so all
-- layers can persist their respawns; losing old timers only causes an immediate
-- respawn on the next visit.
DROP TABLE IF EXISTS `loom_world_respawn`;

CREATE TABLE `loom_world_respawn` (
    `map_id` INT UNSIGNED NOT NULL,
    `tier` TINYINT UNSIGNED NOT NULL,
    `spawn_kind` TINYINT UNSIGNED NOT NULL,
    `spawn_id` INT UNSIGNED NOT NULL,
    `respawn_time` BIGINT UNSIGNED NOT NULL,
    PRIMARY KEY (`map_id`, `tier`, `spawn_kind`, `spawn_id`),
    CHECK (`tier` BETWEEN 1 AND 10),
    CHECK (`spawn_kind` IN (0, 1))
) ENGINE=InnoDB;
