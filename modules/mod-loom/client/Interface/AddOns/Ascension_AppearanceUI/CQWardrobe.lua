--[[ CoffingQuest Wardrobe — nuclear rebuild 2026-07-04, refined 2026-07-05.

     Ground-zero replacement for the ported Ascension AppearanceUI (which rendered
     every grid cell as a DressUpModel -> grey silhouettes). Per the user: the grid
     shows flat ITEM ICONS; a single 3D player model on the LEFT previews the item
     (TryOn) when you browse a slot's appearances.

     Backend = the PROVEN !LoomShim C_AppearanceCollection / C_Appearance API (opcodes
     2000-2005 over LoomNet). Per-appearance data: C_AppearanceCollection.GetAppearanceGridInfo
     -> (itemEntry, quality, collected, name). Icon = GetItemIcon(itemEntry).

     TAB MODEL (2026-07-05):
       * Weapon slots merged the way retail/Ascension present them:
           "Main Hand" = MH(21) + one-hand(13) + two-hand(17)
           "Off Hand"  = OH(22) + shield(14) + held(23) + one-hand(13) + two-hand(17)
         (standalone One-Hand / Two-Hand / Shield / Held-in-off-hand tabs removed).
       * "Illusions" tab (2026-07-05): weapon-enchant glows, driven by the EXISTING
         C_Illusion API + LoomWardrobeIllusionsAPI catalog + the CS/SS 2005 vendor
         (C_Appearance.IsIllusionOwned / GetIllusionCost / BuyIllusion). Click an owned
         illusion to apply it to the chosen weapon slot; click a locked one to buy it.
]]

local GOLD = { 1.0, 0.82, 0.0 }

local COLS, ROWS = 6, 3
local PER_PAGE = COLS * ROWS
local CELL = 92
local CELL_GAP = 6

-- Tab layout. `cats` = server category ids this tab unions; `primary` = the category
-- whose equip slot a pick stages onto (defaults cats[1]). `illusions` = the special
-- weapon-enchant grid (no appearance categories).
local TABS = {
    { label = "Head",      icon = "INV_Helmet_03",           nav = "head",          cats = { 1 } },
    { label = "Shoulder",  icon = "INV_Shoulder_02",         nav = "shoulder",      cats = { 3 } },
    { label = "Back",      icon = "INV_Misc_Cape_18",        nav = "back",          cats = { 16 } },
    { label = "Chest",     icon = "INV_Chest_Chain",         nav = "chest",         cats = { 5 } },
    { label = "Shirt",     icon = "INV_Shirt_01",            nav = "shirt",         cats = { 4 } },
    { label = "Tabard",    icon = "INV_Shirt_GuildTabard_01", nav = "tabard",       cats = { 19 } },
    { label = "Wrist",     icon = "INV_Bracer_07",           nav = "wrist",         cats = { 9 } },
    { label = "Hands",     icon = "INV_Gauntlets_05",        nav = "hands",         cats = { 10 } },
    { label = "Waist",     icon = "INV_Belt_07",             nav = "waist",         cats = { 6 } },
    { label = "Legs",      icon = "INV_Pants_02",            nav = "legs",          cats = { 7 } },
    { label = "Feet",      icon = "INV_Boots_Chain_03",      nav = "feet",          cats = { 8 } },
    { label = "Main Hand", icon = "INV_Sword_27",            nav = "mainhand",      cats = { 21, 13, 17 }, primary = 21 },
    { label = "Off Hand",  icon = "INV_Shield_04",           nav = "secondaryhand", cats = { 22, 14, 23, 13, 17 }, primary = 22 },
    { label = "Ranged",    icon = "INV_Weapon_Bow_07",       nav = "ranged",        cats = { 15 } },
    { label = "Illusions", icon = "Spell_Fire_FlameBlades",  nav = "enchant",       cats = {}, illusions = true },
}
for _, t in ipairs(TABS) do t.primary = t.primary or t.cats[1] end

