-- CoffingQuest_Advancement_Grid :: Atlas.lua
-- Real Ascension atlas coordinates, transcribed verbatim from
--   C:\CoffingQuest\Project Ascension MPQ Files\Interface\SharedXML\AtlasInfo.lua
-- (quality borders 3205-3213, ca backgrounds/badges/glow 3852-3870,
--  ca-tab / nav / talents-bg / pta ring 4527-4547, talentbranch 4602-4622).
--
-- Sheet path convention:
--   * CUSTOM Ascension art .blp lives under assets\Interface\<subpath> (laid by the
--     asset agent), so the sheet string is the bundled path. Its texcoords are
--     identical to AtlasInfo.lua because the .blp is the unmodified Ascension sheet.
--   * STOCK 3.3.5 sheets (TalentBranch / TalentBranchVertical) are referenced by
--     their native client path -- NO copy bundled.
--
-- API (kept stable so existing modules keep working):
--   CQAdvAtlas[name]            -> { tex=<sheet>, sheet=<sheet>, w, h, L, R, T, B }
--   CQAdv_SetAtlas(tex, name)   -> tex:SetTexture(sheet); tex:SetTexCoord(L,R,T,B)
--   Atlas.Get(name)            -> same entry table (namespaced accessor)
--   Atlas.Apply(texture, name) -> alias of CQAdv_SetAtlas (namespaced helper)

local ASSETS = "Interface\\AddOns\\CoffingQuest_Advancement_Grid\\assets\\"

-- bundled custom-art sheets (assets\Interface\...)
local SHEET_ITEMBORDERS  = ASSETS .. "Interface\\LootFrame\\ItemBorders"
local SHEET_CA_BG        = ASSETS .. "Interface\\CharacterAdvancement\\CharacterAdvancementBackgrounds"
local SHEET_CA_ATLAS     = ASSETS .. "Interface\\CharacterAdvancement\\CharacterAdvancementAtlas"
local SHEET_CA_NAVI      = ASSETS .. "Interface\\CharacterAdvancement\\ca-naviatlas"
local SHEET_CA_TALENTSBG = ASSETS .. "Interface\\CharacterAdvancement\\ca_talents_bg"
local SHEET_CA_TAB       = ASSETS .. "Interface\\CharacterAdvancement\\ca_categorytab"
local SHEET_PTA          = ASSETS .. "Interface\\pta\\pta_atlas"
local SHEET_NPE          = ASSETS .. "Interface\\HelpFrame\\NewPlayerExperienceParts"

-- stock 3.3.5 client sheets (NOT bundled -- no copy)
local SHEET_TALENTBRANCH = "Interface\\TalentFrame\\TalentBranch"
local SHEET_TALENTBRANCH_V = "Interface\\TalentFrame\\TalentBranchVertical"

