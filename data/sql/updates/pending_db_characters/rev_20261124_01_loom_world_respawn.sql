-- Outdoor tier timers are not dungeon instances. Normal continues using the native tables.
CREATE TABLE IF NOT EXISTS loom_world_respawn (
    map_id INT UNSIGNED NOT NULL,
    tier TINYINT UNSIGNED NOT NULL,
    spawn_kind TINYINT UNSIGNED NOT NULL,
    spawn_id INT UNSIGNED NOT NULL,
    respawn_time BIGINT UNSIGNED NOT NULL,
    PRIMARY KEY (map_id, tier, spawn_kind, spawn_id),
    CHECK (tier = 1),
    CHECK (spawn_kind IN (0, 1))
) ENGINE=InnoDB;
