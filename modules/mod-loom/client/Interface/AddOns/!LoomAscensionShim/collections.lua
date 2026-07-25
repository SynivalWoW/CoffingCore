--[[ !LoomAscensionShim/collections.lua

     Client reconstruction of Ascension's appearance-collection (wardrobe) C_
     APIs (C_AppearanceCollection / C_Appearance), backed by the mod-loom server
     over LoomNet. The server derives the catalog from item_template and tracks
     account ownership; here we hold the static slot structure, cache the
     server data, and derive names/icons/models from the item entry client-side.

     appearanceID == item displayID (the server de-dups the catalog by it).
]]

local PAGE_SIZE = 16  -- appearances per wardrobe page (tune to the model grid)

-- Visible transmog slots → (name, Interface\Icons icon). categoryID = the
-- item InventoryType the server groups by.
local SLOT_INFO = {
    [1]  = { "Head",      "INV_Helmet_03" },
    [3]  = { "Shoulder",  "INV_Shoulder_02" },
    [5]  = { "Chest",     "INV_Chest_Chain" },
    [20] = { "Robe",      "INV_Chest_Cloth_17" },
    [6]  = { "Waist",     "INV_Belt_07" },
    [7]  = { "Legs",      "INV_Pants_02" },
    [8]  = { "Feet",      "INV_Boots_Chain_03" },
    [9]  = { "Wrist",     "INV_Bracer_07" },
    [10] = { "Hands",     "INV_Gauntlets_05" },
    [16] = { "Back",      "INV_Misc_Cape_18" },
    [13] = { "One-Hand",  "INV_Sword_27" },
    [17] = { "Two-Hand",  "INV_Sword_04" },
    [21] = { "Main Hand", "INV_Sword_27" },
    [22] = { "Off Hand",  "INV_Sword_27" },
    [14] = { "Shield",    "INV_Shield_04" },
    [15] = { "Ranged",    "INV_Weapon_Bow_07" },
    [19] = { "Tabard",    "INV_Shirt_GuildTabard_01" },
    [4]  = { "Shirt",     "INV_Shirt_01" },
}

-- ── caches ───────────────────────────────────────────────────────────────────
local collected = {}            -- [displayID] = true
local collectedCount = 0
local catalog = {}              -- [categoryID] = { ids = {displayID,...}, info = {[displayID]={entry,quality}} }
local activeCategory = nil
local pending = {}              -- [categoryID] = displayID

-- ── data fetch (LoomNet) — PAGED ─────────────────────────────────────────────
-- The server streams a category in small pages ("<cat>,<page>" request -> reply
-- "<cat>,<page>,<total>|..."). Big categories were one ~130-frame burst the 3.3.5
-- client silently dropped, leaving the slot stuck at "0 / 0" forever. Paging means
-- a dropped page is a cheap, self-healing re-fetch.
local function sendCatPage(catID)
    local c = catalog[catID]
    if not c then return end
    c._reqAt = GetTime()
    LoomNet.send(LoomNet.CS.REQUEST_APPEARANCE_CATALOG, tostring(catID) .. "," .. tostring(c._next or 0))
end

local function requestCatalog(catID)
    local c = catalog[catID]
    if c and not c._pending then return end            -- already fully loaded
    if c and c._pending then
        if (GetTime() - (c._reqAt or 0)) < 5 then return end  -- in-flight, not stale yet
        sendCatPage(catID)                              -- stale: re-poke the current page
        return
    end
    catalog[catID] = { ids = {}, info = {}, _pending = true, _next = 0 }
    sendCatPage(catID)
end

