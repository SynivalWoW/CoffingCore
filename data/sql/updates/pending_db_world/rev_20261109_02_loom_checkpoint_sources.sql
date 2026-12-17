-- Stone discoveries must resolve to one exact CoAC spawn, not merely a
-- template shared by several stones. Existing checkpoint rows remain disabled.
ALTER TABLE `loom_checkpoint`
  ADD COLUMN `gameobject_guid` INT UNSIGNED NULL AFTER `gameobject_entry`,
  ADD UNIQUE KEY `uq_loom_checkpoint_gameobject_guid` (`gameobject_guid`),
  ADD UNIQUE KEY `uq_loom_checkpoint_taxi_node_id` (`taxi_node_id`),
  ADD CONSTRAINT `chk_loom_checkpoint_enabled_value` CHECK (`enabled` IN (0, 1)),
  ADD CONSTRAINT `chk_loom_checkpoint_stone_guid` CHECK (
    `kind` <> 1 OR `gameobject_guid` IS NOT NULL
  );

-- CoAC's own active TaxiNodes.dbc has nodes 2 and 4 at these coordinates.
-- Disabled until live terrain, faction, and arrival verification is complete.
INSERT INTO `loom_checkpoint`
  (`checkpoint_id`, `name`, `kind`, `faction`, `min_level`, `world_map_id`,
   `destination_x`, `destination_y`, `destination_z`, `destination_o`,
   `taxi_node_id`, `enabled`)
VALUES
  (100002, 'Stormwind, Elwynn', 2, 1, 1, 0,
   -8840.56, 489.70, 109.61, 0, 2, 0),
  (100004, 'Sentinel Hill, Westfall', 2, 1, 1, 0,
   -10629.30, 1036.95, 34.02, 0, 4, 0);