-- Illusion weapon slots (matches !LoomShim ILLUSION_EQSLOTS + server validation).
local ILLUSION_SLOTS = { { 15, "Main Hand" }, { 16, "Off Hand" }, { 17, "Ranged" } }
local function slotName(s) for _, e in ipairs(ILLUSION_SLOTS) do if e[1] == s then return e[2] end end return "?" end

-- Resolve a grid cell's icon. displayID (the appearanceID) is the reliable key:
-- LoomWardrobeItemsAPI.FindIcon maps it straight from ItemDisplayInfo.dbc, which
-- covers CoffingQuest custom appearances the client Item.dbc lacks. Fall back to
-- the stock GetItemIcon(entry) for anything the icon DB is missing.
local function safeIcon(displayID, entry)
    local wapi = LoomWardrobeItemsAPI
    if wapi and wapi.FindIcon and displayID then
        local tex = wapi.FindIcon(displayID)
        if tex then return tex end
    end
    if entry then
        local ok, tex = pcall(GetItemIcon, entry)
        if ok and tex then return tex end
    end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- ── module state ──────────────────────────────────────────────────────────────
local frame, model
local grid = {}
local slotTabs = {}
local slotChooser = {}      -- illusion weapon-slot buttons (shown only in illusions mode)
local activeTab
local illusionSlot = 15     -- weapon slot an illusion applies to (default main hand)
local page = 1
local searchText = ""
local counterFS, pageFS, titleFS
local built = false

-- Armor-type filter (per-slot sort by Cloth/Leather/Mail/Plate). nil = All.
local armorFilter = nil
local armorFilterBtns = {}
-- Slots whose appearances vary by armor type (skip Shirt(4)/Tabard(19) = always cloth/misc,
-- and all weapon/illusion slots). A tab is armor-filterable iff its primary is one of these.
local ARMOR_FILTER_CATS = { [1]=true,[3]=true,[5]=true,[6]=true,[7]=true,[8]=true,[9]=true,[10]=true,[16]=true }
local function tabIsArmor(tab) return tab and not tab.illusions and ARMOR_FILTER_CATS[tab.primary] end

