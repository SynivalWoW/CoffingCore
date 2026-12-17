-- Ebonhold's client pins identify 159 taxi nodes. CoAC's TaxiNodes.dbc
-- independently supplies their destinations; instance-map nodes remain inert.
-- Every enabled row is revalidated against the active DBC at world startup,
-- and each travel request still checks the learned taxi mask and live terrain.
UPDATE `loom_checkpoint`
SET `enabled` = 1
WHERE `kind` = 2
  AND `checkpoint_id` BETWEEN 100001 AND 100999
  AND `world_map_id` IN (0, 1, 530, 571)
  AND `taxi_node_id` IS NOT NULL
  AND `destination_x` IS NOT NULL
  AND `destination_y` IS NOT NULL
  AND `destination_z` IS NOT NULL
  AND `destination_o` IS NOT NULL;
