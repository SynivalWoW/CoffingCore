-- CoAC-owned travel destinations. Ebonhold source IDs are reference-only;
-- normalized client map pins must never be written to destination_x/y/z.
CREATE TABLE IF NOT EXISTS `loom_checkpoint` (
  `checkpoint_id` INT UNSIGNED NOT NULL,
  `name` VARCHAR(96) NOT NULL,
  `kind` TINYINT UNSIGNED NOT NULL COMMENT '1 dungeon/raid meeting stone, 2 flight path',
  `faction` TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 both, 1 alliance, 2 horde',
  `min_level` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `world_map_id` SMALLINT UNSIGNED NOT NULL,
  `destination_x` FLOAT NULL,
  `destination_y` FLOAT NULL,
  `destination_z` FLOAT NULL,
  `destination_o` FLOAT NULL,
  `gameobject_entry` INT UNSIGNED NULL,
  `taxi_node_id` INT UNSIGNED NULL,
  `enabled` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`checkpoint_id`),
  KEY `idx_loom_checkpoint_stone` (`gameobject_entry`),
  KEY `idx_loom_checkpoint_taxi` (`taxi_node_id`),
  CONSTRAINT `chk_loom_checkpoint_kind` CHECK (`kind` IN (1, 2)),
  CONSTRAINT `chk_loom_checkpoint_faction` CHECK (`faction` IN (0, 1, 2)),
  CONSTRAINT `chk_loom_checkpoint_source` CHECK (
    (`kind` = 1 AND `gameobject_entry` IS NOT NULL AND `taxi_node_id` IS NULL) OR
    (`kind` = 2 AND `taxi_node_id` IS NOT NULL AND `gameobject_entry` IS NULL)
  ),
  CONSTRAINT `chk_loom_checkpoint_enabled` CHECK (
    `enabled` = 0 OR (`enabled` = 1 AND
    `destination_x` IS NOT NULL AND `destination_y` IS NOT NULL AND
    `destination_z` IS NOT NULL AND `destination_o` IS NOT NULL)
  )
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