local function filteredIDs()
    local C = C_AppearanceCollection
    if not (C and activeTab) then return {} end
    local seen, out = {}, {}
    local needle = (searchText ~= "") and searchText:lower() or nil
    local wapi = LoomWardrobeItemsAPI
    local af = (armorFilter and tabIsArmor(activeTab)) and armorFilter or nil
    for _, catID in ipairs(activeTab.cats) do
        local ids = C.GetCategoryAppearanceIDs and C.GetCategoryAppearanceIDs(catID) or nil
        if ids then
            for _, appId in ipairs(ids) do
                if not seen[appId] then
                    seen[appId] = true
                    local ok = true
                    if af then
                        local at = wapi and wapi.FindArmorType and wapi.FindArmorType(appId)
                        ok = (at == af)
                    end
                    if ok and needle then
                        local _, _, _, name = C.GetAppearanceGridInfo(catID, appId)
                        ok = name and name:lower():find(needle, 1, true) and true or false
                    end
                    if ok then out[#out + 1] = appId end
                end
            end
        end
    end
    return out
end

-- ── illusions grid ────────────────────────────────────────────────────────────
local function RedrawIllusions()
    local api = LoomWardrobeIllusionsAPI
    local list = (api and api.GetAll and api.GetAll()) or {}
    for _, b in ipairs(slotChooser) do
        b:Show()
        if b._slot == illusionSlot then b.sel:Show() else b.sel:Hide() end
    end
    local A = C_Appearance
    if counterFS then
        local owned = 0
        if A and A.IsIllusionOwned then for _, il in ipairs(list) do if A.IsIllusionOwned(il.id) then owned = owned + 1 end end end
        counterFS:SetText(("Collected  |cffffd200%d|r / %d"):format(owned, #list))
    end
    local n = #list
    local maxPage = math.max(1, math.ceil(n / PER_PAGE))
    if page > maxPage then page = maxPage end
    if page < 1 then page = 1 end
    if pageFS then pageFS:SetText(("Page %d / %d"):format(page, maxPage)) end
    local base = (page - 1) * PER_PAGE
    for i = 1, PER_PAGE do
        local cell = grid[i]
        local il = list[base + i]
        if il then
            cell.illusion, cell.illusionData = il.id, il
            cell.appId, cell.entry = nil, nil
            cell.icon:SetTexture(il.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            cell.icon:Show()
            local owned = A and A.IsIllusionOwned and A.IsIllusionOwned(il.id)
            local active = C_Illusion and C_Illusion.GetActiveIllusion and (C_Illusion.GetActiveIllusion(illusionSlot) == il.id)
            if active then cell.border:SetVertexColor(1.0, 0.82, 0.0)       -- gold = applied to this slot
            elseif owned then cell.border:SetVertexColor(0.2, 0.7, 1.0)     -- blue = owned
            else cell.border:SetVertexColor(0.32, 0.32, 0.32) end           -- grey = locked
            cell.border:Show()
            if owned then cell.check:Show() else cell.check:Hide() end
            cell:Show()
        else
            cell.illusion, cell.illusionData, cell.appId, cell.entry = nil, nil, nil, nil
            cell.icon:Hide(); cell.border:Hide(); cell.check:Hide(); cell:Hide()
        end
    end
end

-- ── redraw ────────────────────────────────────────────────────────────────────
local function Redraw()
    if not (frame and frame:IsShown()) then return end
    -- slot-tab highlight (shared)
    for _, t in ipairs(slotTabs) do
        if t._tab == activeTab then t.sel:Show() else t.sel:Hide() end
    end
    if activeTab and activeTab.illusions then RedrawIllusions(); return end
    for _, b in ipairs(slotChooser) do b:Hide() end

    -- armor-type filter buttons: shown only on armor slots; highlight the active one
    local showAF = tabIsArmor(activeTab)
    for _, b in ipairs(armorFilterBtns) do
        if showAF then
            b:Show()
            if b._val == armorFilter then b:LockHighlight() else b:UnlockHighlight() end
        else
            b:Hide()
        end
    end

    local C = C_AppearanceCollection
    if not C then return end
    local primary = activeTab and activeTab.primary

    local have, total = 0, 0
    if C.GetCollectedCount and activeTab then
        for _, catID in ipairs(activeTab.cats) do
            local h, t2 = C.GetCollectedCount(catID)
            have = have + (h or 0); total = total + (t2 or 0)
        end
    end
    if counterFS then counterFS:SetText(("Collected  |cffffd200%d|r / %d"):format(have, total)) end

    local ids = filteredIDs()
    local n = #ids
    local maxPage = math.max(1, math.ceil(n / PER_PAGE))
    if page > maxPage then page = maxPage end
    if page < 1 then page = 1 end
    if pageFS then pageFS:SetText(("Page %d / %d"):format(page, maxPage)) end

    local base = (page - 1) * PER_PAGE
    for i = 1, PER_PAGE do
        local cell = grid[i]
        local appId = ids[base + i]
        if appId then
            local entry, quality, collected = C.GetAppearanceGridInfo(primary, appId)
            cell.appId = appId; cell.entry = entry; cell.illusion = nil
            cell.icon:SetTexture(safeIcon(appId, entry))
            cell.icon:Show()
            local r, g, b = 0.4, 0.4, 0.4
            if quality and GetItemQualityColor then
                local qr, qg, qb = GetItemQualityColor(quality)
                if qr then r, g, b = qr, qg, qb end
            end
            cell.border:SetVertexColor(r, g, b); cell.border:Show()
            if collected then cell.check:Show() else cell.check:Hide() end
            cell:Show()
        else
            cell.appId, cell.entry, cell.illusion = nil, nil, nil
            cell.icon:Hide(); cell.border:Hide(); cell.check:Hide(); cell:Hide()
        end
    end
end

local function SelectTab(tab)
    activeTab = tab
    page = 1
    armorFilter = nil   -- a filter from one slot must not carry into the next
    local C = C_AppearanceCollection
    if tab.illusions then
        -- illusion state + vendor data arrive on login / SS pushes; nothing to request here.
        Redraw(); return
    end
    if C then
        if C.ApplyCategoryFilter then pcall(C.ApplyCategoryFilter, tab.primary, searchText, nil, nil) end
        if C.RequestCategory then
            for _, catID in ipairs(tab.cats) do
                if catID ~= tab.primary then pcall(C.RequestCategory, catID) end
            end
        end
    end
    Redraw()
end

local function PreviewAppearance(cell)
    if not cell or not cell.appId then return end
    if model and cell.entry then pcall(model.TryOn, model, cell.entry) end
    local A = C_Appearance
    if A and A.SetPendingAppearance and activeTab then
        pcall(A.SetPendingAppearance, activeTab.primary, cell.appId)
    end
end

local function ClickIllusion(cell)
    if not cell or not cell.illusion then return end
    local A = C_Appearance
    local owned = A and A.IsIllusionOwned and A.IsIllusionOwned(cell.illusion)
    if owned then
        if C_Illusion and C_Illusion.SetIllusion then pcall(C_Illusion.SetIllusion, illusionSlot, cell.illusion) end
    else
        if A and A.BuyIllusion then pcall(A.BuyIllusion, cell.illusion) end
    end
end

-- ── build the window ──────────────────────────────────────────────────────────
local function Build()
    if built then return end
    built = true

    frame = CreateFrame("Frame", "CQWardrobeFrame", UIParent)
    frame:SetSize(1080, 620)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:Hide()
    -- Ascension wardrobe chrome: the authentic transmog backdrop (Interface\FrameGeneral\UI-Background-Rock,
    -- the exact texture Ascension's AppearanceUI uses), laid addon-local at
    -- Ascension_AppearanceUI\assets\Interface\FrameGeneral\UI-Background-Rock.blp so it always loads. A dark base
    -- fill sits underneath as a guaranteed fallback if the rock texture is ever absent.
    local base = frame:CreateTexture(nil, "BACKGROUND")
    base:SetTexture("Interface\\AddOns\\!LoomShim\\assets\\synastria\\white8x8")
    base:SetAllPoints(frame); base:SetVertexColor(0.05, 0.055, 0.08, 0.97)
    local bg = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    bg:SetTexture("Interface\\AddOns\\Ascension_AppearanceUI\\assets\\Interface\\FrameGeneral\\UI-Background-Rock")
    bg:SetAllPoints(frame); bg:SetVertexColor(0.72, 0.72, 0.78, 1)
    if bg.SetHorizTile then bg:SetHorizTile(true); bg:SetVertTile(true) end
    frame:SetBackdrop({ edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, edgeSize = 32,
                        insets = { left = 11, right = 12, top = 12, bottom = 11 } })

    local banner = frame:CreateTexture(nil, "ARTWORK")
    banner:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    banner:SetSize(256, 64); banner:SetPoint("TOP", frame, "TOP", 0, 12)
    titleFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    titleFS:SetPoint("TOP", banner, "TOP", 0, -14); titleFS:SetText("Wardrobe"); titleFS:SetTextColor(unpack(GOLD))

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)
    if UISpecialFrames then table.insert(UISpecialFrames, "CQWardrobeFrame") end

    local disTmog = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    disTmog:SetSize(130, 22); disTmog:SetPoint("TOPLEFT", 16, -14); disTmog:SetText("Disable Transmog")
    disTmog:SetScript("OnClick", function(self) self._off = not self._off; self:SetText(self._off and "Enable Transmog" or "Disable Transmog") end)
    local disSpell = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    disSpell:SetSize(140, 22); disSpell:SetPoint("LEFT", disTmog, "RIGHT", 6, 0); disSpell:SetText("Disable Spell Visuals")
    disSpell:SetScript("OnClick", function(self) self._off = not self._off; self:SetText(self._off and "Enable Spell Visuals" or "Disable Spell Visuals") end)

    -- LEFT: player paperdoll model + Save Outfit
    local left = CreateFrame("Frame", nil, frame)
    left:SetPoint("TOPLEFT", 16, -48); left:SetSize(336, 540)
    local leftBg = left:CreateTexture(nil, "BACKGROUND")
    leftBg:SetTexture("Interface\\AddOns\\!LoomShim\\assets\\synastria\\white8x8")
    leftBg:SetAllPoints(left); leftBg:SetVertexColor(0.03, 0.035, 0.05, 0.85)
    local save = CreateFrame("Button", nil, left, "UIPanelButtonTemplate")
    save:SetSize(160, 24); save:SetPoint("TOP", 0, -8); save:SetText("Save Outfit")
    save:SetScript("OnClick", function() if StaticPopup_Show then StaticPopup_Show("CONFIRM_SAVE_APPEARANCE_OUTFIT") end end)
    model = CreateFrame("DressUpModel", "CQWardrobeModel", left)
    model:SetPoint("TOPLEFT", 8, -40); model:SetPoint("BOTTOMRIGHT", -8, 12)
    model:SetUnit("player"); model:EnableMouse(true); model._rot = 0
    model:SetScript("OnMouseDown", function(self) self._dragging = true; self._lastX = GetCursorPosition() end)
    model:SetScript("OnMouseUp", function(self) self._dragging = false end)
    model:SetScript("OnUpdate", function(self)
        if self._dragging then
            local x = GetCursorPosition(); local dx = (x - (self._lastX or x)); self._lastX = x
            self._rot = self._rot + dx * 0.02; self:SetRotation(self._rot)
        end
    end)

    -- slot-type icon row (the TABS)
    local SLOT_ROW_X, SLOT_ROW_Y = 372, -48
    local SICON = 30
    for i, tab in ipairs(TABS) do
        local t = CreateFrame("Button", nil, frame)
        t:SetSize(SICON, SICON)
        t:SetPoint("TOPLEFT", frame, "TOPLEFT", SLOT_ROW_X + (i - 1) * (SICON + 4), SLOT_ROW_Y)
        t._tab = tab
        local ic = t:CreateTexture(nil, "ARTWORK")
        ic:SetAllPoints()
        -- Ascension transmog slot art (Interface\Transmogrify\Transmogrify, in patch-t). Guard on
        -- GetAtlasInfo so an unresolved key degrades to the stock inventory icon instead of blanking.
        local navKey = tab.nav and ("transmog-nav-slot-" .. tab.nav)
        if navKey and ic.SetAtlas and GetAtlasInfo and GetAtlasInfo(navKey) then
            ic:SetAtlas(navKey, false)
        else
            ic:SetTexture("Interface\\Icons\\" .. tostring(tab.icon)); ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
        local sel = t:CreateTexture(nil, "OVERLAY")
        sel:SetPoint("TOPLEFT", -3, 3); sel:SetPoint("BOTTOMRIGHT", 3, -3)
        if sel.SetAtlas and GetAtlasInfo and GetAtlasInfo("transmog-nav-slot-selected") then
            sel:SetAtlas("transmog-nav-slot-selected", false)
        else
            sel:SetTexture("Interface\\Buttons\\UI-ActionButton-Border"); sel:SetBlendMode("ADD"); sel:SetVertexColor(1, 0.82, 0, 0.9)
        end
        sel:Hide(); t.sel = sel
        t:SetScript("OnClick", function(self) SelectTab(self._tab) end)
        t:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOM"); GameTooltip:SetText(self._tab.label, unpack(GOLD)); GameTooltip:Show() end)
        t:SetScript("OnLeave", function() GameTooltip:Hide() end)
        slotTabs[i] = t
    end

    -- illusion weapon-slot chooser (hidden unless the Illusions tab is active)
    for i, e in ipairs(ILLUSION_SLOTS) do
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(90, 22)
        b:SetPoint("TOPLEFT", frame, "TOPLEFT", SLOT_ROW_X + (i - 1) * 96, SLOT_ROW_Y - 34)
        b:SetText(e[2]); b._slot = e[1]
        local sel = b:CreateTexture(nil, "OVERLAY")
        sel:SetPoint("TOPLEFT", -2, 2); sel:SetPoint("BOTTOMRIGHT", 2, -2)
        sel:SetTexture("Interface\\Buttons\\UI-ActionButton-Border"); sel:SetBlendMode("ADD")
        sel:SetVertexColor(1, 0.82, 0, 0.9); sel:Hide(); b.sel = sel
        b:SetScript("OnClick", function(self) illusionSlot = self._slot; Redraw() end)
        b:Hide()
        slotChooser[i] = b
    end

    -- search + counter
    local search = CreateFrame("EditBox", "CQWardrobeSearch", frame, "InputBoxTemplate")
    search:SetSize(200, 20); search:SetPoint("TOPLEFT", frame, "TOPLEFT", SLOT_ROW_X, SLOT_ROW_Y - 40)
    search:SetAutoFocus(false)
    search:SetScript("OnTextChanged", function(self) searchText = (self:GetText() or ""):trim(); page = 1; Redraw() end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local searchLbl = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    searchLbl:SetPoint("BOTTOMLEFT", search, "TOPLEFT", 0, 1); searchLbl:SetText("Search")
    counterFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    counterFS:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, SLOT_ROW_Y - 40); counterFS:SetJustifyH("RIGHT")

    -- armor-type filter row (All / Cloth / Leather / Mail / Plate) — shown only on armor slots
    local AF_DEFS = { { nil, "All" }, { 1, "Cloth" }, { 2, "Leather" }, { 3, "Mail" }, { 4, "Plate" } }
    for i, def in ipairs(AF_DEFS) do
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(58, 18)
        b:SetPoint("TOPLEFT", frame, "TOPLEFT", SLOT_ROW_X + 214 + (i - 1) * 60, SLOT_ROW_Y - 40)
        b:SetText(def[2])
        b._val = def[1]
        b:SetScript("OnClick", function(self) armorFilter = self._val; page = 1; Redraw() end)
        b:Hide()
        armorFilterBtns[i] = b
    end

    -- ICON GRID (6x3)
    local gridTop = SLOT_ROW_Y - 74
    local gridX = SLOT_ROW_X
    for i = 1, PER_PAGE do
        local col = (i - 1) % COLS
        local row = math.floor((i - 1) / COLS)
        local cell = CreateFrame("Button", nil, frame)
        cell:SetSize(CELL, CELL)
        cell:SetPoint("TOPLEFT", frame, "TOPLEFT", gridX + col * (CELL + CELL_GAP), gridTop - row * (CELL + CELL_GAP))
        local border = cell:CreateTexture(nil, "BACKGROUND")
        border:SetPoint("TOPLEFT", -2, 2); border:SetPoint("BOTTOMRIGHT", 2, -2)
        border:SetTexture("Interface\\AddOns\\!LoomShim\\assets\\synastria\\white8x8")
        border:SetVertexColor(0.4, 0.4, 0.4); border:Hide(); cell.border = border
        local icon = cell:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("TOPLEFT", 3, -3); icon:SetPoint("BOTTOMRIGHT", -3, 3)
        icon:SetTexCoord(0.07, 0.93, 0.07, 0.93); icon:Hide(); cell.icon = icon
        local check = cell:CreateTexture(nil, "OVERLAY")
        check:SetSize(22, 22); check:SetPoint("BOTTOMRIGHT", -2, 2)
        check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready"); check:Hide(); cell.check = check
        local hl = cell:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(icon); hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square"); hl:SetBlendMode("ADD")
        cell:SetScript("OnClick", function(self)
            if self.illusion then ClickIllusion(self) else PreviewAppearance(self) end
        end)
        cell:SetScript("OnEnter", function(self)
            if self.illusion then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(self.illusionData and self.illusionData.name or ("Illusion #" .. tostring(self.illusion)), 1, 1, 1)
                local A = C_Appearance
                local owned = A and A.IsIllusionOwned and A.IsIllusionOwned(self.illusion)
                if owned then
                    GameTooltip:AddLine("Owned — click to apply to " .. slotName(illusionSlot), 0.4, 0.8, 1.0)
                else
                    local cost = (A and A.GetIllusionCost and A.GetIllusionCost()) or 0
                    GameTooltip:AddLine(("Locked — click to buy (%d Realm Coins)"):format(cost), 0.9, 0.7, 0.3)
                end
                GameTooltip:Show(); return
            end
            if not self.appId then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local C2 = C_AppearanceCollection
            local entry, quality, collected, name
            local primary = activeTab and activeTab.primary
            if C2 and C2.GetAppearanceGridInfo then entry, quality, collected, name = C2.GetAppearanceGridInfo(primary, self.appId) end
            local r, g, b = 1, 1, 1
            if quality and GetItemQualityColor then local qr, qg, qb = GetItemQualityColor(quality); if qr then r, g, b = qr, qg, qb end end
            GameTooltip:SetText(name or ("Appearance #" .. tostring(self.appId)), r, g, b)
            if collected then GameTooltip:AddLine("You've collected this appearance", 0.6, 0.4, 1.0)
            else GameTooltip:AddLine("You have not collected this appearance", 0.7, 0.3, 0.3) end
            GameTooltip:Show()
        end)
        cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
        grid[i] = cell
    end

    -- page controls
    local prev = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    prev:SetSize(28, 24); prev:SetPoint("BOTTOM", frame, "BOTTOM", -60, 40); prev:SetText("<")
    prev:SetScript("OnClick", function() page = page - 1; Redraw() end)
    pageFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    pageFS:SetPoint("BOTTOM", frame, "BOTTOM", 0, 44)
    local nextb = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    nextb:SetSize(28, 24); nextb:SetPoint("BOTTOM", frame, "BOTTOM", 60, 40); nextb:SetText(">")
    nextb:SetScript("OnClick", function() page = page + 1; Redraw() end)

    -- Apply / Clear (transmog commit — appearance tabs only)
    local apply = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    apply:SetSize(120, 26); apply:SetPoint("BOTTOMRIGHT", -20, 14); apply:SetText("Apply")
    apply:SetScript("OnClick", function() local A = C_Appearance; if A and A.ApplyPendingAppearances then pcall(A.ApplyPendingAppearances) end end)
    local clear = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    clear:SetSize(120, 26); clear:SetPoint("RIGHT", apply, "LEFT", -8, 0); clear:SetText("Clear")
    clear:SetScript("OnClick", function()
        local A = C_Appearance
        if A and A.ClearPendingAppearances then pcall(A.ClearPendingAppearances) end
        if model then model:SetUnit("player") end
        Redraw()
    end)

    -- redraw on any appearance data push OR illusion vendor/state push
    local C = C_AppearanceCollection
    if C and C.OnDataUpdate then C.OnDataUpdate(function() if frame:IsShown() then Redraw() end end) end
    if C_Appearance and C_Appearance.OnIllusionsCollectedUpdate then
        C_Appearance.OnIllusionsCollectedUpdate(function() if frame:IsShown() and activeTab and activeTab.illusions then Redraw() end end)
    end
end

-- ── open / toggle ─────────────────────────────────────────────────────────────
local function Open()
    Build()
    frame:Show()
    if model then model:SetUnit("player") end
    local C = C_AppearanceCollection
    if C then
        if C.StartBackgroundPrefetch then pcall(C.StartBackgroundPrefetch) end
        if C.SendCollectedDeltaCheck then pcall(C.SendCollectedDeltaCheck) end
    end
    if not activeTab then SelectTab(TABS[1]) else SelectTab(activeTab) end
    Redraw()
end

local function Toggle()
    Build()
    if frame:IsShown() then frame:Hide() else Open() end
end

function LoomOpenAscensionWardrobe() Open() end
CoffingQuest_ToggleWardrobe = Toggle

SLASH_CQWARDROBE1 = "/wardrobe"
SLASH_CQWARDROBE2 = "/xmog"
SLASH_CQWARDROBE3 = "/collections"
SLASH_CQWARDROBE4 = "/awardrobe"
SLASH_CQWARDROBE5 = "/transmog2"
SlashCmdList["CQWARDROBE"] = Toggle

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Wardrobe|r loaded — /wardrobe")