LoomNet.on(LoomNet.SS.SEND_APPEARANCE_CATALOG, function(body)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cff888888[DEBUG AC2]|r SEND_APPEARANCE_CATALOG body=" .. tostring(body))
    end
    -- paged "<cat>,<page>,<total>|..." or extended "<cat>,<page>,<flags>,<total>|..." or legacy "<cat>|..."
    local catStr, page, total, rest = body:match("^(%d+),(%d+),(%d+)|(.*)$")
    local paged = catStr ~= nil
    if not paged then
        -- Extended 4-field: "<cat>,<page>,<flags>,<total>|..."
        local a, b, c, d
        a, b, c, d, rest = body:match("^(%d+),(%d+),(%d+),(%d+)|(.*)$")
        if a then
            paged = true
            catStr, page, total = a, b, d
        else
            catStr, rest = body:match("^(%d+)|(.*)$")
        end
    end
    if not catStr then return end
    local catID = tonumber(catStr)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff888888[DEBUG AC2]|r parse catID=%d paged=%s page=%s total=%s", catID or -1, tostring(paged), tostring(page), tostring(total)))
    end

    local entry = catalog[catID]
    if not entry or not paged then
        entry = { ids = {}, info = {}, _pending = paged, _next = 0, _recv = 0, _seen = {} }
        catalog[catID] = entry
    end

    if paged then
        page  = tonumber(page)
        total = tonumber(total) or 0
        entry._seen = entry._seen or {}
        if entry._seen[page] then return end        -- duplicate page (late reply / re-poke)
        entry._seen[page] = true
    end

    -- Count RAW rows received (matching how the server counts `total`), but dedup the
    -- stored ids by displayID (many item_template entries share one displayID).
    local recv = 0
    for piece in string.gmatch(rest or "", "([^;]+)") do
        local disp, item, qual = piece:match("(%d+),(%d+),(%d+)")
        if disp then
            recv = recv + 1
            disp = tonumber(disp)
            if not entry.info[disp] then
                table.insert(entry.ids, disp)
                entry.info[disp] = { entry = tonumber(item), quality = tonumber(qual) }
            end
        end
    end

    if paged then
        entry._recv = (entry._recv or 0) + recv
        entry._next = page + 1
        -- Complete when all RAW rows are in (deterministic; immune to displayID dedup),
        -- or when a page yields no rows at all (safety net so we never loop forever).
        if entry._recv >= total or recv == 0 then
            entry._pending = false
        else
            sendCatPage(catID)
        end
    else
        entry._pending = false
    end

    if catID == activeCategory then
        local col = AppearanceWardrobeFrame and AppearanceWardrobeFrame.Collection
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff888888[DEBUG AC2]|r direct-refresh catID=%d activeCategory=%s col=%s", catID, tostring(activeCategory), tostring(col ~= nil)))
        end
        if col and col:IsShown() and col.RefreshCategory then
            pcall(function() col:RefreshCategory() end)
        end
    end
    if LoomWardrobe_OnData then LoomWardrobe_OnData() end -- CoffingQuest native wardrobe
end)

-- Self-heal: while the active category is still loading, re-poke it every ~2s so a
-- dropped page resumes (requestCatalog's 5s stale-gate throttles the actual resend).
local healFrame = CreateFrame("Frame")
local healAcc = 0
healFrame:SetScript("OnUpdate", function(_, elapsed)
    healAcc = healAcc + elapsed
    if healAcc < 2 then return end
    healAcc = 0
    local c = activeCategory and catalog[activeCategory]
    if c and c._pending then requestCatalog(activeCategory) end
end)

-- "=<id> <id> ..." snapshot (reset+set) | "<id> <id> ..." incremental (merge/add)
LoomNet.on(LoomNet.SS.SEND_APPEARANCE_COLLECTED, function(body)
    if (body or ""):sub(1, 1) == "=" then
        for k in pairs(collected) do collected[k] = nil end
        collectedCount = 0
    end
    local grew = false
    for disp in string.gmatch(body or "", "(%d+)") do
        disp = tonumber(disp)
        if disp and not collected[disp] then
            collected[disp] = true
            collectedCount = collectedCount + 1
            grew = true
        end
    end
    if grew then
        local col = AppearanceWardrobeFrame and AppearanceWardrobeFrame.Collection
        if col and col:IsShown() and col.RefreshCategory then
            pcall(function() col:RefreshCategory() end)
        end
    end
    if LoomWardrobe_OnData then LoomWardrobe_OnData() end -- CoffingQuest native wardrobe
end)

-- Prefetch only the (small) collected set on login. Per-category catalogs can be
-- large, so they load lazily when a wardrobe tab is first opened (ApplyCategoryFilter
-- -> requestCatalog), avoiding a multi-thousand-entry burst across all 18 slots.
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    LoomNet.send(LoomNet.CS.REQUEST_APPEARANCE_COLLECTED, "")
end)

-- ── C_AppearanceCollection ───────────────────────────────────────────────────
C_AppearanceCollection.GetAppearanceTypes = function()
    return { "APPEARANCE_TYPE_ITEM" }
end

C_AppearanceCollection.GetCategoriesForType = function(_appearanceType)
    local out = {}
    for catID in pairs(SLOT_INFO) do table.insert(out, catID) end
    table.sort(out)
    return out
end

C_AppearanceCollection.GetCategoryInfo = function(categoryID)
    local info = SLOT_INFO[categoryID]
    if not info then return "Unknown", "INV_Misc_QuestionMark", "APPEARANCE_TYPE_ITEM" end
    return info[1], info[2], "APPEARANCE_TYPE_ITEM"
end

C_AppearanceCollection.ApplyCategoryFilter = function(categoryID)
    activeCategory = categoryID
    requestCatalog(categoryID)
end

C_AppearanceCollection.GetCategoryAppearances = function(page)
    page = page or 1
    local cat = catalog[activeCategory]
    if not cat then return {} end
    local out, base = {}, (page - 1) * PAGE_SIZE
    for i = 1, PAGE_SIZE do
        out[i] = cat.ids[base + i]  -- may be nil for trailing empty slots
    end
    return out
end

C_AppearanceCollection.GetCategoryMaxPages = function(categoryID)
    local cat = catalog[categoryID or activeCategory]
    local n = cat and #cat.ids or 0
    return math.max(1, math.ceil(n / PAGE_SIZE))
