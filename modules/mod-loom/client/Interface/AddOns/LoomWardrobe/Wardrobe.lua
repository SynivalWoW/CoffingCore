--[[ LoomWardrobe/Wardrobe.lua — wardrobe UI v3 (Ascension AppearanceUI reshell)

     The CoffingQuest-native transmog wardrobe for client 3.3.5.12340, built
     entirely from stock WotLK widgets (no retail mixins, no C_Timer, no Enum,
     no SetAtlas, no CreateLine). UI patterns and the bundled dataset follow
     AppearanceBuddy / DressMe heritage — see CREDITS.txt.

     v3 RESHAPES the surface to match Project Ascension's Appearance/Wardrobe UI
     (mod-loom/client/.../_DisabledAddons/Ascension_AppearanceUI): a left
     paper-doll model column with inventory-positioned category slot buttons and
     Apply/Revert beneath it; a right collection column with appearance-TYPE tabs,
     a horizontal CATEGORY icon rail, a search+filter+sort row, the appearance
     grid, and a page counter + arrows. The backend/data/net layer is REUSED
     verbatim (LoomNet C_Appearance opcodes, GetCategoryAppearanceIDs, the
     cross-slot search + resultOrigin, staging/Apply, EntryForDisplay for weapons,
     RedressModel MH→OH→Ranged) — only the UI shell changed.

     It is purely a view: all data + actions go through the C_Appearance /
     C_AppearanceCollection layer in !LoomShim/collections.lua, which OWNS the
     SS 2000/2001/2002 handlers (single-handler-per-opcode). This addon never
     registers LoomNet handlers; it stages pending appearances in the shim,
     commits them via C_Appearance.ApplyPendingAppearances() (one CS 2002 per
     dirty slot), and repaints when the shim pokes LoomWardrobe_OnData().

     Surface (WARDROBE_FINISH_DESIGN.md §3e):
       * left rail: 18 canonical categories with applied-dot / hidden-eye /
         pending-glow indicators (backed by the SS 2002 "*" state push)
       * top bar: search (ItemsDB names or displayId), collected-only filter,
         "<Slot> — X / Y collected · Account: A / B" counter
       * sort row (R2-17): "Sort by" dropdown — Default (catalog) / Name A-Z /
         Name Z-A / Collected first / Uncollected first / DisplayID; applies to
         the icon grid AND the Models preview list
       * 6x6 icon grid: quality borders, desaturated uncollected, gold ring =
         applied, white ring = staged; hover = transient TryOn; left-click =
         stage; right-click = clear stage; wheel/buttons paging with per-slot
         page memory; QueryItem icon warm + adjacent-page prefetch
       * right: ported DressingRoom (momentum rotate / zoom clamps / pan),
         Undress + Reset, Shadowform light fix; staged re-dress always ends
         Main Hand → Off Hand → Ranged, browsed weapon slot re-tried LAST
       * footer: Apply (dirty slots only), Revert, Hide Slot, Remove Transmog
         (both stage; Apply commits)
       * Phase-2 "Models" toggle: mini-model PreviewList for armor categories
       * /wardrobe, /xmog, Loom Hub embed via LoomEmbed/LoomRestore (kept)
]]

local addonName, ns = ...

-- ── Ascension AppearanceUI reshell (3.3.5-native) ────────────────────────────
-- The layout below mirrors Project Ascension's Appearance/Wardrobe UI:
--   * LEFT  — a large player paper-doll (AppearancePlayerModelMixin) with the
--             category SLOT BUTTONS positioned in inventory layout around the
--             model, plus the Apply / Revert (Cancel) commit buttons beneath it.
--   * TOP   — appearance-TYPE tabs (Items / Item Sets / Outfits / Illusions),
--             mirroring AppearanceCollectionMixin:CreateAppearanceTypeTabs.
--   * RAIL  — a horizontal CATEGORY icon rail of portrait-ring slot tabs
--             (AppearanceCategoryTabMixin), under the type tabs.
--   * GRID  — the appearance icon grid (AppearanceModelTemplate stand-ins) with
--             the search + collected filter + sort row above it and the
--             page counter + page arrows below it.
-- Everything visual is built from stock WotLK widgets (no SetAtlas, no CreateLine
-- — texture-quad edges only, no retail mixins). The DATA / NET layer is reused
-- verbatim: SLOTS, CAT_TO_INVSLOT, UNION_EXTRA, BrowseIds, FilteredIds/SortedIds,
-- RedressModel (MH→OH→Ranged), EntryForDisplay, the C_Appearance LoomNet surface,
-- the Illusions/Outfits pseudo-category modes, and the Loom-Hub embed hooks.

local PAGE = 24           -- appearance grid page size (Ascension 6x3 = 18; we use
local COLS, ROWS = 6, 4   -- 6x4 = 24 to keep parity with the prior catalog density)
local ICON = 46

-- Ascension structural geometry. The frame is WIDE: a left model column hosting
-- the paper-doll + slot buttons + commit buttons, and a right collection column
-- hosting the type tabs, category rail, search row, grid, and pager.
local FRAME_W, FRAME_H = 940, 600
local MODEL_W          = 300          -- left model column width
local MODEL_X          = 18           -- left inset of the model column
local COLL_X           = MODEL_X + MODEL_W + 14  -- collection column left edge (332)

-- Sentinel appearanceID meaning "hide this slot" (matches the server's
-- XMOG_HIDDEN = 0xFFFFFFFF). 0 = restore the real item's look.
local HIDE_APPID = 4294967295

-- Ordered rail: { categoryID (== source-item InventoryType), label }.
-- Canonical 18 categories (§3b); robes (20) fold into Chest server-side.
local SLOTS = {
    { 1,  "Head" },      { 3,  "Shoulder" },  { 16, "Back" },
    { 5,  "Chest" },     { 4,  "Shirt" },     { 19, "Tabard" },
    { 9,  "Wrist" },     { 10, "Hands" },     { 6,  "Waist" },
    { 7,  "Legs" },      { 8,  "Feet" },      { 13, "One-Hand" },
    { 21, "Main Hand" }, { 22, "Off Hand" },  { 17, "Two-Hand" },
    { 14, "Shield" },    { 23, "Held Off-hand" }, { 15, "Ranged" },
    -- Collections-wave pseudo-categories (>= 100): NOT real InventoryTypes, so
    -- they are absent from CAT_TO_INVSLOT / WEAPON_CATS / UNION_EXTRA /
    -- ARMOR_SLOTNAME / REDRESS_CAT_ORDER (all null-checked) and from the
    -- transmog catalog. Render() short-circuits to a dedicated mode for each.
    { 100, "Illusions" },        -- AD-14: weapon-enchant glow grid (CS/SS 2003)
    { 101, "Sets / Outfits" },   -- AD-15: saved appearance sets (client-only SV)
}

-- Pseudo-category guards: a category id is a "real" transmog slot only when < 100.
local CAT_ILLUSIONS = 100
local CAT_OUTFITS   = 101
local function IsRealCat(catID) return catID ~= nil and catID < 100 end
local function CatName(catID)
    for _, s in ipairs(SLOTS) do if s[1] == catID then return s[2] end end
    return "?"
end

-- category -> player inventory slot id (GetInventoryItemID, 1-based)
local CAT_TO_INVSLOT = {
    [1] = 1, [3] = 3, [4] = 4, [5] = 5, [6] = 6, [7] = 7, [8] = 8,
    [9] = 9, [10] = 10, [16] = 15, [19] = 19,
    [13] = 16, [21] = 16, [17] = 16,
    [14] = 17, [22] = 17, [23] = 17,
    [15] = 18,
}
local ALL_INVSLOTS = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 15, 16, 17, 18, 19 }

local WEAPON_CATS = { [13] = true, [17] = true, [21] = true, [14] = true, [22] = true, [23] = true, [15] = true }

-- Tabs that browse a UNION of categories (value is a LIST of partner category ids):
--   Main Hand (21) lists One-Hand (13) + Two-Hand (17) — a main-hand weapon transmogs
--     to any 1H or 2H appearance, so all three belong on the Main Hand tab.
--   Off Hand (22) lists One-Hand (13) — same formatting (a 1H appearance is valid on OH).
-- The server's slot matrix (InvTypeAllowedForSlot) ALREADY allows INVTYPE_WEAPON(13) +
-- INVTYPE_2HWEAPON(17) on EQUIPMENT_SLOT_MAINHAND and INVTYPE_WEAPON(13) on OFFHAND, and
-- CS 2002 is keyed by the TAB's category, so staging from tab 21 sends "21,<appId>" and
-- lands on the main-hand slot. The catalogs are disjoint (the server dedupes every
-- displayId into exactly one category), so a plain concat is a true union.
local UNION_EXTRA = { [21] = { 13, 17 }, [22] = { 13 } }

-- For a union tab, which partner category did this appearance come from? Returns a
-- label ("One-Hand"/"Two-Hand") for the tooltip, or nil if it's native to the tab.
-- Advisory O(1) probe of the shim's cached info map (nil while a partner cat loads).
local CAT_ORIGIN_LABEL = { [13] = "One-Hand", [17] = "Two-Hand" }
local function UnionOriginLabel(appID, catID)
    local parts = UNION_EXTRA[catID]
    if not appID or not parts or not C_AppearanceCollection.IsAppearanceInCategory then return nil end
    for _, c in ipairs(parts) do
        if C_AppearanceCollection.IsAppearanceInCategory(c, appID) then return CAT_ORIGIN_LABEL[c] end
    end
    return nil
end

-- Staged re-dress order: armor first, then weapons ENDING Main Hand family →
-- Off Hand family → Ranged (AB SET_PREVIEW_RETRY_SLOT_ORDER semantics — the
-- DressUpModel favors whichever weapon was tried on last).
local REDRESS_CAT_ORDER = { 1, 3, 16, 5, 4, 19, 9, 10, 6, 7, 8, 13, 17, 21, 14, 23, 22, 15 }

-- Armor categories that have PreviewSetup camera data (Models toggle scope).
local ARMOR_SLOTNAME = {
    [1] = "Head", [3] = "Shoulder", [16] = "Back", [5] = "Chest", [4] = "Shirt",
    [19] = "Tabard", [9] = "Wrist", [10] = "Hands", [6] = "Waist", [7] = "Legs", [8] = "Feet",
}

-- AB Shadowform model fix (C6): SetLight + 0.75 alpha while the buff is up.
local SHADOWFORM_LIGHT = { 1, 0, 0, 1, 0, 1, 0.16, 0, 0.23, 0 }

-- ══ Option B: Ascension transmog chrome atlas (gated, fallback-preserving) ════
-- The 8 Wardrobe-atlas BLP chrome sheets (Transmogrify, Textures, Collections,
-- store-main, LegionfallHorizontal, PaperDollSideTabs, IconAlert, ObjectIconsAtlas)
-- are now packed into the client patch-t.mpq, and !LoomShim/AtlasInfo.lua + atlas.lua
-- (Texture:SetAtlas) are loaded ahead of this addon. So we can dress the v3 frame's
-- chrome widgets in the genuine Ascension AppearanceUI art instead of the stock
-- WotLK stand-in textures.
--
-- CRITICAL 3.3.5 GREEN-FLASH GUARD: a missing-SHEET texture on 3.3.5 renders BRIGHT
-- GREEN. Texture:SetAtlas (atlas.lua) safely SetTexture(nil)s on an UNKNOWN atlas
-- name (transparent, never green) — but a KNOWN atlas points the texture at its BLP
-- sheet, and if THAT sheet were absent from the MPQ the quad would green-flash. So
-- every SetAtlas below is gated on HasTransmogSheets; when false we leave the
-- existing stock-art path 100% untouched. The sheets ARE deployed, so it is true.
--
-- We ONLY ever reference atlases that live on one of the 8 deployed sheets:
--   * category nav tabs  → transmog-nav-slot-<slot> + transmog-nav-slot-selected
--                          (Interface\Transmogrify\Transmogrify — deployed)
--     NB: we deliberately do NOT use GarrMission_PortraitRing_Enemy here — that
--     ring lives on Interface\Garrison\GarrisonMissionUI2, which is NOT one of the
--     8 deployed sheets and WOULD green-flash. The transmog-nav-slot family is the
--     deployed-sheet equivalent of Ascension's per-slot category ring tabs.
--   * item-tile state    → transmog-wardrobe-border-collected/-uncollected/-selected/
--                          -current-transmogged/-highlighted (Transmogrify — deployed)
--   * pending glow       → transmog-pending-glow (Interface\Transmogrify\Textures — deployed)
--   * progress-bar fill  → _Legionfall_BarFill_Active (LegionfallHorizontal — deployed)
-- A single constant is the gate (the sheets are present, so true). We ALSO expose
-- it on a LoomShim global namespace so other panels can consult the same flag.
LoomShim = rawget(_G, "LoomShim") or {}
_G.LoomShim = LoomShim
if LoomShim.HasTransmogSheets == nil then LoomShim.HasTransmogSheets = true end
local HAS_SHEETS = LoomShim.HasTransmogSheets and true or false

-- Per-category nav-slot atlas (deployed Transmogrify sheet). Real cats (< 100)
-- only; the weapon family maps onto the nearest nav glyph. Missing entries fall
-- back to the stock CAT_RAIL_ICON path (no green-flash).
local CAT_NAV_ATLAS = {
    [1]  = "transmog-nav-slot-head",
    [3]  = "transmog-nav-slot-shoulder",
    [16] = "transmog-nav-slot-back",
    [5]  = "transmog-nav-slot-chest",
    [4]  = "transmog-nav-slot-shirt",
    [19] = "transmog-nav-slot-tabard",
    [9]  = "transmog-nav-slot-wrist",
    [10] = "transmog-nav-slot-hands",
    [6]  = "transmog-nav-slot-waist",
    [7]  = "transmog-nav-slot-legs",
    [8]  = "transmog-nav-slot-feet",
    [13] = "transmog-nav-slot-mainhand",      -- One-Hand
    [21] = "transmog-nav-slot-mainhand",      -- Main Hand
    [22] = "transmog-nav-slot-secondaryhand", -- Off Hand
    [17] = "transmog-nav-slot-mainhand",      -- Two-Hand
    [14] = "transmog-nav-slot-secondaryhand", -- Shield
    [23] = "transmog-nav-slot-secondaryhand", -- Held Off-hand
    [15] = "transmog-nav-slot-ranged",        -- Ranged
}

