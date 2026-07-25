-- CoffingQuest — mod-windsaber
-- player_shapeshift_model entries for the Windsaber (Haranir Cat) form variants.
-- Maps hair color (Night Elf) or skin color (Tauren) to CreatureDisplayInfo IDs,
-- so each color variant appears based on the player's character appearance —
-- identical to how the original WotLK cat form works.
--
-- Run against `acore_world`.
--
-- Form 100 = Windsaber (Haranir Cat) → displays 80000-80004
-- Cat variants: 80000 Red, 80002 Black, 80003 Purple, 80004 Tan

-- ============================================================================
-- Clean up any previous entries for the Windsaber form
-- ============================================================================
DELETE FROM `player_shapeshift_model` WHERE `ShapeshiftID` = 100;

-- ============================================================================
-- NIGHT ELF (Race 4) — variant selected by HAIR COLOR
-- GenderID 2 = GENDER_NONE (applies to both male and female)
--
-- Hair color groupings mirror original NE cat form distribution:
--   Colors 0, 1, 2  → Red
--   Color  3        → Black
--   Colors 4, 5     → Purple
--   Colors 6, 7, 8  → Tan
-- ============================================================================
INSERT INTO `player_shapeshift_model` (`ShapeshiftID`, `RaceID`, `CustomizationID`, `GenderID`, `ModelID`) VALUES
(100, 4, 0, 2, 80000),   -- Hair 0 → Red Cat
(100, 4, 1, 2, 80000),   -- Hair 1 → Red Cat
(100, 4, 2, 2, 80000),   -- Hair 2 → Red Cat
(100, 4, 3, 2, 80002),   -- Hair 3 → Black Cat
(100, 4, 4, 2, 80003),   -- Hair 4 → Purple Cat
(100, 4, 5, 2, 80003),   -- Hair 5 → Purple Cat
(100, 4, 6, 2, 80004),   -- Hair 6 → Tan Cat
(100, 4, 7, 2, 80004),   -- Hair 7 → Tan Cat
(100, 4, 8, 2, 80004),   -- Hair 8 → Tan Cat
(100, 4, 255, 2, 80000); -- Default → Red Cat

-- ============================================================================
-- TAUREN (Race 6) — variant selected by SKIN COLOR
-- GenderID 2 = GENDER_NONE (applies to both male and female)
--
-- Skin colors 0-18 distributed evenly across 4 variants:
--   Colors 0-4   → Red
--   Colors 5-9   → Black
--   Colors 10-13 → Purple
--   Colors 14-18 → Tan
-- ============================================================================
INSERT INTO `player_shapeshift_model` (`ShapeshiftID`, `RaceID`, `CustomizationID`, `GenderID`, `ModelID`) VALUES
(100, 6, 0, 2, 80000),   -- Skin 0  → Red Cat
(100, 6, 1, 2, 80000),   -- Skin 1  → Red Cat
(100, 6, 2, 2, 80000),   -- Skin 2  → Red Cat
(100, 6, 3, 2, 80000),   -- Skin 3  → Red Cat
(100, 6, 4, 2, 80000),   -- Skin 4  → Red Cat
(100, 6, 5, 2, 80002),   -- Skin 5  → Black Cat
(100, 6, 6, 2, 80002),   -- Skin 6  → Black Cat
(100, 6, 7, 2, 80002),   -- Skin 7  → Black Cat
(100, 6, 8, 2, 80002),   -- Skin 8  → Black Cat
(100, 6, 9, 2, 80002),   -- Skin 9  → Black Cat
(100, 6, 10, 2, 80003),  -- Skin 10 → Purple Cat
(100, 6, 11, 2, 80003),  -- Skin 11 → Purple Cat
(100, 6, 12, 2, 80003),  -- Skin 12 → Purple Cat
(100, 6, 13, 2, 80003),  -- Skin 13 → Purple Cat
(100, 6, 14, 2, 80004),  -- Skin 14 → Tan Cat
(100, 6, 15, 2, 80004),  -- Skin 15 → Tan Cat
(100, 6, 16, 2, 80004),  -- Skin 16 → Tan Cat
(100, 6, 17, 2, 80004),  -- Skin 17 → Tan Cat
(100, 6, 18, 2, 80004),  -- Skin 18 → Tan Cat
(100, 6, 255, 2, 80000); -- Default → Red Cat
