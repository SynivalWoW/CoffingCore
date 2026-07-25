--[[ CoffingQuest — Ser Coffington's Trader Emporium (R2-16)  + The Bazaar

     A cosmetics store that EXTENDS the shop model. Pay with two bag-item
     currencies — Ser Coffington's Coins (1297307) + Soul-Shards (1297308) — to
     unlock cosmetic appearances, weapon looks, and weapon illusions. A bought
     cosmetic lands in your ACCOUNT-WIDE Wardrobe / Illusions collection, where it
     is applied for FREE.

     This box hosts TWO modes, toggled at the top:

       EMPORIUM  — the flat-per-category cosmetics store (Armor/Weapons/Illusions).
                   Pricing is FLAT PER CATEGORY (the server streams the price).
                   CS 2700 / SS 2700 catalog, CS 2701 / SS 2701 purchase.

       BAZAAR    — a rotating, weekly-limited stock of transmog / mounts / bundles.
                   Pricing VARIES BY RARITY (per-row price, rarity-quality-colored).
                   CS 2710 / SS 2710 catalog, CS 2711 / SS 2711 purchase. A
                   rotation countdown ("New stock in HH:MM:SS") ticks in OnUpdate
                   and re-requests the catalog when it hits zero.

     Speaks the shim's LoomNet transport.

       EMPORIUM
         CS 2700 REQUEST_EMPORIUM_CATALOG   ""           ask for catalog + balances
         CS 2701 REQUEST_EMPORIUM_PURCHASE  "<entryId>"  buy an entry
         SS 2700 SEND_EMPORIUM_CATALOG      "<coinItem>,<shardItem>,<coins>,<shards>|
                                             P<cat>:<coins>:<shards>;...|
                                             <entry>#<cat>#<cosmeticId>#<owned>---..."
         SS 2701 SEND_EMPORIUM_PURCHASE_RESULT  "1,<entry>" | "0,<reason>"

       BAZAAR
         CS 2710 REQUEST_BAZAAR_CATALOG     ""           ask for current stock + balances
         CS 2711 REQUEST_BAZAAR_PURCHASE    "<entryId>"  buy an entry
         SS 2710 SEND_BAZAAR_CATALOG        "<coinItem>,<shardItem>,<coins>,<shards>,<secsToRotation>|
                                             P<cat>:<rarity>:<coins>:<shards>;...|
                                             <entry>#<cat>#<deliverType>#<assetId>#<rarity>#<owned>---..."
         SS 2711 SEND_BAZAAR_PURCHASE_RESULT  "1,<entry>" | "0,<reason>"

     ONE handler per SS opcode (LoomNet.on is last-wins). Embeds in the Loom Hub
     via the shared LoomHub_GenericEmbed helper.

     3.3.5 rules: no SetShown / C_Timer / retail-only APIs; OnUpdate-driven only.
]]

if not LoomNet then return end   -- needs the shim's transport
local CS, SS = LoomNet.CS, LoomNet.SS

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- Standalone backdrop (restored on LoomRestore) and the parchment vs on-dark ink
-- palette used by the detailPane readout when embedded in the Loom Hub.
local STD_BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
local INK      = { 0.16, 0.10, 0.04 }   -- dark brown ink for parchment body text
local INK_GOLD = { 0.50, 0.30, 0.05 }   -- deep gold for parchment headings
local LITE     = { 1, 1, 1 }            -- standalone-on-dark body text
local LITE_GOLD= { 1, 0.82, 0 }         -- standalone-on-dark heading

-- ── category metadata ─────────────────────────────────────────────────────────
-- Emporium categories: 1 Armor / 2 Weapons / 3 Illusions / 4 Incarnations
-- (deferred) plus the R2-16 vanity expansion 6 Toys / 7 Companions. (5 Mounts is
-- reserved server-side but never streamed — the Bazaar sells mounts.) Toys /
-- Companions ride the existing 2700/2701 wire unchanged: their cosmeticId is the
-- item entry, used only for the GetItemIcon lookup; the Buy click still sends the
-- entry id. A purchase lands the item in the buyer's bags (right-click to learn /
-- use it), so the success toast is branched for these two categories.
local CAT_ARMOR, CAT_WEAPON, CAT_ILLUSION, CAT_INCARNATION = 1, 2, 3, 4
local CAT_TOY, CAT_COMPANION = 6, 7
local CAT_NAME = { [CAT_ARMOR] = "Armor", [CAT_WEAPON] = "Weapons",
                   [CAT_ILLUSION] = "Illusions", [CAT_INCARNATION] = "Incarnations",
                   [CAT_TOY] = "Toys", [CAT_COMPANION] = "Companions" }
local CAT_ICON = {
    [CAT_ARMOR]       = "Interface\\Icons\\INV_Chest_Plate03",
    [CAT_WEAPON]      = "Interface\\Icons\\INV_Sword_39",
    [CAT_ILLUSION]    = "Interface\\Icons\\Spell_Holy_GreaterHeal",
    [CAT_INCARNATION] = "Interface\\Icons\\Spell_Shadow_Shadowfiend",
    [CAT_TOY]         = "Interface\\Icons\\INV_Misc_Toy_10",
    [CAT_COMPANION]   = "Interface\\Icons\\INV_Box_PetCarrier_01",
}
-- categories whose cosmeticId is an item entry (icon via GetItemIcon; lands in bags)
local CAT_IS_ITEM = { [CAT_TOY] = true, [CAT_COMPANION] = true }
local CAT_ORDER = { CAT_ARMOR, CAT_WEAPON, CAT_ILLUSION, CAT_TOY, CAT_COMPANION, CAT_INCARNATION }

