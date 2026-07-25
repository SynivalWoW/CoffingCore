-- mod_loom_wardrobe_legendary_weapon_models_2026-07-06.sql  (APPLIED 2026-07-06)
-- 99500-set legendaries repointed to COMMISSIONED Legion Artifact models, class-matched, with
-- correct slot/subclass/sheath. (Placeholder dids 49282/35595 had no model = invisible.)

UPDATE `item_template` SET `displayid`=152886, `subclass`=8, `InventoryType`=17, `sheath`=1 WHERE `entry`=99500; -- Warrior 2H :: Strom'kar the Warbreaker
UPDATE `item_template` SET `displayid`=152422, `subclass`=8, `InventoryType`=17, `sheath`=1 WHERE `entry`=99506; -- Paladin 2H :: Ashbringer
UPDATE `item_template` SET `displayid`=155891, `subclass`=2, `InventoryType`=15, `sheath`=4 WHERE `entry`=99512; -- Hunter bow :: Windrunner's Bow
UPDATE `item_template` SET `displayid`=152601, `subclass`=15, `InventoryType`=13, `sheath`=3 WHERE `entry`=99518; -- Rogue dagger :: C'Thun's dagger (Void)
UPDATE `item_template` SET `displayid`=151262, `subclass`=7, `InventoryType`=13, `sheath`=3 WHERE `entry`=99530; -- DK 1H :: Blades of the Fallen Prince
UPDATE `item_template` SET `displayid`=152439, `subclass`=10, `InventoryType`=17, `sheath`=2 WHERE `entry`=99524; -- Priest 2H :: Aegwynn's Staff
UPDATE `item_template` SET `displayid`=153758, `subclass`=10, `InventoryType`=17, `sheath`=2 WHERE `entry`=99536; -- Shaman 2H :: Sha'ohao
UPDATE `item_template` SET `displayid`=157667, `subclass`=10, `InventoryType`=17, `sheath`=2 WHERE `entry`=99542; -- Mage 2H :: Ebonchill/Antonidas
UPDATE `item_template` SET `displayid`=157963, `subclass`=10, `InventoryType`=17, `sheath`=2 WHERE `entry`=99548; -- Warlock 2H :: Ulthalesh, the Deadwind Harvester
UPDATE `item_template` SET `displayid`=152443, `subclass`=10, `InventoryType`=17, `sheath`=2 WHERE `entry`=99554; -- Druid 2H :: G'Hanir/Nordrassil
