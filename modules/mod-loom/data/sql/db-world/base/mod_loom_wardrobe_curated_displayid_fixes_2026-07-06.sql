-- mod_loom_wardrobe_curated_displayid_fixes_2026-07-06.sql
-- Workflow-vetted displayID corrections for CURATED transmog items (re-validated vs corrected IDI).
-- Mantle of Tirisfal (230210) pointed at did 35643 (a 1H mace); its sibling 30210 uses the correct
-- shoulder display 42644 (LShoulder_Robe_RaidMage_E_01 / INV_Shoulder_25, InventoryType 3).
UPDATE `item_template` SET `displayid`=42644 WHERE `entry`=230210; -- Mantle of Tirisfal (Shoulder) was 35643
