-- ============================================================================
-- mod-loom — Manastorm in-run SPELL VENDOR catalog + ENTRY POTIONS (Stage 4)
-- ============================================================================
-- WORLD DB. Two pieces:
--
--   1) mod_loom_manastorm_spells — the in-run spell vendor catalog. Each row is
--      an EXISTING stock 3.3.5 spell the player BUYS (account-wide) and may then
--      slot into a Manastorm loadout. On OnEnter the slotted spells are LEARNED
--      for the run and UNLEARNED at every session-dissolve site (LoomManastorm.cpp
--      Stage 4). The picks are curated to be class-agnostic and useful to any
--      player once learned (the core does not gate CASTING a learned spell by
--      class) — a blink/escape, a HoT, a shield, a speed burst, a nuke, an
--      interrupt, and a stat burst. NO DBC work: every spell_id below exists in
--      the stock 3.3.5a Spell.dbc, so they resolve on the server with their real
--      name / icon / tooltip with zero client patching.
--
--   2) Three ENTRY POTION item_template rows (1297324-1297326) granted to each
--      member on OnEnter (config Loom.Manastorm.Realm.GrantEntryPotions). Each is
--      a consumable that fires an existing stock use-spell on right-click:
--        1297324 Endless Manastorm Potion — big HoT  (Healing Potion 2.0 style)
--        1297325 Regeneration Matrix      — mana/health regen
--        1297326 Magical Escape           — short-range teleport / escape
--
-- Idempotent: CREATE TABLE IF NOT EXISTS + DELETE+INSERT (catalog), DELETE+INSERT
-- (item_template). MySQL-8.4 safe; no USE.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1) Spell vendor catalog
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `mod_loom_manastorm_spells` (
  `id`          INT UNSIGNED    NOT NULL AUTO_INCREMENT,
  `spell_id`    INT UNSIGNED    NOT NULL,                 -- existing 3.3.5 Spell.dbc id
  `name`        VARCHAR(64)     NOT NULL DEFAULT '',       -- label for the client (server fills from DBC if blank)
  `cost_coins`  INT UNSIGNED    NOT NULL DEFAULT 0,        -- Ser Coffington's Coins (item 1297307)
  `cost_shards` INT UNSIGNED    NOT NULL DEFAULT 0,        -- Soul-Shards (item 1297308)
  `icon`        VARCHAR(128)    NOT NULL DEFAULT '',        -- optional icon path override (server falls back to DBC)
  `sort_order`  INT UNSIGNED    NOT NULL DEFAULT 0,
  `enabled`     TINYINT UNSIGNED NOT NULL DEFAULT 1,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_spell` (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_manastorm_spells`;
INSERT INTO `mod_loom_manastorm_spells`
  (`id`, `spell_id`, `name`, `cost_coins`, `cost_shards`, `icon`, `sort_order`, `enabled`)
VALUES
  -- blink / escape
  ( 1,  1953, 'Blink',                  300,  0, '', 10, 1),  -- Mage Blink: short forward teleport
  -- speed burst
  ( 2,  2983, 'Sprint',                 250,  0, '', 20, 1),  -- Rogue Sprint: +70% move speed
  -- a defensive shield
  ( 3,    17, 'Power Word: Shield',     350,  0, '', 30, 1),  -- Priest PW:S: absorb shield
  -- a HoT
  ( 4,   139, 'Renew',                  250,  0, '', 40, 1),  -- Priest Renew: heal-over-time
  -- a direct nuke
  ( 5,   133, 'Fireball',               300,  0, '', 50, 1),  -- Mage Fireball: ranged fire nuke
  ( 6,   348, 'Immolate',               300,  0, '', 55, 1),  -- Warlock Immolate: fire dot + nuke
  -- an interrupt
  ( 7,  1766, 'Kick',                   200,  0, '', 60, 1),  -- Rogue Kick: melee interrupt
  ( 8,  2139, 'Counterspell',           250,  0, '', 65, 1),  -- Mage Counterspell: ranged interrupt + school lock
  -- a stat / utility burst
  ( 9,  1459, 'Arcane Intellect',       150,  0, '', 70, 1),  -- Mage AI: +Intellect buff
  (10, 13750, 'Adrenaline Rush',        400,  0, '', 80, 1);  -- Rogue Adrenaline Rush: haste/energy burst

-- ---------------------------------------------------------------------------
-- 2) Entry potions (consumable item_template rows fired on use)
-- ---------------------------------------------------------------------------
-- class 0 (Consumable) / subclass 3 (Potion); spelltrigger 0 = "On Use".
-- spellcharges_1 negative = consume one charge per use (item is destroyed at 0).
-- displayid is pulled by sub-query from a guaranteed-stock potion so the icon is
-- valid with ZERO client patching. spellid_1 is an EXISTING stock 3.3.5 use-spell.
DELETE FROM `item_template` WHERE `entry` BETWEEN 1297324 AND 1297326;
INSERT INTO `item_template`
  (`entry`, `class`, `subclass`, `name`, `displayid`, `Quality`, `Flags`,
   `BuyCount`, `stackable`, `MaxCount`, `bonding`, `ItemLevel`, `RequiredLevel`,
   `Material`, `SellPrice`, `BuyPrice`,
   `spellid_1`, `spelltrigger_1`, `spellcharges_1`, `spellcooldown_1`, `spellcategory_1`, `spellcategorycooldown_1`,
   `description`)
VALUES
  -- Column order (after displayid): Quality, Flags, BuyCount, stackable, MaxCount,
  --   bonding, ItemLevel, RequiredLevel, Material, SellPrice, BuyPrice, then the
  --   spell block (spellid_1, spelltrigger_1=0 On-Use, spellcharges_1=-1 consume
  --   one per use, spellcooldown_1, spellcategory_1, spellcategorycooldown_1).
  --   stackable=20 so AddItem(entry,3) stacks into ONE slot; MaxCount=0 unlimited;
  --   bonding=1 (BoP) so the Realm grant can never be traded/duped.
  -- Big HoT — 22829 = "Super Healing Potion" stock heal (instant big heal on use).
  (1297324, 0, 3, 'Endless Manastorm Potion',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=33447) x),
     3, 0, 1, 20, 0, 1, 0, 0, 0, 1, 0,
     22829, 0, -1, 60000, 0, 0,
     'A Realm-forged draught that mends grievous wounds. Bound to Ser Coffington''s Realm.'),
  -- Regen matrix — 22832 = "Super Mana Potion" stock restore (instant mana on use).
  (1297325, 0, 3, 'Regeneration Matrix',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=33448) x),
     3, 0, 1, 20, 0, 1, 0, 0, 0, 1, 0,
     22832, 0, -1, 60000, 0, 0,
     'A humming lattice of arcane energy that restores mana to the spent. Bound to Ser Coffington''s Realm.'),
  -- Blink / escape — 1953 (Blink) fired on use = a panic short-range teleport.
  -- Icon borrowed from the Hearthstone (item 6948 — present in every 3.3.5 DB).
  (1297326, 0, 3, 'Magical Escape',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=6948) x),
     3, 0, 1, 20, 0, 1, 0, 0, 0, 1, 0,
     1953, 0, -1, 30000, 0, 0,
     'Folds space to whisk you a short distance away from danger. Bound to Ser Coffington''s Realm.');
