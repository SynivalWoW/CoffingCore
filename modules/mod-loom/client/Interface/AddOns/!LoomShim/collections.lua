--[[ !LoomShim/collections.lua

     Client reconstruction of the appearance-collection (wardrobe) C_ APIs
     (C_AppearanceCollection / C_Appearance), backed by the mod-loom server
     over LoomNet. The server derives the catalog from item_template and tracks
     account ownership; here we hold the static slot structure, cache the
     server data, and derive names/icons/models from the item entry client-side.

     appearanceID == item displayID (the server de-dups the catalog by it).

     THIS FILE IS THE ONLY SS 2000/2001/2002 HANDLER OWNER (LoomNet is
     last-registrant-wins). LoomWardrobe never registers handlers: it sends CS
     messages / calls the C_* accessors and gets poked via LoomWardrobe_OnData().

     Wire contract (WARDROBE_FINISH_DESIGN.md §3b):
       2000 CS "<cat>,<page>" (0-based, 200 rows/page; legacy "<cat>" kept)
       2000 SS "<cat>,<page>,<total>|<disp>,<entry>,<qual>;..." (legacy "<cat>|rows" kept)
       2001 CS ""              = force full snapshot
               "<count>,<fnv32>" = delta check (fnv32 = FNV-1a over ascii ids,
                                   ascending, space-joined, %08x lowercase)
       2001 SS "=<id> <id>..." snapshot (reset+set) | "<id> <id>..." incremental
               merge | "#" up-to-date (delta hit)
       2002 CS "<cat>,<appId>" — 0 = restore real item, 4294967295 = hide slot
       2002 SS "<cat>,1,<appId>" success (appId echoed) | "<cat>,0,<reason>"
               failure | "*<slot>:<appId>;..." full transmog-state push
]]

local PAGE_SIZE = 18  -- appearances per wardrobe page (Ascension addon uses 6x3 = 18 cells)

local HIDE_APPID = 4294967295  -- server XMOG_HIDDEN sentinel (0xFFFFFFFF)

-- Visible transmog slots → (name, Interface\Icons icon). categoryID == the
-- source-item InventoryType the server groups by. Canonical 18 categories
-- (§3b): robe (20) folds into Chest (5) server-side; ranged subtypes fold
-- into 15.
local SLOT_INFO = {
    [1]  = { "Head",              "INV_Helmet_03" },
    [3]  = { "Shoulder",          "INV_Shoulder_02" },
    [4]  = { "Shirt",             "INV_Shirt_01" },
    [5]  = { "Chest",             "INV_Chest_Chain" },
    [6]  = { "Waist",             "INV_Belt_07" },
    [7]  = { "Legs",              "INV_Pants_02" },
    [8]  = { "Feet",              "INV_Boots_Chain_03" },
    [9]  = { "Wrist",             "INV_Bracer_07" },
    [10] = { "Hands",             "INV_Gauntlets_05" },
    [13] = { "One-Hand",          "INV_Sword_27" },
    [14] = { "Shield",            "INV_Shield_04" },
    [15] = { "Ranged",            "INV_Weapon_Bow_07" },
    [16] = { "Back",              "INV_Misc_Cape_18" },
    [17] = { "Two-Hand",          "INV_Sword_04" },
    [19] = { "Tabard",            "INV_Shirt_GuildTabard_01" },
    [21] = { "Main Hand",         "INV_Sword_27" },
    [22] = { "Off Hand",          "INV_Sword_27" },
    [23] = { "Held in Off-hand",  "INV_Misc_Book_09" },
}

-- Stable category order for prefetch / account totals.
local CATEGORY_ORDER = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 13, 14, 15, 16, 17, 19, 21, 22, 23 }

-- Defense-in-depth (2026-07-03): CoffingQuest's own AppearancePlayerModelMixin.lua
-- had a hardcoded retail slot layout carrying dead categoryIDs (2/11/12 -- Neck/
-- Finger/Trinket, which have no transmog concept and which LoomCollections.cpp
-- never maps) that requestCatalog() below happily sent real network requests for
-- forever, since the server's total=0 replies never landed cleanly and the heal
-- loop kept retrying. That UI bug is fixed at the source now, but this guard
-- stays as a backstop: ANY category not in CATEGORY_ORDER is fixed-empty and
-- never generates a network request, no matter what calls requestCatalog().
local VALID_CATEGORIES = {}
for _, catID in ipairs(CATEGORY_ORDER) do VALID_CATEGORIES[catID] = true end

