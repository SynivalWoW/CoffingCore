-- mod-loom — Ebonhold shop catalog (world DB).
--
-- Streamed verbatim to the Loom addon as SS 1 SEND_SHOP_DATA: 8 '#'-separated
-- fields per record, records joined by "---". SQL NULL columns are sent as the
-- literal string "NULL". CLIENT PARSER RULES (shop_service.lua): no '-' may
-- appear anywhere in any value (records split on any run of '-'), no '#', and
-- no empty fields — keep every column an unsigned integer or NULL.
--
-- `entry` doubles as the key into the client-side localization table; ONLY ids
-- 1..8 have names/descriptions/icons (anything else renders "Unknown Item #N"):
--   1 Apprentice riding   2 Journeyman riding   3 Expert riding
--   4 Artisan riding      5 Cold weather flying 6 Scroll of customization
--   7 Faction change      8 Race change
-- Client categories: 1 Convenience, 2 Character Services, 4 Appearance,
--   5 Mounts, 11 Stones of Retreat, 12 Miscellaneous (NULL also -> 12).
--
-- Delivery (LoomShop.cpp): item_id set -> AddItem; item_id NULL -> built-in
-- service for ids 1-8 (riding/flying spells, at-login service flags).
-- creature_id only feeds the client's 3D mount preview.
-- discount_price is the FINAL discounted price in DP (not a percent); the
-- discount shows while discount_active = 1 and now <= discount_end_time.
CREATE TABLE IF NOT EXISTS `mod_loom_shop` (
  `entry`              INT UNSIGNED     NOT NULL,
  `category_id`        INT UNSIGNED     NULL DEFAULT NULL,
  `item_id`            INT UNSIGNED     NULL DEFAULT NULL,
  `creature_id`        INT UNSIGNED     NULL DEFAULT NULL,
  `price`              INT UNSIGNED     NOT NULL DEFAULT 0,
  `discount_active`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `discount_price`     INT UNSIGNED     NULL DEFAULT NULL,
  `discount_end_time`  BIGINT UNSIGNED  NULL DEFAULT NULL,
  PRIMARY KEY (`entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_shop`;
INSERT INTO `mod_loom_shop`
  (`entry`,`category_id`,`item_id`,`creature_id`,`price`,`discount_active`,`discount_price`,`discount_end_time`) VALUES
(1, 1, NULL, NULL,  500, 0, NULL, NULL),         -- Apprentice riding   (teaches 33388)
(2, 1, NULL, NULL, 1000, 0, NULL, NULL),         -- Journeyman riding   (teaches 33391)
(3, 1, NULL, NULL, 2000, 0, NULL, NULL),         -- Expert riding       (teaches 34090)
(4, 1, NULL, NULL, 4000, 1, 3000, 1798761600),   -- Artisan riding      (teaches 34091; launch discount to 2027-01-01)
(5, 1, NULL, NULL, 1000, 0, NULL, NULL),         -- Cold weather flying (teaches 54197)
(6, 2, NULL, NULL, 1500, 0, NULL, NULL),         -- Scroll of customization (AT_LOGIN_CUSTOMIZE)
(7, 2, NULL, NULL, 3000, 0, NULL, NULL),         -- Faction change          (AT_LOGIN_CHANGE_FACTION)
(8, 2, NULL, NULL, 2500, 0, NULL, NULL);         -- Race change             (AT_LOGIN_CHANGE_RACE)
