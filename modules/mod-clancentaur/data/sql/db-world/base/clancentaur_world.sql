-- ############################################################################
-- # mod-clancentaur — Gelkis & Magram Centaur Reputation System (world data) #
-- #                                                                          #
-- # Merged from ClanCentaur-main SQL/Items.sql + SQL/NPCVendors.sql.         #
-- # CoffingQuest re-ID fix applied:                                          #
-- #   creature_template / creature_template_model / npc_vendor / creature.id1#
-- #     320 -> 600320 (Earthcaller Jalyssa, Gelkis Quartermaster)            #
-- #     321 -> 600321 (Deathcaller Aisha,  Magram Quartermaster)             #
-- #   creature GUIDs 10001217 -> 20001217, 10001218 -> 20001218              #
-- # (stock entries 320/321 are Blizzard's [UNUSED] Brother Cryus/Deros —     #
-- #  left untouched).                                                        #
-- # Idempotent: every INSERT is guarded by a matching DELETE.                #
-- ############################################################################

-- ######################################################################
-- # Magram Clan Centaur Custom Reputation Items                        #
-- # Faction ID: 93 (Magram Clan Centaur)                               #
-- ######################################################################
DELETE FROM `item_template`
WHERE `entry` IN (200300, 200301, 200302, 200303, 200304, 200305, 200306, 200307, 200308, 200309);
INSERT INTO `item_template` (entry,class,subclass,SoundOverrideSubclass,name,displayid,Quality,Flags,FlagsExtra,BuyCount,BuyPrice,SellPrice,InventoryType,AllowableClass,AllowableRace,ItemLevel,RequiredLevel,RequiredSkill,RequiredSkillRank,requiredspell,requiredhonorrank,RequiredCityRank,RequiredReputationFaction,RequiredReputationRank,maxcount,stackable,ContainerSlots,stat_type1,stat_value1,stat_type2,stat_value2,stat_type3,stat_value3,stat_type4,stat_value4,stat_type5,stat_value5,stat_type6,stat_value6,stat_type7,stat_value7,stat_type8,stat_value8,stat_type9,stat_value9,stat_type10,stat_value10,ScalingStatDistribution,ScalingStatValue,dmg_min1,dmg_max1,dmg_type1,dmg_min2,dmg_max2,dmg_type2,armor,holy_res,fire_res,nature_res,frost_res,shadow_res,arcane_res,delay,ammo_type,RangedModRange,spellid_1,spelltrigger_1,spellcharges_1,spellppmRate_1,spellcooldown_1,spellcategory_1,spellcategorycooldown_1,spellid_2,spelltrigger_2,spellcharges_2,spellppmRate_2,spellcooldown_2,spellcategory_2,spellcategorycooldown_2,spellid_3,spelltrigger_3,spellcharges_3,spellppmRate_3,spellcooldown_3,spellcategory_3,spellcategorycooldown_3,spellid_4,spelltrigger_4,spellcharges_4,spellppmRate_4,spellcooldown_4,spellcategory_4,spellcategorycooldown_4,spellid_5,spelltrigger_5,spellcharges_5,spellppmRate_5,spellcooldown_5,spellcategory_5,spellcategorycooldown_5,bonding,description,PageText,LanguageID,PageMaterial,startquest,lockid,Material,sheath,RandomProperty,RandomSuffix,block,itemset,MaxDurability,area,`Map`,BagFamily,TotemCategory,socketColor_1,socketContent_1,socketColor_2,socketContent_2,socketColor_3,socketContent_3,socketBonus,GemProperties,RequiredDisenchantSkill,ArmorDamageModifier,duration,ItemLimitCategory,HolidayId,ScriptName,DisenchantID,FoodType,minMoneyLoot,maxMoneyLoot,flagsCustom,VerifiedBuild) VALUES
	 (200300,2,1,-1,'Dar''kar of the Third Khan',22114,4,0,0,1,450000,49205,17,-1,-1,53,48,0,0,0,0,0,93,7,0,1,0,32,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,148.0,224.0,0,0.0,0.0,0,0,0,0,0,0,0,0,3600,0,0.0,0,0,0,0.0,0,0,0,0,0,0,0.0,0,0,0,0,0,0,0.0,0,0,0,0,0,0,0.0,0,0,0,0,0,0,0.0,0,0,0,1,'The mighty long-axe once wielded during the time of the third khan.',0,0,0,0,0,1,3,0,0,0,0,120,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200301,2,15,-1,'Ceremonial Magram Dagger',22248,3,0,0,1,150000,35629,13,-1,-1,53,48,0,0,0,0,0,93,6,0,1,0,3,7,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,49.0,89.0,0,0.0,0.0,0,0,0,0,0,0,0,0,1900,0,0.0,7573,1,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'',0,0,0,0,0,1,3,0,0,0,0,65,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200302,4,4,-1,'Gauntlets of the Khan',33868,3,0,0,1,42500,10635,10,-1,-1,53,48,0,0,0,0,0,93,6,0,1,0,4,12,3,4,32,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,402,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,0,0,0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,6,0,0,0,0,0,45,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200303,2,2,-1,'Magram Windstriker',21112,3,0,0,1,92500,23308,15,-1,-1,53,48,0,0,0,0,0,93,6,0,1,0,5,4,39,12,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,71.0,92.0,0,5.0,7.0,3,0,0,0,0,0,0,0,2900,2,100.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,2,0,0,0,0,0,75,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200304,4,2,-1,'Centaur Battle Harness',11382,3,0,0,1,123812,30953,5,-1,-1,65,60,0,0,0,0,0,93,7,0,1,0,3,16,4,5,32,1,36,1,38,12,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,173,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,'',0,0,0,0,0,8,0,0,0,0,0,100,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',49,0,0,0,0,12340),
(200305,4,1,-1,'Dustguider Sash',17218,3,0,0,1,57236,10439,6,-1,-1,65,60,0,0,0,0,0,93,7,0,1,0,5,9,41,26,43,5,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,48,0,0,9,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'',0,0,0,0,0,7,0,0,0,0,0,30,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',49,0,0,0,0,12340),
(200306,2,2,-1,'Centaur Longbow',20713,2,0,8192,1,3046,609,15,-1,-1,16,11,0,0,0,0,0,93,0,0,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9.0,18.0,0,0.0,0.0,0,0,0,0,0,0,0,0,2200,0,100.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'',0,0,0,0,0,2,0,0,0,0,0,40,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',0,0,0,0,0,15595),
(200307,4,2,-1,'Centaur Stompers',25709,2,0,0,1,22500,5622,8,-1,-1,43,38,0,0,0,0,0,93,5,0,1,0,3,10,4,7,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,81,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,8,0,0,0,0,0,45,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',0,0,0,0,0,12340),
(200308,4,3,-1,'Packrunner Harness',27363,2,0,0,1,35000,8624,5,-1,-1,43,38,0,0,0,0,0,93,5,0,1,0,3,16,5,7,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,244,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,1,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,5,0,0,0,0,0,100,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',0,0,0,0,0,12340),
(200309,4,1,-1,'Windwatcher Sash',17218,2,0,0,1,2122,424,6,-1,-1,43,38,0,0,0,0,0,93,5,0,1,0,6,7,5,3,41,9,42,9,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,32,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'',0,0,0,0,0,7,0,0,0,0,0,25,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340);

-- ######################################################################
-- # Gelkis Clan Centaur Custom Reputation Items                        #
-- # Faction ID: 92 (Gelkis Clan Centaur)                               #
-- ######################################################################
DELETE FROM `item_template`
WHERE `entry` IN (200310, 200311, 200312, 200313, 200314, 200315, 200316, 200317, 200318);
INSERT INTO `item_template` (entry,class,subclass,SoundOverrideSubclass,name,displayid,Quality,Flags,FlagsExtra,BuyCount,BuyPrice,SellPrice,InventoryType,AllowableClass,AllowableRace,ItemLevel,RequiredLevel,RequiredSkill,RequiredSkillRank,requiredspell,requiredhonorrank,RequiredCityRank,RequiredReputationFaction,RequiredReputationRank,maxcount,stackable,ContainerSlots,stat_type1,stat_value1,stat_type2,stat_value2,stat_type3,stat_value3,stat_type4,stat_value4,stat_type5,stat_value5,stat_type6,stat_value6,stat_type7,stat_value7,stat_type8,stat_value8,stat_type9,stat_value9,stat_type10,stat_value10,ScalingStatDistribution,ScalingStatValue,dmg_min1,dmg_max1,dmg_type1,dmg_min2,dmg_max2,dmg_type2,armor,holy_res,fire_res,nature_res,frost_res,shadow_res,arcane_res,delay,ammo_type,RangedModRange,spellid_1,spelltrigger_1,spellcharges_1,spellppmRate_1,spellcooldown_1,spellcategory_1,spellcategorycooldown_1,spellid_2,spelltrigger_2,spellcharges_2,spellppmRate_2,spellcooldown_2,spellcategory_2,spellcategorycooldown_2,spellid_3,spelltrigger_3,spellcharges_3,spellppmRate_3,spellcooldown_3,spellcategory_3,spellcategorycooldown_3,spellid_4,spelltrigger_4,spellcharges_4,spellppmRate_4,spellcooldown_4,spellcategory_4,spellcategorycooldown_4,spellid_5,spelltrigger_5,spellcharges_5,spellppmRate_5,spellcooldown_5,spellcategory_5,spellcategorycooldown_5,bonding,description,PageText,LanguageID,PageMaterial,startquest,lockid,Material,sheath,RandomProperty,RandomSuffix,block,itemset,MaxDurability,area,`Map`,BagFamily,TotemCategory,socketColor_1,socketContent_1,socketColor_2,socketContent_2,socketColor_3,socketContent_3,socketBonus,GemProperties,RequiredDisenchantSkill,ArmorDamageModifier,duration,ItemLimitCategory,HolidayId,ScriptName,DisenchantID,FoodType,minMoneyLoot,maxMoneyLoot,flagsCustom,VerifiedBuild) VALUES
	 (200310,2,10,-1,'Batu''kar of the Second Khan',20316,4,0,0,1,250000,602106,17,-1,-1,53,48,0,0,0,0,0,92,7,0,1,0,42,24,41,24,43,8,32,1,36,1,0,0,0,0,0,0,0,0,0,0,0,0,121.0,209.0,0,0.0,0.0,0,0,0,0,25,0,0,0,3200,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'The staff of earth, once wielded during the time of the second khan.',0,0,0,0,0,2,2,0,0,0,0,120,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',0,0,0,0,0,12340),
(200311,4,0,-1,'Ceremonial Centaur Ring',14438,3,524288,0,1,55000,13699,11,-1,-1,53,48,0,0,0,0,0,92,6,0,1,0,38,28,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200312,2,4,-1,'Gelkis Earthbinder',19703,3,0,0,1,125000,31245,21,-1,-1,53,48,0,0,0,0,0,92,6,0,1,0,6,3,41,24,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,66.0,124.0,0,0.0,0.0,0,0,0,0,6,0,0,0,2700,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'In harmony with the earth.',0,0,0,0,0,2,3,0,0,0,0,90,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200313,4,4,-1,'Maraudine Oath Pauldrons',26875,3,0,0,1,40000,9208,3,-1,-1,53,48,0,0,0,0,0,92,6,0,1,0,4,18,3,3,36,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,407,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,5,0,0,0,0,0,80,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200314,4,1,-1,'Windbinder Gloves',16779,3,0,0,1,1147,229,10,-1,-1,65,60,0,0,0,0,0,92,7,0,1,0,42,30,41,30,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,41,0,0,5,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'',0,0,0,0,0,7,0,0,0,0,0,30,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',49,0,0,0,0,12340),
(200315,4,3,-1,'Mantle of Centaur Authority',26894,3,0,0,1,74836,18709,3,-1,-1,65,60,0,0,0,0,0,92,7,0,1,0,7,17,6,6,0,0,14,1,12,6,46,3,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,549,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'',0,0,0,0,0,6,0,0,0,0,0,80,0,0,0,0,0,0,0,0,0,0,0,0,-1,0.0,0,0,0,'',49,0,0,0,0,12340),
(200316,4,2,-1,'Centaur Skullcap',27774,2,0,0,1,25000,6087,1,-1,-1,43,38,0,0,0,0,0,92,5,0,1,0,7,9,4,4,12,4,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,198,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,2,'',0,0,0,0,0,8,0,0,0,0,0,60,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200317,4,1,-1,'Grips of the Unified Storm',17178,2,0,0,1,10000,2407,10,-1,-1,43,38,0,0,0,0,0,92,5,0,1,0,41,20,42,20,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,36,0,5,5,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,7,0,0,0,0,0,25,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340),
(200318,4,2,-1,'Warleader Sash',27579,2,0,0,1,15000,3678,6,-1,-1,43,38,0,0,0,0,0,92,5,0,1,0,4,4,32,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0.0,0,0.0,0.0,0,68,0,0,0,0,0,0,0,0,0.0,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,0,0,0,0.0,-1,0,-1,1,'',0,0,0,0,0,8,0,0,0,0,0,30,0,0,0,0,0,0,0,0,0,0,0,0,0,0.0,0,0,0,'',0,0,0,0,0,12340);

-- ######################################################--
--  NPC VENDOR - 600321: DEATHCALLER AISHA
--      Magram Quartermaster (reputation faction 93)
--      (source entry 321, re-ID'd to 600321)
-- ######################################################--
DELETE FROM `creature_template` WHERE (`entry` = 600321);
INSERT INTO `creature_template` (`entry`, `difficulty_entry_1`, `difficulty_entry_2`, `difficulty_entry_3`, `KillCredit1`, `KillCredit2`, `name`, `subname`, `IconName`, `gossip_menu_id`, `minlevel`, `maxlevel`, `exp`, `faction`, `npcflag`, `speed_walk`, `speed_run`, `speed_swim`, `speed_flight`, `detection_range`, `rank`, `dmgschool`, `DamageModifier`, `BaseAttackTime`, `RangeAttackTime`, `BaseVariance`, `RangeVariance`, `unit_class`, `unit_flags`, `unit_flags2`, `dynamicflags`, `family`, `type`, `type_flags`, `lootid`, `pickpocketloot`, `skinloot`, `PetSpellDataId`, `VehicleId`, `mingold`, `maxgold`, `AIName`, `MovementType`, `HoverHeight`, `HealthModifier`, `ManaModifier`, `ArmorModifier`, `ExperienceModifier`, `RacialLeader`, `movementId`, `RegenHealth`, `flags_extra`, `ScriptName`, `VerifiedBuild`) VALUES
(600321, 0, 0, 0, 0, 0, 'Deathcaller Aisha', 'Magram Quartermaster', 'Buy', 0, 11, 11, 0, 35, 4224, 1, 1.14286, 1, 1, 18, 0, 0, 1, 2000, 2000, 1, 1, 1, 512, 2048, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 0, '', 0, 1, 1, 1, 1, 1, 0, 0, 1, 2, '', 12340);

DELETE FROM `creature_template_model` WHERE (`CreatureID` = 600321);
INSERT INTO `creature_template_model` (`CreatureID`, `Idx`, `CreatureDisplayID`, `DisplayScale`, `Probability`, `VerifiedBuild`) VALUES
(600321, 0, 9431, 1, 1, 12340);

DELETE FROM `npc_vendor` WHERE (`entry` = 600321);
INSERT INTO `npc_vendor` (`entry`, `slot`, `item`, `maxcount`, `incrtime`, `ExtendedCost`, `VerifiedBuild`) VALUES
(600321, 1, 200300, 0, 0, 0, 12340),
(600321, 2, 200301, 0, 0, 0, 12340),
(600321, 3, 200302, 0, 0, 0, 12340),
(600321, 4, 200303, 0, 0, 0, 12340),
(600321, 5, 200304, 0, 0, 0, 12340),
(600321, 6, 200305, 0, 0, 0, 12340),
(600321, 7, 200306, 0, 0, 0, 12340),
(600321, 8, 200307, 0, 0, 0, 12340),
(600321, 9, 200308, 0, 0, 0, 12340),
(600321, 10, 200309, 0, 0, 0, 12340);

DELETE FROM `creature` WHERE (`guid` = 20001218) OR (`id` = 600321);
INSERT INTO `creature` (`guid`, `id`, `map`, `zoneId`, `areaId`, `spawnMask`, `phaseMask`, `equipment_id`, `position_x`, `position_y`, `position_z`, `orientation`, `spawntimesecs`, `wander_distance`, `currentwaypoint`, `curhealth`, `curmana`, `MovementType`, `npcflag`, `unit_flags`, `dynamicflags`, `ScriptName`, `VerifiedBuild`, `CreateObject`, `Comment`) VALUES
(20001218, 600321, 1, 0, 0, 1, 1, 0, -1583.57, 933.561, 89.9789, 0.00612077, 300, 0, 0, 222, 0, 0, 0, 0, 0, '', NULL, 0, 'Deathcaller Aisha');

-- ######################################################--
--  NPC VENDOR - 600320: EARTHCALLER JALYSSA
--      Gelkis Quartermaster (reputation faction 92)
--      (source entry 320, re-ID'd to 600320)
-- ######################################################--
DELETE FROM `creature_template` WHERE (`entry` = 600320);
INSERT INTO `creature_template` (`entry`, `difficulty_entry_1`, `difficulty_entry_2`, `difficulty_entry_3`, `KillCredit1`, `KillCredit2`, `name`, `subname`, `IconName`, `gossip_menu_id`, `minlevel`, `maxlevel`, `exp`, `faction`, `npcflag`, `speed_walk`, `speed_run`, `speed_swim`, `speed_flight`, `detection_range`, `rank`, `dmgschool`, `DamageModifier`, `BaseAttackTime`, `RangeAttackTime`, `BaseVariance`, `RangeVariance`, `unit_class`, `unit_flags`, `unit_flags2`, `dynamicflags`, `family`, `type`, `type_flags`, `lootid`, `pickpocketloot`, `skinloot`, `PetSpellDataId`, `VehicleId`, `mingold`, `maxgold`, `AIName`, `MovementType`, `HoverHeight`, `HealthModifier`, `ManaModifier`, `ArmorModifier`, `ExperienceModifier`, `RacialLeader`, `movementId`, `RegenHealth`, `flags_extra`, `ScriptName`, `VerifiedBuild`) VALUES
(600320, 0, 0, 0, 0, 0, 'Earthcaller Jalyssa', 'Gelkis Quartermaster', 'Buy', 0, 11, 11, 0, 35, 8064, 1, 1.14286, 1, 1, 18, 0, 0, 1, 2000, 2000, 1, 1, 1, 512, 2048, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 0, '', 0, 1, 1, 1, 1, 1, 0, 0, 1, 2, '', 12340);

DELETE FROM `creature_template_model` WHERE (`CreatureID` = 600320);
INSERT INTO `creature_template_model` (`CreatureID`, `Idx`, `CreatureDisplayID`, `DisplayScale`, `Probability`, `VerifiedBuild`) VALUES
(600320, 0, 9424, 1, 1, 12340);

DELETE FROM `npc_vendor` WHERE (`entry` = 600320);
INSERT INTO `npc_vendor` (`entry`, `slot`, `item`, `maxcount`, `incrtime`, `ExtendedCost`, `VerifiedBuild`) VALUES
(600320, 1, 200310, 0, 0, 0, 12340),
(600320, 2, 200311, 0, 0, 0, 12340),
(600320, 3, 200312, 0, 0, 0, 12340),
(600320, 4, 200313, 0, 0, 0, 12340),
(600320, 5, 200314, 0, 0, 0, 12340),
(600320, 6, 200315, 0, 0, 0, 12340),
(600320, 7, 200316, 0, 0, 0, 12340),
(600320, 8, 200317, 0, 0, 0, 12340),
(600320, 9, 200318, 0, 0, 0, 12340);

DELETE FROM `creature` WHERE (`guid` = 20001217) OR (`id` = 600320);
INSERT INTO `creature` (`guid`, `id`, `map`, `zoneId`, `areaId`, `spawnMask`, `phaseMask`, `equipment_id`, `position_x`, `position_y`, `position_z`, `orientation`, `spawntimesecs`, `wander_distance`, `currentwaypoint`, `curhealth`, `curmana`, `MovementType`, `npcflag`, `unit_flags`, `dynamicflags`, `ScriptName`, `VerifiedBuild`, `CreateObject`, `Comment`) VALUES
(20001217, 600320, 1, 0, 0, 1, 1, 0, -1928.31, 2595.88, 63.0435, 5.64905, 300, 0, 0, 222, 0, 0, 0, 0, 0, '', NULL, 0, 'Earthcaller Jalyssa');