CQAdvAtlas = {

	-- ─────────────────────────────────────────────────────────────────────
	-- Node quality borders  (ItemBorders, 39x39)  AtlasInfo.lua:3205-3213
	-- Quality index -> atlas: 0 grey, 1 white, 2 green, 3 blue, 4 purple,
	--                         5 orange, 6/7 artifact, 8/9 heirloom.
	-- ─────────────────────────────────────────────────────────────────────
	["quickslot-border-grey"]     = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.568359375, B = 0.6064453125 },
	["quickslot-border-white"]    = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.529296875, B = 0.5673828125 },
	["quickslot-border-green"]    = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.607421875, B = 0.6455078125 },
	["quickslot-border-blue"]     = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.646484375, B = 0.6845703125 },
	["quickslot-border-purple"]   = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.685546875, B = 0.7236328125 },
	["quickslot-border-orange"]   = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.724609375, B = 0.7626953125 },
	["quickslot-border-artifact"] = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.763671875, B = 0.8017578125 },
	["quickslot-border-heirloom"] = { tex = SHEET_ITEMBORDERS, sheet = SHEET_ITEMBORDERS, w = 39, h = 39, L = 0, R = 0.076171875, T = 0.802734375, B = 0.8408203125 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Connection lines / arrows / corners  (STOCK TalentBranch sheets)
	-- AtlasInfo.lua:4602-4622  --  no copy bundled.
	-- ─────────────────────────────────────────────────────────────────────
	["_ui-talentbranch-horizontal"]          = { tex = SHEET_TALENTBRANCH,   sheet = SHEET_TALENTBRANCH,   w = 32, h = 12, L = 0, R = 1, T = 0,        B = 0.09375 },
	["_ui-talentbranch-horizontal-disabled"] = { tex = SHEET_TALENTBRANCH,   sheet = SHEET_TALENTBRANCH,   w = 32, h = 12, L = 0, R = 1, T = 0.09375,  B = 0.1875 },
	["!ui-talentbranch-vertical"]            = { tex = SHEET_TALENTBRANCH_V, sheet = SHEET_TALENTBRANCH_V, w = 12, h = 32, L = 0,     R = 0.375, T = 0, B = 1 },
	["!ui-talentbranch-vertical-disabled"]   = { tex = SHEET_TALENTBRANCH_V, sheet = SHEET_TALENTBRANCH_V, w = 12, h = 32, L = 0.375, R = 0.75,  T = 0, B = 1 },

	["ui-talentbranch-arrow-left"]           = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 16, L = 0.53125, R = 0.84375, T = 0.34375,  B = 0.46875 },
	["ui-talentbranch-arrow-left-disabled"]  = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 16, L = 0.53125, R = 0.84375, T = 0.75,     B = 0.875 },
	["ui-talentbranch-arrow-right"]          = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 16, L = 0.53125, R = 0.84375, T = 0.46875,  B = 0.59375 },
	["ui-talentbranch-arrow-right-disabled"] = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 16, L = 0.53125, R = 0.84375, T = 0.875,    B = 1 },
	["ui-talentbranch-arrow-up"]             = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 16, h = 10, L = 0.03125, R = 0.53125, T = 0.421875, B = 0.5 },
	["ui-talentbranch-arrow-up-disabled"]    = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 16, h = 10, L = 0.03125, R = 0.53125, T = 0.828125, B = 0.90625 },
	["ui-talentbranch-arrow-down"]           = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 16, h = 10, L = 0.03125, R = 0.53125, T = 0.34375,  B = 0.421875 },
	["ui-talentbranch-arrow-down-disabled"]  = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 16, h = 10, L = 0.03125, R = 0.53125, T = 0.75,     B = 0.828125 },

	["ui-talentbranch-tl"]          = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0,      R = 0.3125, T = 0.1875,    B = 0.265625 },
	["ui-talentbranch-tl-disabled"] = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0,      R = 0.3125, T = 0.59375,   B = 0.671875 },
	["ui-talentbranch-tr"]          = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0.3125, R = 0.625,  T = 0.1875,    B = 0.265625 },
	["ui-talentbranch-tr-disabled"] = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0.3125, R = 0.625,  T = 0.59375,   B = 0.671875 },
	["ui-talentbranch-bl"]          = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0,      R = 0.3125, T = 0.265625,  B = 0.34375 },
	["ui-talentbranch-bl-disabled"] = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0,      R = 0.3125, T = 0.671875,  B = 0.75 },
	["ui-talentbranch-br"]          = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0.3125, R = 0.625,  T = 0.265625,  B = 0.34375 },
	["ui-talentbranch-br-disabled"] = { tex = SHEET_TALENTBRANCH, sheet = SHEET_TALENTBRANCH, w = 10, h = 10, L = 0.3125, R = 0.625,  T = 0.671875,  B = 0.75 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Category tabs  (ca_categorytab 3-slice)  AtlasInfo.lua:4527-4529
	-- ─────────────────────────────────────────────────────────────────────
	["ca-tab-left"]    = { tex = SHEET_CA_TAB, sheet = SHEET_CA_TAB, w = 77, h = 64, L = 0,           R = 0.150390625, T = 0, B = 1 },
	["_ca-tab-center"] = { tex = SHEET_CA_TAB, sheet = SHEET_CA_TAB, w = 28, h = 64, L = 0.150390625, R = 0.69921875,  T = 0, B = 1 },
	["ca-tab-right"]   = { tex = SHEET_CA_TAB, sheet = SHEET_CA_TAB, w = 77, h = 64, L = 0.69921875,  R = 1,           T = 0, B = 1 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Count badges  (CharacterAdvancementAtlas, 25x25)  AtlasInfo.lua:3852-3853
	-- ─────────────────────────────────────────────────────────────────────
	["ca-spellcount-bg"]  = { tex = SHEET_CA_ATLAS, sheet = SHEET_CA_ATLAS, w = 25, h = 25, L = 0.046875, R = 0.2421875, T = 0.2890625, B = 0.484375 },
	["ca-talentcount-bg"] = { tex = SHEET_CA_ATLAS, sheet = SHEET_CA_ATLAS, w = 25, h = 25, L = 0.046875, R = 0.2421875, T = 0.015625,  B = 0.2109375 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Class / header backgrounds  (CharacterAdvancementBackgrounds, 793x556)
	-- AtlasInfo.lua:3855-3868
	-- ─────────────────────────────────────────────────────────────────────
	["ca-background"]            = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.001953125, R = 0.38916015625, T = 0.68994140625, B = 0.82568359375 },
	["ca-background-browser"]    = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.39306640625, R = 0.7802734375,  T = 0.68994140625, B = 0.82568359375 },
	["ca-background-header"]     = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.001953125, R = 0.38916015625, T = 0.82568359375, B = 0.96142578125 },
	["ca-background-header-cut"] = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.39306640625, R = 0.7802734375,  T = 0.82568359375, B = 0.96142578125 },
	["ca-background-warrior"]     = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.001953125, R = 0.38916015625, T = 0.0009765625,  B = 0.13671875 },
	["ca-background-deathknight"] = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.001953125, R = 0.38916015625, T = 0.138671875,  B = 0.2744140625 },
	["ca-background-druid"]       = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.001953125, R = 0.38916015625, T = 0.2763671875, B = 0.412109375 },
	["ca-background-mage"]        = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.001953125, R = 0.38916015625, T = 0.41455078125, B = 0.55029296875 },
	["ca-background-hunter"]      = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.001953125, R = 0.38916015625, T = 0.55224609375, B = 0.68798828125 },
	["ca-background-shaman"]      = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.39306640625, R = 0.7802734375,  T = 0.0009765625,  B = 0.13671875 },
	["ca-background-warlock"]     = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.39306640625, R = 0.7802734375,  T = 0.138671875,  B = 0.2744140625 },
	["ca-background-rogue"]       = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.39306640625, R = 0.7802734375,  T = 0.2763671875, B = 0.412109375 },
	["ca-background-paladin"]     = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.39306640625, R = 0.7802734375,  T = 0.41455078125, B = 0.55029296875 },
	["ca-background-priest"]      = { tex = SHEET_CA_BG, sheet = SHEET_CA_BG, w = 793, h = 556, L = 0.39306640625, R = 0.7802734375,  T = 0.55224609375, B = 0.68798828125 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Learned-node glow  (NewPlayerExperienceParts, 64x64)  AtlasInfo.lua:3870
	-- ─────────────────────────────────────────────────────────────────────
	["ca_known_glow"] = { tex = SHEET_NPE, sheet = SHEET_NPE, w = 64, h = 64, L = 0.9248, R = 1, T = 0.6796, B = 0.830 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Navigation bookmarks / rings / tab flag  (ca-naviatlas)  AtlasInfo.lua:4531-4540
	-- ─────────────────────────────────────────────────────────────────────
	["ca-navigation-bookmark"]               = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 262, h = 104, L = 0,             R = 0.255859375, T = 0,            B = 0.1015625 },
	["ca-navigation-smallRing"]              = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 112, h = 112, L = 0,             R = 112/1024,    T = 446/1024,    B = (446+112)/1024 },
	["ca-navigation-bigRing"]                = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 223, h = 223, L = 0,             R = 0.2177734375, T = 0.1015625,  B = 0.3193359375 },
	["ca-navigation-corner-ring"]            = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 119, h = 119, L = 0,             R = 0.1162109375, T = 0.3193359375, B = 0.435546875 },
	["ca-navigation-corner-ring-r"]          = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 119, h = 119, L = 0.1162109375, R = 0,             T = 0.3193359375, B = 0.435546875 },
	["ca-navigation-bookmark-highlight"]     = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 286, h = 134, L = 0.720703125,  R = 1.0,          T = 0,            B = 0.130859375 },
	["ca-navigation-illustration-gems-blue"]   = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 320, h = 189, L = 0.6875, R = 1.0, T = 0.8154296875, B = 1.0 },
	["ca-navigation-illustration-gems-purple"] = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 320, h = 189, L = 0.6875, R = 1.0, T = 0.6298828125, B = 0.8154296875 },
	["ca-navigation-talents-flag"]           = { tex = SHEET_CA_NAVI, sheet = SHEET_CA_NAVI, w = 399, h = 1024, L = 0.255859375, R = 0.6455078125, T = 0, B = 1.0 },

	-- talent-tab full background  (ca_talents_bg)  AtlasInfo.lua:4539
	["ca-background-talents"] = { tex = SHEET_CA_TALENTSBG, sheet = SHEET_CA_TALENTSBG, w = 1920, h = 1080, L = 0, R = 1.0, T = 0, B = 1.0 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Class-point border ring  (pta_atlas)  AtlasInfo.lua:4547
	-- ─────────────────────────────────────────────────────────────────────
	["pta-icon-border"] = { tex = SHEET_PTA, sheet = SHEET_PTA, w = 95, h = 90, L = 0.65087890625, R = 0.697265625, T = 0, B = 0.04638671875 },

	-- ─────────────────────────────────────────────────────────────────────
	-- Live-caller entries used by Node.lua (generic node ring + padlock).
	-- Kept so existing CQAdv_SetAtlas() callers do not blank. These resolve to
	-- bundled flattened sheets already laid in assets\.
	-- ─────────────────────────────────────────────────────────────────────
	["category-icon-ring"]    = { tex = ASSETS .. "Store_Shop",            sheet = ASSETS .. "Store_Shop",            w = 74, h = 74, L = 0.291016, R = 0.435547, T = 0.480469, B = 0.769531 },
	["communities-icon-lock"] = { tex = ASSETS .. "GuildFrame_Communities", sheet = ASSETS .. "GuildFrame_Communities", w = 24, h = 30, L = 0.254883, R = 0.27832,  T = 0.880859, B = 0.939453 },
}

-- CQAdv_SetAtlas(tex, name): apply a resolved atlas to a texture object.
-- No-ops gracefully on unknown name. Returns the entry (or nil).
function CQAdv_SetAtlas(tex, name)
	local e = CQAdvAtlas and CQAdvAtlas[name]
	if not e then return nil end
	if tex then
		tex:SetTexture(e.tex)
		tex:SetTexCoord(e.L, e.R, e.T, e.B)
	end
	return e
end

-- Namespaced accessor/helper (additive; mirrors the global API above).
Atlas = Atlas or {}
Atlas.Map = CQAdvAtlas

-- Atlas.Get(name) -> entry table { sheet, tex, w, h, L, R, T, B } or nil.
function Atlas.Get(name)
	return CQAdvAtlas and CQAdvAtlas[name] or nil
end

-- Atlas.Apply(texture, name) -> SetTexture(sheet); SetTexCoord(L,R,T,B). Returns entry.
function Atlas.Apply(texture, name)
	return CQAdv_SetAtlas(texture, name)
end
