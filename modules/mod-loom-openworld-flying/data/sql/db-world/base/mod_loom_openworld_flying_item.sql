-- ============================================================================
-- mod-loom-openworld-flying — "Certificate of Azeroth Flight" (item_template)
--
-- Target database: acore_world
-- Portable: no USE statements, no DELIMITER blocks, no procedures. Re-runnable.
--
-- 2026-07-04 FIX: spellid_2 now teaches 600350, NOT 600300. 600300 collides
-- with mod-loom-loot's "Imbue Affix (Tier 1)" (affix block 600300-600304) — the
-- Certificate was teaching whichever spell happened to occupy 600300 last,
-- which silently broke this module every time the DB was rebuilt/reseeded and
-- the two systems' auto-apply SQL raced for the same slot (confirmed live
-- 2026-07-04: HasSpell(SPELL_SKIES_OF_AZEROTH) checks 600350, per
-- mod_loom_openworld_flying.h, but this file used to teach 600300 — the gate
-- could never pass no matter what the player read). The item ENTRY stays
-- 600300 (item_template/item_dbc 600300 do not collide with anything).
--
-- 600300  Certificate of Azeroth Flight
--   A consumable teaching tome that grants the marker spell 600350 ("Skies of
--   Azeroth") when read. It is the exact structural twin of the stock
--   "Tome of Cold Weather Flight" (item 49177, which teaches 54197), using
--   AzerothCore's special learning format:
--
--       spellid_1 = 483  (generic "Learn"),  spelltrigger_1 = 0 (ON_USE)
--       spellid_2 = 600350 (our marker),     spelltrigger_2 = 6 (LEARN_SPELL_ID)
--
--   Verified in core: ObjectMgr::LoadItemTemplate enforces exactly this layout
--   (src/server/game/Globals/ObjectMgr.cpp ~3603-3664) — spell_2 must carry the
--   learned spell with trigger 6, and spell_1 must be 483/55884 with trigger 0.
--   (NOTE: a single-slot "spellid_1 with trigger 6" form is rejected by that same
--   loader, hence the canonical two-slot encoding here.)
--
--   class 9 / subclass 0 = Book(Recipe) so it shows a tome icon and is readable.
--   displayid 61330 = the genuine "Tome of Cold Weather Flight" art, for a clean
--   icon with zero client patching. Flags 0x8000040 = PLAYERCAST | account-bound;
--   bonding 1 = bind on pickup (heirloom-style, mailable to your own alts).
--   RequiredLevel 0 = no level gate (adjust if you want to gate it).
-- ============================================================================

DELETE FROM `item_template` WHERE `entry` = 600300;
INSERT INTO `item_template`
  (`entry`,`class`,`subclass`,`SoundOverrideSubclass`,`name`,`displayid`,`Quality`,`Flags`,`FlagsExtra`,
   `BuyCount`,`BuyPrice`,`SellPrice`,`InventoryType`,`AllowableClass`,`AllowableRace`,`ItemLevel`,
   `RequiredLevel`,`RequiredSkill`,`RequiredSkillRank`,`requiredspell`,`maxcount`,`stackable`,`ContainerSlots`,
   `spellid_1`,`spelltrigger_1`,`spellcharges_1`,`spellcooldown_1`,`spellcategory_1`,`spellcategorycooldown_1`,
   `spellid_2`,`spelltrigger_2`,`spellcharges_2`,`spellcooldown_2`,`spellcategory_2`,`spellcategorycooldown_2`,
   `bonding`,`description`,`Material`,`sheath`,`ScriptName`,`VerifiedBuild`)
VALUES
  (600300, 9, 0, -1, 'Certificate of Azeroth Flight', 61330, 4, 134217792, 0,
   1, 1000000, 0, 0, -1, -1, 80,
   0, 0, 0, 0, 0, 1, 0,
   483, 0, 0, -1, 0, -1,
   600350, 6, 0, -1, 0, -1,
   1, 'Teaches you to fly in Eastern Kingdoms and Kalimdor. This certificate is consumed when read.', 8, 0, '', 0);

-- item_dbc: custom items need a client-shaped DBC row on this build (mirrors how
-- mod-flightmaster-whistle and mod-loom's keystone register their items).
DELETE FROM `item_dbc` WHERE `ID` = 600300;
INSERT INTO `item_dbc`
  (`ID`,`ClassID`,`SubclassID`,`Sound_Override_Subclassid`,`Material`,`DisplayInfoID`,`InventoryType`,`SheatheType`)
VALUES
  (600300, 9, 0, -1, 8, 61330, 0, 0);
