-- ============================================================================
-- mod-loom — Ser Coffington's Trader Emporium  (R2-16)  (world DB)
-- ============================================================================
-- A cosmetics store that extends the shop model. Unlike the DP shop, the
-- Emporium is paid for with TWO bag-item currencies (no account DP):
--   1297307  Ser Coffington's Coins   (Realm currency; soulbound)
--   1297308  Soul-Shards              (Tower of Souls currency; soulbound)
--
-- PRICING IS FLAT PER CATEGORY (R2-16 spec): every entry in a category costs
-- the SAME Coins + Shards. The per-category price lives in `mod_loom_emporium_price`
-- (NOT on the catalog row) so re-pricing a whole category is a one-row edit.
--
-- CATEGORIES (category column):
--   1 = Armor       cosmetic_type 'transmog'   cosmetic_id = item displayID
--   2 = Weapons     cosmetic_type 'transmog'   cosmetic_id = item displayID
--   3 = Illusions   cosmetic_type 'illusion'   cosmetic_id = SpellItemEnchantment id
--   4 = Incarnations  (DEFERRED — no data source on this box; see note below)
--   5 = Mounts      (RESERVED, enabled = 0 — the Bazaar sells mounts; see note)
--   6 = Toys        cosmetic_type 'toy'        cosmetic_id = item ENTRY
--   7 = Companions  cosmetic_type 'companion'  cosmetic_id = item ENTRY
--
-- DELIVERY (LoomEmporium.cpp): on purchase the server validates + DEBITS the
-- two currency items from bags (DestroyItemCount), then GRANTS the cosmetic:
--   transmog  -> INSERT IGNORE INTO account_loom_appearances (account, display_id)
--   illusion  -> INSERT IGNORE INTO account_loom_illusions   (account, enchant_id)
--   companion -> AddItem(item entry, 1) + INSERT IGNORE account_loom_companions
--   toy       -> AddItem(item entry, 1) + INSERT IGNORE account_loom_toys
-- so a bought appearance/illusion immediately shows as "collected" and is
-- applicable for free in the Wardrobe / Illusions UI, while a companion/toy lands
-- in the buyer's bags (right-click to learn/use it) and is tracked in its own
-- per-account ledger. NB: companion/toy delivery uses AddItem (the item OnUse
-- teaches the right pet / runs the toy) — NOT learnSpell(spellid_1), because
-- 165/183 companions share the generic "Learn Companion" wrapper spell 55884.
--
-- WIRE: streamed to the Emporium panel as SS 2700 SEND_EMPORIUM_CATALOG. Body:
--   "<coinItem>,<shardItem>,<coins>,<shards>|<recs>"   where header carries the
--   currency item ids + the player's current balances, then per category the
--   flat price, then catalog rows. See LoomEmporium.cpp BuildCatalogBody() for the
--   exact framing. Names/icons are localized CLIENT-side by entry id, so the SQL
--   only carries ids + numbers (keeps the body '#'/'-'-free like the DP shop).
--
-- IDEMPOTENT, MySQL-8.4-safe, NO USE, UNQUALIFIED table names (portable across
-- acore_*/acoreptr_*/Acpb_*). Reserved words backticked.
-- ============================================================================

