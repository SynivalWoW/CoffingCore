-- =====================================================================
-- mod-dualclass : dualclass_combo_names DATA
-- Target: acore_world | 45 unique class-pair combos, collision-free
-- =====================================================================
DELETE FROM `dualclass_combo_names`;
INSERT INTO `dualclass_combo_names` (`class_a`, `class_b`, `display_name`, `title_id`) VALUES
(1, 2, 'Templar', 0), -- Warrior + Paladin
(1, 3, 'Outrider', 0), -- Warrior + Hunter
(1, 4, 'Duelist', 0), -- Warrior + Rogue
(1, 5, 'Battlepriest', 0), -- Warrior + Priest
(1, 6, 'Deathblade', 0), -- Warrior + Death Knight
(1, 7, 'Stormblade', 0), -- Warrior + Shaman
(1, 8, 'Battlemage', 0), -- Warrior + Mage
(1, 9, 'Direblade', 0), -- Warrior + Warlock
(1, 11, 'Wildblade', 0), -- Warrior + Druid
(2, 3, 'Lightstalker', 0), -- Paladin + Hunter
(2, 4, 'Vindicator', 0), -- Paladin + Rogue
(2, 5, 'Lightweaver', 0), -- Paladin + Priest
(2, 6, 'Fallen Templar', 0), -- Paladin + Death Knight
(2, 7, 'Earthwarden', 0), -- Paladin + Shaman
(2, 8, 'Spellblade', 0), -- Paladin + Mage
(2, 9, 'Heretic', 0), -- Paladin + Warlock
(2, 11, 'Dawnward', 0), -- Paladin + Druid
(3, 4, 'Shadowstalker', 0), -- Hunter + Rogue
(3, 5, 'Soulhunter', 0), -- Hunter + Priest
(3, 6, 'Frostranger', 0), -- Hunter + Death Knight
(3, 7, 'Beastcaller', 0), -- Hunter + Shaman
(3, 8, 'Spellranger', 0), -- Hunter + Mage
(3, 9, 'Felstalker', 0), -- Hunter + Warlock
(3, 11, 'Beastlord', 0), -- Hunter + Druid
(4, 5, 'Shadowblade', 0), -- Rogue + Priest
(4, 6, 'Deathstalker', 0), -- Rogue + Death Knight
(4, 7, 'Tempest Blade', 0), -- Rogue + Shaman
(4, 8, 'Arcane Blade', 0), -- Rogue + Mage
(4, 9, 'Voidblade', 0), -- Rogue + Warlock
(4, 11, 'Nightstalker', 0), -- Rogue + Druid
(5, 6, 'Runepriest', 0), -- Priest + Death Knight
(5, 7, 'Spiritwarden', 0), -- Priest + Shaman
(5, 8, 'Mindweaver', 0), -- Priest + Mage
(5, 9, 'Soulrender', 0), -- Priest + Warlock
(5, 11, 'Dreamweaver', 0), -- Priest + Druid
(6, 7, 'Runecaller', 0), -- Death Knight + Shaman
(6, 8, 'Runemage', 0), -- Death Knight + Mage
(6, 9, 'Deathcaller', 0), -- Death Knight + Warlock
(6, 11, 'Plaguewarden', 0), -- Death Knight + Druid
(7, 8, 'Stormweaver', 0), -- Shaman + Mage
(7, 9, 'Voidcaller', 0), -- Shaman + Warlock
(7, 11, 'Wildtotem', 0), -- Shaman + Druid
(8, 9, 'Fellbinder', 0), -- Mage + Warlock
(8, 11, 'Moonweaver', 0), -- Mage + Druid
(9, 11, 'Felgrove', 0); -- Warlock + Druid