-- Client mirror of the server's CategoryToEquipSlot (§3b CATEGORY_TO_EQSLOT).
-- EQUIPMENT_SLOT indices 0..18.
local CATEGORY_TO_EQSLOT = {
    [1] = 0,  [3] = 2,  [4] = 3,  [5] = 4,  [6] = 5,  [7] = 6,  [8] = 7,
    [9] = 8,  [10] = 9, [16] = 14, [19] = 18,
    [13] = 15, [21] = 15, [17] = 15,           -- MH family
    [14] = 16, [22] = 16, [23] = 16,           -- OH family
    [15] = 17,                                  -- Ranged
}

-- ── caches ───────────────────────────────────────────────────────────────────
local collected = {}            -- [displayID] = true
local collectedCount = 0
local catalog = {}              -- [categoryID] = { ids = {displayID,...}, info = {[displayID]={entry,quality}} }
local activeCategory = nil
local pending = {}              -- [categoryID] = staged appId (0=restore, HIDE_APPID=hide, else displayId)
local serverState = {}          -- [eqSlot 0..18] = applied appId (HIDE_APPID = hidden); from the "*" push
local serverStateKnown = false
local prefetchWanted = false    -- background catalog prefetch armed (first wardrobe open)
local g_staticSeeded = false    -- static CatalogDB parsed + seeded into `catalog` (once, on first open)

-- Listeners notified after ANY catalog/collected/state push lands (SS 2000/2001/2002).
-- The Ascension AppearanceUI registers here so its grid re-renders when the async
-- catalog finally arrives — WITHOUT this bridge the grid drew once (empty, while the
-- request was still in flight) and never refreshed, so it stayed blank forever.
-- (poke() previously only nudged the RETIRED native LoomWardrobe via LoomWardrobe_OnData.)
local dataListeners = {}

local function poke()
    if LoomWardrobe_OnData then LoomWardrobe_OnData() end -- CoffingQuest native wardrobe (retired)
    -- (debug spam removed 2026-07-02: this printed "[DEBUG AC] poke listeners=N" to chat
    -- on every wardrobe data push — leftover from the AppearanceUI bring-up.)
    -- if DEFAULT_CHAT_FRAME then
    --     DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r poke listeners=" .. tostring(#dataListeners))
    -- end
    for i = 1, #dataListeners do
        local ok, err = pcall(dataListeners[i])
        if not ok then
            local h = geterrorhandler and geterrorhandler()
            if h then h(err) end
        end
    end
end

