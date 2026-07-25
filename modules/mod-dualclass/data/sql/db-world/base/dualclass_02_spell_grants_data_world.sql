-- =====================================================================
-- mod-dualclass : dualclass_spell_grants DATA
-- Target: acore_world | 120 signature abilities (12 x 10 classes)
-- cloned_spell_id = 0 intentionally -- populated by DBC clone gen pass
-- source_spell_id = reference 3.3.5a max-rank ID, NEVER granted directly
-- =====================================================================
DELETE FROM `dualclass_spell_grants`;
INSERT INTO `dualclass_spell_grants` (`secondary_class`, `source_spell_id`, `source_spell_name`, `cloned_spell_id`, `min_level`) VALUES
(1, 21551, 'Mortal Strike', 0, 40), -- Warrior
(1, 46924, 'Bladestorm', 0, 60), -- Warrior
(1, 871, 'Shield Wall', 0, 28), -- Warrior
(1, 46968, 'Shockwave', 0, 75), -- Warrior
(1, 12328, 'Sweeping Strikes', 0, 30), -- Warrior
(1, 1719, 'Recklessness', 0, 40), -- Warrior
(1, 12292, 'Death Wish', 0, 40), -- Warrior
(1, 20230, 'Retaliation', 0, 40), -- Warrior
(1, 23920, 'Spell Reflection', 0, 40), -- Warrior
(1, 12809, 'Concussion Blow', 0, 50), -- Warrior
(1, 50720, 'Vigilance', 0, 75), -- Warrior
(1, 23922, 'Shield Slam', 0, 30), -- Warrior
(2, 31935, 'Avenger\'s Shield', 0, 40), -- Paladin
(2, 20473, 'Holy Shock', 0, 40), -- Paladin
(2, 642, 'Divine Shield', 0, 18), -- Paladin
(2, 633, 'Lay on Hands', 0, 30), -- Paladin
(2, 26573, 'Consecration', 0, 20), -- Paladin
(2, 48817, 'Holy Wrath', 0, 50), -- Paladin
(2, 53385, 'Divine Storm', 0, 60), -- Paladin
(2, 31821, 'Aura Mastery', 0, 40), -- Paladin
(2, 53563, 'Beacon of Light', 0, 40), -- Paladin
(2, 53601, 'Sacred Shield', 0, 50), -- Paladin
(2, 853, 'Hammer of Justice', 0, 12), -- Paladin
(2, 498, 'Divine Protection', 0, 8), -- Paladin
(3, 19434, 'Aimed Shot', 0, 30), -- Hunter
(3, 53301, 'Explosive Shot', 0, 65), -- Hunter
(3, 3674, 'Black Arrow', 0, 40), -- Hunter
(3, 61006, 'Kill Shot', 0, 70), -- Hunter
(3, 3045, 'Rapid Fire', 0, 20), -- Hunter
(3, 19574, 'Bestial Wrath', 0, 30), -- Hunter
(3, 34026, 'Kill Command', 0, 40), -- Hunter
(3, 781, 'Disengage', 0, 16), -- Hunter
(3, 1499, 'Freezing Trap', 0, 24), -- Hunter
(3, 75, 'Auto Shot', 0, 1), -- Hunter
(3, 19263, 'Deterrence', 0, 12), -- Hunter
(3, 34490, 'Silencing Shot', 0, 50), -- Hunter
(4, 2098, 'Eviscerate', 0, 8), -- Rogue
(4, 32645, 'Envenom', 0, 50), -- Rogue
(4, 51690, 'Killing Spree', 0, 50), -- Rogue
(4, 36554, 'Shadowstep', 0, 50), -- Rogue
(4, 14177, 'Cold Blood', 0, 20), -- Rogue
(4, 1856, 'Vanish', 0, 22), -- Rogue
(4, 31224, 'Cloak of Shadows', 0, 50), -- Rogue
(4, 51723, 'Fan of Knives', 0, 30), -- Rogue
(4, 51662, 'Hunger for Blood', 0, 60), -- Rogue
(4, 51713, 'Shadow Dance', 0, 50), -- Rogue
(4, 57934, 'Tricks of the Trade', 0, 40), -- Rogue
(4, 14183, 'Premeditation', 0, 50), -- Rogue
(5, 47540, 'Penance', 0, 40), -- Priest
(5, 33206, 'Pain Suppression', 0, 50), -- Priest
(5, 17, 'Power Word: Shield', 0, 6), -- Priest
(5, 47788, 'Guardian Spirit', 0, 60), -- Priest
(5, 15407, 'Mind Flay', 0, 20), -- Priest
(5, 48045, 'Mind Sear', 0, 70), -- Priest
(5, 34433, 'Shadowfiend', 0, 30), -- Priest
(5, 64843, 'Divine Hymn', 0, 60), -- Priest
(5, 33076, 'Prayer of Mending', 0, 40), -- Priest
(5, 34914, 'Vampiric Touch', 0, 40), -- Priest
(5, 8122, 'Psychic Scream', 0, 26), -- Priest
(5, 64901, 'Hymn of Hope', 0, 60), -- Priest
(6, 49998, 'Death Strike', 0, 56), -- Death Knight
(6, 47541, 'Death Coil', 0, 56), -- Death Knight
(6, 45477, 'Icy Touch', 0, 56), -- Death Knight
(6, 49184, 'Howling Blast', 0, 56), -- Death Knight
(6, 43265, 'Death and Decay', 0, 60), -- Death Knight
(6, 42650, 'Army of the Dead', 0, 70), -- Death Knight
(6, 49222, 'Bone Shield', 0, 60), -- Death Knight
(6, 48707, 'Anti-Magic Shell', 0, 56), -- Death Knight
(6, 49203, 'Hungering Cold', 0, 65), -- Death Knight
(6, 49206, 'Summon Gargoyle', 0, 80), -- Death Knight
(6, 55233, 'Vampiric Blood', 0, 65), -- Death Knight
(6, 49194, 'Unholy Blight', 0, 70), -- Death Knight
(7, 51505, 'Lava Burst', 0, 60), -- Shaman
(7, 421, 'Chain Lightning', 0, 32), -- Shaman
(7, 49284, 'Earth Shield', 0, 40), -- Shaman
(7, 61295, 'Riptide', 0, 70), -- Shaman
(7, 32182, 'Heroism', 0, 70), -- Shaman
(7, 51533, 'Feral Spirit', 0, 60), -- Shaman
(7, 51490, 'Thunderstorm', 0, 50), -- Shaman
(7, 17364, 'Stormstrike', 0, 30), -- Shaman
(7, 60103, 'Lava Lash', 0, 40), -- Shaman
(7, 16188, 'Nature\'s Swiftness', 0, 40), -- Shaman
(7, 33757, 'Windfury Weapon', 0, 30), -- Shaman
(7, 8017, 'Rockbiter Weapon', 0, 4), -- Shaman
(8, 11366, 'Pyroblast', 0, 20), -- Mage
(8, 44457, 'Living Bomb', 0, 40), -- Mage
(8, 12472, 'Icy Veins', 0, 40), -- Mage
(8, 11129, 'Combustion', 0, 40), -- Mage
(8, 44572, 'Deep Freeze', 0, 70), -- Mage
(8, 11426, 'Ice Barrier', 0, 26), -- Mage
(8, 55342, 'Mirror Image', 0, 40), -- Mage
(8, 44425, 'Arcane Barrage', 0, 70), -- Mage
(8, 12051, 'Evocation', 0, 20), -- Mage
(8, 44614, 'Frostfire Bolt', 0, 70), -- Mage
(8, 12043, 'Presence of Mind', 0, 30), -- Mage
(8, 12472, 'Cold Snap', 0, 20), -- Mage
(9, 50796, 'Chaos Bolt', 0, 70), -- Warlock
(9, 48181, 'Haunt', 0, 50), -- Warlock
(9, 47847, 'Shadowfury', 0, 60), -- Warlock (was 'Demon Soul' 77801, a Cataclysm-only spell absent from every 3.3.5 Spell.dbc; substituted 2026-07-02 by the DBC clone-gen pass)
(9, 6353, 'Soul Fire', 0, 20), -- Warlock
(9, 47897, 'Shadowflame', 0, 30), -- Warlock
(9, 603, 'Curse of Doom', 0, 38), -- Warlock
(9, 1122, 'Summon Infernal', 0, 50), -- Warlock
(9, 30108, 'Unstable Affliction', 0, 50), -- Warlock
(9, 27243, 'Seed of Corruption', 0, 50), -- Warlock
(9, 32835, 'Soulshatter', 0, 30), -- Warlock
(9, 18708, 'Fel Domination', 0, 30), -- Warlock
(9, 47193, 'Demonic Empowerment', 0, 12), -- Warlock
(11, 48505, 'Starfall', 0, 70), -- Druid
(11, 61384, 'Typhoon', 0, 70), -- Druid
(11, 33831, 'Force of Nature', 0, 40), -- Druid
(11, 48447, 'Tranquility', 0, 30), -- Druid
(11, 18562, 'Swiftmend', 0, 30), -- Druid
(11, 50464, 'Nourish', 0, 60), -- Druid
(11, 50334, 'Berserk', 0, 70), -- Druid
(11, 61336, 'Survival Instincts', 0, 50), -- Druid
(11, 22812, 'Barkskin', 0, 30), -- Druid
(11, 33745, 'Lacerate', 0, 20), -- Druid
(11, 48438, 'Wild Growth', 0, 60), -- Druid
(11, 29166, 'Innervate', 0, 40); -- Druid