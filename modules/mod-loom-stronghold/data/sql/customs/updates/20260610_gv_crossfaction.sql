-- 20260610_loom_stronghold_crossfaction.sql
-- CoffingQuest cross-faction guildhub data pass.
-- Pairs with GuildVillage.CrossFaction.Enable=1 (src: factionFilter=0 disables
-- faction WHERE filtering, so EVERY remaining row spawns for any purchaser).
--
-- Rules applied here:
--  1. A/H twin rows that sit at IDENTICAL coordinates are deduplicated
--     (keep the faction=1 variant, drop the faction=2 twin) so cross-faction
--     spawning does not stack two NPC models on one spot.
--  2. Riding trainers / mount vendors keep BOTH faction sets for ARAC mount
--     variety: the Horde set is offset by +3 position_x.
--  3. City portals: A and H portal pads shared coordinates; the four Horde
--     portals (+ their click runes) are offset by (+4, -4) so all nine city
--     portals can coexist. The Horde twin of the Shattrath portal (identical
--     destination AND identical coords) is dropped instead.
--  4. Everything kept is set faction=0 = spawns for both factions.
--
-- Existing villages: rows already spawned in acore_world.creature keep working;
-- stock service NPCs are made friendly at load by guild_village_crossfaction.cpp.

-- ============ loom_stronghold_expansion_creatures ============

-- 1) Drop Horde twins at identical coordinates:
--    class trainers (2-24 even), cooking (40,46), auctioneer (44),
--    alchemy (69), enchanting (71), emblem/heirloom vendors (120-125)
DELETE FROM `customs`.`loom_stronghold_expansion_creatures`
WHERE `id` IN (2,4,6,8,10,12,14,16,18,20,22,24,40,44,46,69,71,120,121,122,123,124,125);

-- Guards: every pad has a faction=1 (987451) and faction=2 (987450) twin at the
-- same spot; keep one guard per pad
DELETE FROM `customs`.`loom_stronghold_expansion_creatures`
WHERE `expansion_key`='guards' AND `faction`=2;

-- 2) Keep both factions' riding trainers / mount vendors (ARAC mount variety):
--    offset the Horde set so models don't overlap the Alliance set
UPDATE `customs`.`loom_stronghold_expansion_creatures`
SET `position_x` = `position_x` + 3
WHERE `expansion_key`='trainer_riding' AND `faction`=2;

-- 4) Everything that remains is cross-faction content
UPDATE `customs`.`loom_stronghold_expansion_creatures`
SET `faction`=0
WHERE `faction` IN (1,2);

-- ============ loom_stronghold_expansion_gameobjects ============

-- 3) Shattrath portal: A (id 11, GO 191013) and H (id 16, GO 191014) twins sit
--    at identical coords and lead to the same city - keep one
DELETE FROM `customs`.`loom_stronghold_expansion_gameobjects` WHERE `id`=16;

-- Guild bank: A (192418, ids 30/31) and H (192339, ids 28/29) chests nearly
-- overlap - keep one pair
DELETE FROM `customs`.`loom_stronghold_expansion_gameobjects` WHERE `id` IN (28,29);

-- Horde city portals (Orgrimmar/Undercity/Thunder Bluff/Silvermoon, ids 12-15)
-- shared pads with the Alliance portals; offset them (+4,-4) together with
-- their click runes (ids 711-714) so all portals coexist on the platform
UPDATE `customs`.`loom_stronghold_expansion_gameobjects`
SET `position_x` = `position_x` + 4,
    `position_y` = `position_y` - 4
WHERE `id` IN (12,13,14,15,711,712,713,714);

-- 4) Everything that remains (portals, runes, banks) is cross-faction content
UPDATE `customs`.`loom_stronghold_expansion_gameobjects`
SET `faction`=0
WHERE `faction` IN (1,2);

-- loom_stronghold_upgrade_poi: all 50 rows already ship faction=0 - no change needed.