-- ── flat per-category price table ───────────────────────────────────────────
CREATE TABLE IF NOT EXISTS `mod_loom_emporium_price` (
  `category`     TINYINT UNSIGNED NOT NULL,   -- 1 Armor / 2 Weapons / 3 Illusions / 4 Incarnations / 5 Mounts / 6 Toys / 7 Companions
  `price_coins`  INT UNSIGNED     NOT NULL DEFAULT 0,  -- item 1297307
  `price_shards` INT UNSIGNED     NOT NULL DEFAULT 0,  -- item 1297308
  `enabled`      TINYINT UNSIGNED NOT NULL DEFAULT 1,  -- 0 = hide the whole category
  PRIMARY KEY (`category`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_emporium_price`;
INSERT INTO `mod_loom_emporium_price`
  (`category`,`price_coins`,`price_shards`,`enabled`) VALUES
(1,  50,  10, 1),   -- Armor        : 50 Coins + 10 Shards each
(2,  75,  15, 1),   -- Weapons      : 75 Coins + 15 Shards each
(3, 100,  25, 1),   -- Illusions    : 100 Coins + 25 Shards each
(4, 250,  50, 0),   -- Incarnations : DEFERRED — enabled = 0 (no cosmetic source on this box yet)
(5,   0,   0, 0),   -- Mounts       : RESERVED — enabled = 0. The Bazaar sells mounts (per-rarity,
                    --                rotating). Slot kept so a permanent always-buy mount shelf
                    --                could be added later WITHOUT a schema change.
(6,  60,  12, 1),   -- Toys         : 60 Coins + 12 Shards each
(7,  80,  20, 1);   -- Companions   : 80 Coins + 20 Shards each (pets a touch above toys)

-- ── catalog ─────────────────────────────────────────────────────────────────
-- `cosmetic_type`: 'transmog' (cosmetic_id = displayID) | 'illusion' (cosmetic_id
-- = SpellItemEnchantment id) | 'companion' (cosmetic_id = item ENTRY) | 'toy'
-- (cosmetic_id = item ENTRY) | 'incarnation' (reserved, none shipped). The server
-- ignores any row whose category is disabled in mod_loom_emporium_price.
CREATE TABLE IF NOT EXISTS `mod_loom_emporium_catalog` (
  `entry`         INT UNSIGNED      NOT NULL,                 -- PK / client localization key
  `category`      TINYINT UNSIGNED  NOT NULL,                 -- joins mod_loom_emporium_price.category
  `cosmetic_type` VARCHAR(16)       NOT NULL DEFAULT 'transmog',
  `cosmetic_id`   INT UNSIGNED      NOT NULL,                 -- displayID · enchant id · item entry
  `sort_order`    INT UNSIGNED      NOT NULL DEFAULT 0,
  PRIMARY KEY (`entry`),
  KEY `idx_category` (`category`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_emporium_catalog`;
INSERT INTO `mod_loom_emporium_catalog`
  (`entry`,`category`,`cosmetic_type`,`cosmetic_id`,`sort_order`) VALUES
-- ── ARMOR (category 1) — marquee displayIDs ──────────────────────────────────
-- cosmetic_id is the ItemDisplayInfo id; granted into account_loom_appearances.
-- Every displayID below was VERIFIED present + transmoggable in item_template on
-- this box (class 4 armor, epic). The comment names the source item the look came
-- from; the CLIENT localizes the entry id to a friendly name (see ENTRY_NAME).
(101, 1, 'transmog', 15506, 10),   -- head      (Helm of Narv)
(102, 1, 'transmog', 28282, 20),   -- shoulders (Stockade Pauldrons)
(103, 1, 'transmog',  8668, 30),   -- chest     (Icemail Jerkin)
(104, 1, 'transmog', 17180, 40),   -- hands     (Gloves of Holy Might)
(105, 1, 'transmog', 23199, 50),   -- legs      (Leggings of Arcana)
(106, 1, 'transmog', 28276, 60),   -- feet      (Boots of Avoidance)
(107, 1, 'transmog', 28386, 70),   -- waist     (Sash of Mercy)
(108, 1, 'transmog', 28274, 80),   -- wrists    (Bladebane Armguards)
-- ── WEAPONS (category 2) — marquee displayIDs (VERIFIED in item_template) ─────
(201, 2, 'transmog', 20033, 10),   -- 1H sword  (Bloodrazor)
(202, 2, 'transmog', 20190, 20),   -- 2H sword  (Destiny)
(203, 2, 'transmog', 20257, 30),   -- staff     (Glowing Brightwood Staff)
(204, 2, 'transmog', 20291, 40),   -- dagger    (Shadowblade)
(205, 2, 'transmog', 19726, 50),   -- 1H mace   (Hammer of the Northern Wind)
(206, 2, 'transmog', 19137, 60),   -- 1H axe    (Axe of the Deep Woods)
-- ── ILLUSIONS (category 3) — the 37 marquee SpellItemEnchantment ids ──────────
-- Mirrors g_illusionCatalog in LoomCollections.cpp EXACTLY (same ids/order).
(301, 3, 'illusion',  803,  10),   -- Fiery Weapon
(302, 3, 'illusion', 1894,  20),   -- Icy Weapon
(303, 3, 'illusion', 1898,  30),   -- Lifestealing
(304, 3, 'illusion', 1899,  40),   -- Unholy Weapon
(305, 3, 'illusion', 1900,  50),   -- Crusader
(306, 3, 'illusion', 2673,  60),   -- Mongoose
(307, 3, 'illusion', 2674,  70),   -- Spellsurge
(308, 3, 'illusion', 2675,  80),   -- Battlemaster
(309, 3, 'illusion', 3225,  90),   -- Executioner
(310, 3, 'illusion', 3239, 100),   -- Icebreaker Weapon
(311, 3, 'illusion', 3241, 110),   -- Lifeward
(312, 3, 'illusion', 3251, 120),   -- Giantslaying
(313, 3, 'illusion', 3273, 130),   -- Deathfrost
(314, 3, 'illusion',  912, 140),   -- Demonslaying
(315, 3, 'illusion',  249, 150),   -- Beastslaying
(316, 3, 'illusion',  853, 160),   -- Elemental Slayer
(317, 3, 'illusion', 3247, 170),   -- Righteous
(318, 3, 'illusion', 3322, 180),   -- Frozen Rune Weapon
(319, 3, 'illusion', 3364, 190),   -- Empower Rune Weapon
(320, 3, 'illusion', 3365, 200),   -- Rune of Swordshattering
(321, 3, 'illusion', 3366, 210),   -- Rune of Lichbane
(322, 3, 'illusion', 3367, 220),   -- Rune of Spellshattering
(323, 3, 'illusion', 3368, 230),   -- Rune of the Fallen Crusader
(324, 3, 'illusion', 3369, 240),   -- Rune of Cinderglacier
(325, 3, 'illusion', 3594, 250),   -- Rune of Swordbreaking
(326, 3, 'illusion', 3595, 260),   -- Rune of Spellbreaking
(327, 3, 'illusion', 3789, 270),   -- Berserking
(328, 3, 'illusion', 3790, 280),   -- Black Magic
(329, 3, 'illusion', 3847, 290),   -- Rune of the Stoneskin Gargoyle
(330, 3, 'illusion', 3869, 300),   -- Blade Ward
(331, 3, 'illusion', 3870, 310),   -- Blood Draining
(332, 3, 'illusion', 3883, 320),   -- Rune of the Nerubian Carapace
(333, 3, 'illusion', 3341, 330),   -- Rune of Razorice
(334, 3, 'illusion', 3342, 340),   -- Rune of Razorice II
(335, 3, 'illusion', 3343, 350),   -- Rune of Razorice III
(336, 3, 'illusion', 3344, 360),   -- Rune of Razorice IV
(337, 3, 'illusion', 3370, 370),   -- Rune of Razorice V
-- ── TOYS (category 6) — curated marquee novelty/disguise/firework items ───────
-- cosmetic_type 'toy'; cosmetic_id = the toy ITEM entry (VERIFIED present in
-- item_template on this box, each with an OnUse spellid_1). Delivered via
-- AddItem(entry,1) + INSERT IGNORE account_loom_toys; the toy stays a real
-- usable bag item (3.3.5 has no toy-box to learn into). Names localized
-- client-side by entry id (CoffingQuest_Emporium.lua ENTRY_NAME).
(601, 6, 'toy', 5740, 10),     -- Red Fireworks Rocket
(602, 6, 'toy', 9312, 20),     -- Blue Firework
(603, 6, 'toy', 9313, 30),     -- Green Firework
(604, 6, 'toy', 9314, 40),     -- Red Streaks Firework
(605, 6, 'toy', 9315, 50),     -- Yellow Rose Firework
(606, 6, 'toy', 9317, 60),     -- Red, White and Blue Firework
(607, 6, 'toy', 9318, 70),     -- Red Firework
(608, 6, 'toy', 19026, 80),    -- Snake Burst Firework
(609, 6, 'toy', 41427, 90),    -- Dalaran Firework
(610, 6, 'toy', 34258, 100),   -- Love Rocket
(611, 6, 'toy', 21038, 110),   -- Hardpacked Snowball
(612, 6, 'toy', 17712, 120),   -- Winter Veil Disguise Kit
(613, 6, 'toy', 23792, 130),   -- Tree Disguise Kit
(614, 6, 'toy', 30639, 140),   -- Blood Elf Disguise
(615, 6, 'toy', 21519, 150),   -- Mistletoe
(616, 6, 'toy', 21328, 160),   -- Wand of Holiday Cheer
(617, 6, 'toy', 18597, 170),   -- Orcish Orphan Whistle
(618, 6, 'toy', 18598, 180),   -- Human Orphan Whistle
(619, 6, 'toy', 31880, 190),   -- Blood Elf Orphan Whistle
(620, 6, 'toy', 31881, 200),   -- Draenei Orphan Whistle
(621, 6, 'toy', 46396, 210),   -- Wolvar Orphan Whistle
(622, 6, 'toy', 46397, 220),   -- Oracle Orphan Whistle
(623, 6, 'toy', 34480, 230),   -- Romantic Picnic Basket
(624, 6, 'toy', 34497, 240),   -- Paper Flying Machine
(625, 6, 'toy', 34499, 250),   -- Paper Flying Machine Kit
(626, 6, 'toy', 38301, 260),   -- D.I.S.C.O.
(627, 6, 'toy', 49703, 270),   -- Perpetual Purple Firework
(628, 6, 'toy', 49704, 280),   -- Carved Ogre Idol
(629, 6, 'toy', 499600, 290),  -- Green Dragon Tail Costume
(630, 6, 'toy', 499601, 300),  -- Green Dragon Body Costume
(631, 6, 'toy', 499602, 310),  -- Green Dragon Head Costume
(632, 6, 'toy', 499603, 320),  -- Blue Dragon Tail Costume
(633, 6, 'toy', 499604, 330),  -- Blue Dragon Body Costume
(634, 6, 'toy', 499605, 340),  -- Blue Dragon Head Costume
(635, 6, 'toy', 499606, 350),  -- Horse Tail Costume
(636, 6, 'toy', 499607, 360),  -- Horse Head Costume
-- ── COMPANIONS (category 7) — curated vanity pets ─────────────────────────────
-- cosmetic_type 'companion'; cosmetic_id = the companion ITEM entry (VERIFIED
-- class 15 / subclass 2 with a teaching spellid_1 in item_template on this box).
-- Delivered via AddItem(entry,1) + INSERT IGNORE account_loom_companions; the
-- buyer right-clicks the item in bags to learn the pet. NOT learnSpell(spellid_1):
-- 165/183 companions share the generic "Learn Companion" wrapper 55884.
(701, 7, 'companion', 113672, 10),   -- Beastmaster's Whistle: Lunar Tracker
(702, 7, 'companion', 121824, 20),   -- Beastmaster's Whistle: Twilight Fox
(703, 7, 'companion', 121826, 30),   -- Beastmaster's Whistle: Midnight Fox
(704, 7, 'companion', 176142, 40),   -- Rikki's Pith Helmet
(705, 7, 'companion', 184190, 50),   -- Flooftalon
(706, 7, 'companion', 196507, 60),   -- Periwinkle Calf
(707, 7, 'companion', 196508, 70),   -- River Calf
(708, 7, 'companion', 196510, 80),   -- Mudback Calf
(709, 7, 'companion', 196511, 90),   -- Albino River Calf
(710, 7, 'companion', 210851, 100),  -- Juvenile Dark Armored Storm Gryphon
(711, 7, 'companion', 231309, 110),  -- Elemental Lodestone: Playful Azure Droplet
(712, 7, 'companion', 231311, 120),  -- Elemental Lodestone: Playful Misty Droplet
(713, 7, 'companion', 231313, 130),  -- Elemental Lodestone: Playful Amber Droplet
(714, 7, 'companion', 231314, 140),  -- Elemental Lodestone: Playful Ruby Droplet
(715, 7, 'companion', 231324, 150),  -- Ichabod
(716, 7, 'companion', 231325, 160),  -- Hayburt
(717, 7, 'companion', 231344, 170),  -- Elemental Lodestone: Playful Sha-Touched Droplet
(718, 7, 'companion', 499577, 180),  -- Zao, Calfling of Niuzao
(719, 7, 'companion', 499633, 190),  -- Lil' Nefarian
(720, 7, 'companion', 499637, 200),  -- Wisper
(721, 7, 'companion', 23713, 210),   -- Hippogryph Hatchling
(722, 7, 'companion', 34493, 220),   -- Dragon Kite
(723, 7, 'companion', 49287, 230),   -- Tuskarr Kite
(724, 7, 'companion', 13582, 240),   -- Zergling Leash
(725, 7, 'companion', 13583, 250),   -- Panda Collar
(726, 7, 'companion', 13584, 260),   -- Diablo Stone
(727, 7, 'companion', 20371, 270),   -- Blue Murloc Egg
(728, 7, 'companion', 20651, 280),   -- Orange Murloc Egg
(729, 7, 'companion', 22114, 290),   -- Pink Murloc Egg
(730, 7, 'companion', 22780, 300),   -- White Murloc Egg
(731, 7, 'companion', 25535, 310),   -- Netherwhelp's Collar
(732, 7, 'companion', 32498, 320),   -- Fortune Coin
(733, 7, 'companion', 32588, 330),   -- Banana Charm
(734, 7, 'companion', 34492, 340),   -- Rocket Chicken
(735, 7, 'companion', 34519, 350),   -- Silver Pig Coin
(736, 7, 'companion', 39286, 360),   -- Frosty's Collar
(737, 7, 'companion', 39656, 370),   -- Tyrael's Hilt
(738, 7, 'companion', 41133, 380),   -- Unhatched Mr. Chilly
(739, 7, 'companion', 44738, 390),   -- Kirin Tor Familiar
(740, 7, 'companion', 46802, 400),   -- Heavy Murloc Egg
(741, 7, 'companion', 46892, 410),   -- Murkimus' Tiny Spear
(742, 7, 'companion', 48527, 420),   -- Enchanted Onyx
(743, 7, 'companion', 49343, 430),   -- Spectral Tiger Cub
(744, 7, 'companion', 49663, 440),   -- Wind Rider Cub
(745, 7, 'companion', 49665, 450),   -- Pandaren Monk
(746, 7, 'companion', 49693, 460),   -- Lil' Phylactery
(747, 7, 'companion', 54810, 470),   -- Celestial Dragon
(748, 7, 'companion', 56806, 480),   -- Mini Thor
(749, 7, 'companion', 34535, 490),   -- Azure Whelpling
(750, 7, 'companion', 49362, 500),   -- Onyxian Whelpling
-- ── COMPANIONS (category 7) — catalog EXPANSION 751..873 ──────────────────────
-- The classic WotLK companion-pet universe (item class 15 / subclass 2, each with
-- a teaching spellid_1 — overwhelmingly the generic "Learn Companion" wrapper
-- 55884), VERIFIED present in the base item_template on this box. Same delivery as
-- 701-750: AddItem(entry,1) + INSERT IGNORE account_loom_companions; the buyer
-- right-clicks the item in bags to learn the pet. cosmetic_id = the item ENTRY.
-- (The full Ascension custom-pet set 113672..499637 is already imported above at
-- 701-720; this block adds the stock WotLK pets that were not yet sold.) Names are
-- localized client-side by entry id (CoffingQuest_Emporium.lua ENTRY_NAME).
-- NB: the LoomCompanions guardian feature-flag tie-in is a SEPARATE pending
-- decision and is intentionally NOT wired here.
(751, 7, 'companion', 4401, 510),   -- Mechanical Squirrel Box
(752, 7, 'companion', 8485, 520),   -- Cat Carrier (Bombay)
(753, 7, 'companion', 8486, 530),   -- Cat Carrier (Cornish Rex)
(754, 7, 'companion', 8487, 540),   -- Cat Carrier (Orange Tabby)
(755, 7, 'companion', 8488, 550),   -- Cat Carrier (Silver Tabby)
(756, 7, 'companion', 8489, 560),   -- Cat Carrier (White Kitten)
(757, 7, 'companion', 8490, 570),   -- Cat Carrier (Siamese)
(758, 7, 'companion', 8491, 580),   -- Cat Carrier (Black Tabby)
(759, 7, 'companion', 8492, 590),   -- Parrot Cage (Green Wing Macaw)
(760, 7, 'companion', 8494, 600),   -- Parrot Cage (Hyacinth Macaw)
(761, 7, 'companion', 8495, 610),   -- Parrot Cage (Senegal)
(762, 7, 'companion', 8496, 620),   -- Parrot Cage (Cockatiel)
(763, 7, 'companion', 8497, 630),   -- Rabbit Crate (Snowshoe)
(764, 7, 'companion', 8498, 640),   -- Tiny Emerald Whelpling
(765, 7, 'companion', 8499, 650),   -- Tiny Crimson Whelpling
(766, 7, 'companion', 8500, 660),   -- Great Horned Owl
(767, 7, 'companion', 8501, 670),   -- Hawk Owl
(768, 7, 'companion', 10360, 680),   -- Black Kingsnake
(769, 7, 'companion', 10361, 690),   -- Brown Snake
(770, 7, 'companion', 10392, 700),   -- Crimson Snake
(771, 7, 'companion', 10393, 710),   -- Cockroach
(772, 7, 'companion', 10394, 720),   -- Prairie Dog Whistle
(773, 7, 'companion', 10398, 730),   -- Mechanical Chicken
(774, 7, 'companion', 10822, 740),   -- Dark Whelpling
(775, 7, 'companion', 11023, 750),   -- Ancona Chicken
(776, 7, 'companion', 11026, 760),   -- Tree Frog Box
(777, 7, 'companion', 11027, 770),   -- Wood Frog Box
(778, 7, 'companion', 11110, 780),   -- Chicken Egg
(779, 7, 'companion', 11474, 790),   -- Sprite Darter Egg
(780, 7, 'companion', 11825, 800),   -- Pet Bombling
(781, 7, 'companion', 11826, 810),   -- Lil' Smoky
(782, 7, 'companion', 11903, 820),   -- Cat Carrier (Corrupted Kitten)
(783, 7, 'companion', 15996, 830),   -- Lifelike Mechanical Toad
(784, 7, 'companion', 18964, 840),   -- Turtle Egg (Loggerhead)
(785, 7, 'companion', 19054, 850),   -- Red Dragon Orb
(786, 7, 'companion', 19055, 860),   -- Green Dragon Orb
(787, 7, 'companion', 19450, 870),   -- A Jubling's Tiny Home
(788, 7, 'companion', 19462, 880),   -- Unhatched Jubling Egg
(789, 7, 'companion', 20769, 890),   -- Disgusting Oozeling
(790, 7, 'companion', 21168, 900),   -- Baby Shark
(791, 7, 'companion', 21277, 910),   -- Tranquil Mechanical Yeti
(792, 7, 'companion', 22781, 920),   -- Polar Bear Collar
(793, 7, 'companion', 23002, 930),   -- Turtle Box
(794, 7, 'companion', 23007, 940),   -- Piglet's Collar
(795, 7, 'companion', 23015, 950),   -- Rat Cage
(796, 7, 'companion', 23083, 960),   -- Captured Flame
(797, 7, 'companion', 23712, 970),   -- White Tiger Cub
(798, 7, 'companion', 27445, 980),   -- Magical Crawdad Box
(799, 7, 'companion', 29363, 990),   -- Mana Wyrmling
(800, 7, 'companion', 29364, 1000),   -- Brown Rabbit Crate
(801, 7, 'companion', 29901, 1010),   -- Blue Moth Egg
(802, 7, 'companion', 29902, 1020),   -- Red Moth Egg
(803, 7, 'companion', 29903, 1030),   -- Yellow Moth Egg
(804, 7, 'companion', 29904, 1040),   -- White Moth Egg
(805, 7, 'companion', 29953, 1050),   -- Golden Dragonhawk Hatchling
(806, 7, 'companion', 29956, 1060),   -- Red Dragonhawk Hatchling
(807, 7, 'companion', 29957, 1070),   -- Silver Dragonhawk Hatchling
(808, 7, 'companion', 29958, 1080),   -- Blue Dragonhawk Hatchling
(809, 7, 'companion', 29960, 1090),   -- Captured Firefly
(810, 7, 'companion', 32233, 1100),   -- Wolpertinger's Tankard
(811, 7, 'companion', 33154, 1110),   -- Sinister Squashling
(812, 7, 'companion', 33816, 1120),   -- Toothy's Bucket
(813, 7, 'companion', 33818, 1130),   -- Muckbreath's Bucket
(814, 7, 'companion', 33993, 1140),   -- Mojo
(815, 7, 'companion', 34425, 1150),   -- Clockwork Rocket Bot
(816, 7, 'companion', 34478, 1160),   -- Tiny Sporebat
(817, 7, 'companion', 35349, 1170),   -- Snarly's Bucket
(818, 7, 'companion', 35350, 1180),   -- Chuck's Bucket
(819, 7, 'companion', 35504, 1190),   -- Phoenix Hatchling
(820, 7, 'companion', 37298, 1200),   -- Competitor's Souvenir
(821, 7, 'companion', 37460, 1210),   -- Rope Pet Leash
(822, 7, 'companion', 38050, 1220),   -- Soul-Trader Beacon
(823, 7, 'companion', 38628, 1230),   -- Nether Ray Fry
(824, 7, 'companion', 38658, 1240),   -- Vampiric Batling
(825, 7, 'companion', 39896, 1250),   -- Tickbird Hatchling
(826, 7, 'companion', 39898, 1260),   -- Cobra Hatchling
(827, 7, 'companion', 39899, 1270),   -- White Tickbird Hatchling
(828, 7, 'companion', 39973, 1280),   -- Ghostly Skull
(829, 7, 'companion', 40653, 1290),   -- Reeking Pet Carrier
(830, 7, 'companion', 43517, 1300),   -- Penguin Egg
(831, 7, 'companion', 43698, 1310),   -- Giant Sewer Rat
(832, 7, 'companion', 44721, 1320),   -- Proto-Drake Whelp
(833, 7, 'companion', 44723, 1330),   -- Nurtured Penguin Egg
(834, 7, 'companion', 44819, 1340),   -- Baby Blizzard Bear
(835, 7, 'companion', 44820, 1350),   -- Red Ribbon Pet Leash
(836, 7, 'companion', 44822, 1360),   -- Albino Snake
(837, 7, 'companion', 44841, 1370),   -- Little Fawn's Salt Lick
(838, 7, 'companion', 44965, 1380),   -- Teldrassil Sproutling
(839, 7, 'companion', 44970, 1390),   -- Dun Morogh Cub
(840, 7, 'companion', 44971, 1400),   -- Tirisfal Batling
(841, 7, 'companion', 44973, 1410),   -- Durotar Scorpion
(842, 7, 'companion', 44974, 1420),   -- Elwynn Lamb
(843, 7, 'companion', 44980, 1430),   -- Mulgore Hatchling
(844, 7, 'companion', 44982, 1440),   -- Enchanted Broom
(845, 7, 'companion', 44983, 1450),   -- Strand Crawler
(846, 7, 'companion', 44984, 1460),   -- Ammen Vale Lashling
(847, 7, 'companion', 44998, 1470),   -- Argent Squire
(848, 7, 'companion', 45002, 1480),   -- Mechanopeep
(849, 7, 'companion', 45022, 1490),   -- Argent Gruntling
(850, 7, 'companion', 45180, 1500),   -- Murkimus' Little Spear
(851, 7, 'companion', 45606, 1510),   -- Sen'jin Fetish
(852, 7, 'companion', 45942, 1520),   -- XS-001 Constructor Bot
(853, 7, 'companion', 46398, 1530),   -- Calico Cat
(854, 7, 'companion', 46544, 1540),   -- Curious Wolvar Pup
(855, 7, 'companion', 46545, 1550),   -- Curious Oracle Hatchling
(856, 7, 'companion', 46707, 1560),   -- Pint-Sized Pink Pachyderm
(857, 7, 'companion', 46767, 1570),   -- Warbot Ignition Key
(858, 7, 'companion', 46820, 1580),   -- Shimmering Wyrmling
(859, 7, 'companion', 46831, 1590),   -- Macabre Marionette
(860, 7, 'companion', 48112, 1600),   -- Darting Hatchling
(861, 7, 'companion', 48114, 1610),   -- Deviate Hatchling
(862, 7, 'companion', 48116, 1620),   -- Gundrak Hatchling
(863, 7, 'companion', 48118, 1630),   -- Leaping Hatchling
(864, 7, 'companion', 48120, 1640),   -- Obsidian Hatchling
(865, 7, 'companion', 48122, 1650),   -- Ravasaur Hatchling
(866, 7, 'companion', 48124, 1660),   -- Razormaw Hatchling
(867, 7, 'companion', 48126, 1670),   -- Razzashi Hatchling
(868, 7, 'companion', 49646, 1680),   -- Core Hound Pup
(869, 7, 'companion', 49662, 1690),   -- Gryphon Hatchling
(870, 7, 'companion', 49912, 1700),   -- Perky Pug
(871, 7, 'companion', 50446, 1710),   -- Toxic Wasteling
(872, 7, 'companion', 54436, 1720),   -- Blue Clockwork Rocket Bot
(873, 7, 'companion', 54847, 1730);   -- Lil' XT
-- ── INCARNATIONS (category 4) — DEFERRED ─────────────────────────────────────
-- No "incarnation" cosmetic entity exists in the codebase on this box (the recon
-- confirms: "Reincarnation" appears only as Advancement tree NODES, never as a
-- grantable cosmetic — no display source, no account_loom_* table, no client model
-- preview). UNBLOCK STEPS to ship category 4 later:
--   1. Define the incarnation cosmetic source (e.g. a creature displayID set or a
--      "model override" spell list) + a per-account ownership table
--      (account_loom_incarnations).
--   2. Add the grant primitive in LoomEmporium.cpp DeliverCosmetic() for
--      cosmetic_type 'incarnation' (mirror the transmog/illusion INSERT IGNORE).
--   3. Add the client model-preview + grid in CoffingQuest_Emporium.lua category 4.
--   4. INSERT the catalog rows here (entry 401+) and set
--      mod_loom_emporium_price.category=4 enabled=1.
--
-- ── MOUNTS (category 5) — RESERVED, NOT SHIPPED HERE ─────────────────────────
-- The Bazaar (mod_loom_bazaar_*) already sells mounts via a working AddItem path
-- with its own owned-ledger (account_loom_bazaar_purchases) and per-rarity
-- pricing, and mounts fit the Bazaar's rotating/scarcity model. Duplicating them
-- in the always-available Emporium would create a second owned-tracking surface
-- for the same items, so the Emporium intentionally leaves category 5 unseeded
-- (price row enabled = 0). To add a permanent always-buy mount shelf later, seed
-- entry 501+ here (cosmetic_type 'companion'-style AddItem reuse would need a new
-- 'mount' type + account_loom_emporium_mounts ledger) — but prefer a Bazaar seed
-- change over an Emporium duplicate.