end

C_AppearanceCollection.IsAppearanceCollected = function(appearanceID)
    return collected[appearanceID] == true
end

-- No arg → global collected count. With a categoryID → (collectedInCat, totalInCat),
-- which is what AppearanceCollectionMixin:RefreshCategory expects for the progress bar.
C_AppearanceCollection.GetCollectedCount = function(categoryID)
    if categoryID then
        local cat = catalog[categoryID]
        local total = cat and #cat.ids or 0
        local have = 0
        if cat then
            for _, disp in ipairs(cat.ids) do
                if collected[disp] then have = have + 1 end
            end
        end
        return have, total
    end
    return collectedCount
end

-- catalog-dependent extras the UI may poke (safe defaults)
C_AppearanceCollection.GetSeasonalItems    = function() return {} end
C_AppearanceCollection.GetAvailableSeasons  = function() return {} end
C_AppearanceCollection.GetAvailableChapters = function() return {} end

-- ── C_Appearance ─────────────────────────────────────────────────────────────
local function infoFor(appearanceID)
    local cat = catalog[activeCategory]
    if cat and cat.info[appearanceID] then return cat.info[appearanceID] end
    -- fall back: search all cached categories
    for _, c in pairs(catalog) do
        if c.info and c.info[appearanceID] then return c.info[appearanceID] end
    end
    return nil
end

C_Appearance.GetAppearanceDisplayInfo = function(appearanceID)
    local info = infoFor(appearanceID)
    local entry = info and info.entry
    local name = entry and GetItemInfo(entry) or nil
    -- (displayType, displayID, uiCamera, displayName, entry, spellVisualID)
    return "APPEARANCE_DISPLAY_TYPE_ITEM", appearanceID, nil, name, entry, nil
end

C_Appearance.GetAppearanceForCategory = function(_categoryID)
    return nil  -- highlighting the equipped appearance needs client displayID lookup (later)
end

C_Appearance.GetPendingAppearance = function(categoryID)
    return pending[categoryID]
end

C_Appearance.SetPendingAppearance = function(categoryID, appearanceID)
    pending[categoryID] = appearanceID
end

C_Appearance.CanSetAppearance = function(_categoryID, appearanceID)
    if collected[appearanceID] then return true end
    return false, "You have not collected this appearance."
end

C_Appearance.IsTransmogable          = function() return true end
C_Appearance.CanSeeAppearances       = function() return true end
C_Appearance.SetCanSeeAppearances    = function() end
C_Appearance.GetAppearanceWebURL     = function() return "" end
C_Appearance.IsEtherealBazaarAppearance = function() return false end
C_Appearance.GetAlternativeIDs       = function() return {} end
C_Appearance.GetCreatureDisplayItems = function() return {} end

-- ── apply path (the wardrobe's Apply button) ─────────────────────────────────
local function refreshPlayerModel()
    local pm = AppearanceWardrobeFrame and AppearanceWardrobeFrame.PlayerModel
    if pm and pm.Refresh then pcall(function() pm:Refresh() end) end
end

C_Appearance.HasPendingAppearances = function()
    return next(pending) ~= nil
end

C_Appearance.CanApplyPendingAppearances = function()
    local any = false
    for _, appId in pairs(pending) do
        any = true
        if appId ~= 0 and not collected[appId] then
            return false, "Not all selected appearances are collected."
        end
    end
    if not any then return false end
    return true
end

C_Appearance.ClearInvalidPendingAppearances = function()
    for cat, appId in pairs(pending) do
        if appId ~= 0 and not collected[appId] then
            pending[cat] = nil
        end
    end
    refreshPlayerModel()
end

-- Commit every pending slot to the server (categoryID,appearanceID; 0 = remove).
C_Appearance.ApplyPendingAppearances = function(_isOutfit)
    for cat, appId in pairs(pending) do
        LoomNet.send(LoomNet.CS.REQUEST_SET_APPEARANCE, tostring(cat) .. "," .. tostring(appId))
    end
    for k in pairs(pending) do pending[k] = nil end
    refreshPlayerModel()
end

C_Appearance.CanApplyPendingAppearance = C_Appearance.CanSetAppearance

-- server result: "<cat>,<0|1>[,<reason>]"
LoomNet.on(LoomNet.SS.SEND_SET_APPEARANCE_RESULT, function(body)
    local _cat, ok, reason = body:match("^(%d+),(%d+),?(.*)$")
    if ok == "0" and DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff4444[Wardrobe]|r " ..
            ((reason and reason ~= "") and reason or "Could not apply appearance."))
    end
    refreshPlayerModel()
end)

-- ── bare globals the UI expects (not C_*-prefixed) ───────────────────────────
if GetItemQuality == nil then
    function GetItemQuality(displayID)
        local info = infoFor(displayID)
        return (info and info.quality) or 1
    end
end