-- ── localized entry names ─────────────────────────────────────────────────────
-- Illusion names keyed by catalog entry id 301..337 (mirror g_illusionCatalog).
local ENTRY_NAME = {
    -- Armor 101..108 (label matches the source item the look is taken from)
    [101] = "Helm of Narv",            [102] = "Stockade Pauldrons",
    [103] = "Icemail Jerkin",          [104] = "Gloves of Holy Might",
    [105] = "Leggings of Arcana",      [106] = "Boots of Avoidance",
    [107] = "Sash of Mercy",           [108] = "Bladebane Armguards",
    -- Weapons 201..206
    [201] = "Bloodrazor",              [202] = "Destiny",
    [203] = "Glowing Brightwood Staff",[204] = "Shadowblade",
    [205] = "Hammer of the Northern Wind", [206] = "Axe of the Deep Woods",
    -- Illusions 301..337
    [301] = "Fiery Weapon",            [302] = "Icy Weapon",
    [303] = "Lifestealing",            [304] = "Unholy Weapon",
    [305] = "Crusader",                [306] = "Mongoose",
    [307] = "Spellsurge",              [308] = "Battlemaster",
    [309] = "Executioner",             [310] = "Icebreaker Weapon",
    [311] = "Lifeward",                [312] = "Giantslaying",
    [313] = "Deathfrost",              [314] = "Demonslaying",
    [315] = "Beastslaying",            [316] = "Elemental Slayer",
    [317] = "Righteous",               [318] = "Frozen Rune Weapon",
    [319] = "Empower Rune Weapon",     [320] = "Rune of Swordshattering",
    [321] = "Rune of Lichbane",        [322] = "Rune of Spellshattering",
    [323] = "Rune of the Fallen Crusader", [324] = "Rune of Cinderglacier",
    [325] = "Rune of Swordbreaking",   [326] = "Rune of Spellbreaking",
    [327] = "Berserking",              [328] = "Black Magic",
    [329] = "Rune of the Stoneskin Gargoyle", [330] = "Blade Ward",
    [331] = "Blood Draining",          [332] = "Rune of the Nerubian Carapace",
    [333] = "Rune of Razorice",        [334] = "Rune of Razorice II",
    [335] = "Rune of Razorice III",    [336] = "Rune of Razorice IV",
    [337] = "Rune of Razorice V",
    -- Toys 601..636 (cosmeticId = item entry; names mirror mod_loom_emporium_world.sql)
    [601] = "Red Fireworks Rocket",    [602] = "Blue Firework",
    [603] = "Green Firework",          [604] = "Red Streaks Firework",
    [605] = "Yellow Rose Firework",    [606] = "Red, White and Blue Firework",
    [607] = "Red Firework",            [608] = "Snake Burst Firework",
    [609] = "Dalaran Firework",        [610] = "Love Rocket",
    [611] = "Hardpacked Snowball",     [612] = "Winter Veil Disguise Kit",
    [613] = "Tree Disguise Kit",       [614] = "Blood Elf Disguise",
    [615] = "Mistletoe",               [616] = "Wand of Holiday Cheer",
    [617] = "Orcish Orphan Whistle",   [618] = "Human Orphan Whistle",
    [619] = "Blood Elf Orphan Whistle",[620] = "Draenei Orphan Whistle",
    [621] = "Wolvar Orphan Whistle",   [622] = "Oracle Orphan Whistle",
    [623] = "Romantic Picnic Basket",  [624] = "Paper Flying Machine",
    [625] = "Paper Flying Machine Kit",[626] = "D.I.S.C.O.",
    [627] = "Perpetual Purple Firework",[628] = "Carved Ogre Idol",
    [629] = "Green Dragon Tail Costume",[630] = "Green Dragon Body Costume",
    [631] = "Green Dragon Head Costume",[632] = "Blue Dragon Tail Costume",
    [633] = "Blue Dragon Body Costume",[634] = "Blue Dragon Head Costume",
    [635] = "Horse Tail Costume",      [636] = "Horse Head Costume",
    -- Companions 701..750 (cosmeticId = item entry)
    [701] = "Beastmaster's Whistle: Lunar Tracker",
    [702] = "Beastmaster's Whistle: Twilight Fox",
    [703] = "Beastmaster's Whistle: Midnight Fox",
    [704] = "Rikki's Pith Helmet",     [705] = "Flooftalon",
    [706] = "Periwinkle Calf",         [707] = "River Calf",
    [708] = "Mudback Calf",            [709] = "Albino River Calf",
    [710] = "Juvenile Dark Armored Storm Gryphon",
    [711] = "Elemental Lodestone: Playful Azure Droplet",
    [712] = "Elemental Lodestone: Playful Misty Droplet",
    [713] = "Elemental Lodestone: Playful Amber Droplet",
    [714] = "Elemental Lodestone: Playful Ruby Droplet",
    [715] = "Ichabod",                 [716] = "Hayburt",
    [717] = "Elemental Lodestone: Playful Sha-Touched Droplet",
    [718] = "Zao, Calfling of Niuzao", [719] = "Lil' Nefarian",
    [720] = "Wisper",                  [721] = "Hippogryph Hatchling",
    [722] = "Dragon Kite",             [723] = "Tuskarr Kite",
    [724] = "Zergling Leash",          [725] = "Panda Collar",
    [726] = "Diablo Stone",            [727] = "Blue Murloc Egg",
    [728] = "Orange Murloc Egg",       [729] = "Pink Murloc Egg",
    [730] = "White Murloc Egg",        [731] = "Netherwhelp's Collar",
    [732] = "Fortune Coin",            [733] = "Banana Charm",
    [734] = "Rocket Chicken",          [735] = "Silver Pig Coin",
    [736] = "Frosty's Collar",         [737] = "Tyrael's Hilt",
    [738] = "Unhatched Mr. Chilly",    [739] = "Kirin Tor Familiar",
    [740] = "Heavy Murloc Egg",        [741] = "Murkimus' Tiny Spear",
    [742] = "Enchanted Onyx",          [743] = "Spectral Tiger Cub",
    [744] = "Wind Rider Cub",          [745] = "Pandaren Monk",
    [746] = "Lil' Phylactery",         [747] = "Celestial Dragon",
    [748] = "Mini Thor",               [749] = "Azure Whelpling",
    [750] = "Onyxian Whelpling",
    -- Companions 751..873 — stock WotLK pet universe (cosmeticId = item entry;
    -- names mirror mod_loom_emporium_world.sql / base item_template).
    [751] = "Mechanical Squirrel Box",
    [752] = "Cat Carrier (Bombay)",
    [753] = "Cat Carrier (Cornish Rex)",
    [754] = "Cat Carrier (Orange Tabby)",
    [755] = "Cat Carrier (Silver Tabby)",
    [756] = "Cat Carrier (White Kitten)",
    [757] = "Cat Carrier (Siamese)",
    [758] = "Cat Carrier (Black Tabby)",
    [759] = "Parrot Cage (Green Wing Macaw)",
    [760] = "Parrot Cage (Hyacinth Macaw)",
    [761] = "Parrot Cage (Senegal)",
    [762] = "Parrot Cage (Cockatiel)",
    [763] = "Rabbit Crate (Snowshoe)",
    [764] = "Tiny Emerald Whelpling",
    [765] = "Tiny Crimson Whelpling",
    [766] = "Great Horned Owl",
    [767] = "Hawk Owl",
    [768] = "Black Kingsnake",
    [769] = "Brown Snake",
    [770] = "Crimson Snake",
    [771] = "Cockroach",
    [772] = "Prairie Dog Whistle",
    [773] = "Mechanical Chicken",
    [774] = "Dark Whelpling",
    [775] = "Ancona Chicken",
    [776] = "Tree Frog Box",
    [777] = "Wood Frog Box",
    [778] = "Chicken Egg",
    [779] = "Sprite Darter Egg",
    [780] = "Pet Bombling",
    [781] = "Lil' Smoky",
    [782] = "Cat Carrier (Corrupted Kitten)",
    [783] = "Lifelike Mechanical Toad",
    [784] = "Turtle Egg (Loggerhead)",
    [785] = "Red Dragon Orb",
    [786] = "Green Dragon Orb",
    [787] = "A Jubling's Tiny Home",
    [788] = "Unhatched Jubling Egg",
    [789] = "Disgusting Oozeling",
    [790] = "Baby Shark",
    [791] = "Tranquil Mechanical Yeti",
    [792] = "Polar Bear Collar",
    [793] = "Turtle Box",
    [794] = "Piglet's Collar",
    [795] = "Rat Cage",
    [796] = "Captured Flame",
    [797] = "White Tiger Cub",
    [798] = "Magical Crawdad Box",
    [799] = "Mana Wyrmling",
    [800] = "Brown Rabbit Crate",
    [801] = "Blue Moth Egg",
    [802] = "Red Moth Egg",
    [803] = "Yellow Moth Egg",
    [804] = "White Moth Egg",
    [805] = "Golden Dragonhawk Hatchling",
    [806] = "Red Dragonhawk Hatchling",
    [807] = "Silver Dragonhawk Hatchling",
    [808] = "Blue Dragonhawk Hatchling",
    [809] = "Captured Firefly",
    [810] = "Wolpertinger's Tankard",
    [811] = "Sinister Squashling",
    [812] = "Toothy's Bucket",
    [813] = "Muckbreath's Bucket",
    [814] = "Mojo",
    [815] = "Clockwork Rocket Bot",
    [816] = "Tiny Sporebat",
    [817] = "Snarly's Bucket",
    [818] = "Chuck's Bucket",
    [819] = "Phoenix Hatchling",
    [820] = "Competitor's Souvenir",
    [821] = "Rope Pet Leash",
    [822] = "Soul-Trader Beacon",
    [823] = "Nether Ray Fry",
    [824] = "Vampiric Batling",
    [825] = "Tickbird Hatchling",
    [826] = "Cobra Hatchling",
    [827] = "White Tickbird Hatchling",
    [828] = "Ghostly Skull",
    [829] = "Reeking Pet Carrier",
    [830] = "Penguin Egg",
    [831] = "Giant Sewer Rat",
    [832] = "Proto-Drake Whelp",
    [833] = "Nurtured Penguin Egg",
    [834] = "Baby Blizzard Bear",
    [835] = "Red Ribbon Pet Leash",
    [836] = "Albino Snake",
    [837] = "Little Fawn's Salt Lick",
    [838] = "Teldrassil Sproutling",
    [839] = "Dun Morogh Cub",
    [840] = "Tirisfal Batling",
    [841] = "Durotar Scorpion",
    [842] = "Elwynn Lamb",
    [843] = "Mulgore Hatchling",
    [844] = "Enchanted Broom",
    [845] = "Strand Crawler",
    [846] = "Ammen Vale Lashling",
    [847] = "Argent Squire",
    [848] = "Mechanopeep",
    [849] = "Argent Gruntling",
    [850] = "Murkimus' Little Spear",
    [851] = "Sen'jin Fetish",
    [852] = "XS-001 Constructor Bot",
    [853] = "Calico Cat",
    [854] = "Curious Wolvar Pup",
    [855] = "Curious Oracle Hatchling",
    [856] = "Pint-Sized Pink Pachyderm",
    [857] = "Warbot Ignition Key",
    [858] = "Shimmering Wyrmling",
    [859] = "Macabre Marionette",
    [860] = "Darting Hatchling",
    [861] = "Deviate Hatchling",
    [862] = "Gundrak Hatchling",
    [863] = "Leaping Hatchling",
    [864] = "Obsidian Hatchling",
    [865] = "Ravasaur Hatchling",
    [866] = "Razormaw Hatchling",
    [867] = "Razzashi Hatchling",
    [868] = "Core Hound Pup",
    [869] = "Gryphon Hatchling",
    [870] = "Perky Pug",
    [871] = "Toxic Wasteling",
    [872] = "Blue Clockwork Rocket Bot",
    [873] = "Lil' XT",
}
local function EntryName(e)
    local n = ENTRY_NAME[e.entry]
    if n then return n end
    -- toys/companions carry a real item entry in cosmeticId, so an uncurated entry
    -- can still resolve to the real item name (async; GET_ITEM_INFO_RECEIVED repaints).
    if CAT_IS_ITEM[e.category] and e.cosmeticId and e.cosmeticId > 0 and GetItemInfo then
        local iname = GetItemInfo(e.cosmeticId)
        if iname and iname ~= "" then return iname end
    end
    return (CAT_NAME[e.category] or "Cosmetic") .. " #" .. e.entry
