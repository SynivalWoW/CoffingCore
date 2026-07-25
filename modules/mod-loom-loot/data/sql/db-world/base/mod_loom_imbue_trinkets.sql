-- ============================================================================
-- mod-loom-loot — Shaman weapon-imbue → Trinket-only Enchanting enchants
--
-- The spells, enchants, and skill-line rows live in the BINARY DBCs (Spell.dbc
-- carries the full proc / EquippedItemInventoryTypeMask / EffectAmplitude fields
-- the sparse `spell_dbc` override table cannot). The server reads them straight
-- from data/dbc/Spell.dbc (same as the 4th-tree spells). This file only adds the
-- runtime proc tuning + the teaching tomes. Idempotent (DELETE+INSERT).
--
-- Chain (per imbue):
--   tome (710440-710444) teaches enchant spell (610920-610924, ENCHANT_ITEM,
--   trinket-only) -> SpellItemEnchantment 7020-7024 (type 3 EQUIP_SPELL) ->
--   equip/proc aura 610900-610904 -> effect spell 610910-610913.
--   Flametongue/Windfury/Frostbrand proc on melee; Earthliving on heal;
--   Rockbiter is a passive Attack Power aura (no proc row needed).
-- ============================================================================

-- ---- proc tuning for the 4 proc-trigger auras (Rockbiter 610904 is passive) ----
-- NOTE (2026-07-02): the 610900-610924 imbue spells are UNAUTHORED BACKLOG — they do
-- not exist in the server Spell.dbc (verified absent from the June merged 67,727-rec
-- set) nor in spell_dbc. The spell_proc INSERT rows for 610900-610903 were removed
-- (they warned "spell 610900 does not exist" at boot); the DELETE below is kept so a
-- re-apply purges any stale live rows. Restore the INSERT block from git history once
-- the 6109xx band is actually authored into Spell.dbc.
DELETE FROM `spell_proc` WHERE `SpellId` IN (610900,610901,610902,610903);

-- ---- teaching tomes (Enchanting recipes, learn-on-use) ----
DELETE FROM `item_template` WHERE `entry` BETWEEN 710440 AND 710444;
INSERT INTO `item_template`
  (`entry`,`class`,`subclass`,`name`,`displayid`,`Quality`,`Flags`,`BuyCount`,`BuyPrice`,`SellPrice`,`InventoryType`,`AllowableClass`,`AllowableRace`,`ItemLevel`,`RequiredLevel`,`RequiredSkill`,`RequiredSkillRank`,`maxcount`,`stackable`,`bonding`,`spellid_1`,`spelltrigger_1`,`spellid_2`,`spelltrigger_2`,`description`,`Material`,`sheath`) VALUES
  (710440, 9, 8, 'Formula: Enchant Trinket - Loom Flametongue', 1102, 4, 64, 1, 12000, 3000, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610920,6, 'Teaches you to enchant a trinket with Loom Flametongue.', 7, 0),
  (710441, 9, 8, 'Formula: Enchant Trinket - Loom Windfury',    1102, 4, 64, 1, 12000, 3000, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610921,6, 'Teaches you to enchant a trinket with Loom Windfury.', 7, 0),
  (710442, 9, 8, 'Formula: Enchant Trinket - Loom Earthliving', 1102, 4, 64, 1, 12000, 3000, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610922,6, 'Teaches you to enchant a trinket with Loom Earthliving.', 7, 0),
  (710443, 9, 8, 'Formula: Enchant Trinket - Loom Frostbrand',  1102, 4, 64, 1, 12000, 3000, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610923,6, 'Teaches you to enchant a trinket with Loom Frostbrand.', 7, 0),
  (710444, 9, 8, 'Formula: Enchant Trinket - Loom Rockbiter',   1102, 4, 64, 1, 12000, 3000, 0, -1, -1, 80, 1, 333, 1, 1, 1, 0, 483,0,610924,6, 'Teaches you to enchant a trinket with Loom Rockbiter.', 7, 0);

DELETE FROM `item_dbc` WHERE `ID` BETWEEN 710440 AND 710444;
INSERT INTO `item_dbc` (`ID`,`ClassID`,`SubclassID`,`Sound_Override_Subclassid`,`Material`,`DisplayInfoID`,`InventoryType`,`SheatheType`) VALUES
  (710440, 9, 8, -1, 7, 1102, 0, 0),
  (710441, 9, 8, -1, 7, 1102, 0, 0),
  (710442, 9, 8, -1, 7, 1102, 0, 0),
  (710443, 9, 8, -1, 7, 1102, 0, 0),
  (710444, 9, 8, -1, 7, 1102, 0, 0);