-- Public registration the Ascension AppearanceUI uses to learn when wardrobe data
-- changes. Exposed as a C_AppearanceCollection method below as well.
local function onDataUpdate(fn)
    if type(fn) == "function" then dataListeners[#dataListeners + 1] = fn end
end

-- ── FNV-1a 32-bit (delta check, §3b) ─────────────────────────────────────────
-- Pure-Lua mod-2^32 arithmetic: WoW 3.3.5's bitlib has sign quirks and doubles
-- lose precision past 2^53, so multiply via 16-bit limbs and XOR only the low
-- byte (the FNV octet) manually.
local function fnv1a32(str)
    local hash = 2166136261
    for i = 1, #str do
        local b = string.byte(str, i)
        -- hash = hash XOR b  (b < 256: only the low byte participates)
        local lo, x, bitv = hash % 256, 0, 1
        local a, c = lo, b
        for _ = 1, 8 do
            local ra, rc = a % 2, c % 2
            if ra ~= rc then x = x + bitv end
            a = (a - ra) / 2
            c = (c - rc) / 2
            bitv = bitv * 2
        end
        hash = hash - lo + x
        -- hash = (hash * 16777619) mod 2^32 ; 16777619 = 256*65536 + 403
        local alo = hash % 65536
        local ahi = (hash - alo) / 65536
        local mid = (alo * 256 + ahi * 403) % 65536
        hash = (alo * 403 + mid * 65536) % 4294967296
    end
    return hash
end

-- "%08x" of the hash over the ascii decimal displayIds, ascending, joined by
-- single spaces (contract-exact; %04x%04x sidesteps Lua 5.1 %x range limits).
local function collectedHash()
    local ids = {}
    for id in pairs(collected) do ids[#ids + 1] = id end
    table.sort(ids)
    local h = fnv1a32(table.concat(ids, " "))
    local lo = h % 65536
    return string.format("%04x%04x", (h - lo) / 65536, lo)
end

-- ── SavedVariables collected cache (declared in !LoomShim.toc) ───────────────
-- Account-wide flat array of displayIds, persisted across sessions so the 2001
-- delta check usually answers "#" instead of re-streaming an unlockall-sized
-- snapshot. A different account on the same client fails the hash and simply
-- re-snapshots.
local function rebuildSVCache()
    LoomWardrobeCollectedCache = LoomWardrobeCollectedCache or {}
    local sv = LoomWardrobeCollectedCache
    for i = #sv, 1, -1 do sv[i] = nil end
    local n = 0
    for id in pairs(collected) do
        n = n + 1
        sv[n] = id
    end
end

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

local function requestCatalog(catID, force)
    if not VALID_CATEGORIES[catID] then
        -- Not a real mod-loom category (e.g. a stray Neck/Finger/Trinket id from
        -- a UI bug elsewhere) -- fix it as permanently empty, no network traffic.
        catalog[catID] = catalog[catID] or { ids = {}, info = {} }
        catalog[catID]._pending = false
        catalog[catID]._empty = true
        return
    end
    local c = catalog[catID]
    -- A non-pending entry with at least one id is genuinely loaded; leave it.
    -- (force re-requests even a loaded category, used by an explicit panel refresh.)
    if c and not c._pending and (#c.ids > 0) and not force then return end
    if c and c._pending then
        if (GetTime() - (c._reqAt or 0)) < 5 then return end  -- in-flight, not stale yet
        sendCatPage(catID)                              -- stale: re-poke the current page
        return
    end
    -- Fresh request (first open, or a force/heal of an empty category). Reset paging
    -- state so the heal loop can recover a first request that the client's outbound
    -- addon-message throttle silently dropped (leaving the slot stuck at "0 / 0").
    catalog[catID] = { ids = {}, info = {}, _pending = true, _next = 0, _recv = 0, _seen = {} }
    sendCatPage(catID)
end

local function isCategoryLoaded(catID)
    local c = catalog[catID]
    if not c or c._pending then return false end
    return (#c.ids > 0) or (c._empty == true)
end

LoomNet.on(LoomNet.SS.SEND_APPEARANCE_CATALOG, function(body)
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
        -- The server told us the true category size up-front. If it is genuinely
        -- empty, mark it so the heal loop doesn't re-request it forever.
        if total == 0 then entry._empty = true end
        -- Complete when all RAW rows are in (deterministic; immune to displayID dedup),
        -- or when a page yields no rows at all (safety net so we never loop forever).
        if entry._recv >= total or recv == 0 then
            entry._pending = false
        else
            sendCatPage(catID)
        end
    else
        entry._pending = false
        if (rest or "") == "" then entry._empty = true end
    end

    poke()
end)

-- Self-heal + background prefetch ticker (~2s).
--   * While the active category is still loading, re-poke it so a dropped page
--     resumes (requestCatalog's 5s stale-gate throttles the actual resend).
--   * Once the active category is settled and prefetch is armed (first wardrobe
--     open), pull the remaining categories sequentially — ONE outstanding
--     category at a time; the same stale-gate self-heals its dropped pages.
local healFrame = CreateFrame("Frame")
local healAcc = 0
healFrame:SetScript("OnUpdate", function(_, elapsed)
    healAcc = healAcc + elapsed
    if healAcc < 2 then return end
    healAcc = 0

    if activeCategory then
        local c = catalog[activeCategory]
        -- Heal while still paging (dropped middle page) OR when the category never
        -- produced a single id (the very first request was dropped before any page
        -- landed — without this the slot stays "0 / 0" forever).
        if not c then
            requestCatalog(activeCategory)
            return
        elseif c._pending then
            requestCatalog(activeCategory)
            return
        elseif #c.ids == 0 and not c._empty then
            requestCatalog(activeCategory, true)   -- force: re-issue a stalled empty category
            return
        end
    end

    if prefetchWanted then
        for _, catID in ipairs(CATEGORY_ORDER) do
            if not isCategoryLoaded(catID) then
                local c = catalog[catID]
                -- force only a stalled-empty (non-pending, zero ids) retry
                requestCatalog(catID, (c ~= nil and not c._pending and #c.ids == 0 and not c._empty))
                return
            end
        end
        prefetchWanted = false  -- all 18 categories cached for the session
    end
end)

-- ── collect toasts (G12) ─────────────────────────────────────────────────────
local function nameForDisplay(disp)
    local function infoEntry()
        local c = activeCategory and catalog[activeCategory]
        if c and c.info[disp] then return c.info[disp].entry end
        for _, cc in pairs(catalog) do
            if cc.info and cc.info[disp] then return cc.info[disp].entry end
        end
        return nil
    end
    local entry = infoEntry()
    if entry then
        -- ItemsDB name (LoomWardrobe, loads after the shim → resolve at call time)
        local api = LoomWardrobeItemsAPI
        local nm = api and api.FindName and api.FindName(entry)
        if not nm or nm == "" then nm = GetItemInfo(entry) end
        if nm and nm ~= "" then return nm end
    end
    return "appearance #" .. tostring(disp)
end

local function toastCollected(freshIds)
    if not DEFAULT_CHAT_FRAME then return end
    if #freshIds <= 3 then
        for _, disp in ipairs(freshIds) do
            DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99[Wardrobe]|r New appearance collected: |cffffffff"
                .. nameForDisplay(disp) .. "|r")
        end
    else
        DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99[Wardrobe]|r " .. #freshIds .. " new appearances collected.")
    end
    pcall(PlaySound, "igBackPackOpen")
end

-- ── SS 2001: collected set ───────────────────────────────────────────────────
-- "#" up-to-date (delta hit) | "=<id> <id> ..." snapshot (reset+set) |
-- "<id> <id> ..." incremental (merge/add → toast)
LoomNet.on(LoomNet.SS.SEND_APPEARANCE_COLLECTED, function(body)
    body = body or ""
    if body == "#" then
        poke()                       -- cache confirmed current; nothing to merge
        return
    end
    local snapshot = body:sub(1, 1) == "="
    if snapshot then
        for k in pairs(collected) do collected[k] = nil end
        collectedCount = 0
    end
    local fresh = {}
    for disp in string.gmatch(body, "(%d+)") do
        disp = tonumber(disp)
        if disp and not collected[disp] then
            collected[disp] = true
            collectedCount = collectedCount + 1
            if not snapshot then fresh[#fresh + 1] = disp end
        end
    end
    if snapshot or #fresh > 0 then rebuildSVCache() end
    if #fresh > 0 then toastCollected(fresh) end  -- incremental only; snapshots stay silent
    poke()
end)

-- ── login: seed from the SavedVariables cache, then delta-check ──────────────
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    -- LEAN login: only seed the collected-appearance set (small) + delta-check it. The CATALOG is
    -- NOT built here — it is parsed from the static CatalogDB on FIRST wardrobe open
    -- (StartBackgroundPrefetch below), to keep login memory low. Parsing the full 25k-row catalog
    -- into tables at login pushed the memory-tight HD client past its ceiling -> a texture-load
    -- OOM (.\TEXTURE.cpp) as the zone's textures loaded. On-open parse is still near-instant.
    LoomWardrobeCollectedCache = LoomWardrobeCollectedCache or {}
    for _, id in ipairs(LoomWardrobeCollectedCache) do
        id = tonumber(id)
        if id and not collected[id] then
            collected[id] = true
            collectedCount = collectedCount + 1
        end
    end
    C_AppearanceCollection.SendCollectedDeltaCheck()
    if C_Appearance.RequestOutfits then C_Appearance.RequestOutfits() end  -- AD-15: fetch saved outfits
end)

-- ── C_AppearanceCollection ───────────────────────────────────────────────────
C_AppearanceCollection.GetAppearanceTypes = function()
    return { "APPEARANCE_TYPE_ITEM" }
end

C_AppearanceCollection.GetCategoriesForType = function(_appearanceType)
    local out = {}
    for _, catID in ipairs(CATEGORY_ORDER) do table.insert(out, catID) end
    return out
end

C_AppearanceCollection.GetCategoryInfo = function(categoryID)
    local info = SLOT_INFO[categoryID]
    if not info then return "Unknown", "INV_Misc_QuestionMark", "APPEARANCE_TYPE_ITEM" end
    return info[1], info[2], "APPEARANCE_TYPE_ITEM"
end

C_AppearanceCollection.ApplyCategoryFilter = function(categoryID, ...)
    -- (debug spam removed 2026-07-04: printed "[DEBUG AC] ApplyCategoryFilter catID=N"
    -- to chat on every slot select — visible in the user's screenshot.)
    activeCategory = categoryID
    local c = catalog[categoryID]
    -- Force a re-issue if a previous attempt left the category empty (dropped
    -- request), so selecting the slot again actually retries instead of no-oping.
    -- (_empty = the server confirmed the category really has zero items.)
    -- Accept filter/sort/search args from Ascension addon (client-side filtering).
    requestCatalog(categoryID, (c ~= nil and not c._pending and #c.ids == 0 and not c._empty))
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

-- Full deduped displayID list for a category (read-only!). The v2 wardrobe
-- filters/searches/pages over this client-side — zero protocol involvement.
C_AppearanceCollection.GetCategoryAppearanceIDs = function(categoryID)
    local cat = catalog[categoryID or activeCategory]
    return cat and cat.ids or nil
end

C_AppearanceCollection.GetCategoryMaxPages = function(categoryID)
    local cat = catalog[categoryID or activeCategory]
    local n = cat and #cat.ids or 0
    return math.max(1, math.ceil(n / PAGE_SIZE))
end

C_AppearanceCollection.IsCategoryLoaded = function(categoryID)
    return isCategoryLoaded(categoryID)
end

-- Lazy-load a category WITHOUT changing the active filter. Used by the v2
-- wardrobe's Off Hand tab, which browses the union of cat 22 + cat 13 (the
-- server's slot matrix allows one-handers on the off-hand slot). A dropped
-- request self-heals via the heal ticker's prefetch pass.
C_AppearanceCollection.RequestCategory = function(categoryID)
    local c = catalog[categoryID]
    requestCatalog(categoryID, (c ~= nil and not c._pending and #c.ids == 0 and not c._empty))
end

-- O(1) origin-category membership over the cached catalog. Returns false
-- while the category is still unloaded — callers treat it as advisory.
C_AppearanceCollection.IsAppearanceInCategory = function(categoryID, appearanceID)
    local c = catalog[categoryID]
    if not c or not c.info then return false end
    return c.info[appearanceID] ~= nil
end

C_AppearanceCollection.IsAppearanceCollected = function(appearanceID)
    return collected[appearanceID] == true
end

-- No arg → global collected count. With a categoryID → (collectedInCat, totalInCat),
-- which is what the wardrobe header counter expects.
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

-- CoffingQuest_Wardrobe (2026-07-04): one-call accessor for the flat ICON grid.
-- For an appearance (displayID) in a category, returns everything a grid cell needs:
--   itemEntry (for GetItemIcon), quality (for the border color), collected (bool),
--   name (item name, may be nil until GetItemInfo caches). The nuclear-rebuilt
--   wardrobe draws flat item icons (NOT DressUpModels), so this is its whole data need.
C_AppearanceCollection.GetAppearanceGridInfo = function(categoryID, appearanceID)
    local c = catalog[categoryID or activeCategory]
    local rec = c and c.info and c.info[appearanceID]
    if not rec then
        -- fall back: the appearance may live in another cached category
        for _, cc in pairs(catalog) do
            if cc.info and cc.info[appearanceID] then rec = cc.info[appearanceID]; break end
        end
    end
    if not rec then return nil end
    -- Name: prefer the custom-item name DB (LoomWardrobeItemsAPI, the only safe
    -- source for CoffingQuest custom ids the client Item cache lacks), then the
    -- native GetItemInfo. Falling straight to GetItemInfo returned nil for custom
    -- appearances -> the grid showed "Appearance #N" instead of the item name.
    local name = nil
    if rec.entry then
        local wapi = LoomWardrobeItemsAPI
        if wapi and wapi.FindName then name = wapi.FindName(rec.entry) end
        if not name or name == "" then name = GetItemInfo(rec.entry) end
    end
    return rec.entry, rec.quality, (collected[appearanceID] == true), name
end

-- Account-wide counter: collected-set size vs the summed size of every cached
-- category (grows toward the true total as the background prefetch completes).
C_AppearanceCollection.GetAccountCounts = function()
    local total = 0
    for _, catID in ipairs(CATEGORY_ORDER) do
        local c = catalog[catID]
        if c then total = total + #c.ids end
    end
    return collectedCount, total
end

-- First wardrobe open: seed the whole catalog from the static client-side CatalogDB, parsing it
-- lazily NOW (not at login) so login memory stays low. LoomWardrobeCatalogBuild() parses the raw
-- CatalogDB strings into tables once (memoized) and frees the raw. If the static DB is absent
-- (e.g. a client re-download reverted it), fall back to the paced server stream (heal ticker).
C_AppearanceCollection.StartBackgroundPrefetch = function()
    if not g_staticSeeded and LoomWardrobeCatalogBuild then
        local ok, static = pcall(LoomWardrobeCatalogBuild)
        if ok and static then
            for catID, c in pairs(static) do
                if VALID_CATEGORIES[catID] and c and c.ids and #c.ids > 0 then
                    local cur = catalog[catID]
                    if not cur or cur._pending or #cur.ids == 0 then
                        c._pending = false
                        catalog[catID] = c   -- alias; never mutate a seeded category in place
                    end
                end
            end
            g_staticSeeded = true
            poke()
            return
        end
    end
    prefetchWanted = true
end

-- Register a fn fired whenever wardrobe data changes (catalog page / collected
-- set / transmog state). The Ascension AppearanceCollectionMixin uses this so its
-- grid re-renders when the async catalog actually arrives after first open.
C_AppearanceCollection.OnDataUpdate = onDataUpdate

-- CS 2001 delta check: "<count>,<fnv32>" from the (SavedVariables-seeded)
-- collected cache; empty body forces a full "=" snapshot when we hold nothing.
C_AppearanceCollection.SendCollectedDeltaCheck = function()
    if collectedCount == 0 then
        LoomNet.send(LoomNet.CS.REQUEST_APPEARANCE_COLLECTED, "")
    else
        LoomNet.send(LoomNet.CS.REQUEST_APPEARANCE_COLLECTED,
            tostring(collectedCount) .. "," .. collectedHash())
    end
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

-- Currently-applied appearance for a category, backed by the SS 2002 "*" state
-- push (login / after every successful set / after any 2001 answer). Returns
-- the active displayId, HIDE_APPID (4294967295) for a hidden slot, or nil.
C_Appearance.GetAppearanceForCategory = function(categoryID)
    local slot = CATEGORY_TO_EQSLOT[categoryID]
    if slot == nil then return nil end
    return serverState[slot]
end

C_Appearance.IsTransmogStateKnown = function()
    return serverStateKnown
end

-- Map an equipped ITEM id to its appearance id. The Ascension model mixin calls
-- this in UpdateBorder to draw the "currently equipped" gold/purple frame
-- (currentEquipped = GetInventoryItemTrueID(...) -> GetItemAppearanceID). The stock
-- 3.3.5 client has NO such global, so the bare call threw a nil-call error inside
-- the per-cell render — left undefined it silently killed UpdateBorder for every
-- populated cell where the player had gear in that slot. appearanceID == displayID
-- in this shim, so resolve the item's displayID. Returns nil for an unknown id
-- (UpdateBorder treats nil as "not the equipped appearance", which is correct).
C_Appearance.GetItemAppearanceID = function(itemID)
    if itemID == nil then return nil end
    -- Prefer a catalog hit (entry -> displayID) so it matches the grid's appearance ids.
    for _, c in pairs(catalog) do
        if c.info then
            for disp, rec in pairs(c.info) do
                if rec.entry == itemID then return disp end
            end
        end
    end
    -- Fall back to the engine's displayID for the item, if the client knows it.
    if GetItemDisplayId then
        local disp = GetItemDisplayId(itemID)
        if disp and disp > 0 then return disp end
    end
    return nil
end

C_Appearance.GetPendingAppearance = function(categoryID)
    return pending[categoryID]
end

C_Appearance.SetPendingAppearance = function(categoryID, appearanceID)
    pending[categoryID] = appearanceID
end

C_Appearance.GetPendingAppearances = function()
    local out = {}
    for cat, appId in pairs(pending) do out[cat] = appId end
    return out
end

C_Appearance.ClearPendingAppearances = function()
    for k in pairs(pending) do pending[k] = nil end
end

-- Singular form: the Ascension AppearanceUI slot-button right-click clears ONE slot.
C_Appearance.ClearPendingAppearance = function(categoryID)
    if categoryID ~= nil then pending[categoryID] = nil end
end

-- A staged slot is dirty when committing it would change the server state.
C_Appearance.IsSlotDirty = function(categoryID)
    local appId = pending[categoryID]
    if appId == nil then return false end
    local cur = C_Appearance.GetAppearanceForCategory(categoryID)
    if appId == 0 then return cur ~= nil end   -- restore only matters if transmogged
    return appId ~= cur
end

C_Appearance.CanSetAppearance = function(_categoryID, appearanceID)
    if appearanceID == 0 or appearanceID == HIDE_APPID then return true end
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
C_Appearance.HasPendingAppearances = function()
    return next(pending) ~= nil
end

C_Appearance.CanApplyPendingAppearances = function()
    local any = false
    for _, appId in pairs(pending) do
        any = true
        if appId ~= 0 and appId ~= HIDE_APPID and not collected[appId] then
            return false, "Not all selected appearances are collected."
        end
    end
    if not any then return false end
    return true
end

C_Appearance.ClearInvalidPendingAppearances = function()
    for cat, appId in pairs(pending) do
        if appId ~= 0 and appId ~= HIDE_APPID and not collected[appId] then
            pending[cat] = nil
        end
    end
end

-- Commit every DIRTY pending slot to the server: one CS 2002 per slot
-- (apply = displayId, restore = 0, hide = 4294967295). Pending entries are NOT
-- cleared here — each clears on its own SS 2002 success (failure keeps the
-- stage so the player can fix and re-Apply); clean stages just drop.
C_Appearance.ApplyPendingAppearances = function(_isOutfit)
    for cat, appId in pairs(pending) do
        if C_Appearance.IsSlotDirty(cat) then
            LoomNet.send(LoomNet.CS.REQUEST_SET_APPEARANCE, tostring(cat) .. "," .. tostring(appId))
        else
            pending[cat] = nil
        end
    end
    poke()
end

C_Appearance.CanApplyPendingAppearance = C_Appearance.CanSetAppearance

-- ── SS 2002: set-appearance result / transmog-state push ────────────────────
-- "*<slot>:<appId>;..." full state push (empty "*" = no transmogs) |
-- "<cat>,1,<appId>" success (echo) | "<cat>,0,<reason>" failure
LoomNet.on(LoomNet.SS.SEND_SET_APPEARANCE_RESULT, function(body)
    body = body or ""
    if body:sub(1, 1) == "*" then
        for k in pairs(serverState) do serverState[k] = nil end
        for slot, appId in string.gmatch(body, "(%d+):(%d+)") do
            serverState[tonumber(slot)] = tonumber(appId)
        end
        serverStateKnown = true
        poke()
        return
    end

    local catStr, ok, rest = body:match("^(%d+),(%d+),?(.*)$")
    if not catStr then return end
    local cat = tonumber(catStr)
    if ok == "1" then
        -- NEW 3rd field: the echoed appId (legacy success had none — the trailing
        -- "*" push corrects state either way).
        local appId = tonumber(rest)
        local slot = CATEGORY_TO_EQSLOT[cat]
        if slot ~= nil and appId ~= nil then
            if appId == 0 then serverState[slot] = nil else serverState[slot] = appId end
        end
        pending[cat] = nil           -- committed: clear this slot's stage
    else
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage("|cffff4444[Wardrobe]|r " ..
                ((rest and rest ~= "") and rest or "Could not apply appearance."))
        end
        -- failure: pending preserved (player can adjust and re-Apply)
    end
    poke()
end)

-- ── AD-15 saved OUTFITS (server-persisted, account-wide; CS/SS 2004) ──────────
-- The server owns the list (roams across characters); the panel encodes/decodes the
-- opaque per-slot payload ("cat:appId;...") and still APPLIES client-side (replays
-- CS 2002). This is the single owner of SS 2004.
local outfits = {}            -- array of { id, name, payload } in server order
local outfitListeners = {}    -- fns fired after each SS 2004 parse (panel re-renders)

LoomNet.on(LoomNet.SS.SEND_OUTFITS, function(body)
    outfits = {}
    for rec in string.gmatch(body or "", "([^|]+)") do
        -- "<id>,<name>,<payload>" — name/payload carry no ',' or '|' (server-sanitized)
        local id, name, payload = rec:match("^(%d+),([^,]*),(.*)$")
        if id then
            outfits[#outfits + 1] = { id = tonumber(id), name = name or "", payload = payload or "" }
        end
    end
    for _, fn in ipairs(outfitListeners) do pcall(fn) end
end)

C_Appearance.GetOutfits      = function() return outfits end
C_Appearance.OnOutfitsUpdate = function(fn)
    if type(fn) == "function" then
        outfitListeners[#outfitListeners + 1] = fn
        if #outfits > 0 then pcall(fn) end     -- already arrived: fire now
    end
end
C_Appearance.RequestOutfits  = function() LoomNet.send(LoomNet.CS.REQUEST_OUTFITS, "L") end
-- id 0 = new (server assigns the next id); id > 0 = update in place. payload = "cat:appId;..."
C_Appearance.SaveOutfit      = function(id, name, payload)
    -- strip the wire framing chars from the name so the server's "S,<id>,<name>,<payload>"
    -- comma-split can't be corrupted by a name containing ',' or '|' (server re-sanitizes too).
    name = tostring(name or ""):gsub("[,|;]", " ")
    LoomNet.send(LoomNet.CS.REQUEST_OUTFITS,
        "S," .. tostring(id or 0) .. "," .. name .. "," .. tostring(payload or ""))
end
C_Appearance.DeleteOutfit    = function(id) LoomNet.send(LoomNet.CS.REQUEST_OUTFITS, "D," .. tostring(id)) end

-- ── C_AppearanceOutfit adapter ───────────────────────────────────────────────
-- The bundled Ascension AppearanceUI addon reads outfits through a C_AppearanceOutfit
-- namespace; map it onto the C_Appearance.*Outfit* functions above so the outfit tab
-- works without forking the server protocol. (shim.lua pre-vivified C_AppearanceOutfit
-- as a bare nil-stub; we attach real methods over it.)
C_AppearanceOutfit = rawget(_G, "C_AppearanceOutfit") or {}
_G.C_AppearanceOutfit = C_AppearanceOutfit
do
    local currentOutfitName
    local function findOutfit(id)
        for _, o in ipairs(outfits) do if o.id == id then return o end end
        return nil
    end
    C_AppearanceOutfit.GetNumOutfits = function() return #outfits end
    C_AppearanceOutfit.GetOutfitIDs  = function()
        local ids = {}; for _, o in ipairs(outfits) do ids[#ids + 1] = o.id end; return ids
    end
    C_AppearanceOutfit.GetOutfitInfo = function(id)
        local o = findOutfit(id); if not o then return nil end
        return o.name, o.payload, o.id
    end
    C_AppearanceOutfit.GetCurrentOutfitName = function() return currentOutfitName end
    C_AppearanceOutfit.SetPendingOutfit = function(id)
        local o = findOutfit(id); if not o then return end
        C_Appearance.ClearPendingAppearances()
        for pair in tostring(o.payload):gmatch("[^;]+") do
            local cat, appId = pair:match("^(%d+):(%d+)$")
            if cat and appId and C_Appearance.SetPendingAppearance then
                C_Appearance.SetPendingAppearance(tonumber(cat), tonumber(appId))
            end
        end
        currentOutfitName = o.name
    end
end

-- ── AD-16 illusion VENDOR: owned set + buy price + purchase (CS/SS 2005) ──────
local illusionsOwned = {}     -- [enchantId] = true
local illusionCost = 0
local illusionDataArrived = false
local illusionCollectedListeners = {}

LoomNet.on(LoomNet.SS.SEND_ILLUSION_COLLECTED, function(body)
    body = body or ""
    if body:sub(1, 1) == "!" then          -- "!<reason>" buy failure toast
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage("|cffff4444[Illusion]|r " .. body:sub(2))
        end
        return
    end
    local cost, ids = body:match("^(%d+)|(.*)$")   -- "<cost>|<id> <id> ..."
    illusionCost = tonumber(cost) or illusionCost
    illusionsOwned = {}
    for id in string.gmatch(ids or "", "(%d+)") do illusionsOwned[tonumber(id)] = true end
    illusionDataArrived = true
    for _, fn in ipairs(illusionCollectedListeners) do pcall(fn) end
end)

C_Appearance.IsIllusionOwned = function(enchantId) return illusionsOwned[enchantId] == true end
C_Appearance.GetIllusionCost = function() return illusionCost end
C_Appearance.BuyIllusion     = function(enchantId) LoomNet.send(LoomNet.CS.REQUEST_BUY_ILLUSION, tostring(enchantId)) end
C_Appearance.OnIllusionsCollectedUpdate = function(fn)
    if type(fn) == "function" then
        illusionCollectedListeners[#illusionCollectedListeners + 1] = fn
        if illusionDataArrived then pcall(fn) end   -- a push already landed (even a priced-but-empty set): fire now
    end
end

-- ── bare globals the UI expects (not C_*-prefixed) ───────────────────────────
if GetItemQuality == nil then
    function GetItemQuality(displayID)
        local info = infoFor(displayID)
        return (info and info.quality) or 1
    end
end