end

-- ── Bazaar category metadata ──────────────────────────────────────────────────
-- Bazaar shares this box but ships its own categories: transmog (item, cat 1),
-- bundles (cosmetic_bundle, cat 3), mounts (cat 4). deliverType 0/1/2.
local BZ_CAT_ITEM, BZ_CAT_BUNDLE, BZ_CAT_MOUNT = 1, 3, 4
local BZ_CAT_NAME = { [BZ_CAT_ITEM] = "Transmog", [BZ_CAT_BUNDLE] = "Bundle",
                      [BZ_CAT_MOUNT] = "Mount" }
local BZ_CAT_ICON = {
    [BZ_CAT_ITEM]   = "Interface\\Icons\\INV_Chest_Plate03",
    [BZ_CAT_BUNDLE] = "Interface\\Icons\\INV_Misc_Bag_10_Black",
    [BZ_CAT_MOUNT]  = "Interface\\Icons\\Ability_Mount_RidingHorse",
}
-- 3.3.5 quality colors (ITEM_QUALITY_COLORS index by quality 0..7).
local QUALITY_HEX = {
    [0] = "9d9d9d", [1] = "ffffff", [2] = "1eff00", [3] = "0070dd",
    [4] = "a335ee", [5] = "ff8000", [6] = "e6cc80", [7] = "00ccff",
}
local function QualityHex(q) return QUALITY_HEX[q or 0] or QUALITY_HEX[0] end

-- Resolve a Bazaar row's display name. Priority:
--   1. a REAL name in CoffingQuest_BazaarNames[entry] (generated server-side; this
--      is the ONLY name source for transmog/bundle rows, whose assetId is a
--      DISPLAYID — there is no client API to map a displayId to an item name).
--   2. for MOUNT rows only, the real item name via GetItemInfo(assetId) — a mount's
--      assetId IS the itemId. GetItemInfo returns nil until the client caches the
--      item; we render a temporary "#id..." label and the GET_ITEM_INFO_RECEIVED
--      handler repaints the row once the name streams in.
--   3. a generated override placeholder, then a readable "<Transmog #id>" fallback.
-- NOTE: a BazaarNames override value is only a REAL name if it isn't itself a
-- generated "<Transmog #id>" / "<Item #id>" placeholder (BazaarNames.lua emits those
-- when the name wasn't resolvable at generation time).
local BZ_DELIVER_MOUNT = 1   -- mod LoomBazaar.cpp: deliver_type 1 = mount (assetId = itemId)
local function IsPlaceholderName(s)
    return (not s) or s == "" or s:match("^<.->$") ~= nil
end

local function BazaarName(e)
    local t = CoffingQuest_BazaarNames
    local override = t and t[e.entry]
    if override and not IsPlaceholderName(override) then return override end
    -- only mount rows carry a real itemId in assetId; transmog/bundle carry a
    -- displayId, which GetItemInfo cannot resolve — they rely on the override.
    local isMount = (e.deliverType == BZ_DELIVER_MOUNT) or (e.category == BZ_CAT_MOUNT)
    if isMount and e.assetId and e.assetId > 0 and GetItemInfo then
        local name = GetItemInfo(e.assetId)
        if name and name ~= "" then return name end
        -- not cached yet: GetItemInfo has queued the fetch; show a temporary label.
        -- GET_ITEM_INFO_RECEIVED repaints the row when the real name streams in.
        return (BZ_CAT_NAME[e.category] or "Mount") .. " #" .. e.entry .. "..."
    end
    -- last resort: a generated override placeholder, or no resolvable asset
    if override then return override end
    return "<" .. (BZ_CAT_NAME[e.category] or "Item") .. " #" .. e.entry .. ">"
end

-- ── state (filled by SEND_EMPORIUM_CATALOG) ───────────────────────────────────
local coinItem, shardItem = 1297307, 1297308
local haveCoins, haveShards = 0, 0
local prices   = {}      -- [category] = { coins, shards }   (only ENABLED cats)
local byCat    = {}      -- [category] = sorted array of entry records
local entries  = {}      -- [entry]    = record
local activeCat = nil    -- currently displayed category
local scrollOffset = 0
local selectedEntry = nil -- entry id of the row clicked for the detail-pane readout
local BazaarPrice         -- forward decl (used by the detail readout; defined below)

-- ── Bazaar state (filled by SEND_BAZAAR_CATALOG) ──────────────────────────────
local mode = "emporium"        -- "emporium" | "bazaar"
local bzPrices   = {}          -- [cat*256 + rarity] = { coins, shards }
local bzByCat    = {}          -- [category] = sorted array of entry records
local bzEntries  = {}          -- [entry]    = record
local bzActiveCat = nil
local bzScrollOffset = 0
local bzSecsToRotation = 0     -- live countdown, decremented in OnUpdate
local bzLastTick = 0           -- GetTime() of the last 1s decrement
local bzHasData = false
local BZ_CAT_ORDER = { BZ_CAT_ITEM, BZ_CAT_MOUNT, BZ_CAT_BUNDLE }

local ROW_H, VISIBLE = 22, 12

-- helper: does the Bazaar have any stock in this category?
local function bzHasByCat(cat) return bzByCat[cat] and #bzByCat[cat] > 0 end

-- ── frame ──────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestEmporiumFrame", UIParent)
f:SetSize(560, 460)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()
if f.SetBackdrop then
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
end

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(36, 36); icon:SetPoint("TOPLEFT", 16, -14)
icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_17")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Trader Emporium")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- balance bar (top-right): Coins + Shards
local balanceFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
balanceFS:SetPoint("TOPRIGHT", -30, -20)
balanceFS:SetJustifyH("RIGHT")

