-- Only anchors present in CoAC's game_tele and within 25m of the exact
-- CoAC meeting-stone spawn are enabled. The other imported pins remain inert.
-- Terrain is checked again by the handler immediately before travel.
UPDATE `loom_checkpoint` SET `destination_x`=1811.78, `destination_y`=-4410.5, `destination_z`=-18.4704, `destination_o`=5.20165, `enabled`=1 WHERE `checkpoint_id`=10006 AND `gameobject_entry`=179596 AND `gameobject_guid`=6855 AND `world_map_id`=1;
UPDATE `loom_checkpoint` SET `destination_x`=3352.92, `destination_y`=-3379.03, `destination_z`=144.782, `destination_o`=6.25978, `enabled`=1 WHERE `checkpoint_id`=10020 AND `gameobject_entry`=178831 AND `gameobject_guid`=45612 AND `world_map_id`=0;
UPDATE `loom_checkpoint` SET `destination_x`=-10450.3, `destination_y`=-3825.44, `destination_z`=18.0679, `destination_o`=6.03616, `enabled`=1 WHERE `checkpoint_id`=10021 AND `gameobject_entry`=179554 AND `gameobject_guid`=29562 AND `world_map_id`=0;
UPDATE `loom_checkpoint` SET `destination_x`=-11118.9, `destination_y`=-2010.33, `destination_z`=47.0819, `destination_o`=0.649895, `enabled`=1 WHERE `checkpoint_id`=10026 AND `gameobject_entry`=184463 AND `gameobject_guid`=14003 AND `world_map_id`=0;
UPDATE `loom_checkpoint` SET `destination_x`=12884.6, `destination_y`=-7317.69, `destination_z`=65.5023, `destination_o`=4.799, `enabled`=1 WHERE `checkpoint_id`=10034 AND `gameobject_entry`=188171 AND `gameobject_guid`=27753 AND `world_map_id`=530;
UPDATE `loom_checkpoint` SET `destination_x`=-3324.49, `destination_y`=4943.45, `destination_z`=-101.239, `destination_o`=4.63901, `enabled`=1 WHERE `checkpoint_id`=10035 AND `gameobject_entry`=184458 AND `gameobject_guid`=25328 AND `world_map_id`=530;
UPDATE `loom_checkpoint` SET `destination_x`=1259.33, `destination_y`=-4852.02, `destination_z`=215.763, `destination_o`=3.48293, `enabled`=1 WHERE `checkpoint_id`=10037 AND `gameobject_entry`=192399 AND `gameobject_guid`=59532 AND `world_map_id`=571;
UPDATE `loom_checkpoint` SET `destination_x`=4774.6, `destination_y`=-2032.92, `destination_z`=229.15, `destination_o`=1.59, `enabled`=1 WHERE `checkpoint_id`=10038 AND `gameobject_entry`=191529 AND `gameobject_guid`=150116 AND `world_map_id`=571;
UPDATE `loom_checkpoint` SET `destination_x`=3781.81, `destination_y`=6953.65, `destination_z`=104.82, `destination_o`=0.467432, `enabled`=1 WHERE `checkpoint_id`=10039 AND `gameobject_entry`=193602 AND `gameobject_guid`=62371 AND `world_map_id`=571;
UPDATE `loom_checkpoint` SET `destination_x`=3677.53, `destination_y`=2166.7, `destination_z`=35.808, `destination_o`=2.30108, `enabled`=1 WHERE `checkpoint_id`=10041 AND `gameobject_entry`=191227 AND `gameobject_guid`=61607 AND `world_map_id`=571;
UPDATE `loom_checkpoint` SET `destination_x`=3668.72, `destination_y`=-1262.46, `destination_z`=243.622, `destination_o`=4.785, `enabled`=1 WHERE `checkpoint_id`=10043 AND `gameobject_entry`=193166 AND `gameobject_guid`=59520 AND `world_map_id`=571;

-- Two flight-path pilots: exact active CoAC TaxiNodes.dbc coordinates.
UPDATE `loom_checkpoint` SET `enabled`=1 WHERE `checkpoint_id`=100002 AND `taxi_node_id`=2 AND `world_map_id`=0 AND `kind`=2;
UPDATE `loom_checkpoint` SET `enabled`=1 WHERE `checkpoint_id`=100004 AND `taxi_node_id`=4 AND `world_map_id`=0 AND `kind`=2;

-- Bind only unclaimed native meeting-stone templates. This observer returns
-- false so ordinary summon-stone behavior remains unchanged.
UPDATE `gameobject_template` SET `ScriptName`='loom_meeting_stone'
WHERE `type`=23 AND `ScriptName`=''
  AND `entry` IN (SELECT `gameobject_entry` FROM `loom_checkpoint` WHERE `kind`=1);
