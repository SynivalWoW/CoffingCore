-- CoffingQuest — mod-carnage
-- player_shapeshift_model entries for the Carnage / Dire Carnage (Haranir Bear)
-- form variants.  Maps hair color (Night Elf) or skin color (Tauren) to
-- CreatureDisplayInfo IDs, so each color variant appears based on the player's
-- character appearance — identical to how the original WotLK bear form works.
--
-- Run against `acore_world`.
--
-- Form 101 = Carnage      (Haranir Bear)      → displays 80001, 80005-80007
-- Form 102 = Dire Carnage (Haranir Dire Bear) → displays 80001, 80005-80008
-- Bear variants: 80001 Tan, 80005 Black, 80006 Blue, 80007 Purple, 80008 Red

-- ============================================================================
-- Clean up any previous entries for the Carnage forms
-- ============================================================================
DELETE FROM `player_shapeshift_model` WHERE `ShapeshiftID` IN (101, 102);

-- ============================================================================
-- NIGHT ELF (Race 4) — variant selected by HAIR COLOR
-- GenderID 2 = GENDER_NONE (applies to both male and female)
--
-- Hair color groupings mirror original NE bear form distribution:
--   Colors 0, 1, 2  → Tan
--   Color  3        → Black
--   Colors 4, 5     → Blue
--   Colors 6, 7, 8  → Purple
-- ============================================================================

-- Form 101: Carnage (Haranir Bear) — Night Elf
INSERT INTO `player_shapeshift_model` (`ShapeshiftID`, `RaceID`, `CustomizationID`, `GenderID`, `ModelID`) VALUES
(101, 4, 0, 2, 80001),   -- Hair 0 → Tan Bear
(101, 4, 1, 2, 80001),   -- Hair 1 → Tan Bear
(101, 4, 2, 2, 80001),   -- Hair 2 → Tan Bear
(101, 4, 3, 2, 80005),   -- Hair 3 → Black Bear
(101, 4, 4, 2, 80006),   -- Hair 4 → Blue Bear
(101, 4, 5, 2, 80006),   -- Hair 5 → Blue Bear
(101, 4, 6, 2, 80007),   -- Hair 6 → Purple Bear
(101, 4, 7, 2, 80007),   -- Hair 7 → Purple Bear
(101, 4, 8, 2, 80007),   -- Hair 8 → Purple Bear
(101, 4, 255, 2, 80001); -- Default → Tan Bear

-- Form 102: Dire Carnage — Night Elf (same variants as Carnage, Red as default)
INSERT INTO `player_shapeshift_model` (`ShapeshiftID`, `RaceID`, `CustomizationID`, `GenderID`, `ModelID`) VALUES
(102, 4, 0, 2, 80001),   -- Hair 0 → Tan Bear
(102, 4, 1, 2, 80001),   -- Hair 1 → Tan Bear
(102, 4, 2, 2, 80001),   -- Hair 2 → Tan Bear
(102, 4, 3, 2, 80005),   -- Hair 3 → Black Bear
(102, 4, 4, 2, 80006),   -- Hair 4 → Blue Bear
(102, 4, 5, 2, 80006),   -- Hair 5 → Blue Bear
(102, 4, 6, 2, 80007),   -- Hair 6 → Purple Bear
(102, 4, 7, 2, 80007),   -- Hair 7 → Purple Bear
(102, 4, 8, 2, 80007),   -- Hair 8 → Purple Bear
(102, 4, 255, 2, 80008); -- Default → Red Bear (Dire exclusive)

-- ============================================================================
-- TAUREN (Race 6) — variant selected by SKIN COLOR
-- GenderID 2 = GENDER_NONE (applies to both male and female)
--
-- Skin colors 0-18 distributed evenly across 4 variants:
--   Colors 0-4   → Tan
--   Colors 5-9   → Black
--   Colors 10-13 → Blue
--   Colors 14-18 → Purple
-- ============================================================================

-- Form 101: Carnage (Haranir Bear) — Tauren
INSERT INTO `player_shapeshift_model` (`ShapeshiftID`, `RaceID`, `CustomizationID`, `GenderID`, `ModelID`) VALUES
(101, 6, 0, 2, 80001),   -- Skin 0  → Tan Bear
(101, 6, 1, 2, 80001),   -- Skin 1  → Tan Bear
(101, 6, 2, 2, 80001),   -- Skin 2  → Tan Bear
(101, 6, 3, 2, 80001),   -- Skin 3  → Tan Bear
(101, 6, 4, 2, 80001),   -- Skin 4  → Tan Bear
(101, 6, 5, 2, 80005),   -- Skin 5  → Black Bear
(101, 6, 6, 2, 80005),   -- Skin 6  → Black Bear
(101, 6, 7, 2, 80005),   -- Skin 7  → Black Bear
(101, 6, 8, 2, 80005),   -- Skin 8  → Black Bear
(101, 6, 9, 2, 80005),   -- Skin 9  → Black Bear
(101, 6, 10, 2, 80006),  -- Skin 10 → Blue Bear
(101, 6, 11, 2, 80006),  -- Skin 11 → Blue Bear
(101, 6, 12, 2, 80006),  -- Skin 12 → Blue Bear
(101, 6, 13, 2, 80006),  -- Skin 13 → Blue Bear
(101, 6, 14, 2, 80007),  -- Skin 14 → Purple Bear
(101, 6, 15, 2, 80007),  -- Skin 15 → Purple Bear
(101, 6, 16, 2, 80007),  -- Skin 16 → Purple Bear
(101, 6, 17, 2, 80007),  -- Skin 17 → Purple Bear
(101, 6, 18, 2, 80007),  -- Skin 18 → Purple Bear
(101, 6, 255, 2, 80001); -- Default → Tan Bear

-- Form 102: Dire Carnage — Tauren (same variants as Carnage, Red as default)
INSERT INTO `player_shapeshift_model` (`ShapeshiftID`, `RaceID`, `CustomizationID`, `GenderID`, `ModelID`) VALUES
(102, 6, 0, 2, 80001),   -- Skin 0  → Tan Bear
(102, 6, 1, 2, 80001),   -- Skin 1  → Tan Bear
(102, 6, 2, 2, 80001),   -- Skin 2  → Tan Bear
(102, 6, 3, 2, 80001),   -- Skin 3  → Tan Bear
(102, 6, 4, 2, 80001),   -- Skin 4  → Tan Bear
(102, 6, 5, 2, 80005),   -- Skin 5  → Black Bear
(102, 6, 6, 2, 80005),   -- Skin 6  → Black Bear
(102, 6, 7, 2, 80005),   -- Skin 7  → Black Bear
(102, 6, 8, 2, 80005),   -- Skin 8  → Black Bear
(102, 6, 9, 2, 80005),   -- Skin 9  → Black Bear
(102, 6, 10, 2, 80006),  -- Skin 10 → Blue Bear
(102, 6, 11, 2, 80006),  -- Skin 11 → Blue Bear
(102, 6, 12, 2, 80006),  -- Skin 12 → Blue Bear
(102, 6, 13, 2, 80006),  -- Skin 13 → Blue Bear
(102, 6, 14, 2, 80007),  -- Skin 14 → Purple Bear
(102, 6, 15, 2, 80007),  -- Skin 15 → Purple Bear
(102, 6, 16, 2, 80007),  -- Skin 16 → Purple Bear
(102, 6, 17, 2, 80007),  -- Skin 17 → Purple Bear
(102, 6, 18, 2, 80007),  -- Skin 18 → Purple Bear
(102, 6, 255, 2, 80008); -- Default → Red Bear (Dire exclusive)
