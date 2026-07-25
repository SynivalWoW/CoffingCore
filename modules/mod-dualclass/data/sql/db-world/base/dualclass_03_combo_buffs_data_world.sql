-- =====================================================================
-- mod-dualclass : dualclass_combo_buffs DATA
-- Target: acore_world | 90 buffs (2 x 45 combos), all % archetypes
-- pct_value = 0 placeholder, tune at DBC-gen time
-- spell_id = 0 placeholder, populated post-DBC-gen
-- spell_group_id assigned sequentially, A/B share one group
-- =====================================================================
DELETE FROM `dualclass_combo_buffs`;
INSERT INTO `dualclass_combo_buffs` (`class_a`, `class_b`, `slot`, `buff_name`, `archetype`, `pct_value`, `spell_id`, `spell_group_id`) VALUES
(1, 2, 'A', 'Templar\'s Resolve', 'ARMOR_PCT', 0, 0, 9000), -- Warrior+Paladin
(1, 2, 'B', 'Templar\'s Wrath', 'AP_PCT', 0, 0, 9000), -- Warrior+Paladin
(1, 3, 'A', 'Outrider\'s Mark', 'CRIT_PCT', 0, 0, 9001), -- Warrior+Hunter
(1, 3, 'B', 'Outrider\'s Pace', 'MOVESPEED_PCT', 0, 0, 9001), -- Warrior+Hunter
(1, 4, 'A', 'Duelist\'s Edge', 'CRIT_PCT', 0, 0, 9002), -- Warrior+Rogue
(1, 4, 'B', 'Duelist\'s Reflexes', 'DR_PCT', 0, 0, 9002), -- Warrior+Rogue
(1, 5, 'A', 'Battlepriest\'s Zeal', 'AP_PCT', 0, 0, 9003), -- Warrior+Priest
(1, 5, 'B', 'Battlepriest\'s Ward', 'HEAL_RECV_PCT', 0, 0, 9003), -- Warrior+Priest
(1, 6, 'A', 'Deathblade\'s Fury', 'AP_PCT', 0, 0, 9004), -- Warrior+Death Knight
(1, 6, 'B', 'Deathblade\'s Husk', 'DR_PCT', 0, 0, 9004), -- Warrior+Death Knight
(1, 7, 'A', 'Stormblade\'s Surge', 'HASTE_PCT', 0, 0, 9005), -- Warrior+Shaman
(1, 7, 'B', 'Stormblade\'s Bulwark', 'ARMOR_PCT', 0, 0, 9005), -- Warrior+Shaman
(1, 8, 'A', 'Battlemage\'s Ember', 'SP_PCT', 0, 0, 9006), -- Warrior+Mage
(1, 8, 'B', 'Battlemage\'s Aegis', 'DR_PCT', 0, 0, 9006), -- Warrior+Mage
(1, 9, 'A', 'Direblade\'s Malice', 'AP_PCT', 0, 0, 9007), -- Warrior+Warlock
(1, 9, 'B', 'Direblade\'s Pact', 'STAT_PCT', 0, 0, 9007), -- Warrior+Warlock
(1, 11, 'A', 'Wildblade\'s Vigor', 'STAT_PCT', 0, 0, 9008), -- Warrior+Druid
(1, 11, 'B', 'Wildblade\'s Hide', 'ARMOR_PCT', 0, 0, 9008), -- Warrior+Druid
(2, 3, 'A', 'Lightstalker\'s Aim', 'CRIT_PCT', 0, 0, 9009), -- Paladin+Hunter
(2, 3, 'B', 'Lightstalker\'s Grace', 'MOVESPEED_PCT', 0, 0, 9009), -- Paladin+Hunter
(2, 4, 'A', 'Vindicator\'s Judgment', 'CRIT_PCT', 0, 0, 9010), -- Paladin+Rogue
(2, 4, 'B', 'Vindicator\'s Penance', 'THREAT_PCT', 0, 0, 9010), -- Paladin+Rogue
(2, 5, 'A', 'Lightweaver\'s Grace', 'HEAL_RECV_PCT', 0, 0, 9011), -- Paladin+Priest
(2, 5, 'B', 'Lightweaver\'s Devotion', 'MANA_REGEN_PCT', 0, 0, 9011), -- Paladin+Priest
(2, 6, 'A', 'Fallen Templar\'s Curse', 'AP_PCT', 0, 0, 9012), -- Paladin+Death Knight
(2, 6, 'B', 'Fallen Templar\'s Shroud', 'DR_PCT', 0, 0, 9012), -- Paladin+Death Knight
(2, 7, 'A', 'Earthwarden\'s Resolve', 'ARMOR_PCT', 0, 0, 9013), -- Paladin+Shaman
(2, 7, 'B', 'Earthwarden\'s Tide', 'MANA_REGEN_PCT', 0, 0, 9013), -- Paladin+Shaman
(2, 8, 'A', 'Spellblade\'s Brilliance', 'SP_PCT', 0, 0, 9014), -- Paladin+Mage
(2, 8, 'B', 'Spellblade\'s Aegis', 'ARMOR_PCT', 0, 0, 9014), -- Paladin+Mage
(2, 9, 'A', 'Heretic\'s Zeal', 'AP_PCT', 0, 0, 9015), -- Paladin+Warlock
(2, 9, 'B', 'Heretic\'s Bargain', 'STAT_PCT', 0, 0, 9015), -- Paladin+Warlock
(2, 11, 'A', 'Dawnward\'s Bloom', 'HEAL_RECV_PCT', 0, 0, 9016), -- Paladin+Druid
(2, 11, 'B', 'Dawnward\'s Renewal', 'MANA_REGEN_PCT', 0, 0, 9016), -- Paladin+Druid
(3, 4, 'A', 'Shadowstalker\'s Mark', 'CRIT_PCT', 0, 0, 9017), -- Hunter+Rogue
(3, 4, 'B', 'Shadowstalker\'s Stride', 'MOVESPEED_PCT', 0, 0, 9017), -- Hunter+Rogue
(3, 5, 'A', 'Soulhunter\'s Focus', 'RESOURCE_GEN_PCT', 0, 0, 9018), -- Hunter+Priest
(3, 5, 'B', 'Soulhunter\'s Grace', 'HEAL_RECV_PCT', 0, 0, 9018), -- Hunter+Priest
(3, 6, 'A', 'Frostranger\'s Chill', 'CRIT_PCT', 0, 0, 9019), -- Hunter+Death Knight
(3, 6, 'B', 'Frostranger\'s Husk', 'DR_PCT', 0, 0, 9019), -- Hunter+Death Knight
(3, 7, 'A', 'Beastcaller\'s Fury', 'AP_PCT', 0, 0, 9020), -- Hunter+Shaman
(3, 7, 'B', 'Beastcaller\'s Tide', 'MANA_REGEN_PCT', 0, 0, 9020), -- Hunter+Shaman
(3, 8, 'A', 'Spellranger\'s Focus', 'SP_PCT', 0, 0, 9021), -- Hunter+Mage
(3, 8, 'B', 'Spellranger\'s Stride', 'MOVESPEED_PCT', 0, 0, 9021), -- Hunter+Mage
(3, 9, 'A', 'Felstalker\'s Malice', 'AP_PCT', 0, 0, 9022), -- Hunter+Warlock
(3, 9, 'B', 'Felstalker\'s Pact', 'STAT_PCT', 0, 0, 9022), -- Hunter+Warlock
(3, 11, 'A', 'Beastlord\'s Vigor', 'STAT_PCT', 0, 0, 9023), -- Hunter+Druid
(3, 11, 'B', 'Beastlord\'s Pace', 'MOVESPEED_PCT', 0, 0, 9023), -- Hunter+Druid
(4, 5, 'A', 'Shadowblade\'s Zeal', 'CRIT_PCT', 0, 0, 9024), -- Rogue+Priest
(4, 5, 'B', 'Shadowblade\'s Ward', 'HEAL_RECV_PCT', 0, 0, 9024), -- Rogue+Priest
(4, 6, 'A', 'Deathstalker\'s Mark', 'CRIT_PCT', 0, 0, 9025), -- Rogue+Death Knight
(4, 6, 'B', 'Deathstalker\'s Husk', 'DR_PCT', 0, 0, 9025), -- Rogue+Death Knight
(4, 7, 'A', 'Tempest Blade\'s Surge', 'HASTE_PCT', 0, 0, 9026), -- Rogue+Shaman
(4, 7, 'B', 'Tempest Blade\'s Tide', 'RESOURCE_GEN_PCT', 0, 0, 9026), -- Rogue+Shaman
(4, 8, 'A', 'Arcane Blade\'s Edge', 'SP_PCT', 0, 0, 9027), -- Rogue+Mage
(4, 8, 'B', 'Arcane Blade\'s Reflexes', 'DR_PCT', 0, 0, 9027), -- Rogue+Mage
(4, 9, 'A', 'Voidblade\'s Malice', 'CRIT_PCT', 0, 0, 9028), -- Rogue+Warlock
(4, 9, 'B', 'Voidblade\'s Pact', 'STAT_PCT', 0, 0, 9028), -- Rogue+Warlock
(4, 11, 'A', 'Nightstalker\'s Vigor', 'STAT_PCT', 0, 0, 9029), -- Rogue+Druid
(4, 11, 'B', 'Nightstalker\'s Hide', 'DR_PCT', 0, 0, 9029), -- Rogue+Druid
(5, 6, 'A', 'Runepriest\'s Curse', 'SP_PCT', 0, 0, 9030), -- Priest+Death Knight
(5, 6, 'B', 'Runepriest\'s Shroud', 'HEAL_RECV_PCT', 0, 0, 9030), -- Priest+Death Knight
(5, 7, 'A', 'Spiritwarden\'s Tide', 'MANA_REGEN_PCT', 0, 0, 9031), -- Priest+Shaman
(5, 7, 'B', 'Spiritwarden\'s Grace', 'HEAL_RECV_PCT', 0, 0, 9031), -- Priest+Shaman
(5, 8, 'A', 'Mindweaver\'s Brilliance', 'SP_PCT', 0, 0, 9032), -- Priest+Mage
(5, 8, 'B', 'Mindweaver\'s Focus', 'MANA_REGEN_PCT', 0, 0, 9032), -- Priest+Mage
(5, 9, 'A', 'Soulrender\'s Malice', 'SP_PCT', 0, 0, 9033), -- Priest+Warlock
(5, 9, 'B', 'Soulrender\'s Bargain', 'HEAL_RECV_PCT', 0, 0, 9033), -- Priest+Warlock
(5, 11, 'A', 'Dreamweaver\'s Bloom', 'HEAL_RECV_PCT', 0, 0, 9034), -- Priest+Druid
(5, 11, 'B', 'Dreamweaver\'s Renewal', 'MANA_REGEN_PCT', 0, 0, 9034), -- Priest+Druid
(6, 7, 'A', 'Runecaller\'s Surge', 'HASTE_PCT', 0, 0, 9035), -- Death Knight+Shaman
(6, 7, 'B', 'Runecaller\'s Husk', 'DR_PCT', 0, 0, 9035), -- Death Knight+Shaman
(6, 8, 'A', 'Runemage\'s Chill', 'SP_PCT', 0, 0, 9036), -- Death Knight+Mage
(6, 8, 'B', 'Runemage\'s Shroud', 'DR_PCT', 0, 0, 9036), -- Death Knight+Mage
(6, 9, 'A', 'Deathcaller\'s Malice', 'SP_PCT', 0, 0, 9037), -- Death Knight+Warlock
(6, 9, 'B', 'Deathcaller\'s Pact', 'DR_PCT', 0, 0, 9037), -- Death Knight+Warlock
(6, 11, 'A', 'Plaguewarden\'s Vigor', 'STAT_PCT', 0, 0, 9038), -- Death Knight+Druid
(6, 11, 'B', 'Plaguewarden\'s Husk', 'DR_PCT', 0, 0, 9038), -- Death Knight+Druid
(7, 8, 'A', 'Stormweaver\'s Surge', 'SP_PCT', 0, 0, 9039), -- Shaman+Mage
(7, 8, 'B', 'Stormweaver\'s Tide', 'MANA_REGEN_PCT', 0, 0, 9039), -- Shaman+Mage
(7, 9, 'A', 'Voidcaller\'s Malice', 'SP_PCT', 0, 0, 9040), -- Shaman+Warlock
(7, 9, 'B', 'Voidcaller\'s Tide', 'MANA_REGEN_PCT', 0, 0, 9040), -- Shaman+Warlock
(7, 11, 'A', 'Wildtotem\'s Vigor', 'STAT_PCT', 0, 0, 9041), -- Shaman+Druid
(7, 11, 'B', 'Wildtotem\'s Tide', 'MANA_REGEN_PCT', 0, 0, 9041), -- Shaman+Druid
(8, 9, 'A', 'Fellbinder\'s Brilliance', 'SP_PCT', 0, 0, 9042), -- Mage+Warlock
(8, 9, 'B', 'Fellbinder\'s Pact', 'STAT_PCT', 0, 0, 9042), -- Mage+Warlock
(8, 11, 'A', 'Moonweaver\'s Brilliance', 'SP_PCT', 0, 0, 9043), -- Mage+Druid
(8, 11, 'B', 'Moonweaver\'s Bloom', 'HEAL_RECV_PCT', 0, 0, 9043), -- Mage+Druid
(9, 11, 'A', 'Felgrove\'s Malice', 'SP_PCT', 0, 0, 9044), -- Warlock+Druid
(9, 11, 'B', 'Felgrove\'s Renewal', 'MANA_REGEN_PCT', 0, 0, 9044); -- Warlock+Druid