-- flat-price banner for the active category.
-- Re-anchored RIGHT of the mode-toggle buttons (which sit at TOPLEFT 16,-50, two
-- 96px buttons + 6px gap ending at x214) so the price text no longer overlaps the
-- Emporium/Bazaar buttons. Width is capped so it cannot reach the right-side
-- balance bar / rotation countdown. Stays on the same -55 band as the buttons.
local priceFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
priceFS:SetPoint("TOPLEFT", 226, -55)
priceFS:SetWidth(214); priceFS:SetJustifyH("LEFT")

-- Bazaar rotation countdown (right of the price banner; only shown in Bazaar mode)
local rotationFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
rotationFS:SetPoint("TOPRIGHT", -30, -55)
rotationFS:SetJustifyH("RIGHT")
rotationFS:Hide()

-- status line (bottom toast)
local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 18)
statusFS:SetWidth(520); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

-- ── RIGHT detail pane (parchment): persistent readout for the selected row ────────
-- When embedded in the Loom Hub, the price explainer (priceFS), the Bazaar rotation
-- countdown (rotationFS) and this selected-item detail block all live on the right
-- parchment page. The detail block is created here (parented to f) so it exists in
-- standalone too; in standalone it sits hidden (row info is row-inline there). On
-- embed, LoomEmbed re-parents these into detailPane. Every FontString here wraps
-- (SetWordWrap(true), JustifyH LEFT, width-anchored to the pane) with NO truncation.
local detailHint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
detailHint:SetText("Select an item on the left to see its details.")
detailHint:SetJustifyH("LEFT"); detailHint:SetWordWrap(true)
detailHint:Hide()

local dName = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dName:SetJustifyH("LEFT"); dName:SetWordWrap(true)
dName:Hide()

local dQuality = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dQuality:SetJustifyH("LEFT"); dQuality:SetWordWrap(true)
dQuality:Hide()

local dCost = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dCost:SetJustifyH("LEFT"); dCost:SetWordWrap(true)
dCost:Hide()

local dState = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dState:SetJustifyH("LEFT"); dState:SetWordWrap(true)
dState:Hide()

-- Recolor the detail readout for the surface it sits on (parchment ink vs on-dark).
local function tintDetail(onParchment)
    local body = onParchment and INK or LITE
    local head = onParchment and INK_GOLD or LITE_GOLD
    dName:SetTextColor(unpack(head))
    dQuality:SetTextColor(unpack(body))
    dCost:SetTextColor(unpack(body))
    dState:SetTextColor(unpack(body))
    detailHint:SetTextColor(onParchment and 0.4 or 1, onParchment and 0.28 or 0.82, onParchment and 0.1 or 0)
    if onParchment then
        priceFS:SetTextColor(unpack(body)); rotationFS:SetTextColor(unpack(head))
    else
        priceFS:SetTextColor(1, 1, 1); rotationFS:SetTextColor(1, 0.82, 0)
    end
end

-- Width helper: every wrapping FontString is sized to the detail pane width so its
-- text flows onto as many lines as it needs (no MaxLines, no manual ellipsis).
local detailPaneRef = nil
local function sizeDetailText()
    local w = detailPaneRef and detailPaneRef:GetWidth()
    if not w or w < 1 then w = 360 end
    w = w - 32
    if w < 1 then w = 1 end
    for _, fs in ipairs({ detailHint, dName, dQuality, dCost, dState, priceFS, rotationFS }) do
        fs:SetWidth(w)
    end
end

-- Resolve the selected entry record for the active mode.
local function selectedRecord()
    if not selectedEntry then return nil end
    if mode == "bazaar" then return bzEntries[selectedEntry] end
    return entries[selectedEntry]
end

-- Paint the right-side detail readout from the selected row (full text, no cut).
local function paintDetail()
    sizeDetailText()
    local e = selectedRecord()
    if not e then
        detailHint:Show()
        dName:SetText(""); dQuality:SetText(""); dCost:SetText(""); dState:SetText("")
        dName:Hide(); dQuality:Hide(); dCost:Hide(); dState:Hide()
        return
    end
    detailHint:Hide()
    dName:Show(); dQuality:Show(); dCost:Show(); dState:Show()

    if mode == "bazaar" then
        dName:SetText(BazaarName(e))
        local q = e.rarity or 0
        local qNames = { [0]="Poor", [1]="Common", [2]="Uncommon", [3]="Rare",
                         [4]="Epic", [5]="Legendary", [6]="Artifact", [7]="Heirloom" }
        dQuality:SetText("Quality: " .. Color(QualityHex(q), qNames[q] or ("#" .. q))
            .. "   \226\128\162   " .. (BZ_CAT_NAME[e.category] or "Item"))
        local p = BazaarPrice(e.category, e.rarity)
        if p then
            dCost:SetText("Cost: " .. Color(P.hexGold, (p.coins or 0) .. " Coins")
                .. Color(P.hexMuted, " + ") .. Color(P.hexFrost, (p.shards or 0) .. " Shards"))
        else
            dCost:SetText("Cost: " .. Color(P.hexMuted, "unavailable"))
        end
        if e.owned then
            dState:SetText(Color("33ff99", "Owned \226\128\148 apply it free in your Wardrobe / Collections panel."))
        elseif e.deliverType == 1 then
            dState:SetText(Color(P.hexMuted, "A mount. Buying it places the item in your bags \226\128\148 right-click to learn it."))
        else
            dState:SetText(Color(P.hexMuted, "Buying it unlocks the appearance in your account-wide Wardrobe / Collections."))
        end
    else
        dName:SetText(EntryName(e))
        dQuality:SetText("Category: " .. (CAT_NAME[e.category] or "Cosmetic"))
        local p = prices[e.category]
        if p then
            dCost:SetText("Cost: " .. Color(P.hexGold, (p.coins or 0) .. " Coins")
                .. Color(P.hexMuted, " + ") .. Color(P.hexFrost, (p.shards or 0) .. " Shards"))
        else
            dCost:SetText("Cost: " .. Color(P.hexMuted, "unavailable"))
        end
        if e.owned then
            dState:SetText(Color("33ff99", "Owned \226\128\148 apply it free in your Wardrobe / Illusions panel."))
        elseif e.category == CAT_COMPANION then
            dState:SetText(Color(P.hexMuted, "Buying it places the companion in your bags \226\128\148 right-click to learn it."))
        elseif e.category == CAT_TOY then
            dState:SetText(Color(P.hexMuted, "Buying it places the toy in your bags \226\128\148 right-click to use it."))
        else
            dState:SetText(Color(P.hexMuted, "Buying it unlocks the appearance in your account-wide Wardrobe / Illusions."))
        end
    end
end

-- ── mode toggle (Emporium | Bazaar) ─────────────────────────────────────────────
local modeBtns = {}
local SwitchMode   -- forward decl (defined after RequestState)
local modeEmporium = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
modeEmporium:SetSize(96, 20); modeEmporium:SetPoint("TOPLEFT", 16, -50)
modeEmporium:SetText("Emporium")
local modeBazaar = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
modeBazaar:SetSize(96, 20); modeBazaar:SetPoint("LEFT", modeEmporium, "RIGHT", 6, 0)
modeBazaar:SetText("Bazaar")
modeBtns.emporium, modeBtns.bazaar = modeEmporium, modeBazaar