-- Safe atlas applier: only ever called inside a HAS_SHEETS gate. Returns true iff
-- the atlas was applied (so callers can branch the stock path off). SetAtlas itself
-- already SetTexture(nil)s an unknown atlas, so an unmapped slot just clears — but
-- we still want to KEEP the stock art in that case, so probe AtlasInfo first.
local function AtlasKnown(name)
    local db = rawget(_G, "AtlasInfo")
    return name ~= nil and type(db) == "table" and db[name] ~= nil
end
local function ApplyAtlas(tex, name, useAtlasSize)
    if not (HAS_SHEETS and tex and tex.SetAtlas and AtlasKnown(name)) then return false end
    tex:SetAtlas(name, useAtlasSize and true or false)
    return true
end

local activeCat = SLOTS[1][1]
local page = 1
local currentMaxPages = 1
local illusionPage = 1
local illusionMaxPages = 1
local pageByCat = {}            -- per-slot page memory
local searchText = ""
local warmedIcons = {}          -- [entry] = true once QueryItem was asked (anti-pileup)

-- ┌──────────────────────────────────────────────────────────────────────────────┐
-- │ Safe TryOn wrapper — validates ID before calling to prevent hard #132 crash │
-- └──────────────────────────────────────────────────────────────────────────────┘
local function SafeTryOn(dressing, id)
    -- TryOn hard-crashes (#132) on invalid IDs: nil, 0, negative, or non-integer.
    -- Valid CreatureDisplayInfo IDs are positive integers.
    if type(id) == "number" and id > 0 and id == math.floor(id) then
        pcall(function() dressing:TryOn(id) end)
    end
end

local function Settings()
    LoomWardrobeSettings = LoomWardrobeSettings or {}
    return LoomWardrobeSettings
end

-- AD-15 saved outfit sets (account-wide-per-realm SavedVariable). Ordered array
-- of { name = "<string>", slots = { [categoryID] = appId } } where categoryID is
-- a REAL transmog category (< 100) and appId is a displayId / 0 / HIDE_APPID. A
-- set stores ONLY the slots it captured, so applying it replaces only those.
-- AD-15: outfits are now SERVER-persisted (account-wide, roaming) via CS/SS 2004 in
-- the shim. The local cache mirrors the server list; each entry carries the server
-- `id` + a decoded per-slot `slots` table. The legacy client-only LoomWardrobeOutfits
-- SavedVariable is migrated to the server once, then cleared.
local g_outfitCache = {}
local function Outfits() return g_outfitCache end

-- payload codec: "<cat>:<appId>;..." (cat = real category / InventoryType, appId =
-- displayId or HIDE_APPID). Opaque to the server; only the client reads it.
local function EncodeOutfitSlots(slots)
    local parts = {}
    for cat, appId in pairs(slots or {}) do
        parts[#parts + 1] = tostring(cat) .. ":" .. tostring(appId)
    end
    return table.concat(parts, ";")
end
local function DecodeOutfitPayload(payload)
    local slots = {}
    for cat, appId in string.gmatch(payload or "", "(%d+):(%d+)") do
        slots[tonumber(cat)] = tonumber(appId)
    end
    return slots
end
local function RebuildOutfitCache()
    g_outfitCache = {}
    local server = (C_Appearance.GetOutfits and C_Appearance.GetOutfits()) or {}
    for _, o in ipairs(server) do
        g_outfitCache[#g_outfitCache + 1] = { id = o.id, name = o.name, slots = DecodeOutfitPayload(o.payload) }
    end
end
local function MigrateLegacyOutfits()
    local sv = LoomWardrobeOutfits
    if type(sv) ~= "table" or #sv == 0 then return end
    if #((C_Appearance.GetOutfits and C_Appearance.GetOutfits()) or {}) > 0 then return end -- server already has some
    for _, set in ipairs(sv) do
        if set.name and set.slots then
            local payload = EncodeOutfitSlots(set.slots)
            if payload ~= "" and C_Appearance.SaveOutfit then C_Appearance.SaveOutfit(0, set.name, payload) end
        end
    end
    -- Only clear the SV once it's fully covered by the server cap (50); otherwise keep it
    -- as a backup so outfits past the cap aren't silently lost, and tell the player.
    if #sv <= 50 then
        LoomWardrobeOutfits = {}   -- migrated within cap — clear so we never re-push
    elseif DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffffcc00[Wardrobe]|r You had " .. #sv ..
            " saved outfits; up to 50 roam server-side. Local copy kept as a backup.")
    end
end
do
    local migrated = false
    if C_Appearance.OnOutfitsUpdate then
        C_Appearance.OnOutfitsUpdate(function()
            RebuildOutfitCache()
            if not migrated then migrated = true; MigrateLegacyOutfits() end
            if Render then Render() end
        end)
    end
end

-- AD-16: re-render when the owned illusion set changes (a purchase completed).
if C_Appearance.OnIllusionsCollectedUpdate then
    C_Appearance.OnIllusionsCollectedUpdate(function() if Render then Render() end end)
end

-- forward declarations
local Render, SelectCategory, RedressModel, UpdateRail
local UpdateGearColumn   -- left gear-slot column repaint (assigned at build site)
local RenderIllusionsMode, RenderOutfitsMode
local WheelPage         -- grid mouse-wheel dispatcher (transmog vs. pseudo-category paging)
local UpdateTypeTabs    -- appearance-TYPE tab strip (Items / Item Sets / Outfits / Illusions)
local SelectType        -- switch the active appearance type (real-cat browse vs pseudo-cat)

-- ── frame (Ascension AppearanceWardrobeFrame stand-in) ───────────────────────
-- Wide two-column shell: a left model column (centered paper-doll + commit
-- buttons) and a right collection column (type tabs + category rail + grid). The
-- category rail is the sole slot selector (the old left slot-button column is
-- gone — Ascension Appearances layout: model left, rail + grid right). The
-- Loom-Hub GenericEmbed stretches this frame to the host; the right collection
-- column is anchored TOPLEFT..BOTTOMRIGHT so it reflows with the host width while
-- the left model column keeps its fixed MODEL_W.
local f = CreateFrame("Frame", "LoomWardrobeFrame", UIParent)
f:SetSize(FRAME_W, FRAME_H)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetToplevel(true)
f:SetMovable(true)
f:EnableMouse(true)
f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:SetBackdrop({
    bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
})
f:Hide()
tinsert(UISpecialFrames, "LoomWardrobeFrame") -- Esc closes
ns.mainFrame = f   -- PreviewList syncs mini-model facing to f.dressingRoom

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -14)
title:SetText("|cffffc94aWardrobe|r")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- Left model column inset panel (Ascension PlayerModel NineSlice background).
-- A bordered inset that frames the paper-doll, the slot buttons, and the commit
-- buttons. Built from the stock dialog inset backdrop (no SetAtlas).
local modelPanel = CreateFrame("Frame", "LoomWardrobeModelPanel", f)
modelPanel:SetPoint("TOPLEFT", MODEL_X, -44)
modelPanel:SetPoint("BOTTOMLEFT", MODEL_X, 14)
modelPanel:SetWidth(MODEL_W)
modelPanel:SetBackdrop({
    bgFile   = "Interface\\FrameGeneral\\UI-Background-Rock",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 14,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
})
modelPanel:SetBackdropColor(0.10, 0.10, 0.12, 0.92)
f.modelPanel = modelPanel

-- Collection column inset panel (Ascension CollectionsBackgroundTemplate). Hosts
-- the type tabs, category rail, search row, grid, and pager. Anchored to the
-- frame's right edge so an embed reflow keeps it flush.
local collPanel = CreateFrame("Frame", "LoomWardrobeCollPanel", f)
collPanel:SetPoint("TOPLEFT", COLL_X, -44)
collPanel:SetPoint("BOTTOMRIGHT", -14, 14)
collPanel:SetBackdrop({
    bgFile   = "Interface\\FrameGeneral\\UI-Background-Marble",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 14,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
})
collPanel:SetBackdropColor(0.08, 0.08, 0.10, 0.90)
f.collPanel = collPanel

-- Per-slot collected counter, top-right of the collection panel (Ascension
-- Progress/PageText region echo).
local counter = collPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
counter:SetPoint("TOPRIGHT", -10, -10)
counter:SetJustifyH("RIGHT")

-- ── collected-progress bar (Ascension $parentProgress BetterStatusBarTemplate) ─
-- The genuine AppearanceUI.xml docks a BetterStatusBar under the search row that
-- fills with the per-slot collected fraction. We can't inherit that retail
-- template (its _Legionfall_BarFill atlas may be absent), so build the same widget
-- from a stock StatusBar + a tooltip-background backdrop + a centered overlay
-- label — 3.3.5-native, no SetAtlas, no CreateLine. Render() drives its min/max +
-- text from the same have/total it already computes for the counter; the
-- pseudo-categories (Illusions / Sets) hide it via HideTransmogChrome.
local progressBar = CreateFrame("StatusBar", "LoomWardrobeProgressBar", collPanel)
progressBar:SetSize(284, 14)
progressBar:SetPoint("TOPLEFT", 16, -56)
progressBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
progressBar:SetStatusBarColor(0.20, 0.80, 0.40, 1)   -- collected-green fill
-- Option B: dress the fill in Ascension's _Legionfall_BarFill_Active (the genuine
-- AppearanceUI $parentProgress fill, on the deployed LegionfallHorizontal sheet)
-- when the sheets are present; the SetStatusBarColor tint above stays so the fill
-- reads collected-green. On a sheet-less client the stock UI-StatusBar fill above is
-- kept untouched (no green-flash). SetAtlas points the fill region's texture at the
-- sheet sub-rect; the StatusBar re-uses it as its fill art.
do
    local fillTex = progressBar:GetStatusBarTexture()
    if HAS_SHEETS and fillTex and fillTex.SetAtlas and AtlasInfo and AtlasInfo["_Legionfall_BarFill_Active"] then
        fillTex:SetAtlas("_Legionfall_BarFill_Active", false)
    end
