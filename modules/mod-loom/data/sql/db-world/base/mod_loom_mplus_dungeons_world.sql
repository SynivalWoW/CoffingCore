-- ============================================================================
-- mod-loom — Mythic+ DUNGEON ROSTER  (world DB: dungeons + encounters)
-- ============================================================================
-- Consumed by LoomMythicPlus.cpp (LoadCatalog):
--   mod_loom_mplus_dungeons(dungeon_id, map_id, trash_required, time_limit,
--                           final_encounter, boss_count)
--     dungeon_id MUST be the LFGDungeons.dbc id (difficulty-0 5-man entry) —
--     the client UI passes it straight to GetLFGDungeonInfo() for the display
--     name and HARD-ERRORS on a nil name (SocketKeystoneFrame Socket.lua:14).
--     Every id below was read out of the client's own effective DBC
--     (data\enus\patch-enus-3.mpq -> DBFilesClient\LFGDungeons.dbc), so the
--     id->name->map mapping is exact for this client.
--     map_id          = instance map (also from that DBC row).
--     trash_required  = non-boss kills for 100% enemy forces (display/forces bar).
--     time_limit      = timed-clear seconds (0 -> Loom.Mplus.BaseTimeLimit).
--     final_encounter = creature entry of the final boss. With curated
--                       encounter rows the run completes when every listed
--                       boss has been credited (encDone >= encReq); on the
--                       boss_count fallback path it completes only when
--                       encDone >= encReq AND this final boss was credited
--                       (0 = no gate), so cross-wing/optional bosses cannot
--                       finish a key without the wing's mandatory end boss.
--     boss_count      = MANDATORY boss kills to complete the run; used as
--                       encReq when no mod_loom_mplus_encounters rows exist.
--                       Counts deliberately exclude optional/rare bosses so a
--                       straight clear path always finishes the key.
--   mod_loom_mplus_encounters(dungeon_id, encounter_id, name, ordinal)
--     Ordered boss list for the objective tracker (SS 2503 tail). When rows
--     exist for a dungeon they override boss_count as encReq, so ONLY list
--     bosses a normal clear must kill. encounter_id = boss creature entry.
--     Full lists are shipped for the 16 WotLK dungeons; classic/TBC roster
--     rows rely on boss_count (empty mapdata tail is allowed by the client).
-- Affixes + scaling live in mod_loom_mplus_world.sql.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `mod_loom_mplus_dungeons` (
  `dungeon_id`      INT UNSIGNED NOT NULL COMMENT 'LFGDungeons.dbc id (difficulty 0)',
  `map_id`          INT UNSIGNED NOT NULL DEFAULT 0,
  `trash_required`  INT UNSIGNED NOT NULL DEFAULT 0,
  `time_limit`      INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'seconds; 0 = Loom.Mplus.BaseTimeLimit',
  `final_encounter` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'final boss creature entry',
  `boss_count`      INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'mandatory bosses (encReq fallback)',
  PRIMARY KEY (`dungeon_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `mod_loom_mplus_encounters` (
  `dungeon_id`   INT UNSIGNED NOT NULL,
  `encounter_id` INT UNSIGNED NOT NULL COMMENT 'boss creature entry',
  `name`         VARCHAR(64)  NOT NULL DEFAULT '',
  `ordinal`      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`dungeon_id`, `encounter_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_mplus_dungeons`;
INSERT INTO `mod_loom_mplus_dungeons`
  (`dungeon_id`, `map_id`, `trash_required`, `time_limit`, `final_encounter`, `boss_count`) VALUES
-- ── Classic (LFG group 1) ────────────────────────────────────────────────────
  (  1,  43, 110, 2700,  3654, 7),  -- Wailing Caverns                (Mutanus the Devourer)
  (  2, 289, 130, 3000,  1853, 9),  -- Scholomance                    (Darkmaster Gandling)
  (  4, 389,  50, 1200, 11520, 4),  -- Ragefire Chasm                 (Taragaman the Hungerer)
  (  6,  36,  80, 1800,   639, 6),  -- Deadmines                      (Edwin VanCleef)
  (  8,  33,  90, 1800,  4275, 7),  -- Shadowfang Keep                (Archmage Arugal)
  ( 10,  48, 100, 2400,  4829, 6),  -- Blackfathom Deeps              (Aku'mai)
  ( 12,  34,  50, 1200,  1716, 4),  -- Stormwind Stockade             (Bazil Thredd)
  ( 14,  90, 110, 2700,  7800, 5),  -- Gnomeregan                     (Mekgineer Thermaplugg)
  ( 16,  47,  90, 2100,  4421, 5),  -- Razorfen Kraul                 (Charlga Razorflank)
  ( 18, 189,  40,  900,  4543, 2),  -- Scarlet Monastery - Graveyard  (Bloodmage Thalnos)
  ( 20, 129,  90, 2100,  7358, 5),  -- Razorfen Downs                 (Amnennar the Coldbringer)
  ( 22,  70, 110, 2700,  2748, 6),  -- Uldaman                        (Archaedas)
  ( 24, 209, 110, 2400,  7267, 6),  -- Zul'Farrak                     (Chief Ukorz Sandscalp)
  ( 26, 349,  70, 1800, 12258, 2),  -- Maraudon - Orange Crystals     (Razorlash)
  ( 28, 109, 120, 2700,  5709, 5),  -- Sunken Temple                  (Shade of Eranikus)
  ( 30, 230, 100, 2400,  9018, 4),  -- Blackrock Depths - Prison      (High Interrogator Gerstahn)  -- wing scope approximate
  ( 32, 229, 120, 2700,  9568, 6),  -- Lower Blackrock Spire          (Overlord Wyrmthalak)
  ( 34, 429,  70, 1800, 11492, 3),  -- Dire Maul - East               (Alzzin the Wildshaper)
  ( 36, 429,  80, 2100, 11486, 5),  -- Dire Maul - West               (Prince Tortheldrin)
  ( 38, 429,  70, 1800, 11501, 5),  -- Dire Maul - North              (King Gordok)
  ( 40, 329, 100, 2400, 10813, 5),  -- Stratholme - Main Gate         (Balnazzar)
  (163, 189,  60, 1200,  3975, 1),  -- Scarlet Monastery - Armory     (Herod)
  (164, 189,  80, 1500,  3977, 3),  -- Scarlet Monastery - Cathedral  (High Inquisitor Whitemane)
  (165, 189,  70, 1500,  6487, 2),  -- Scarlet Monastery - Library    (Arcanist Doan)
  (272, 349,  70, 1800, 12225, 2),  -- Maraudon - Purple Crystals     (Celebras the Cursed)
  (273, 349,  80, 2100, 12201, 3),  -- Maraudon - Pristine Waters     (Princess Theradras)
  (274, 329, 100, 2400, 10440, 6),  -- Stratholme - Service Entrance  (Baron Rivendare)
  (276, 230, 130, 3000,  9019, 6),  -- Blackrock Depths - Upper City  (Emperor Dagran Thaurissan)  -- wing scope approximate
-- ── The Burning Crusade (LFG group 2) ────────────────────────────────────────
  (136, 543,  60, 1500, 17536, 3),  -- Hellfire Ramparts              (Nazan; Vazruden duo)
  (137, 542,  70, 1500, 17377, 3),  -- Blood Furnace                  (Keli'dan the Breaker)
  (138, 540, 110, 2400, 16808, 3),  -- Shattered Halls                (Warchief Kargath Bladefist)
  (140, 547,  80, 1800, 17942, 3),  -- Slave Pens                     (Quagmirran)
  (146, 546,  80, 1800, 17882, 4),  -- Underbog                       (The Black Stalker)
  (147, 545,  90, 2100, 17798, 3),  -- The Steamvault                 (Warlord Kalithresh)
  (148, 557,  80, 1800, 18344, 3),  -- Mana-Tombs                     (Nexus-Prince Shaffar)
  (149, 558,  70, 1500, 18373, 2),  -- Auchenai Crypts                (Exarch Maladaar)
  (150, 556,  80, 1800, 18473, 2),  -- Sethekk Halls                  (Talon King Ikiss)
  (151, 555, 100, 2400, 18708, 4),  -- Shadow Labyrinth               (Murmur)
  (170, 560,  80, 1800, 18096, 3),  -- The Escape From Durnholde      (Epoch Hunter)
  (171, 269,  60, 1500, 17881, 3),  -- The Black Morass               (Aeonus)
  (172, 554,  80, 1800, 19220, 3),  -- The Mechanar                   (Pathaleon the Calculator)
  (173, 553,  90, 2100, 17977, 5),  -- The Botanica                   (Warp Splinter)
  (174, 552,  90, 2100, 20912, 4),  -- The Arcatraz                   (Harbinger Skyriss)
  (198, 585,  80, 1800, 24664, 4),  -- Magisters' Terrace             (Kael'thas Sunstrider)
-- ── Wrath of the Lich King (LFG group 4) ─────────────────────────────────────
  (202, 574,  90, 1500, 23954, 3),  -- Utgarde Keep                   (Ingvar the Plunderer)
  (203, 575,  90, 1800, 26861, 4),  -- Utgarde Pinnacle               (King Ymiron)
  (204, 601,  70, 1200, 29120, 3),  -- Azjol-Nerub                    (Anub'arak)
  (206, 578,  80, 1800, 27656, 4),  -- The Oculus                     (Ley-Guardian Eregos)
  (207, 602, 100, 1800, 28923, 4),  -- Halls of Lightning             (Loken)
  (208, 599,  90, 1800, 27978, 3),  -- Halls of Stone                 (Sjonnir; Tribunal is an event, not a counted kill)
  (209, 595, 100, 1800, 26533, 4),  -- The Culling of Stratholme      (Mal'Ganis)
  (214, 600,  90, 1800, 26632, 4),  -- Drak'Tharon Keep               (The Prophet Tharon'ja)
  (216, 604,  90, 1800, 29306, 4),  -- Gundrak                        (Gal'darah; Eck is heroic-only)
  (218, 619,  90, 1800, 29311, 4),  -- Ahn'kahet: The Old Kingdom     (Herald Volazj; Amanitar is heroic-only)
  (220, 608,  40, 1200, 31134, 3),  -- Violet Hold                    (Cyanigosa; 2 random bosses -> no encounter rows)
  (225, 576, 100, 1800, 26723, 4),  -- The Nexus                      (Keristrasza)
  (245, 650,  30, 1200, 35451, 3),  -- Trial of the Champion          (The Black Knight; champions/priest-or-paladin random -> no encounter rows)
  (251, 632,  80, 1500, 36502, 2),  -- The Forge of Souls             (Devourer of Souls)
  (253, 658, 100, 1800, 36658, 3),  -- Pit of Saron                   (Scourgelord Tyrannus)
  (255, 668,  60, 1500, 38113, 2);  -- Halls of Reflection            (Marwyn; the Lich King escape is an event, not a counted kill)

DELETE FROM `mod_loom_mplus_encounters`;
INSERT INTO `mod_loom_mplus_encounters` (`dungeon_id`, `encounter_id`, `name`, `ordinal`) VALUES
-- Utgarde Keep (202)
  (202, 23953, 'Prince Keleseth',            1),
  (202, 24200, 'Skarvald and Dalronn',       2),
  (202, 23954, 'Ingvar the Plunderer',       3),
-- Utgarde Pinnacle (203)
  (203, 26668, 'Svala Sorrowgrave',          1),
  (203, 26687, 'Gortok Palehoof',            2),
  (203, 26693, 'Skadi the Ruthless',         3),
  (203, 26861, 'King Ymiron',                4),
-- Azjol-Nerub (204)
  (204, 28684, 'Krik''thir the Gatewatcher', 1),
  (204, 28921, 'Hadronox',                   2),
  (204, 29120, 'Anub''arak',                 3),
-- The Oculus (206)
  (206, 27654, 'Drakos the Interrogator',    1),
  (206, 27447, 'Varos Cloudstrider',         2),
  (206, 27655, 'Mage-Lord Urom',             3),
  (206, 27656, 'Ley-Guardian Eregos',        4),
-- Halls of Lightning (207)
  (207, 28586, 'General Bjarngrim',          1),
  (207, 28587, 'Volkhan',                    2),
  (207, 28546, 'Ionar',                      3),
  (207, 28923, 'Loken',                      4),
-- Halls of Stone (208) — the Tribunal of Ages is a Brann event, not a kill
  (208, 27977, 'Krystallus',                 1),
  (208, 27975, 'Maiden of Grief',            2),
  (208, 27978, 'Sjonnir the Ironshaper',     3),
-- The Culling of Stratholme (209)
  (209, 26529, 'Meathook',                   1),
  (209, 26530, 'Salramm the Fleshcrafter',   2),
  (209, 26532, 'Chrono-Lord Epoch',          3),
  (209, 26533, 'Mal''Ganis',                 4),
-- Drak'Tharon Keep (214)
  (214, 26630, 'Trollgore',                  1),
  (214, 26631, 'Novos the Summoner',         2),
  (214, 27483, 'King Dred',                  3),
  (214, 26632, 'The Prophet Tharon''ja',     4),
-- Gundrak (216) — Eck the Ferocious is heroic-only, excluded
  (216, 29304, 'Slad''ran',                  1),
  (216, 29307, 'Drakkari Colossus',          2),
  (216, 29305, 'Moorabi',                    3),
  (216, 29306, 'Gal''darah',                 4),
-- Ahn'kahet: The Old Kingdom (218) — Amanitar is heroic-only, excluded
  (218, 29309, 'Elder Nadox',                1),
  (218, 29308, 'Prince Taldaram',            2),
  (218, 29310, 'Jedoga Shadowseeker',        3),
  (218, 29311, 'Herald Volazj',              4),
-- The Nexus (225) — faction commander mini-boss excluded
  (225, 26731, 'Grand Magus Telestra',       1),
  (225, 26763, 'Anomalus',                   2),
  (225, 26794, 'Ormorok the Tree-Shaper',    3),
  (225, 26723, 'Keristrasza',                4),
-- The Forge of Souls (251)
  (251, 36497, 'Bronjahm',                   1),
  (251, 36502, 'Devourer of Souls',          2),
-- Pit of Saron (253)
  (253, 36494, 'Forgemaster Garfrost',       1),
  (253, 36476, 'Ick and Krick',              2),
  (253, 36658, 'Scourgelord Tyrannus',       3),
-- Halls of Reflection (255) — the Lich King escape is an event, not a kill
  (255, 38112, 'Falric',                     1),
  (255, 38113, 'Marwyn',                     2);
-- Violet Hold (220) and Trial of the Champion (245) intentionally have no
-- encounter rows: their boss line-ups are random, so completion runs off
-- boss_count (3 dungeon-boss kills each).