-- ── category tab buttons ───────────────────────────────────────────────────────
-- The vanity expansion grew CAT_ORDER to 6 entries, so size each tab to fit the
-- frame's ~528px usable width instead of the old fixed 116px stride (which only
-- held 4 tabs). Width/stride derive from the tab count so future categories still
-- fit without overflowing off the right edge.
local TAB_AREA_X, TAB_AREA_W = 16, 528
local tabBtns = {}
local function BuildTabs()
    local n = #CAT_ORDER
    local stride = math.floor(TAB_AREA_W / n)
    local btnW = stride - 4
    local x = TAB_AREA_X
    for _, cat in ipairs(CAT_ORDER) do
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(btnW, 22)
        b:SetPoint("TOPLEFT", x, -82)
        b:SetText(CAT_NAME[cat])
        b.cat = cat
        b:SetScript("OnClick", function(self)
            if prices[self.cat] then
                activeCat = self.cat
                scrollOffset = 0
                f.Refresh()
            end
        end)
        tabBtns[cat] = b
        x = x + stride
    end
end
BuildTabs()

-- ── Bazaar category tab buttons (separate row of frames, same Y as Emporium tabs) ─
local bzTabBtns = {}
local function BuildBazaarTabs()
    local x = 16
    for _, cat in ipairs(BZ_CAT_ORDER) do
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(112, 22)
        b:SetPoint("TOPLEFT", x, -82)
        b:SetText(BZ_CAT_NAME[cat] .. "s")
        b.cat = cat
        b:SetScript("OnClick", function(self)
            if bzHasByCat(self.cat) then
                bzActiveCat = self.cat
                bzScrollOffset = 0
                f.Refresh()
            end
        end)
        b:Hide()
        bzTabBtns[cat] = b
        x = x + 116
    end
end
BuildBazaarTabs()

-- ── scrolling row list ─────────────────────────────────────────────────────────
local LIST_X, LIST_Y0, LIST_W = 16, -112, 524
local rows = {}
for i = 1, VISIBLE do
    local b = CreateFrame("Button", nil, f)
    b:SetSize(LIST_W, ROW_H)
    b:SetPoint("TOPLEFT", LIST_X, LIST_Y0 - (i - 1) * ROW_H)

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.30)

    -- selection tint: marks the row whose details show in the right detail pane
    local sel = b:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints(b); sel:SetTexture(0.45, 0.7, 1.0, 0.18); sel:Hide()
    b.sel = sel

    -- clicking the row body selects it for the detail pane (the Buy sub-button,
    -- a child frame, swallows its own clicks and still buys).
    b:SetScript("OnClick", function(self)
        if self.entry then selectedEntry = self.entry; f.Refresh() end
    end)

    local tex = b:CreateTexture(nil, "ARTWORK")
    tex:SetSize(18, 18); tex:SetPoint("LEFT", 4, 0)
    tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.tex = tex

    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", 28, 0); fs:SetPoint("RIGHT", -96, 0); fs:SetJustifyH("LEFT")
    b.fs = fs

    -- per-row price (Bazaar only; left of the Buy button)
    local priceRowFS = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    priceRowFS:SetPoint("RIGHT", -86, 0); priceRowFS:SetJustifyH("RIGHT")
    b.priceRowFS = priceRowFS

    local act = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
    act:SetSize(80, 18); act:SetPoint("RIGHT", -2, 0)
    b.act = act

    local stateFS = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    stateFS:SetPoint("RIGHT", -6, 0); stateFS:SetJustifyH("RIGHT")
    b.stateFS = stateFS

    rows[i] = b
end