end
progressBar:SetMinMaxValues(0, 1)
progressBar:SetValue(0)
progressBar:SetBackdrop({
    bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 12, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
progressBar:SetBackdropColor(0, 0, 0, 0.8)
local progressLabel = progressBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
progressLabel:SetPoint("CENTER")
progressBar.label = progressLabel
-- Repaint the bar from the active slot's collected fraction. Called by Render()
-- (real-cat path) with the already-computed have/total; hidden by the pseudo modes.
local function UpdateProgressBar(have, total)
    have, total = have or 0, total or 0
    if total > 0 then
        progressBar:SetMinMaxValues(0, total)
        progressBar:SetValue(have)
    else
        progressBar:SetMinMaxValues(0, 1)
        progressBar:SetValue(0)
    end
    progressLabel:SetText(string.format("Collected %d / %d", have, total))
end

-- ── name helpers (ItemsDB-first; GetItemInfo only as a cache hit) ────────────
local function PlainName(entry)
    if not entry then return nil end
    local nm = ns.FindName and ns.FindName(entry)
    if nm and nm ~= "" then return nm end
    -- NO GetItemInfo fallback: it HARD-CRASHES (string-field deref) on a custom item the
    -- client item DB lacks. ItemsDB (ns.FindName) is the only safe name source here.
    return nil
end

local function NameForDisplay(disp)
    if not disp then return "?" end
    if disp == HIDE_APPID then return "Hidden" end
    local _, _, _, _, entry = C_Appearance.GetAppearanceDisplayInfo(disp)
    return PlainName(entry) or ("appearance #" .. disp)
end

local function EntryForDisplay(disp)
    local _, _, _, _, entry = C_Appearance.GetAppearanceDisplayInfo(disp)
    return entry
end

-- ── R2-17 sort modes (icon grid + Models preview share the sorted id list) ───
local SORT_MODES = {
    { key = "default",     label = "Default (catalog)" },
    { key = "name_asc",    label = "Name (A-Z)" },
    { key = "name_desc",   label = "Name (Z-A)" },
    { key = "collected",   label = "Collected first" },
    { key = "uncollected", label = "Uncollected first" },
    { key = "displayid",   label = "DisplayID" },
}
local function SortMode()
    local m = Settings().sortMode
    for _, d in ipairs(SORT_MODES) do if d.key == m then return m end end
    return "default"
end
local function SortModeLabel(key)
    for _, d in ipairs(SORT_MODES) do if d.key == key then return d.label end end
    return SORT_MODES[1].label
end

-- Lowercased sort-key names, displayId-keyed. Resolved names (ItemsDB first,
-- then the client item cache) are cached forever; unresolved ones are NOT, so
-- they can still fill in on a later pass once QueryItem lands.
local sortNameCache = {}
local function SortName(disp)
    local nm = sortNameCache[disp]
    if nm then return nm end
    local entry = EntryForDisplay(disp)
    local raw = entry and PlainName(entry)
    if raw and raw ~= "" then
        nm = string.lower(raw)
        sortNameCache[disp] = nm
        return nm
    end
    return ""
end

-- Sort a browse list by the active mode. Returns the input untouched in default
-- mode, otherwise a FRESH array — the shim's cached catalog arrays are never
-- mutated (same invariant as BrowseIds). table.sort is unstable, so every
-- comparator tiebreaks on the original catalog position.
local function SortedIds(ids)
    local mode = SortMode()
    if mode == "default" or #ids <= 1 then return ids end
    local out, pos = {}, {}
    for i = 1, #ids do out[i] = ids[i]; pos[ids[i]] = i end
    if mode == "displayid" then
        table.sort(out, function(a, b) return a < b end)
    elseif mode == "name_asc" or mode == "name_desc" then
        local names = {}
        for i = 1, #out do names[out[i]] = SortName(out[i]) end
        local asc = (mode == "name_asc")
        table.sort(out, function(a, b)
            local na, nb = names[a], names[b]
            if na == nb then return pos[a] < pos[b] end
            if na == "" then return false end   -- unnamed entries sink to the end
            if nb == "" then return true end
            if asc then return na < nb end
            return na > nb
        end)
    else -- "collected" / "uncollected" first
        local wantCollected = (mode == "collected")
        local flags = {}
        for i = 1, #out do
            flags[out[i]] = C_AppearanceCollection.IsAppearanceCollected(out[i]) and true or false
        end
        table.sort(out, function(a, b)
            local fa, fb = flags[a], flags[b]
            if fa == fb then return pos[a] < pos[b] end
            if wantCollected then return fa end
            return fb
        end)
    end
    return out
end

-- Filter+sort memo: Render repaints every 0.5s (icon warm), so the empty-search
-- pipeline is memoized on a cheap signature and recomputed only when the
-- category / filters / sort mode / catalog size change; LoomWardrobe_OnData
-- additionally invalidates it whenever catalog/collected data lands. Live text
-- searches bypass the memo entirely (results must keep picking up names as the
-- item cache warms — pre-R2-17 behavior).
local filterMemo = { sig = nil, list = nil }

-- ══ Appearance-TYPE tabs (Ascension CreateAppearanceTypeTabs) ════════════════
-- The strip of tabs along the TOP of the collection panel. Ascension lists
-- Items / Item Sets / Outfits / Illusions / … as appearance "types"; here each
-- type maps to a set of category ids the rail will show:
--   * Items     — every REAL transmog slot category (< 100); the rail shows them.
--   * Illusions — the AD-14 weapon-enchant pseudo-category (CAT_ILLUSIONS).
--   * Sets      — the AD-15 saved-outfit pseudo-category (CAT_OUTFITS).
-- The active type drives which category ids appear on the rail and which Render
-- path runs (transmog grid vs the Illusions/Outfits modes).
local TYPES = {
    { key = "items",     label = "Items" },
    { key = "illusions", label = "Illusions" },
    { key = "sets",      label = "Sets / Outfits" },
}
local activeType = "items"

-- The category ids shown on the rail for the active type.
local function CatsForType(typeKey)
    if typeKey == "illusions" then return { CAT_ILLUSIONS } end
    if typeKey == "sets"      then return { CAT_OUTFITS } end
    local out = {}
    for _, s in ipairs(SLOTS) do if IsRealCat(s[1]) then out[#out + 1] = s[1] end end
    return out
end

-- Which type does a category belong to? (drives tab highlight + SelectType from
-- a deep-link OpenCategory).
local function TypeForCat(catID)
    if catID == CAT_ILLUSIONS then return "illusions" end
    if catID == CAT_OUTFITS   then return "sets" end
    return "items"
end

-- The type-tab strip lives just inside the top of the collection panel. Built
-- from the stock WotLK TabButtonTemplate (the standard panel tab used by Friends/
-- WorldStateScore frames) — close enough to Ascension's AppearanceTypeTab look
-- without any retail atlas. OnClick is wired after SelectType is defined.
-- Prefer the stock panel-tab look; fall back to a styled button tab if a custom
-- FrameXML lacks the template / helpers (keeps the reshape from bricking the
-- panel on a non-stock client).
local USE_TAB_TEMPLATE = (PanelTemplates_TabResize ~= nil
    and PanelTemplates_SelectTab ~= nil and PanelTemplates_DeselectTab ~= nil)

local typeTabs = {}
for i, t in ipairs(TYPES) do
    local tab
    if USE_TAB_TEMPLATE then
        tab = CreateFrame("Button", "LoomWardrobeTypeTab" .. i, collPanel, "TabButtonTemplate")
        tab:SetText(t.label)
        PanelTemplates_TabResize(tab, 0)
        if i == 1 then
            tab:SetPoint("TOPLEFT", 10, -6)
        else
            tab:SetPoint("LEFT", typeTabs[i - 1], "RIGHT", -14, 0)
        end
    else
        tab = CreateFrame("Button", "LoomWardrobeTypeTab" .. i, collPanel, "UIPanelButtonTemplate")
        tab:SetSize(110, 22)
        tab:SetText(t.label)
        if i == 1 then
            tab:SetPoint("TOPLEFT", 10, -8)
        else
            tab:SetPoint("LEFT", typeTabs[i - 1], "RIGHT", 4, 0)
        end
    end
    tab.typeKey = t.key
    typeTabs[i] = tab
end

function UpdateTypeTabs()
    for _, tab in ipairs(typeTabs) do
        local active = (tab.typeKey == activeType)
        if USE_TAB_TEMPLATE then
            if active then PanelTemplates_SelectTab(tab) else PanelTemplates_DeselectTab(tab) end
        else
            if active then tab:LockHighlight() else tab:UnlockHighlight() end
        end
    end
end

-- ── top bar: search + filters (collection panel) ─────────────────────────────
local searchBox = CreateFrame("EditBox", "LoomWardrobeSearchBox", collPanel, "InputBoxTemplate")
searchBox:SetSize(150, 18)
searchBox:SetPoint("TOPLEFT", 16, -78)
searchBox:SetAutoFocus(false)
searchBox:SetMaxLetters(40)
-- Cross-slot search needs every real category's catalog cached. The first time a
-- search goes non-empty we kick a one-shot request for all of them (without
-- changing the active filter); they fill in async and LoomWardrobe_OnData repaints
-- as each lands. StartBackgroundPrefetch (armed on OnShow) is the slow steady
-- drip; this is the on-demand nudge so a search isn't gated on that drip.
local requestedAllForSearch = false
local function RequestAllCategories()
    if not C_AppearanceCollection.RequestCategory then return end
    for _, s in ipairs(SLOTS) do
        if IsRealCat(s[1]) then C_AppearanceCollection.RequestCategory(s[1]) end
    end
end

searchBox:SetScript("OnTextChanged", function(self)
    searchText = self:GetText() or ""
    page = 1
    local q = searchText:gsub("^%s+", ""):gsub("%s+$", "")
    if q ~= "" then
        if not requestedAllForSearch then
            requestedAllForSearch = true
            RequestAllCategories()   -- warm every slot's catalog for the union
        end
    else
        requestedAllForSearch = false
    end
    Render()
end)
searchBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
searchBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
local searchHint = searchBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
searchHint:SetPoint("LEFT", 2, 0)
searchHint:SetText("Search...")
searchBox:SetScript("OnEditFocusGained", function() searchHint:Hide() end)
searchBox:SetScript("OnEditFocusLost", function(self)
    if (self:GetText() or "") == "" then searchHint:Show() end
end)

local collectedCB = CreateFrame("CheckButton", "LoomWardrobeCollectedCB", collPanel, "UICheckButtonTemplate")
collectedCB:SetSize(22, 22)
collectedCB:SetPoint("LEFT", searchBox, "RIGHT", 8, 0)
_G[collectedCB:GetName() .. "Text"]:SetText("Collected only")
collectedCB:SetScript("OnClick", function(self)
    Settings().collectedOnly = (self:GetChecked() and true or false)
    page = 1
    Render()
end)

-- Phase-2 toggle: mini-model PreviewList (armor categories; weapons stay icons).
local modelsCB = CreateFrame("CheckButton", "LoomWardrobeModelsCB", collPanel, "UICheckButtonTemplate")
modelsCB:SetSize(22, 22)
modelsCB:SetPoint("LEFT", _G[collectedCB:GetName() .. "Text"], "RIGHT", 14, 0)
_G[modelsCB:GetName() .. "Text"]:SetText("Models")
modelsCB:SetScript("OnClick", function(self)
    Settings().previewModels = (self:GetChecked() and true or false)
    Render()
end)

-- "Sort by" dropdown — the second control row (Ascension Sorting filter button).
-- Persisted in Settings().sortMode; hidden by the pseudo-categories
-- (HideTransmogChrome) and re-shown by the transmog Render path.
local sortLabel = collPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
sortLabel:SetPoint("TOPLEFT", 16, -104)
sortLabel:SetText("Sort by:")

local sortDrop = CreateFrame("Frame", "LoomWardrobeSortDrop", collPanel, "UIDropDownMenuTemplate")
sortDrop:SetPoint("TOPLEFT", 50, -92)   -- box art starts ~16px right of the anchor

local function SyncSortDropdown()
    UIDropDownMenu_SetSelectedValue(sortDrop, SortMode())
    UIDropDownMenu_SetText(sortDrop, SortModeLabel(SortMode()))
end

local function SortDrop_OnClick(self)
    Settings().sortMode = self.value
    SyncSortDropdown()
    page = 1
    pageByCat[activeCat] = 1
    Render()
end

UIDropDownMenu_Initialize(sortDrop, function()
    local cur = SortMode()
    for _, d in ipairs(SORT_MODES) do
        local info = UIDropDownMenu_CreateInfo()
        info.text = d.label
        info.value = d.key
        info.func = SortDrop_OnClick
        info.checked = (d.key == cur)
        UIDropDownMenu_AddButton(info)
    end
end)
UIDropDownMenu_SetWidth(sortDrop, 130)
SyncSortDropdown()

-- 3.3.5 has no Region:SetShown — explicit show/hide helper.
local function SetShownCompat(r, shown)
    if shown then r:Show() else r:Hide() end
end

-- ── category icon rail (Ascension AppearanceCategoryTabMixin) ─────────────────
-- A HORIZONTAL strip of portrait-ring slot icon tabs (replacing the old vertical
-- text rail). Each tab carries the same .catID + .selected/.dot/.eye/.glow state
-- indicators the data layer expects. The tab icon is the slot's static inventory
-- placeholder texture (Ascension SetCategory(categoryID, icon) equivalent), so
-- it reads as the canonical Head/Shoulder/… slot without per-item churn.
local RAIL_X, RAIL_Y = 16, -128   -- inside the collection panel, under the sort row
local RAIL_SIZE      = 34
local RAIL_GAP       = 6
local RAIL_COLS      = 14

-- Static slot-placeholder icons (the same art the paper-doll uses for an empty
-- slot). Weapon/sub-categories reuse a sensible weapon glyph.
local CAT_RAIL_ICON = {
    [1]  = "Interface\\Icons\\INV_Helmet_03",
    [3]  = "Interface\\Icons\\INV_Shoulder_19",
    [16] = "Interface\\Icons\\INV_Misc_Cape_18",
    [5]  = "Interface\\Icons\\INV_Chest_Chain",
    [4]  = "Interface\\Icons\\INV_Shirt_White_01",
    [19] = "Interface\\Icons\\INV_Shirt_GuildTabard_01",
    [9]  = "Interface\\Icons\\INV_Bracer_07",
    [10] = "Interface\\Icons\\INV_Gauntlets_17",
    [6]  = "Interface\\Icons\\INV_Belt_15",
    [7]  = "Interface\\Icons\\INV_Pants_Wolf",
    [8]  = "Interface\\Icons\\INV_Boots_Plate_03",
    [13] = "Interface\\Icons\\INV_Sword_27",   -- One-Hand
    [21] = "Interface\\Icons\\INV_Sword_04",   -- Main Hand
    [22] = "Interface\\Icons\\Ability_Warrior_Challange", -- Off Hand
    [17] = "Interface\\Icons\\INV_Sword_2H_Northrend_C_03", -- Two-Hand
    [14] = "Interface\\Icons\\INV_Shield_06",  -- Shield
    [23] = "Interface\\Icons\\INV_Misc_Book_07", -- Held Off-hand
    [15] = "Interface\\Icons\\INV_Weapon_Bow_07", -- Ranged
}

-- One button per REAL slot category (the rail only shows real cats; pseudo-cats
-- live on the type-tab strip). Kept in catButtons keyed by index for layout and
-- catByID for state lookups.
local catButtons = {}
local catByID = {}
do
    local i = 0
    for _, info in ipairs(SLOTS) do
        if IsRealCat(info[1]) then
            i = i + 1
            local b = CreateFrame("Button", nil, collPanel)
            b:SetSize(RAIL_SIZE, RAIL_SIZE)
            local col = (i - 1) % RAIL_COLS
            local row = math.floor((i - 1) / RAIL_COLS)
            b:SetPoint("TOPLEFT", RAIL_X + col * (RAIL_SIZE + RAIL_GAP),
                                  RAIL_Y - row * (RAIL_SIZE + RAIL_GAP))

            -- icon (desaturated until selected, like Ascension's ring tabs).
            -- Option B: when the deployed sheets are present, dress the tab in the
            -- genuine Ascension transmog-nav-slot-<slot> glyph; otherwise keep the
            -- stock CAT_RAIL_ICON art (no green-flash on a sheet-less client).
            local icon = b:CreateTexture(nil, "ARTWORK")
            icon:SetPoint("TOPLEFT", 3, -3)
            icon:SetPoint("BOTTOMRIGHT", -3, 3)
            local navAtlas = CAT_NAV_ATLAS[info[1]]
            if not ApplyAtlas(icon, navAtlas, false) then
                icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                icon:SetTexture(CAT_RAIL_ICON[info[1]] or "Interface\\Icons\\INV_Misc_QuestionMark")
            end
            b.icon = icon
            b.navAtlas = navAtlas        -- nil when no deployed-sheet glyph for this cat

            -- portrait-style ring border. The genuine GarrMission ring lives on the
            -- (undeployed) Garrison sheet, so even with sheets present we keep the
            -- stock slot-background frame art as the ring stand-in to avoid a
            -- missing-sheet green-flash.
            local border = b:CreateTexture(nil, "OVERLAY")
            border:SetPoint("TOPLEFT", -2, 2)
            border:SetPoint("BOTTOMRIGHT", 2, -2)
            border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
            border:SetTexCoord(0.2, 0.8, 0.2, 0.8)
            b.borderTex = border

            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
            hl:SetBlendMode("ADD")
            b.hl = hl

            -- selected: Ascension's transmog-nav-slot-selected ring when the sheets
            -- are present, else the stock gold action-button glow (fallback).
            local sel = b:CreateTexture(nil, "OVERLAY")
            sel:SetPoint("TOPLEFT", -5, 5)
            sel:SetPoint("BOTTOMRIGHT", 5, -5)
            if not ApplyAtlas(sel, "transmog-nav-slot-selected", false) then
                sel:SetTexture("Interface\\Buttons\\CheckButtonGlow")
                sel:SetBlendMode("ADD")
            end
            sel:Hide()
            b.selected = sel

            -- purple dot = slot currently transmogged ("*" state push)
            local dot = b:CreateTexture(nil, "OVERLAY")
            dot:SetSize(8, 8)
            dot:SetPoint("TOPRIGHT", 1, 1)
            dot:SetTexture(0.62, 0.27, 0.93, 1)
            dot:Hide()
            b.dot = dot

            -- eye = slot hidden
            local eye = b:CreateTexture(nil, "OVERLAY")
            eye:SetSize(13, 13)
            eye:SetPoint("TOPRIGHT", 2, 2)
            eye:SetTexture("Interface\\Icons\\Spell_Shadow_EvilEye")
            eye:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            eye:Hide()
            b.eye = eye

            -- staged, uncommitted change = Ascension transmog-pending-glow (on the
            -- deployed Textures sheet); else the stock gold action-button border.
            local glow = b:CreateTexture(nil, "BORDER")
            glow:SetPoint("TOPLEFT", -4, 4)
            glow:SetPoint("BOTTOMRIGHT", 4, -4)
            if not ApplyAtlas(glow, "transmog-pending-glow", false) then
                glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
                glow:SetBlendMode("ADD")
                glow:SetVertexColor(1, 0.82, 0, 0.85)
            end
            glow:Hide()
            b.glow = glow

            b.catID = info[1]
            b.catName = info[2]
            b:SetScript("OnClick", function() SelectCategory(b.catID) end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                GameTooltip:SetText(self.catName, 1, 1, 1)
                local cur = C_Appearance.GetAppearanceForCategory(self.catID)
                if cur == HIDE_APPID then
                    GameTooltip:AddLine("Slot hidden", 0.7, 0.7, 0.7)
                elseif cur ~= nil then
                    GameTooltip:AddLine("Transmogged", 0.62, 0.27, 0.93)
                end
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            catButtons[i] = b
            catByID[info[1]] = b
        end
    end
end

function UpdateRail()
    for _, b in ipairs(catButtons) do
        local onRail = (activeType == "items")
        SetShownCompat(b, onRail)
        if not onRail then
            b.selected:Hide(); b.eye:Hide(); b.dot:Hide(); b.glow:Hide()
        else
            SetShownCompat(b.selected, b.catID == activeCat)
            b.icon:SetDesaturated(b.catID ~= activeCat)
            local cur = C_Appearance.GetAppearanceForCategory(b.catID)
            local hidden = (cur == HIDE_APPID)
            SetShownCompat(b.eye, hidden)
            SetShownCompat(b.dot, cur ~= nil and not hidden)
            SetShownCompat(b.glow, C_Appearance.IsSlotDirty(b.catID))
        end
    end
    -- repaint the LEFT gear column from the same state (built after this fn; the
    -- upvalue is assigned before any UpdateRail call fires, but guard regardless).
    if UpdateGearColumn then UpdateGearColumn() end
end

-- ── appearance grid (Ascension AppearanceModelTemplate stand-in) ─────────────
-- The 6x4 icon grid lives in the collection panel BELOW the category rail. It
-- echoes Ascension's grid of DressUpModel previews (we keep flat icon tiles — a
-- live 18-model grid is far too heavy for a 3.3.5 client). The cells are
-- reparented to collPanel so they ride the panel's reflow.
local GRID_X, GRID_Y = 16, -172
local cells = {}
for r = 0, ROWS - 1 do
    for c = 0, COLS - 1 do
        local idx = r * COLS + c + 1
        local cell = CreateFrame("Button", nil, collPanel)
        cell:SetSize(ICON, ICON)
        cell:SetPoint("TOPLEFT", GRID_X + c * (ICON + 18), GRID_Y - r * (ICON + 22))
        cell:RegisterForClicks("LeftButtonUp", "RightButtonUp")

        -- quality rim: a solid color quad 2px proud of the icon (BORDER layer)
        local rim = cell:CreateTexture(nil, "BORDER")
        rim:SetPoint("TOPLEFT", -2, 2)
        rim:SetPoint("BOTTOMRIGHT", 2, -2)
        rim:SetTexture(1, 1, 1, 1)
        rim:Hide()
        cell.rim = rim

        local icon = cell:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints()
        icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        cell.icon = icon

        -- ring: gold = currently applied, white = staged/pending
        local ring = cell:CreateTexture(nil, "OVERLAY")
        ring:SetPoint("TOPLEFT", -5, 5)
        ring:SetPoint("BOTTOMRIGHT", 5, -5)
        ring:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        ring:SetBlendMode("ADD")
        ring:Hide()
        cell.ring = ring

        -- Option B item-tile state border (Ascension AppearanceModel Textures.Border /
        -- StateTexture). A single OVERLAY texture dressed each Render via SetAtlas with
        -- transmog-wardrobe-border-<state> from the deployed Transmogrify sheet. Sits
        -- just outside the icon (a tile frame, not the gold/white ADD ring above, which
        -- stays as the staged/applied marker). Only created/used when the sheets are
        -- present; on a sheet-less client it never exists, so the stock quality-rim +
        -- ADD-ring path is wholly unchanged (no green-flash). It draws on a sub-OVERLAY
        -- level so the ring's ADD glow still reads on top.
        if HAS_SHEETS then
            local sb = cell:CreateTexture(nil, "OVERLAY")
            sb:SetDrawLayer("OVERLAY", -1)
            sb:SetPoint("TOPLEFT", -7, 7)
            sb:SetPoint("BOTTOMRIGHT", 7, -7)
            sb:Hide()
            cell.stateBorder = sb
        end

        cell:SetScript("OnEnter", function(self)
            if not self.entry then return end
            -- cross-slot search results stage onto their ORIGIN slot, not activeCat
            local cat = self.originCat or activeCat
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            -- name-only (NO SetHyperlink): SetHyperlink loads the full item record and
            -- HARD-CRASHES on a custom appearance item the client item DB lacks. The
            -- AddLines below + the trailing Show() render the tooltip.
            GameTooltip:SetText(NameForDisplay(self.appID) or ("#" .. tostring(self.entry)), 1, 1, 1)
            -- cross-slot search: name the slot this tile belongs to
            if self.originCat and self.originCat ~= activeCat then
                GameTooltip:AddLine("Slot: " .. CatName(self.originCat), 0.62, 0.78, 1)
            end
            -- union entry borrowed from a partner catalog (Main Hand: 1H/2H, Off Hand: 1H)
            local origin = UnionOriginLabel(self.appID, cat)
            if origin then
                GameTooltip:AddLine("(" .. origin .. ")", 0.62, 0.62, 0.62)
            end
            -- Original / Applied / Preview context (AB tooltip pattern)
            local invID = CAT_TO_INVSLOT[cat]
            local realID = invID and GetInventoryItemID("player", invID)
            GameTooltip:AddLine("Original: " .. (realID and (PlainName(realID) or ("item " .. realID)) or "(empty slot)"), 0.7, 0.7, 0.7)
            local cur = C_Appearance.GetAppearanceForCategory(cat)
            if cur then
                GameTooltip:AddLine("Applied: " .. NameForDisplay(cur), 1, 0.82, 0)
            end
            local pend = C_Appearance.GetPendingAppearance(cat)
            if pend then
                local pn = (pend == 0) and "Remove transmog" or NameForDisplay(pend)
                GameTooltip:AddLine("Preview: " .. pn, 1, 1, 1)
            end
            if C_AppearanceCollection.IsAppearanceCollected(self.appID) then
                GameTooltip:AddLine("Left-click: stage for " .. CatName(cat) .. "  ·  Right-click: clear stage", 0.2, 1, 0.2)
            else
                GameTooltip:AddLine("Not collected", 1, 0.2, 0.2)
            end
            GameTooltip:Show()
            -- preview-on-select only: no transient hover TryOn. The model
            -- previews an appearance ONLY when the player clicks/stages it
            -- (OnClick's RedressModel below). Hover shows just the tooltip.
        end)
        cell:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        cell:SetScript("OnClick", function(self, button)
            -- cross-slot search results stage onto their ORIGIN slot, not activeCat
            local cat = self.originCat or activeCat
            if button == "RightButton" then
                C_Appearance.SetPendingAppearance(cat, nil)
                RedressModel()
                Render()
                return
            end
            if not self.appID then return end
            if not C_AppearanceCollection.IsAppearanceCollected(self.appID) then
                UIErrorsFrame:AddMessage("You have not collected this appearance.", 1, 0.2, 0.2)
                return
            end
            local cur = C_Appearance.GetAppearanceForCategory(cat)
            if self.appID == cur then
                -- staging the already-applied look = clearing the stage
                C_Appearance.SetPendingAppearance(cat, nil)
            else
                C_Appearance.SetPendingAppearance(cat, self.appID)
            end
            pcall(PlaySound, "igMainMenuOptionCheckBoxOn")
            RedressModel()
            Render()
        end)
        -- Capture the transmog-mode scripts so the illusion pseudo-category can
        -- repurpose the shared cells and the transmog render path can restore them
        -- on the way back (a cell's scripts are set once at creation, not in Render).
        cell._xmogOnEnter = cell:GetScript("OnEnter")
        cell._xmogOnLeave = cell:GetScript("OnLeave")
        cell._xmogOnClick = cell:GetScript("OnClick")
        cells[idx] = cell
    end
end

-- Restore the transmog-mode cell scripts (used when returning from the Illusions
-- pseudo-category, which overwrites them with illusion-apply handlers).
local function RestoreTransmogCellScripts()
    for i = 1, PAGE do
        local cell = cells[i]
        cell:SetScript("OnEnter", cell._xmogOnEnter)
        cell:SetScript("OnLeave", cell._xmogOnLeave)
        cell:SetScript("OnClick", cell._xmogOnClick)
        cell.illusionId = nil
    end
end

-- mouse-wheel paging over the grid region (collection panel relative)
local gridWheel = CreateFrame("Frame", nil, collPanel)
gridWheel:SetPoint("TOPLEFT", GRID_X - 6, GRID_Y + 6)
gridWheel:SetSize(COLS * (ICON + 18) + 6, ROWS * (ICON + 22) + 6)
gridWheel:EnableMouseWheel(true)

-- ── model preview (LEFT model column): ported DressingRoom ────────────────────
-- Ascension docks the player paper-doll on the LEFT with the Apply/Cancel buttons
-- beneath; slot selection lives on the right-hand category rail. The reused
-- DressingRoom (momentum rotate / zoom clamp / pan / Shadowform light fix) fills
-- the modelPanel; the commit buttons anchor to the same panel.
local dressing = ns.CreateDressingRoom("LoomWardrobeDressingRoom", modelPanel)
-- left inset 44 leaves a gutter for the Ascension-style gear-slot column built
-- below; the model is pushed right so the column hugs the panel's left edge
-- without overlapping the doll (right inset already -10 below).
dressing:SetPoint("TOPLEFT", 44, -10)
dressing:SetPoint("BOTTOMRIGHT", -10, 64)
dressing:EnableDragRotation(true)
f.dressingRoom = dressing
f.Model = dressing  -- legacy alias


-- ══ Ascension-style LEFT gear-slot column (STATE + hover/right-click REMOVE) ══
-- A vertical strip of inventory-positioned slot cells in the model panel's left
-- gutter, hugging the doll. It is NOT a duplicate selector: the RIGHT category
-- rail (catButtons) stays the primary slot picker. Each cell shows the same
-- per-slot state UpdateRail paints (equipped icon + applied / pending / hidden /
-- selected markers, all from the SAME C_Appearance source) and offers the
-- Ascension hover tooltip + right-click remove/reset contract on its OWN slot.
-- Left-click also selects the slot (matching the old paper-doll behaviour), but
-- that is convenience only — the rail remains the canonical multi-cat selector.
--
-- Slots shown: the inventory-positioned real cats (those with a CAT_TO_INVSLOT
-- entry). The weapon family is collapsed to one entry per inventory slot so the
-- doll's 14 equipment slots each get exactly one cell — Main Hand (16), Off Hand
-- (17, the shield/held-off-hand slot) and Ranged (18) stand in for the weapon
-- group. Pseudo-cats (100/101) are excluded (no inventory slot, no 3D preview).
local GEAR_SLOTS = {
    1, 3, 16, 5, 4, 19, 9, 10, 6, 7, 8, 21, 22, 15,
}
-- Cell size/gap chosen so all 14 cells fit between the top inset and the
-- undress/apply button row: 14*26 + 13*3 = 403px from GEAR_Y, clearing the row.
local GEAR_SIZE = 26
local GEAR_GAP  = 3
local GEAR_X    = 8      -- inside modelPanel's left inset, left of the doll (44)
local GEAR_Y    = -56    -- Ascension InventoryLayout left column starts ~ -56

local dollButtons = {}
do
    for i, catID in ipairs(GEAR_SLOTS) do
        local b = CreateFrame("Button", nil, modelPanel)
        b:SetSize(GEAR_SIZE, GEAR_SIZE)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        if i == 1 then
            b:SetPoint("TOPLEFT", GEAR_X, GEAR_Y)
        else
            b:SetPoint("TOPLEFT", dollButtons[i - 1], "BOTTOMLEFT", 0, -GEAR_GAP)
        end

        -- equipped/placeholder icon (desaturated when the slot is empty)
        local icon = b:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("TOPLEFT", 3, -3)
        icon:SetPoint("BOTTOMRIGHT", -3, 3)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        icon:SetTexture(CAT_RAIL_ICON[catID] or "Interface\\Icons\\INV_Misc_QuestionMark")
        b.icon = icon

        -- slot-background ring (same stock art the rail tabs use)
        local border = b:CreateTexture(nil, "OVERLAY")
        border:SetPoint("TOPLEFT", -2, 2)
        border:SetPoint("BOTTOMRIGHT", 2, -2)
        border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
        border:SetTexCoord(0.2, 0.8, 0.2, 0.8)
        b.borderTex = border

        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
        hl:SetBlendMode("ADD")
        b.hl = hl

        -- selected: reflects the rail's activeCat (gold check glow, like the rail)
        local sel = b:CreateTexture(nil, "OVERLAY")
        sel:SetPoint("TOPLEFT", -5, 5)
        sel:SetPoint("BOTTOMRIGHT", 5, -5)
        sel:SetTexture("Interface\\Buttons\\CheckButtonGlow")
        sel:SetBlendMode("ADD")
        sel:Hide()
        b.selected = sel

        -- purple dot = slot currently transmogged (Ascension StatusBorder)
        local dot = b:CreateTexture(nil, "OVERLAY")
        dot:SetSize(8, 8)
        dot:SetPoint("TOPRIGHT", 1, 1)
        dot:SetTexture(0.62, 0.27, 0.93, 1)
        dot:Hide()
        b.dot = dot

        -- eye = slot hidden (Ascension HiddenVisualCover / HiddenVisualIcon)
        local eye = b:CreateTexture(nil, "OVERLAY")
        eye:SetSize(13, 13)
        eye:SetPoint("TOPRIGHT", 2, 2)
        eye:SetTexture("Interface\\Icons\\Spell_Shadow_EvilEye")
        eye:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        eye:Hide()
        b.eye = eye

        -- gold glow = staged, uncommitted change (Ascension PendingFrame)
        local glow = b:CreateTexture(nil, "BORDER")
        glow:SetPoint("TOPLEFT", -4, 4)
        glow:SetPoint("BOTTOMRIGHT", 4, -4)
        glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        glow:SetBlendMode("ADD")
        glow:SetVertexColor(1, 0.82, 0, 0.85)
        glow:Hide()
        b.glow = glow

        b.catID   = catID
        b.invID   = CAT_TO_INVSLOT[catID]
        b.catName = CatName(catID)

        b:SetScript("OnClick", function(self, mouseButton)
            local cat = self.catID
            if mouseButton == "RightButton" then
                if IsShiftKeyDown() then
                    -- shift-right-click = toggle HIDE this slot (folds in the removed
                    -- "Hide Slot" button; mirrors its committed-state toggle).
                    if C_Appearance.GetAppearanceForCategory(cat) == HIDE_APPID then
                        C_Appearance.SetPendingAppearance(cat, nil)
                    else
                        C_Appearance.SetPendingAppearance(cat, HIDE_APPID)
                    end
                    RedressModel(); Render()
                    return
                end
                -- Ascension remove/reset contract (acts on THIS slot, not activeCat):
                --  staged change present -> drop the stage (revert to committed)
                --  else applied transmog -> stage "restore the real item" (appId 0)
                --  else                  -> no-op
                local pend = C_Appearance.GetPendingAppearance(cat)
                if pend ~= nil then
                    C_Appearance.SetPendingAppearance(cat, nil)
                elseif C_Appearance.GetAppearanceForCategory(cat) ~= nil then
                    C_Appearance.SetPendingAppearance(cat, 0)
                else
                    return
                end
                RedressModel()
                Render()
            else
                -- convenience select (rail stays primary); no-op if already active
                if cat ~= activeCat then SelectCategory(cat) end
            end
        end)
        b:SetScript("OnEnter", function(self)
            local cat = self.catID
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.catName, 1, 1, 1)
            local pend = C_Appearance.GetPendingAppearance(cat)
            local cur  = C_Appearance.GetAppearanceForCategory(cat)
            if pend ~= nil then
                if pend == 0 then
                    GameTooltip:AddLine("Pending: restore real item", 1, 0.82, 0)
                elseif pend == HIDE_APPID then
                    GameTooltip:AddLine("Pending: hide slot", 1, 0.82, 0)
                else
                    GameTooltip:AddLine("Pending: " .. NameForDisplay(pend), 1, 0.82, 0)
                end
            elseif cur == HIDE_APPID then
                GameTooltip:AddLine("Slot hidden", 0.7, 0.7, 0.7)
            elseif cur ~= nil then
                GameTooltip:AddLine("Transmogrified: " .. NameForDisplay(cur), 0.62, 0.27, 0.93)
            end
            if (pend ~= nil) or (cur ~= nil) then
                GameTooltip:AddLine("Right-click: remove / reset", 0.6, 0.6, 0.6)
            end
            GameTooltip:AddLine("Shift-right-click: hide / unhide this slot", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)

        dollButtons[i] = b
    end
end

-- State paint for the gear column. Structural copy of UpdateRail (same
-- C_Appearance source) plus the grid path's equipped-icon resolution. Called
-- from UpdateRail so every existing repaint trigger covers it for free. Uses a
-- fresh name (no clash with the removed RefreshSlotButtons).
function UpdateGearColumn()
    local onColumn = (activeType == "items") and IsRealCat(activeCat)
    for _, b in ipairs(dollButtons) do
        SetShownCompat(b, onColumn)
        if not onColumn then
            b.selected:Hide(); b.eye:Hide(); b.dot:Hide(); b.glow:Hide()
        else
            local cat = b.catID
            -- equipped item icon (warm via QueryItem like the grid cells); fall
            -- back to the static slot placeholder, desaturated, when empty.
            local realID = b.invID and GetInventoryItemID("player", b.invID) or nil
            -- GetItemIcon ONLY: GetItemInfo (string-field deref) + the QueryItem warm
            -- (hidden-tooltip SetHyperlink) HARD-CRASH on a custom EQUIPPED item the client
            -- item DB lacks (e.g. a CoffingQuest robe). GetItemIcon is icon-only + nil-safe.
            local tex = realID and GetItemIcon and GetItemIcon(realID) or nil
            if tex then
                b.icon:SetTexture(tex)
                b.icon:SetDesaturated(false)
            else
                b.icon:SetTexture(CAT_RAIL_ICON[cat] or "Interface\\Icons\\INV_Misc_QuestionMark")
                b.icon:SetDesaturated(true)
            end

            SetShownCompat(b.selected, cat == activeCat)
            local cur = C_Appearance.GetAppearanceForCategory(cat)
            local hidden = (cur == HIDE_APPID)
            SetShownCompat(b.eye, hidden)
            SetShownCompat(b.dot, cur ~= nil and not hidden)
            SetShownCompat(b.glow, C_Appearance.IsSlotDirty(cat))
        end
    end
end

local function HasShadowform()
    for i = 1, 40 do
        local name = UnitBuff("player", i)
        if not name then break end
        if name == "Shadowform" then return true end
    end
    return false
end

-- Re-dress the persistent model from server state + staged changes.
-- Base = SetUnit("player") (already shows the server-side transmogged look);
-- staged hides use the AB undress-one-slot trick (Undress + re-TryOn others);
-- staged TryOns always end MH family → OH family → Ranged, and the browsed
-- weapon slot is re-tried LAST.
function RedressModel()
    if not dressing then return end
    pcall(function()
        dressing:Reset()
        local staged = C_Appearance.GetPendingAppearances()
        local anyHide = false
        local stagedInv = {}
        for cat, appId in pairs(staged) do
            local inv = CAT_TO_INVSLOT[cat]
            if inv then stagedInv[inv] = true end
            if appId == HIDE_APPID then anyHide = true end
        end
        if anyHide then
            dressing:Undress()
            for _, inv in ipairs(ALL_INVSLOTS) do
                if not stagedInv[inv] then
                    local real = GetInventoryItemID("player", inv)
                    if real then dressing:TryOn(real) end
                end
            end
        end
        for _, cat in ipairs(REDRESS_CAT_ORDER) do
            local appId = staged[cat]
            if appId and appId ~= HIDE_APPID then
                local tryId
                if appId == 0 then
                    tryId = GetInventoryItemID("player", CAT_TO_INVSLOT[cat])
                else
                    tryId = EntryForDisplay(appId)
                end
                if tryId then
                    -- One-Hand appearance staged for the OFF hand (tab-22
                    -- union): a 1H TryOn lands MAIN hand while the model's MH
                    -- is empty (client MH-if-empty rule), so occupy the MH
                    -- with the same item first — the second TryOn then lands
                    -- the OFF hand. With the MH already occupied both TryOns
                    -- hit the off hand (the extra one is a harmless re-assert).
                    if cat == 22 and appId ~= 0 and UnionOriginLabel(appId, cat) then
                        SafeTryOn(dressing, tryId)
                    end
                    SafeTryOn(dressing, tryId)
                end
            end
        end
        if WEAPON_CATS[activeCat] then
            local appId = staged[activeCat]
            if appId and appId ~= 0 and appId ~= HIDE_APPID then
                local e = EntryForDisplay(appId)
                if e then SafeTryOn(dressing, e) end
            end
        end
        if HasShadowform() then
            dressing:SetLight(unpack(SHADOWFORM_LIGHT))
            dressing:SetModelAlpha(0.75)
        else
            dressing:SetModelAlpha(1)
        end
    end)
end

-- Re-seat the 3D model. Reparenting (Loom Hub embed does SetParent) blanks a
-- DressUpModel on 3.3.5, so re-drive it after every show/embed.
local function RefreshModel()
    if not dressing then return end
    -- Pseudo-categories (Illusions / Sets) have no 3D transmog preview — keep the
    -- model hidden so a re-show/embed doesn't strand it over their layout.
    if not IsRealCat(activeCat) then dressing:Hide() return end
    dressing:Show()
    RedressModel()
end

-- Model-manip buttons sit just under the doll, above the commit row.
local undressBtn = CreateFrame("Button", nil, modelPanel, "UIPanelButtonTemplate")
undressBtn:SetSize(84, 20)
-- anchored at the model's new left edge (44) so the manip row sits under the
-- doll, clear of the gear-slot column that now occupies the left gutter.
undressBtn:SetPoint("BOTTOMLEFT", 44, 38)
undressBtn:SetText("Undress")
undressBtn:SetScript("OnClick", function()
    pcall(function() dressing:Undress() end)
end)

local resetBtn = CreateFrame("Button", nil, modelPanel, "UIPanelButtonTemplate")
resetBtn:SetSize(84, 20)
resetBtn:SetPoint("LEFT", undressBtn, "RIGHT", 8, 0)
resetBtn:SetText("Reset View")
resetBtn:SetScript("OnClick", function()
    pcall(function() dressing:SmoothZoomReset() end)
    RedressModel()
end)

-- ── Phase-2 Models view (ported PreviewList; armor categories only) ──────────
local previewList = nil
local previewEntryToDisp = {}

local function EnsurePreviewList()
    if previewList then return previewList end
    previewList = ns.CreatePreviewList(collPanel)
    -- Lives in the collection panel under the rail, in place of the icon grid.
    -- PreviewList derives cards-per-page from its own size, so this reflows.
    previewList:SetPoint("TOPLEFT", GRID_X, GRID_Y)
    previewList:SetPoint("BOTTOMRIGHT", collPanel, "BOTTOMRIGHT", -12, 40)
    previewList:Hide()
    previewList.onItemClick = function(btn, button)
        local dr = btn:GetParent()
        local entry = dr and dr.itemId
        local disp = entry and previewEntryToDisp[entry]
        if not disp then return end
        if not C_AppearanceCollection.IsAppearanceCollected(disp) then
            UIErrorsFrame:AddMessage("You have not collected this appearance.", 1, 0.2, 0.2)
            return
        end
        local cur = C_Appearance.GetAppearanceForCategory(activeCat)
        if disp == cur then
            C_Appearance.SetPendingAppearance(activeCat, nil)
        else
            C_Appearance.SetPendingAppearance(activeCat, disp)
        end
        RedressModel()
        Render()
    end
    previewList.onEnter = function(btn)
        local dr = btn:GetParent()
        if dr and dr.itemId then
            GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
            -- name-only (NO SetHyperlink): crash-prone on custom items (see grid cells).
            GameTooltip:SetText(NameForDisplay(previewEntryToDisp[dr.itemId]) or PlainName(dr.itemId)
                or ("#" .. tostring(dr.itemId)), 1, 1, 1)
            local disp = previewEntryToDisp[dr.itemId]
            if disp and not C_AppearanceCollection.IsAppearanceCollected(disp) then
                GameTooltip:AddLine("Not collected", 1, 0.2, 0.2)
            end
            GameTooltip:Show()
        end
    end
    previewList.onLeave = function() GameTooltip:Hide() end
    f.previewList = previewList
    return previewList
end

local function ModelsModeActive()
    -- A non-empty search spans every slot and stages onto each tile's ORIGIN slot;
    -- the per-slot model PreviewList can't represent that (it stages onto activeCat),
    -- so cross-slot search always falls back to the origin-tagged icon grid.
    local q = (searchText or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if q ~= "" then return false end
    return Settings().previewModels and ARMOR_SLOTNAME[activeCat] ~= nil
end

-- ── pager (collection panel bottom — Ascension PageText + PageLeft/Right) ─────
local prevBtn = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
prevBtn:SetSize(24, 22)
prevBtn:SetPoint("BOTTOMLEFT", 16, 12)
prevBtn:SetText("<")

local pageText = collPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
pageText:SetPoint("BOTTOMLEFT", 44, 18)
pageText:SetWidth(100)
pageText:SetJustifyH("CENTER")

local nextBtn = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
nextBtn:SetSize(24, 22)
nextBtn:SetPoint("BOTTOMLEFT", 148, 12)
nextBtn:SetText(">")

-- ── commit row (LEFT model column — Ascension Apply / Cancel under the doll) ──
local applyBtn = CreateFrame("Button", nil, modelPanel, "UIPanelButtonTemplate")
applyBtn:SetSize(132, 24)
applyBtn:SetPoint("BOTTOMLEFT", 12, 10)
applyBtn:SetText("Apply")
applyBtn:SetScript("OnClick", function()
    if not C_Appearance.HasPendingAppearances() then return end
    C_Appearance.ApplyPendingAppearances()
    pcall(PlaySound, "gsTitleOptionOK")
    Render()
end)

local revertBtn = CreateFrame("Button", nil, modelPanel, "UIPanelButtonTemplate")
revertBtn:SetSize(132, 24)
revertBtn:SetPoint("BOTTOMRIGHT", -12, 10)
revertBtn:SetText("Cancel")
revertBtn:SetScript("OnClick", function()
    C_Appearance.ClearPendingAppearances()
    RedressModel()
    Render()
end)

-- Per-slot actions live on the collection panel's bottom-right (the active
-- category they act on is the rail/grid selection). Remove = stage "restore the
-- real item" (appId 0); committed by Apply.
local removeBtn = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
removeBtn:SetSize(120, 22)
removeBtn:SetPoint("BOTTOMRIGHT", -12, 12)
removeBtn:SetText("Remove Transmog")
removeBtn:SetScript("OnClick", function()
    local cur = C_Appearance.GetAppearanceForCategory(activeCat)
    if cur == nil then
        C_Appearance.SetPendingAppearance(activeCat, nil)   -- nothing to remove
    else
        C_Appearance.SetPendingAppearance(activeCat, 0)
    end
    RedressModel()
    Render()
end)

-- Hide = stage the HIDE sentinel (blank the slot's visible item); Apply commits.
local hideBtn = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
hideBtn:SetSize(86, 22)
hideBtn:SetPoint("RIGHT", removeBtn, "LEFT", -6, 0)
hideBtn:SetText("Hide Slot")
hideBtn:SetScript("OnClick", function()
    local cur = C_Appearance.GetAppearanceForCategory(activeCat)
    if cur == HIDE_APPID then
        C_Appearance.SetPendingAppearance(activeCat, nil)   -- already hidden
    else
        C_Appearance.SetPendingAppearance(activeCat, HIDE_APPID)
    end
    RedressModel()
    Render()
end)

-- DUPLICATE REMOVAL (user request): the LEFT gear-slot buttons already do per-slot
-- Remove (right-click) and Hide (shift-right-click, wired into their OnClick). These two
-- buttons duplicated that AND spilled past the collection panel into the Hub mini-panel on
-- the right. Keep the frames (so every removeBtn/hideBtn :Show()/:Hide() call site below
-- stays valid) but hide them and no-op their Show() so nothing can bring them back.
removeBtn:Hide(); removeBtn.Show = function() end
hideBtn:Hide();   hideBtn.Show = function() end

-- Browse list for a tab: its own catalog plus its union partner's, built as a
-- FRESH array — the shim's per-category caches are never mutated.
local function BrowseIds(catID)
    local ids = C_AppearanceCollection.GetCategoryAppearanceIDs(catID)
    local extraCats = UNION_EXTRA[catID]
    if not extraCats then return ids end
    local out = {}
    if ids then for i = 1, #ids do out[#out + 1] = ids[i] end end
    for _, ec in ipairs(extraCats) do
        local extra = C_AppearanceCollection.GetCategoryAppearanceIDs(ec)
        if extra then for i = 1, #extra do out[#out + 1] = extra[i] end end
    end
    return out
end

-- ── cross-slot search support ────────────────────────────────────────────────
-- When the search box is non-empty the grid stops being a single-slot browse and
-- becomes an account-wide hunt: searching "Judgement" should surface the head,
-- shoulder, chest, hands, legs … tiles all at once, each staged onto its OWN slot
-- on click. resultOrigin maps a displayId -> the REAL category it came from so the
-- render loop / cell handlers can stage it onto the correct slot (clicking a chest
-- result must call SetPendingAppearance(5, …), not SetPendingAppearance(activeCat)).
--
-- Catalogs are disjoint (the server dedupes every displayId into exactly one
-- category — see UNION_EXTRA notes), so a flat [disp]=cat map is unambiguous.
local resultOrigin = {}   -- [displayId] = originCategoryID  (cross-slot search only)

local function AllRealCats()
    local out = {}
    for _, s in ipairs(SLOTS) do
        if IsRealCat(s[1]) then out[#out + 1] = s[1] end
    end
    return out
end

-- Union the per-category appearance id lists across EVERY real slot category and
-- record each id's origin category. Returns a FRESH array (caches untouched). A
-- displayId already seen (defensive — catalogs are disjoint) keeps its first
-- origin and is not duplicated.
local function UnionAllCategoryIds()
    for k in pairs(resultOrigin) do resultOrigin[k] = nil end
    local out, seen = {}, {}
    for _, cat in ipairs(AllRealCats()) do
        local ids = C_AppearanceCollection.GetCategoryAppearanceIDs(cat)
        if ids then
            for i = 1, #ids do
                local disp = ids[i]
                if not seen[disp] then
                    seen[disp] = true
                    out[#out + 1] = disp
                    resultOrigin[disp] = cat
                end
            end
        end
    end
    return out
end

-- ── filtering (search + collected-only, client-side over the cached catalog) ─
local function BuildFilteredIds(ids, q)
    local wantCollected = Settings().collectedOnly and true or false
    if q == "" and not wantCollected then return ids end
    local nameIndex = ns.GetNameIndex and ns.GetNameIndex() or {}
    local out = {}
    for i = 1, #ids do
        local disp = ids[i]
        if (not wantCollected) or C_AppearanceCollection.IsAppearanceCollected(disp) then
            local hit = (q == "")
            if not hit then
                -- numeric displayId match OR ItemsDB name substring (case-insensitive)
                if tostring(disp):find(q, 1, true) then
                    hit = true
                else
                    local entry = EntryForDisplay(disp)
                    local nm = entry and nameIndex[entry]   -- no GetItemInfo (crashes on custom items)
                    if nm and string.lower(nm):find(q, 1, true) then hit = true end
                end
            end
            if hit then out[#out + 1] = disp end
        end
    end
    return out
end

-- Filter, then sort (R2-17). Empty-search results are memoized so the 0.5s
-- icon-warm repaint doesn't re-sort the whole catalog every tick.
local function FilteredIds()
    local q = string.lower(searchText or "")
    q = q:gsub("^%s+", ""):gsub("%s+$", "")
    if q ~= "" then
        -- live text search: spans ALL real slot categories (not just activeCat),
        -- tagging each hit's origin so the click can stage it onto the right slot.
        -- Never memoized (names resolve as the item cache warms).
        local ids = UnionAllCategoryIds()
        return SortedIds(BuildFilteredIds(ids, q))
    end
    -- empty query: single-slot browse — drop any stale cross-slot origin tags.
    for k in pairs(resultOrigin) do resultOrigin[k] = nil end
    local ids = BrowseIds(activeCat)
    if not ids then return {} end
    local sig = activeCat .. "|" .. SortMode() .. "|"
        .. (Settings().collectedOnly and 1 or 0) .. "|" .. #ids
    if filterMemo.sig == sig and filterMemo.list then return filterMemo.list end
    local list = SortedIds(BuildFilteredIds(ids, q))
    filterMemo.sig = sig
    filterMemo.list = list
    return list
end

-- ── paging actions (shared by buttons + wheel; honors Models mode) ───────────
local currentMaxPages = 1
local function SetPage(p)
    if p < 1 then p = currentMaxPages end
    if p > currentMaxPages then p = 1 end
    page = p
    pageByCat[activeCat] = p
    Render()
end
prevBtn:SetScript("OnClick", function() SetPage(page - 1) end)
nextBtn:SetScript("OnClick", function() SetPage(page + 1) end)
gridWheel:SetScript("OnMouseWheel", function(_, delta)
    if WheelPage then WheelPage(delta) else
        if delta > 0 then SetPage(page - 1) else SetPage(page + 1) end
    end
end)

-- ── render ───────────────────────────────────────────────────────────────────
-- Switch the active appearance TYPE (Ascension OnAppearanceTypeSelected). Sets
-- activeType, jumps the active category to the type's first category id, and
-- repaints. "items" → first real slot; "illusions"/"sets" → the pseudo-category.
function SelectType(typeKey)
    activeType = typeKey
    UpdateTypeTabs()
    local cats = CatsForType(typeKey)
    SelectCategory(cats[1])
end

-- wire the type-tab strip now that SelectType exists
for _, tab in ipairs(typeTabs) do
    tab:SetScript("OnClick", function(self)
        PlaySound("igCharacterInfoTab")
        SelectType(self.typeKey)
    end)
end

function SelectCategory(catID)
    if activeCat ~= catID then pageByCat[activeCat] = page end
    activeCat = catID
    -- keep the active type consistent with the chosen category (deep-link safe)
    activeType = TypeForCat(catID)
    page = pageByCat[catID] or 1
    -- Pseudo-categories (>= 100) have no server catalog — don't poke LoomNet for one.
    if IsRealCat(catID) then
        C_AppearanceCollection.ApplyCategoryFilter(catID) -- lazy-loads the catalog over LoomNet
        -- union tabs also pull their partner category (without changing the shim's
        -- active filter; a dropped request self-heals via the prefetch/heal ticker)
        local extraCats = UNION_EXTRA[catID]
        if extraCats and C_AppearanceCollection.RequestCategory then
            for _, ec in ipairs(extraCats) do C_AppearanceCollection.RequestCategory(ec) end
        end
    end
    UpdateTypeTabs()
    UpdateRail()
    Render()
end

local function RenderModelsMode(ids)
    EnsurePreviewList()
    for i = 1, PAGE do
        cells[i]:Hide(); cells[i].appID = nil; cells[i].entry = nil
        if cells[i].stateBorder then cells[i].stateBorder:Hide() end
    end
    dressing:Hide()
    undressBtn:Hide()
    resetBtn:Hide()

    local entries = {}
    for k in pairs(previewEntryToDisp) do previewEntryToDisp[k] = nil end
    for i = 1, #ids do
        local entry = EntryForDisplay(ids[i])
        if entry then
            entries[#entries + 1] = entry
            previewEntryToDisp[entry] = ids[i]
        end
    end
    if #entries == 0 then
        previewList:Hide()
        currentMaxPages = 1
        pageText:SetText("Page 1 / 1")
        return
    end

    local ok = pcall(function()
        local _, raceFile = UnitRace("player")
        local sexv = UnitSex("player")
        local setup = ns.GetPreviewSetup("classic", raceFile, sexv, ARMOR_SLOTNAME[activeCat], "Armor")
        previewList:SetItems(entries)
        previewList:SetupModel(setup.width, setup.height, setup.x, setup.y, setup.z, setup.facing, setup.sequence)
        previewList.skipUndress = false  -- armor only: full undress per card is correct
        currentMaxPages = math.max(1, previewList:GetPageCount())
        if page > currentMaxPages then page = currentMaxPages end
        previewList:SetPage(page)
        previewList:Show()
        previewList:Update()
        local pendingApp = C_Appearance.GetPendingAppearance(activeCat)
        local sel = pendingApp and pendingApp ~= 0 and pendingApp ~= HIDE_APPID and EntryForDisplay(pendingApp)
        if sel then previewList:SelectByItemId(sel) end
    end)
    if not ok then
        -- no camera data for this race/slot: fall back to the icon grid
        previewList:Hide()
        Settings().previewModels = false
        modelsCB:SetChecked(false)
    end
    pageText:SetText(string.format("Page %d / %d", page, currentMaxPages))
end

-- ── pseudo-category common chrome hide ───────────────────────────────────────
-- Hide every transmog-mode widget so a pseudo-category (Illusions / Sets) starts
-- from a clean slate. Each mode then shows only its own frames.
local function HideTransmogChrome()
    for i = 1, PAGE do
        cells[i]:Hide(); cells[i].appID = nil; cells[i].entry = nil
        cells[i].illusionId = nil
        if cells[i].stateBorder then cells[i].stateBorder:Hide() end
    end
    if previewList then previewList:Hide() end
    -- pseudo-categories have no 3D preview — hide the whole model column chrome
    dressing:Hide()
    undressBtn:Hide()
    resetBtn:Hide()
    for _, b in ipairs(dollButtons) do b:Hide() end
    searchBox:Hide(); searchHint:Hide()
    collectedCB:Hide()
    modelsCB:Hide()
    sortLabel:Hide(); sortDrop:Hide()
    progressBar:Hide()
    prevBtn:Hide(); nextBtn:Hide(); pageText:Hide()
    applyBtn:Hide(); revertBtn:Hide(); removeBtn:Hide(); hideBtn:Hide()
end

-- ══ AD-14 ILLUSIONS MODE ═════════════════════════════════════════════════════
-- A grid of weapon-enchant glows (ns.Illusions). No transmog catalog, no model
-- preview (DressUpModel has no enchant-glow API on 3.3.5 — icon + gold ring +
-- tooltip only). Apply is immediate: a cell click sends CS 2003 via the shim's
-- C_Illusion surface; the SS 2003 "*" push updates the active map → repaint.

-- EQUIPMENT_SLOT indices the illusion can target, with labels + GetInventoryItemID
-- (1-based) indices for the "is something equipped here" check.
local ILLUSION_SLOTS = {
    { eq = 15, name = "Main Hand", inv = 16 },
    { eq = 16, name = "Off Hand",  inv = 17 },
    { eq = 17, name = "Ranged",    inv = 18 },
}
local function IllusionSlot()
    local s = Settings()
    local eq = s.illusionSlot or 15
    for _, d in ipairs(ILLUSION_SLOTS) do if d.eq == eq then return d end end
    return ILLUSION_SLOTS[1]
end

-- Lazily-built illusion chrome (chooser buttons + note + paging), child of f so
-- f:Hide()/LoomRestore tidy it. Reuses the shared cells[] grid for the icons.
local illusionUI = nil
local illusionPage = 1
local function EnsureIllusionUI()
    if illusionUI then return illusionUI end
    -- Illusions reuse the shared cells[] grid (now in collPanel), so its chrome
    -- lives in the collection panel too.
    local u = CreateFrame("Frame", nil, collPanel)
    u:SetPoint("TOPLEFT", 12, -78)
    u:SetSize(480, 86)

    u.slotLabel = u:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    u.slotLabel:SetPoint("TOPLEFT", 6, -2)
    u.slotLabel:SetText("Apply to:")

    u.slotButtons = {}
    local x = 60
    for _, d in ipairs(ILLUSION_SLOTS) do
        local b = CreateFrame("Button", nil, u, "UIPanelButtonTemplate")
        b:SetSize(78, 20)
        b:SetPoint("TOPLEFT", x, 0)
        b:SetText(d.name)
        b.eq = d.eq
        b:SetScript("OnClick", function(self)
            Settings().illusionSlot = self.eq
            illusionPage = 1
            Render()
        end)
        u.slotButtons[#u.slotButtons + 1] = b
        x = x + 84
    end

    u.note = u:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    u.note:SetPoint("TOPLEFT", 6, -26)
    u.note:SetWidth(460); u.note:SetJustifyH("LEFT")
    u.note:SetText("Preview unavailable on this client — the glow shows on your live weapon once applied.")

    -- paging row (mirrors the transmog pager position in the collection panel)
    u.prev = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
    u.prev:SetSize(24, 22); u.prev:SetPoint("BOTTOMLEFT", 16, 12); u.prev:SetText("<")
    u.pageText = collPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    u.pageText:SetPoint("BOTTOMLEFT", 44, 18); u.pageText:SetWidth(100); u.pageText:SetJustifyH("CENTER")
    u.next = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
    u.next:SetSize(24, 22); u.next:SetPoint("BOTTOMLEFT", 148, 12); u.next:SetText(">")

    -- "Clear illusion" on the chosen slot (CS 2003 enchantId 0)
    u.clear = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
    u.clear:SetSize(120, 22); u.clear:SetPoint("BOTTOMRIGHT", -12, 12); u.clear:SetText("Clear Illusion")
    u.clear:SetScript("OnClick", function()
        local d = IllusionSlot()
        if C_Illusion and C_Illusion.SetIllusion then C_Illusion.SetIllusion(d.eq, 0) end
    end)

    illusionUI = u
    f.illusionUI = u
    return u
end

local illusionMaxPages = 1
local function SetIllusionPage(p)
    if p < 1 then p = illusionMaxPages end
    if p > illusionMaxPages then p = 1 end
    illusionPage = p
    Render()
end

-- AD-16: confirm an illusion purchase (Realm Coins). data = the enchant id to buy.
StaticPopupDialogs = StaticPopupDialogs or {}
StaticPopupDialogs["LOOMWARDROBE_BUY_ILLUSION"] = {
    text = "Buy the illusion \"%s\" for %d Coins?",
    button1 = YES or "Yes", button2 = NO or "No",
    OnAccept = function(self)
        if self.data and C_Appearance.BuyIllusion then C_Appearance.BuyIllusion(self.data) end
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

function RenderIllusionsMode()
    HideTransmogChrome()
    local u = EnsureIllusionUI()
    u:Show()
    u.note:Show()
    u.prev:Show(); u.next:Show(); u.pageText:Show(); u.clear:Show()
    u.prev:SetScript("OnClick", function() SetIllusionPage(illusionPage - 1) end)
    u.next:SetScript("OnClick", function() SetIllusionPage(illusionPage + 1) end)

    local d = IllusionSlot()
    for _, b in ipairs(u.slotButtons) do
        if b.eq == d.eq then b:LockHighlight() else b:UnlockHighlight() end
    end

    counter:SetText(string.format("Illusions  —  applying to |cffffc94a%s|r", d.name))

    local list = ns.Illusions or {}
    illusionMaxPages = math.max(1, math.ceil(#list / PAGE))
    if illusionPage > illusionMaxPages then illusionPage = illusionMaxPages end
    local base = (illusionPage - 1) * PAGE
    local active = (C_Illusion and C_Illusion.GetActiveIllusion and C_Illusion.GetActiveIllusion(d.eq)) or nil
    local equipped = GetInventoryItemID("player", d.inv) ~= nil
    local cost = (C_Appearance.GetIllusionCost and C_Appearance.GetIllusionCost()) or 0

    for i = 1, PAGE do
        local cell = cells[i]
        local row = list[base + i]
        if row then
            -- AD-16: owned (bought / GM-granted) vs LOCKED (buyable with Coins).
            -- If the shim lacks the ownership API (old build), default to owned.
            local owned = (C_Appearance.IsIllusionOwned == nil) or C_Appearance.IsIllusionOwned(row.id)
            local usable = owned and equipped
            cell.illusionId = row.id
            cell.owned = owned
            cell.appID = nil
            cell.entry = nil
            cell.icon:SetTexture(row.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            cell.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
            cell.icon:SetDesaturated(not usable)
            cell.icon:SetAlpha(usable and 1 or (owned and 0.6 or 0.4))
            cell.rim:Hide()
            if cell.stateBorder then cell.stateBorder:Hide() end  -- transmog-only chrome
            -- gold ring = applied; grey ring = locked (not yet bought)
            if active ~= nil and row.id == active and owned then
                cell.ring:SetVertexColor(1, 0.82, 0, 1)
                cell.ring:Show()
            elseif not owned then
                cell.ring:SetVertexColor(0.5, 0.5, 0.5, 0.9)
                cell.ring:Show()
            else
                cell.ring:Hide()
            end
            cell:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(row.name, 1, 0.82, 0)
                GameTooltip:AddLine("Illusion (weapon glow)", 0.7, 0.7, 0.7)
                if not owned then
                    GameTooltip:AddLine(string.format("Locked — left-click to buy for %d Coins", cost), 1, 0.82, 0)
                elseif not equipped then
                    GameTooltip:AddLine("No item equipped in " .. d.name, 1, 0.2, 0.2)
                elseif active ~= nil and row.id == active then
                    GameTooltip:AddLine("Currently applied", 0.2, 1, 0.2)
                else
                    GameTooltip:AddLine("Left-click: apply to " .. d.name, 0.2, 1, 0.2)
                end
                GameTooltip:AddLine("Preview unavailable on this client.", 0.5, 0.5, 0.5)
                GameTooltip:Show()
            end)
            cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
            cell:SetScript("OnClick", function(self, button)
                if not self.owned then
                    if button ~= "RightButton" then         -- left-click a locked illusion = buy it
                        StaticPopup_Show("LOOMWARDROBE_BUY_ILLUSION", row.name, cost, row.id)
                    end
                    return
                end
                if not C_Illusion or not C_Illusion.SetIllusion then return end
                if not (GetInventoryItemID("player", d.inv)) then
                    UIErrorsFrame:AddMessage("No item equipped in " .. d.name .. ".", 1, 0.2, 0.2)
                    return
                end
                if button == "RightButton" then
                    C_Illusion.SetIllusion(d.eq, 0)         -- right-click clears
                    return
                end
                local cur = C_Illusion.GetActiveIllusion(d.eq)
                if cur ~= nil and cur == self.illusionId then
                    C_Illusion.SetIllusion(d.eq, 0)         -- click the applied one = clear
                else
                    C_Illusion.SetIllusion(d.eq, self.illusionId)
                end
                pcall(PlaySound, "igMainMenuOptionCheckBoxOn")
            end)
            cell:Show()
        else
            cell.illusionId = nil
            cell.ring:Hide()
            cell.rim:Hide()
            if cell.stateBorder then cell.stateBorder:Hide() end
            cell:Hide()
        end
    end
    u.pageText:SetText(string.format("Page %d / %d", illusionPage, illusionMaxPages))
end

-- ══ AD-15 SAVED OUTFIT SETS MODE ═════════════════════════════════════════════
-- Save the live applied appearance across real categories as a named set; list /
-- apply / rename / delete. Apply stages each stored slot (SetPendingAppearance)
-- then previews; the user commits with the existing apply path. Because only
-- stored slots are staged, applying replaces only those slots.

-- Capture the live applied appearance across REAL categories into a new set.
local function SaveCurrentOutfit(name)
    if not name or name == "" then return end
    local slots = {}
    for _, s in ipairs(SLOTS) do
        local cat = s[1]
        if IsRealCat(cat) then
            local cur = C_Appearance.GetAppearanceForCategory(cat)  -- displayId / HIDE_APPID / nil
            if cur ~= nil then slots[cat] = cur end                 -- HIDE_APPID captured too
        end
    end
    local payload = EncodeOutfitSlots(slots)
    if payload == "" then return end                                -- nothing applied to save
    if C_Appearance.SaveOutfit then C_Appearance.SaveOutfit(0, name, payload) end
    -- the SS 2004 response rebuilds the cache + re-renders (no local insert)
end

-- Stage a saved set onto the pending buffer (replaces only stored slots), preview
-- it on the model, and route the player to the transmog view to commit with Apply.
local function ApplyOutfit(set)
    if not set or not set.slots then return end
    C_Appearance.ClearPendingAppearances()
    for cat, appId in pairs(set.slots) do
        C_Appearance.SetPendingAppearance(cat, appId)
    end
    -- Jump to a real category so the standard Apply/Revert footer + 3D preview are
    -- live; the user commits the staged set with the existing Apply (N) button.
    SelectCategory(SLOTS[1][1])
    RedressModel()
end

-- StaticPopups (3.3.5-native EditBox) for save + rename.
StaticPopupDialogs = StaticPopupDialogs or {}
StaticPopupDialogs["LOOMWARDROBE_SAVE_OUTFIT"] = {
    text = "Name this outfit set:",
    button1 = ACCEPT or "Accept",
    button2 = CANCEL or "Cancel",
    hasEditBox = true, maxLetters = 40,
    OnShow = function(self)
        local eb = self.editBox or _G[self:GetName() .. "EditBox"]
        if eb then eb:SetText(""); eb:SetFocus() end
    end,
    OnAccept = function(self)
        local eb = self.editBox or _G[self:GetName() .. "EditBox"]
        SaveCurrentOutfit(eb and eb:GetText() or "")
        if Render then Render() end
    end,
    EditBoxOnEnterPressed = function(self)
        local parent = self:GetParent()
        local eb = parent.editBox or self
        SaveCurrentOutfit(eb:GetText() or "")
        parent:Hide()
        if Render then Render() end
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}
StaticPopupDialogs["LOOMWARDROBE_RENAME_OUTFIT"] = {
    text = "Rename outfit set:",
    button1 = ACCEPT or "Accept",
    button2 = CANCEL or "Cancel",
    hasEditBox = true, maxLetters = 40,
    OnShow = function(self)
        local eb = self.editBox or _G[self:GetName() .. "EditBox"]
        local set = Outfits()[self.data]
        if eb then eb:SetText(set and set.name or ""); eb:HighlightText(); eb:SetFocus() end
    end,
    OnAccept = function(self)
        local eb = self.editBox or _G[self:GetName() .. "EditBox"]
        local set = Outfits()[self.data]
        if set and eb and eb:GetText() ~= "" and C_Appearance.SaveOutfit then
            C_Appearance.SaveOutfit(set.id, eb:GetText(), EncodeOutfitSlots(set.slots))  -- rename in place
        end
    end,
    EditBoxOnEnterPressed = function(self)
        local parent = self:GetParent()
        local eb = parent.editBox or self
        local set = Outfits()[parent.data]
        if set and eb:GetText() ~= "" and C_Appearance.SaveOutfit then
            C_Appearance.SaveOutfit(set.id, eb:GetText(), EncodeOutfitSlots(set.slots))
        end
        parent:Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}
StaticPopupDialogs["LOOMWARDROBE_DELETE_OUTFIT"] = {
    text = "Delete outfit set \"%s\"?",
    button1 = YES or "Yes",
    button2 = NO or "No",
    OnAccept = function(self)
        local set = Outfits()[self.data]
        if set and C_Appearance.DeleteOutfit then C_Appearance.DeleteOutfit(set.id) end
        -- the SS 2004 response rebuilds the cache + re-renders
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

local OUTFIT_ROWS = 12   -- R2-17: was 9; the taller panel fits 12 rows
local outfitUI = nil
local function EnsureOutfitUI()
    if outfitUI then return outfitUI end
    -- Sets / Outfits live in the collection panel (the model column stays hidden).
    local u = CreateFrame("Frame", nil, collPanel)
    u:SetPoint("TOPLEFT", 12, -40)
    u:SetPoint("BOTTOMRIGHT", -12, 44)

    u.save = CreateFrame("Button", nil, u, "UIPanelButtonTemplate")
    u.save:SetSize(150, 22)
    u.save:SetPoint("TOPLEFT", 4, 0)
    u.save:SetText("Save current as set…")
    u.save:SetScript("OnClick", function() StaticPopup_Show("LOOMWARDROBE_SAVE_OUTFIT") end)

    u.empty = u:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    u.empty:SetPoint("TOPLEFT", 6, -34)
    u.empty:SetWidth(560); u.empty:SetJustifyH("LEFT")
    u.empty:SetText("No saved sets yet. Apply a look across slots, then Save current as set.")

    u.rows = {}
    for i = 1, OUTFIT_ROWS do
        local row = CreateFrame("Frame", nil, u)
        row:SetSize(568, 28)
        row:SetPoint("TOPLEFT", 4, -30 - (i - 1) * 30)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        bg:SetBlendMode("ADD"); bg:SetAlpha(0.10)

        local nm = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        nm:SetPoint("LEFT", 8, 0); nm:SetWidth(320); nm:SetJustifyH("LEFT")
        row.nameText = nm

        local del = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        del:SetSize(64, 22); del:SetPoint("RIGHT", -4, 0); del:SetText("Delete")
        row.del = del
        local ren = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        ren:SetSize(70, 22); ren:SetPoint("RIGHT", del, "LEFT", -4, 0); ren:SetText("Rename")
        row.ren = ren
        local app = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        app:SetSize(64, 22); app:SetPoint("RIGHT", ren, "LEFT", -4, 0); app:SetText("Apply")
        row.app = app

        u.rows[i] = row
    end

    -- paging for > OUTFIT_ROWS sets (collection panel bottom)
    u.prev = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
    u.prev:SetSize(24, 22); u.prev:SetPoint("BOTTOMLEFT", 16, 12); u.prev:SetText("<")
    u.pageText = collPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    u.pageText:SetPoint("BOTTOMLEFT", 44, 18); u.pageText:SetWidth(100); u.pageText:SetJustifyH("CENTER")
    u.next = CreateFrame("Button", nil, collPanel, "UIPanelButtonTemplate")
    u.next:SetSize(24, 22); u.next:SetPoint("BOTTOMLEFT", 148, 12); u.next:SetText(">")

    outfitUI = u
    f.outfitUI = u
    return u
end

local outfitPage = 1
local outfitMaxPages = 1
local function SetOutfitPage(p)
    if p < 1 then p = outfitMaxPages end
    if p > outfitMaxPages then p = 1 end
    outfitPage = p
    Render()
end

function RenderOutfitsMode()
    HideTransmogChrome()
    local u = EnsureOutfitUI()
    u:Show()
    u.save:Show()
    u.prev:Show(); u.next:Show(); u.pageText:Show()
    u.prev:SetScript("OnClick", function() SetOutfitPage(outfitPage - 1) end)
    u.next:SetScript("OnClick", function() SetOutfitPage(outfitPage + 1) end)

    local sets = Outfits()
    counter:SetText(string.format("Sets / Outfits  —  |cff33ff99%d|r saved", #sets))
    SetShownCompat(u.empty, #sets == 0)

    outfitMaxPages = math.max(1, math.ceil(#sets / OUTFIT_ROWS))
    if outfitPage > outfitMaxPages then outfitPage = outfitMaxPages end
    local base = (outfitPage - 1) * OUTFIT_ROWS

    for i = 1, OUTFIT_ROWS do
        local row = u.rows[i]
        local idx = base + i
        local set = sets[idx]
        if set then
            local nslots = 0
            for _ in pairs(set.slots or {}) do nslots = nslots + 1 end
            row.nameText:SetText(string.format("%s  |cff808080(%d slot%s)|r",
                set.name or "(unnamed)", nslots, nslots == 1 and "" or "s"))
            row.app:SetScript("OnClick", function() ApplyOutfit(set) end)
            row.ren:SetScript("OnClick", function()
                -- pass idx as the dialog's data arg so OnShow (fires during _Show)
                -- already has it; assign again after as belt-and-suspenders.
                local p = StaticPopup_Show("LOOMWARDROBE_RENAME_OUTFIT", nil, nil, idx)
                if p then p.data = idx end
            end)
            row.del:SetScript("OnClick", function()
                local p = StaticPopup_Show("LOOMWARDROBE_DELETE_OUTFIT", set.name or "", nil, idx)
                if p then p.data = idx end
            end)
            row:Show()
        else
            row:Hide()
        end
    end
    u.pageText:SetText(string.format("Page %d / %d", outfitPage, outfitMaxPages))
end

-- Grid mouse-wheel paging — routes to the active mode's pager.
function WheelPage(delta)
    if activeCat == CAT_ILLUSIONS then
        SetIllusionPage(delta > 0 and (illusionPage - 1) or (illusionPage + 1))
    elseif activeCat == CAT_OUTFITS then
        SetOutfitPage(delta > 0 and (outfitPage - 1) or (outfitPage + 1))
    else
        SetPage(delta > 0 and (page - 1) or (page + 1))
    end
end

function Render()
    if not f:IsShown() then return end

    -- header counter: "<Slot> — X / Y collected · Account: A / B"
    local have, total = C_AppearanceCollection.GetCollectedCount(activeCat)
    local unionCats = UNION_EXTRA[activeCat]
    if unionCats then
        -- union tabs (Main Hand: 1H+2H, Off Hand: 1H) count their partner categories too
        for _, uc in ipairs(unionCats) do
            local h2, t2 = C_AppearanceCollection.GetCollectedCount(uc)
            have  = (have or 0) + (h2 or 0)
            total = (total or 0) + (t2 or 0)
        end
    end
    local accHave, accTotal = 0, 0
    if C_AppearanceCollection.GetAccountCounts then
        accHave, accTotal = C_AppearanceCollection.GetAccountCounts()
    end
    counter:SetText(string.format("%s  —  |cff33ff99%d|r / %d collected  ·  Account: |cff33ff99%d|r / %d",
        CatName(activeCat), have or 0, total or 0, accHave or 0, accTotal or 0))
    UpdateProgressBar(have, total)   -- Ascension $parentProgress fill (real-cat path)

    UpdateTypeTabs()
    UpdateRail()

    -- Collections-wave pseudo-categories own their own layout entirely (no grid,
    -- no transmog model, no staging footer). They short-circuit BEFORE the icon
    -- grid / Apply-dirty / paging logic that assumes a real transmog category.
    if activeCat == CAT_ILLUSIONS then RenderIllusionsMode() return end
    if activeCat == CAT_OUTFITS   then RenderOutfitsMode()   return end

    -- Apply button reflects dirty count
    local dirty = 0
    for cat in pairs(C_Appearance.GetPendingAppearances()) do
        if C_Appearance.IsSlotDirty(cat) then dirty = dirty + 1 end
    end
    if dirty > 0 then
        applyBtn:SetText("Apply (" .. dirty .. ")")
        applyBtn:Enable()
    else
        applyBtn:SetText("Apply")
        applyBtn:Disable()
    end

    local ids = FilteredIds()

    -- Returning from a pseudo-category: hide its frames + restore transmog chrome
    -- (search/filters/footer + the shared cells' transmog scripts).
    if illusionUI then
        illusionUI:Hide(); illusionUI.note:Hide()
        illusionUI.prev:Hide(); illusionUI.next:Hide(); illusionUI.pageText:Hide(); illusionUI.clear:Hide()
    end
    if outfitUI then
        outfitUI:Hide()
        outfitUI.prev:Hide(); outfitUI.next:Hide(); outfitUI.pageText:Hide()
    end
    RestoreTransmogCellScripts()
    searchBox:Show()
    if (searchBox:GetText() or "") == "" and not searchBox:HasFocus() then searchHint:Show() end
    collectedCB:Show()
    modelsCB:Show()
    sortLabel:Show(); sortDrop:Show()
    progressBar:Show()
    prevBtn:Show(); nextBtn:Show(); pageText:Show()
    applyBtn:Show(); revertBtn:Show(); removeBtn:Show(); hideBtn:Show()

    if ModelsModeActive() then
        RenderModelsMode(ids)
        return
    end
    if previewList then previewList:Hide() end
    dressing:Show()
    undressBtn:Show()
    resetBtn:Show()

    currentMaxPages = math.max(1, math.ceil(#ids / PAGE))
    if page > currentMaxPages then page = currentMaxPages end
    local base = (page - 1) * PAGE
    -- cross-slot search: each tile's "applied"/"staged" ring is judged against its
    -- ORIGIN slot, so resolve serverApp/pendingApp per cell when searching.
    local searching = next(resultOrigin) ~= nil
    local serverApp = (not searching) and C_Appearance.GetAppearanceForCategory(activeCat) or nil
    local pendingApp = (not searching) and C_Appearance.GetPendingAppearance(activeCat) or nil

    for i = 1, PAGE do
        local cell = cells[i]
        local disp = ids[base + i]
        if disp then
            local entry = EntryForDisplay(disp)
            cell.appID = disp
            cell.entry = entry
            -- origin slot for this tile (cross-slot search) or the active tab
            cell.originCat = resultOrigin[disp] or activeCat
            local cellServerApp, cellPendingApp = serverApp, pendingApp
            if searching then
                cellServerApp  = C_Appearance.GetAppearanceForCategory(cell.originCat)
                cellPendingApp = C_Appearance.GetPendingAppearance(cell.originCat)
            end
            -- GetItemIcon ONLY (no string deref): GetItemInfo + the QueryItem warm
            -- (hidden-tooltip SetHyperlink) HARD-CRASH on a custom/uncached appearance item.
            local tex = entry and GetItemIcon and GetItemIcon(entry) or nil
            cell.icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
            local collectedHere = C_AppearanceCollection.IsAppearanceCollected(disp)
            cell.icon:SetDesaturated(not collectedHere)
            cell.icon:SetAlpha(collectedHere and 1 or 0.45)
            -- quality border (qual ships in the catalog rows; no GetItemInfo need)
            local qual = GetItemQuality and GetItemQuality(disp) or nil
            if qual then
                local r, g, b = GetItemQualityColor(qual)
                cell.rim:SetTexture(r or 1, g or 1, b or 1, 1)
                cell.rim:SetAlpha(collectedHere and 0.9 or 0.35)
                cell.rim:Show()
            else
                cell.rim:Hide()
            end
            -- rings: white = staged (wins), gold = currently applied
            local isStaged  = (cellPendingApp ~= nil and disp == cellPendingApp)
            local isApplied = (cellServerApp ~= nil and disp == cellServerApp)
            if isStaged then
                cell.ring:SetVertexColor(1, 1, 1, 1)
                cell.ring:Show()
            elseif isApplied then
                cell.ring:SetVertexColor(1, 0.82, 0, 1)
                cell.ring:Show()
            else
                cell.ring:Hide()
            end
            -- Option B item-tile state border (deployed Transmogrify sheet): staged/
            -- applied -> selected/current-transmogged; else collected/uncollected.
            -- Stays nil (never created) on a sheet-less client, so this whole block
            -- no-ops there and the stock quality-rim path is untouched.
            if cell.stateBorder then
                local st
                if isStaged then        st = "transmog-wardrobe-border-selected"
                elseif isApplied then    st = "transmog-wardrobe-border-current-transmogged"
                elseif collectedHere then st = "transmog-wardrobe-border-collected"
                else                      st = "transmog-wardrobe-border-uncollected"
                end
                if ApplyAtlas(cell.stateBorder, st, false) then
                    cell.stateBorder:Show()
                else
                    cell.stateBorder:Hide()
                end
            end
            cell:Show()
        else
            cell.appID = nil
            cell.entry = nil
            cell.originCat = nil
            cell.ring:Hide()
            cell.rim:Hide()
            if cell.stateBorder then cell.stateBorder:Hide() end
            cell:Hide()
        end
    end

    -- (adjacent-page icon prefetch removed: it called GetItemInfo + QueryItem/SetHyperlink,
    -- which HARD-CRASH on custom appearance items the client item DB lacks. The GetItemIcon
    -- path above resolves icons directly and needs no server warm.)

    pageText:SetText(string.format("Page %d / %d", page, currentMaxPages))
end

-- collections.lua pokes this whenever catalog/collected/state data lands (async).
function LoomWardrobe_OnData()
    filterMemo.sig = nil   -- catalog/collected data changed → re-filter + re-sort
    if f:IsShown() then Render() end
end

-- Light repaint so item icons fill in as GetItemInfo resolves QueryItem'd entries.
local acc = 0
f:SetScript("OnUpdate", function(_, dt)
    if not f:IsShown() then return end
    acc = acc + dt
    if acc >= 0.5 then acc = 0; Render() end
end)

f:SetScript("OnShow", function()
    local s = Settings()
    collectedCB:SetChecked(s.collectedOnly and true or false)
    modelsCB:SetChecked(s.previewModels and true or false)
    SyncSortDropdown()   -- SavedVariables land after file load; re-read sortMode
    -- delta check (count,fnv32 from the SavedVariables-seeded cache) instead of
    -- the old unconditional full-snapshot request
    C_AppearanceCollection.SendCollectedDeltaCheck()
    C_AppearanceCollection.StartBackgroundPrefetch()
    -- LoomRestore hides the footer commit buttons; re-show them on every open so
    -- a hub dock→undock cycle can't strand the UI without Apply/Revert.
    -- (dressing is re-shown by RefreshModel; previewList/undress/reset by Render.)
    applyBtn:Show()
    revertBtn:Show()
    removeBtn:Show()
    hideBtn:Show()
    SelectCategory(activeCat)
    RefreshModel()
end)

-- ── Loom Hub embedding (shared helper lives in LoomHub) ──────────────────────
function f:LoomEmbed(host)
    -- GenericEmbed reparents (SetParent) then Shows us. The Show fires our OnShow,
    -- which already requests collected + catalog and re-seats the model — so we do
    -- NOT re-send here (a second burst of self-whispers in the same tick is exactly
    -- what the 3.3.5 client drops, which left the catalog stuck at "0 / 0").
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close }) end
    -- Reparenting blanks the DressUpModel; OnShow's RefreshModel ran *before* the
    -- final reparent settled in some embed paths, so re-seat it once more here.
    -- pcall: a throw must NOT strand a shown-but-untracked frame in the hub.
    pcall(function()
        RefreshModel()
        -- Footer re-show also lives here for the OnShow-didn't-fire embed path
        -- (frame already shown when embedded after a LoomRestore hid the footer).
        applyBtn:Show()
        revertBtn:Show()
        removeBtn:Show()
        hideBtn:Show()
        -- Belt-and-suspenders: if OnShow didn't fire (frame was already shown when
        -- embedded), still ensure the active category is requested + rendered.
        if not f:IsShown() then return end
        if C_AppearanceCollection and C_AppearanceCollection.ApplyCategoryFilter then
            C_AppearanceCollection.ApplyCategoryFilter(activeCat)
        end
        Render()
    end)
end
function f:LoomRestore()
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    -- Belt-and-suspenders: also hide the 3D model + footer (the most likely things
    -- to render above another panel). The category buttons/cells hide with the
    -- parent f:Hide() inside GenericRestore and are re-driven by SelectCategory.
    if dressing then dressing:Hide() end
    if previewList then previewList:Hide() end
    if undressBtn then undressBtn:Hide() end
    if resetBtn then resetBtn:Hide() end
    if dollButtons then for _, b in ipairs(dollButtons) do b:Hide() end end
    if applyBtn then applyBtn:Hide() end
    if revertBtn then revertBtn:Hide() end
    if removeBtn then removeBtn:Hide() end
    if hideBtn then hideBtn:Hide() end
    if progressBar then progressBar:Hide() end
    -- collections-wave pseudo-category frames (their floating prev/next/page/clear
    -- live on f, not the child frame, so hide them explicitly too).
    if illusionUI then
        illusionUI:Hide()
        illusionUI.prev:Hide(); illusionUI.next:Hide(); illusionUI.pageText:Hide(); illusionUI.clear:Hide()
    end
    if outfitUI then
        outfitUI:Hide()
        outfitUI.prev:Hide(); outfitUI.next:Hide(); outfitUI.pageText:Hide()
    end
end

-- ── entry point ──────────────────────────────────────────────────────────────
-- Global opener so the Loom Hub nav entry (fn = "LoomToggleWardrobe") and any
-- other addon can create/toggle the panel. The frame itself is built at file
-- load (LoomWardrobeFrame is already a global), so the Hub's normal embed path
-- (frame = "LoomWardrobeFrame" -> f:LoomEmbed) is what actually runs; this fn is
-- only the create-if-missing fallback + the standalone /slash toggle.
function LoomToggleWardrobe()
    if f:IsShown() then f:Hide() else f:Show() end
    return true   -- pcall'd by the Hub; a truthy return signals "launched"
end

SLASH_LOOMWARDROBE1 = "/wardrobe"
SLASH_LOOMWARDROBE2 = "/xmog"
SlashCmdList["LOOMWARDROBE"] = LoomToggleWardrobe