f:EnableMouseWheel(true)
f:SetScript("OnMouseWheel", function(_, delta)
    if mode == "bazaar" then
        local list = (bzActiveCat and bzByCat[bzActiveCat]) or {}
        local maxOff = math.max(0, #list - VISIBLE)
        bzScrollOffset = math.max(0, math.min(maxOff, bzScrollOffset - delta))
    else
        local list = (activeCat and byCat[activeCat]) or {}
        local maxOff = math.max(0, #list - VISIBLE)
        scrollOffset = math.max(0, math.min(maxOff, scrollOffset - delta))
    end
    f.Refresh()
end)

-- ── purchase ─────────────────────────────────────────────────────────────────
local function Buy(entryId)
    LoomNet.send(CS.REQUEST_EMPORIUM_PURCHASE, tostring(entryId))
    statusFS:SetText(Color(P.hexMuted, "Purchasing..."))
end

local function BazaarBuy(entryId)
    LoomNet.send(CS.REQUEST_BAZAAR_PURCHASE, tostring(entryId))
    statusFS:SetText(Color(P.hexMuted, "Purchasing..."))
end

local function CanAfford(cat)
    local p = prices[cat]
    if not p then return false end
    return haveCoins >= (p.coins or 0) and haveShards >= (p.shards or 0)
end

-- Bazaar price resolution: (cat,rarity) then fall back to (cat,0).
-- (assigned to the forward-declared local above so the detailPane readout can call it.)
BazaarPrice = function(cat, rarity)
    return bzPrices[cat * 256 + (rarity or 0)] or bzPrices[cat * 256 + 0]
end
local function BazaarCanAfford(p)
    if not p then return false end
    return haveCoins >= (p.coins or 0) and haveShards >= (p.shards or 0)
end

-- ── rotation countdown formatting ─────────────────────────────────────────────
local function FormatHMS(s)
    if s < 0 then s = 0 end
    local h = math.floor(s / 3600)
    local m = math.floor((s % 3600) / 60)
    local sec = math.floor(s % 60)
    return string.format("%02d:%02d:%02d", h, m, sec)
end

-- ── refresh ──────────────────────────────────────────────────────────────────
function f.Refresh()
    -- balance bar (shared between both modes)
    balanceFS:SetText(Color(P.hexGold, haveCoins .. " Coins")
        .. "   " .. Color(P.hexFrost, haveShards .. " Shards"))

    -- mode-toggle highlight
    if mode == "bazaar" then
        modeBazaar:LockHighlight();   modeEmporium:UnlockHighlight()
    else
        modeEmporium:LockHighlight(); modeBazaar:UnlockHighlight()
    end

    if mode == "bazaar" then
        f.RefreshBazaar()
        return
    end

    rotationFS:Hide()
    title:SetText("Trader Emporium")
    -- show Emporium tabs, hide Bazaar tabs
    for _, cat in ipairs(BZ_CAT_ORDER) do bzTabBtns[cat]:Hide() end

    -- tabs: enabled only for streamed (priced) categories; highlight the active one
    for _, cat in ipairs(CAT_ORDER) do
        local b = tabBtns[cat]
        b:Show()
        if prices[cat] then
            b:Enable()
            if cat == activeCat then b:LockHighlight() else b:UnlockHighlight() end
        else
            b:Disable(); b:UnlockHighlight()
        end
    end

    -- ensure a valid active category
    if not (activeCat and prices[activeCat]) then
        activeCat = nil
        for _, cat in ipairs(CAT_ORDER) do
            if prices[cat] then activeCat = cat; break end
        end
    end

    -- flat-price banner
    if activeCat and prices[activeCat] then
        local p = prices[activeCat]
        priceFS:SetText(Color(P.hexMuted, "Each " .. (CAT_NAME[activeCat] or "item") .. " costs ")
            .. Color(P.hexGold, (p.coins or 0) .. " Coins")
            .. Color(P.hexMuted, " + ")
            .. Color(P.hexFrost, (p.shards or 0) .. " Shards"))
    else
        priceFS:SetText(Color(P.hexMuted, "No cosmetics available."))
    end

    local list = (activeCat and byCat[activeCat]) or {}
    local maxOff = math.max(0, #list - VISIBLE)
    if scrollOffset > maxOff then scrollOffset = maxOff end

    for i = 1, VISIBLE do
        local b = rows[i]
        local e = list[scrollOffset + i]
        if not e then
            b:Hide()
        else
            -- toys/companions: cosmeticId is an item entry, so use its real icon
            local tex
            if CAT_IS_ITEM[e.category] and GetItemIcon then
                tex = GetItemIcon(e.cosmeticId)
            end
            b.tex:SetTexture(tex or CAT_ICON[e.category] or "Interface\\Icons\\INV_Misc_QuestionMark")
            b.fs:SetText(EntryName(e))
            b.priceRowFS:SetText("")
            b.entry = e.entry
            if selectedEntry == e.entry then b.sel:Show() else b.sel:Hide() end
            if e.owned then
                b.act:Hide()
                b.stateFS:SetText(Color("33ff99", "Owned"))
            else
                b.stateFS:SetText("")
                b.act:SetText("Buy")
                b.act:SetScript("OnClick", function() Buy(e.entry) end)
                if CanAfford(e.category) then b.act:Enable() else b.act:Disable() end
                b.act:Show()
            end
            b:Show()
        end
    end

    -- right detail pane: the selected row's full details (clears if it scrolled away
    -- of the catalog / switched category to one without it)
    if selectedEntry and not entries[selectedEntry] then selectedEntry = nil end
    paintDetail()
end

-- ── Bazaar refresh ─────────────────────────────────────────────────────────────
function f.RefreshBazaar()
    title:SetText("The Bazaar")
    -- hide Emporium tabs
    for _, cat in ipairs(CAT_ORDER) do tabBtns[cat]:Hide() end

    -- Bazaar tabs: enabled only for categories that have stock
    for _, cat in ipairs(BZ_CAT_ORDER) do
        local b = bzTabBtns[cat]
        b:Show()
        if bzHasByCat(cat) then
            b:Enable()
            if cat == bzActiveCat then b:LockHighlight() else b:UnlockHighlight() end
        else
            b:Disable(); b:UnlockHighlight()
        end
    end

    -- ensure a valid active Bazaar category
    if not (bzActiveCat and bzHasByCat(bzActiveCat)) then
        bzActiveCat = nil
        for _, cat in ipairs(BZ_CAT_ORDER) do
            if bzHasByCat(cat) then bzActiveCat = cat; break end
        end
    end

    -- subtitle + rotation countdown
    if bzHasData then
        priceFS:SetText(Color(P.hexMuted, "Weekly limited stock"))
        rotationFS:SetText(Color(P.hexMuted, "New stock in ")
            .. Color(P.hexGold, FormatHMS(bzSecsToRotation)))
        rotationFS:Show()
    else
        priceFS:SetText(Color(P.hexMuted, "Loading current stock..."))
        rotationFS:Hide()
    end

    local list = (bzActiveCat and bzByCat[bzActiveCat]) or {}
    local maxOff = math.max(0, #list - VISIBLE)
    if bzScrollOffset > maxOff then bzScrollOffset = maxOff end

    for i = 1, VISIBLE do
        local b = rows[i]
        local e = list[bzScrollOffset + i]
        if not e then
            b:Hide()
        else
            -- icon: GetItemIcon for a real item (mount assetId = itemId) else category icon
            local tex
            if e.category == BZ_CAT_MOUNT and GetItemIcon then
                tex = GetItemIcon(e.assetId)
            end
            b.tex:SetTexture(tex or BZ_CAT_ICON[e.category] or "Interface\\Icons\\INV_Misc_QuestionMark")
            b.fs:SetText(Color(QualityHex(e.rarity), BazaarName(e)))
            b.entry = e.entry
            if selectedEntry == e.entry then b.sel:Show() else b.sel:Hide() end

            local p = BazaarPrice(e.category, e.rarity)
            if p then
                b.priceRowFS:SetText(Color(P.hexGold, (p.coins or 0))
                    .. Color(P.hexMuted, "c ")
                    .. Color(P.hexFrost, (p.shards or 0))
                    .. Color(P.hexMuted, "s"))
            else
                b.priceRowFS:SetText("")
            end

            if e.owned then
                b.act:Hide()
                b.stateFS:SetText(Color("33ff99", "Owned"))
            else
                b.stateFS:SetText("")
                b.act:SetText("Buy")
                b.act:SetScript("OnClick", function() BazaarBuy(e.entry) end)
                if BazaarCanAfford(p) then b.act:Enable() else b.act:Disable() end
                b.act:Show()
            end
            b:Show()
        end
    end

    -- right detail pane: the selected row's full details
    if selectedEntry and not bzEntries[selectedEntry] then selectedEntry = nil end
    paintDetail()
end

-- ── server pushes (ONE handler each) ───────────────────────────────────────────
LoomNet.on(SS.SEND_EMPORIUM_CATALOG, function(body)
    body = body or ""
    local header, priceStr, catalogStr = body:match("^([^|]*)|([^|]*)|(.*)$")
    if not header then
        header, priceStr, catalogStr = body, "", ""
    end

    -- header: "<coinItem>,<shardItem>,<coins>,<shards>"
    local ci, si, c, s = header:match("^(%d+),(%d+),(%d+),(%d+)$")
    if ci then
        coinItem, shardItem = tonumber(ci), tonumber(si)
        haveCoins, haveShards = tonumber(c) or 0, tonumber(s) or 0
    end

    -- flat prices: "P<cat>:<coins>:<shards>;..."
    prices = {}
    for catS, cS, sS in string.gmatch(priceStr, "P(%d+):(%d+):(%d+)") do
        prices[tonumber(catS)] = { coins = tonumber(cS), shards = tonumber(sS) }
    end

    -- catalog rows: "<entry>#<cat>#<cosmeticId>#<owned>" joined by "---"
    entries, byCat = {}, {}
    for rec in string.gmatch(catalogStr, "([^%-%-%-]+)") do
        if rec and rec:match("%S") then
            local entryS, catS, cidS, ownedS = rec:match("^(%d+)#(%d+)#(%d+)#(%d+)$")
            if entryS then
                local e = {
                    entry = tonumber(entryS), category = tonumber(catS),
                    cosmeticId = tonumber(cidS), owned = (ownedS == "1"),
                }
                entries[e.entry] = e
                byCat[e.category] = byCat[e.category] or {}
                table.insert(byCat[e.category], e)
            end
        end
    end
    for _, list in pairs(byCat) do
        table.sort(list, function(a, b) return a.entry < b.entry end)
    end

    if mode ~= "bazaar" then f.Refresh() end
end)

LoomNet.on(SS.SEND_EMPORIUM_PURCHASE_RESULT, function(body)
    local ok, rest = (body or ""):match("^(%d+),?(.*)$")
    if ok == "1" then
        -- branch the toast on the purchased entry's category: toys/companions
        -- land in the bags (right-click to learn/use), the rest apply for free.
        local entryId = tonumber(rest)
        local e = entryId and entries[entryId]
        if e and e.category == CAT_COMPANION then
            statusFS:SetText(Color("33ff99", "Companion added to your bags \226\128\148 right-click to learn it."))
        elseif e and e.category == CAT_TOY then
            statusFS:SetText(Color("33ff99", "Toy added to your bags \226\128\148 right-click to use it."))
        else
            statusFS:SetText(Color("33ff99", "Unlocked! Apply it for free in your Wardrobe / Illusions panel."))
        end
        -- the follow-up SEND_EMPORIUM_CATALOG repaints owned flags + balances
    else
        local reason = rest or ""
        local msg = ({
            bad     = "That item is not available.",
            coins   = "Not enough Ser Coffington's Coins.",
            shards  = "Not enough Soul-Shards.",
            owned   = "You already own that cosmetic.",
            full    = "Your bags are full \226\128\148 make room for the item.",
            deliver = "Could not deliver that cosmetic.",
        })[reason] or ("Purchase failed: " .. reason)
        statusFS:SetText(Color("ff8080", msg))
    end
end)

-- ── Bazaar server pushes (ONE handler each) ─────────────────────────────────────
LoomNet.on(SS.SEND_BAZAAR_CATALOG, function(body)
    body = body or ""
    local header, priceStr, catalogStr = body:match("^([^|]*)|([^|]*)|(.*)$")
    if not header then
        header, priceStr, catalogStr = body, "", ""
    end

    -- header: "<coinItem>,<shardItem>,<coins>,<shards>,<secsToRotation>"
    local ci, si, c, s, secs = header:match("^(%d+),(%d+),(%d+),(%d+),(%d+)$")
    if ci then
        coinItem, shardItem = tonumber(ci), tonumber(si)
        haveCoins, haveShards = tonumber(c) or 0, tonumber(s) or 0
        bzSecsToRotation = tonumber(secs) or 0
        bzLastTick = GetTime()
    end

    -- per-rarity prices: "P<cat>:<rarity>:<coins>:<shards>;..."
    bzPrices = {}
    for catS, rS, cS, sS in string.gmatch(priceStr, "P(%d+):(%d+):(%d+):(%d+)") do
        local cat, rar = tonumber(catS), tonumber(rS)
        bzPrices[cat * 256 + rar] = { coins = tonumber(cS), shards = tonumber(sS) }
    end

    -- catalog rows: "<entry>#<cat>#<deliverType>#<assetId>#<rarity>#<owned>" joined by "---"
    bzEntries, bzByCat = {}, {}
    for rec in string.gmatch(catalogStr, "([^%-%-%-]+)") do
        if rec and rec:match("%S") then
            local entryS, catS, dtS, assetS, rarS, ownedS =
                rec:match("^(%d+)#(%d+)#(%d+)#(%d+)#(%d+)#(%d+)$")
            if entryS then
                local e = {
                    entry = tonumber(entryS), category = tonumber(catS),
                    deliverType = tonumber(dtS), assetId = tonumber(assetS),
                    rarity = tonumber(rarS), owned = (ownedS == "1"),
                }
                bzEntries[e.entry] = e
                bzByCat[e.category] = bzByCat[e.category] or {}
                table.insert(bzByCat[e.category], e)
            end
        end
    end
    for _, list in pairs(bzByCat) do
        table.sort(list, function(a, b) return a.entry < b.entry end)
    end
    bzHasData = true

    if mode == "bazaar" then f.Refresh() end
end)

LoomNet.on(SS.SEND_BAZAAR_PURCHASE_RESULT, function(body)
    local ok, rest = (body or ""):match("^(%d+),?(.*)$")
    if ok == "1" then
        -- branch the toast on the purchased entry's deliver type (mount vs appearance)
        local entryId = tonumber(rest)
        local e = entryId and bzEntries[entryId]
        if e and e.deliverType == 1 then
            statusFS:SetText(Color("33ff99", "Mount added to your bags \226\128\148 right-click to learn it."))
        else
            statusFS:SetText(Color("33ff99", "Unlocked! Apply it for free in your Wardrobe / Collections panel."))
        end
        -- the follow-up SEND_BAZAAR_CATALOG repaints owned flags + balances + timer
    else
        local reason = rest or ""
        local msg = ({
            bad     = "That item is not available.",
            stock   = "That item is no longer in this week's stock.",
            owned   = "You already own that item.",
            coins   = "Not enough Ser Coffington's Coins.",
            shards  = "Not enough Soul-Shards.",
            full    = "Your bags are full \226\128\148 make room for the mount.",
            deliver = "Could not deliver that item.",
        })[reason] or ("Purchase failed: " .. reason)
        statusFS:SetText(Color("ff8080", msg))
    end
end)

-- keep balances live when bag currency changes while the panel is open, and
-- repaint Bazaar rows when an item name finishes streaming from the server
-- (GetItemInfo was nil at first paint -> BazaarName showed a temporary "#id..." label).
f:RegisterEvent("BAG_UPDATE")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:SetScript("OnEvent", function(_, evt)
    if not f:IsShown() then return end
    if evt == "GET_ITEM_INFO_RECEIVED" then
        -- the Bazaar resolves all names via GetItemInfo; the Emporium only does so
        -- for toy/companion (item-backed) categories. Repaint in those cases only.
        if mode == "bazaar" or (activeCat and CAT_IS_ITEM[activeCat]) then
            f.Refresh()
        end
        return
    end
    -- BAG_UPDATE: refresh currency balances
    if GetItemCount then
        haveCoins  = GetItemCount(coinItem)  or haveCoins
        haveShards = GetItemCount(shardItem) or haveShards
        f.Refresh()
    end
end)

-- ── rotation countdown tick (OnUpdate; NO C_Timer) ─────────────────────────────
f:SetScript("OnUpdate", function(self, elapsed)
    if mode ~= "bazaar" or not bzHasData then return end
    if not f:IsShown() then return end
    local now = GetTime()
    if bzLastTick == 0 then bzLastTick = now; return end
    if now - bzLastTick >= 1 then
        local whole = math.floor(now - bzLastTick)
        bzLastTick = bzLastTick + whole
        bzSecsToRotation = bzSecsToRotation - whole
        if bzSecsToRotation <= 0 then
            bzSecsToRotation = 0
            -- stock rolled over — pull the new rotation
            LoomNet.send(CS.REQUEST_BAZAAR_CATALOG, "")
        end
        rotationFS:SetText(Color(P.hexMuted, "New stock in ")
            .. Color(P.hexGold, FormatHMS(bzSecsToRotation)))
    end
end)

-- ── state request ────────────────────────────────────────────────────────────
local function RequestState()
    if mode == "bazaar" then
        LoomNet.send(CS.REQUEST_BAZAAR_CATALOG, "")
    else
        LoomNet.send(CS.REQUEST_EMPORIUM_CATALOG, "")
    end
end

-- defined here so the mode buttons can use it; assigned to the forward-decl above
function SwitchMode(newMode)
    if mode == newMode then return end
    mode = newMode
    selectedEntry = nil   -- entry ids don't carry between Emporium/Bazaar catalogs
    statusFS:SetText("")
    RequestState()
    f.Refresh()
end
modeEmporium:SetScript("OnClick", function() SwitchMode("emporium") end)
modeBazaar:SetScript("OnClick", function() SwitchMode("bazaar") end)

f:SetScript("OnShow", function() statusFS:SetText(""); RequestState(); f.Refresh() end)

-- ── Loom Hub embedding (two-pane) ───────────────────────────────────────────────
-- STANDARD TWO-PANE FORMAT: the panel renders BORDERLESS inside the host. Its shop
-- CONTROLS (mode tabs, category tabs, the scrolling buy-rows, the balance bar) go in
-- LoomHubContent.optionsPane (LEFT, dark, ~38%); the selected item's DESCRIPTION /
-- price explainer / rotation timer go in LoomHubContent.detailPane (RIGHT, parchment,
-- ~62%). statusFS is a bottom toast spanning the whole content host.
--
-- The COMPLETE set of widgets relocated on embed. LoomRestore MUST reparent AND Hide()
-- every one of them so nothing lingers over the next hub view.
local function relocatedWidgets()
    local t = { balanceFS, modeEmporium, modeBazaar,
                priceFS, rotationFS, statusFS,
                detailHint, dName, dQuality, dCost, dState }
    for _, b in pairs(tabBtns)   do t[#t + 1] = b end
    for _, b in pairs(bzTabBtns) do t[#t + 1] = b end
    for _, b in ipairs(rows)     do t[#t + 1] = b end
    return t
end

local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = {}
    for _, w in ipairs(relocatedWidgets()) do
        local pts = {}
        for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
        _saved[w] = { parent = w:GetParent(), points = pts,
                      jh = (w.GetJustifyH and w:GetJustifyH()) or nil,
                      w = w:GetWidth(), h = w:GetHeight() }
    end
end
local function restoreSaved()
    if not _saved then return end
    for _, w in ipairs(relocatedWidgets()) do
        local s = _saved[w]
        if s then
            w:SetParent(s.parent or f)
            w:ClearAllPoints()
            for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
            if s.jh and w.SetJustifyH then w:SetJustifyH(s.jh) end
            -- FontStrings: restore the standalone width so wrap/anchor match the dialog.
            -- (rows/buttons keep their points-driven width via the L/R anchors restored above.)
            if s.w and s.w > 0 and (w == priceFS or w == rotationFS or w == statusFS
                or w == detailHint or w == dName or w == dQuality or w == dCost or w == dState
                or w == balanceFS) then
                w:SetWidth(s.w)
            end
            -- rows + tab/mode buttons were re-sized on embed; restore standalone size.
            if s.w and s.h and s.w > 0 and s.h > 0 and w.SetSize
                and w ~= priceFS and w ~= rotationFS and w ~= statusFS
                and w ~= detailHint and w ~= dName and w ~= dQuality and w ~= dCost
                and w ~= dState and w ~= balanceFS then
                w:SetSize(s.w, s.h)
            end
        else
            w:SetParent(f)
        end
        w:Hide()
    end
    tintDetail(false)
end

f._embedded = false

-- Lay the whole shop into the narrow dark optionsPane (LEFT) and the parchment
-- detailPane (RIGHT). Rows re-anchor L/R into the options pane so they track its
-- width and never overflow. The detail readout flows full wrapped text on the right.
local function layoutPanes(opt, det)
    snapshot()
    detailPaneRef = det

    -- LEFT: mode tabs across the top
    modeEmporium:SetParent(opt); modeEmporium:ClearAllPoints()
    modeEmporium:SetSize(96, 20)
    modeEmporium:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -8)
    modeBazaar:SetParent(opt); modeBazaar:ClearAllPoints()
    modeBazaar:SetSize(96, 20)
    modeBazaar:SetPoint("LEFT", modeEmporium, "RIGHT", 6, 0)

    -- balance bar (top-right of the options pane, on the mode-tab band)
    balanceFS:SetParent(opt); balanceFS:ClearAllPoints()
    balanceFS:SetPoint("TOPRIGHT", opt, "TOPRIGHT", -10, -12)
    balanceFS:SetJustifyH("RIGHT")

    -- category tabs: re-laid as a centered grid sized to the pane width (both the
    -- Emporium set and the Bazaar set occupy the same band; Refresh shows/hides them).
    local function gridTabs(order, btns)
        local n = #order
        local paneW = opt:GetWidth(); if not paneW or paneW < 1 then paneW = 340 end
        local avail = paneW - 16
        local perRow = (n > 4) and math.ceil(n / 2) or n
        local GAP = 4
        local bw = math.floor((avail - (perRow - 1) * GAP) / perRow)
        for i, cat in ipairs(order) do
            local b = btns[cat]
            b:SetParent(opt); b:ClearAllPoints()
            b:SetSize(bw, 20)
            local col = (i - 1) % perRow
            local row = math.floor((i - 1) / perRow)
            b:SetPoint("TOPLEFT", opt, "TOPLEFT", 8 + col * (bw + GAP), -34 - row * 24)
        end
        return (n > perRow) and 2 or 1
    end
    local empRows = gridTabs(CAT_ORDER, tabBtns)
    gridTabs(BZ_CAT_ORDER, bzTabBtns)
    local tabBandH = 34 + empRows * 24 + 6   -- mode band + category rows

    -- LEFT: the scrolling buy-rows fill the middle, anchored L/R into the pane so they
    -- track its width. statusFS reserves the bottom strip.
    local listTop = tabBandH
    for i, b in ipairs(rows) do
        b:SetParent(opt); b:ClearAllPoints()
        b:SetHeight(ROW_H)
        b:SetPoint("TOPLEFT",  opt, "TOPLEFT",  8, -(listTop + (i - 1) * ROW_H))
        b:SetPoint("TOPRIGHT", opt, "TOPRIGHT", -8, -(listTop + (i - 1) * ROW_H))
        -- the row's per-row price + Buy + state anchor RIGHT, so they track the new width
    end

    -- statusFS: bottom toast spanning the whole content host (under both panes)
    local content = _G.LoomHubContent
    statusFS:SetParent(content or opt); statusFS:ClearAllPoints()
    statusFS:SetPoint("BOTTOMLEFT", (content or opt), "BOTTOMLEFT", 12, 8)
    statusFS:SetPoint("BOTTOMRIGHT", (content or opt), "BOTTOMRIGHT", -12, 8)
    statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

    -- RIGHT (parchment): price explainer + rotation timer at the top, then the
    -- selected-item detail readout, all full wrapped text (no truncation).
    priceFS:SetParent(det); priceFS:ClearAllPoints()
    priceFS:SetPoint("TOPLEFT", det, "TOPLEFT", 16, -14)
    priceFS:SetJustifyH("LEFT"); priceFS:SetWordWrap(true)

    rotationFS:SetParent(det); rotationFS:ClearAllPoints()
    rotationFS:SetPoint("TOPLEFT", priceFS, "BOTTOMLEFT", 0, -6)
    rotationFS:SetJustifyH("LEFT"); rotationFS:SetWordWrap(true)

    detailHint:SetParent(det); detailHint:ClearAllPoints()
    detailHint:SetPoint("TOPLEFT", rotationFS, "BOTTOMLEFT", 0, -16)
    detailHint:SetJustifyH("LEFT"); detailHint:SetWordWrap(true)

    dName:SetParent(det); dName:ClearAllPoints()
    dName:SetPoint("TOPLEFT", rotationFS, "BOTTOMLEFT", 0, -16)
    dName:SetJustifyH("LEFT"); dName:SetWordWrap(true)

    dQuality:SetParent(det); dQuality:ClearAllPoints()
    dQuality:SetPoint("TOPLEFT", dName, "BOTTOMLEFT", 0, -10)
    dQuality:SetJustifyH("LEFT"); dQuality:SetWordWrap(true)

    dCost:SetParent(det); dCost:ClearAllPoints()
    dCost:SetPoint("TOPLEFT", dQuality, "BOTTOMLEFT", 0, -8)
    dCost:SetJustifyH("LEFT"); dCost:SetWordWrap(true)

    dState:SetParent(det); dState:ClearAllPoints()
    dState:SetPoint("TOPLEFT", dCost, "BOTTOMLEFT", 0, -14)
    dState:SetJustifyH("LEFT"); dState:SetWordWrap(true)

    tintDetail(true)
    sizeDetailText()
end

function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close }) end
    if self.SetBackdrop then self:SetBackdrop(nil) end
    if icon then icon:Hide() end
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    statusFS:SetText(""); RequestState(); f.Refresh()
end
function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
        detailPaneRef = nil
    end
    if icon then icon:Show() end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    if self.SetBackdrop then self:SetBackdrop(STD_BACKDROP) end
end

-- ── public toggle + slash ──────────────────────────────────────────────────────
function CoffingQuest_ToggleEmporium()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFEMPORIUM1 = "/emporium"
SLASH_COFFEMPORIUM2 = "/coffemporium"
SlashCmdList["COFFEMPORIUM"] = CoffingQuest_ToggleEmporium

-- Bazaar opens the same box, pre-switched to Bazaar mode.
function CoffingQuest_ToggleBazaar()
    if f:IsShown() and mode == "bazaar" then
        f:Hide()
    else
        mode = "bazaar"
        if not f:IsShown() then
            f:Show()        -- OnShow requests state for the active mode
        else
            statusFS:SetText(""); RequestState(); f.Refresh()
        end
    end
end
SLASH_COFFBAZAAR1 = "/bazaar"
SLASH_COFFBAZAAR2 = "/coffbazaar"
SlashCmdList["COFFBAZAAR"] = CoffingQuest_ToggleBazaar

-- Loom Hub shared-frame VIEW switches. The Hub embeds the single Emporium frame and
-- calls sys.view to select the mode (the Worldsoul/Talents shared-frame pattern), so
-- the Emporium and Bazaar nav rows land on the right mode every open.
function CoffingQuest_ShowEmporium()
    if mode ~= "emporium" then selectedEntry = nil end
    mode = "emporium"; RequestState(); if f.Refresh then f.Refresh() end
end
function CoffingQuest_ShowBazaar()
    if mode ~= "bazaar" then selectedEntry = nil end
    mode = "bazaar"; RequestState(); if f.Refresh then f.Refresh() end
end

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Trader Emporium") .. " loaded \226\128\148 /emporium  \226\128\162  /bazaar")
