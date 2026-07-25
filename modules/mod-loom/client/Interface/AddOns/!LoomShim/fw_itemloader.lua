--[[ !LoomShim/fw_itemloader.lua

     A 3.3.5-native stand-in for the modern Blizzard `Item` mixin
     (Item.CreateFromID -> :ContinueOnLoad / :CancelableContinueOnLoad), plus the
     `ItemQueryListener` async-query helper and the engine item globals the
     Ascension AppearanceUI model mixins reach for at file scope.

     CRASH-SAFE CONTRACT (see ../LoomWardrobe/QueryItem.lua):
       The stock 3.3.5 client HARD-CRASHES (silent close, no Lua error) when
       GetItemInfo / tooltip:SetHyperlink dereferences the name/desc string
       fields of a CUSTOM item id whose record the client item DB lacks.
       GetItemIcon is icon-only (no string deref) and is safe on ANY id: it
       returns a path for a known/cached item or nil otherwise. We use it as the
       "is this item known?" probe and NEVER blind-GetItemInfo a custom id.

     LOAD ORDER NOTE: Ascension_AppearanceUI/AppearanceModelMixin.lua line ~23
     calls `ItemQueryListener:AddCallback(...)` at FILE LOAD. ItemQueryListener
     (and Item) MUST therefore exist before that addon loads — this file is
     listed in !LoomShim.toc, which loads first ("!" prefix).
]]

local type = type
local tonumber = tonumber
local tostring = tostring
local setmetatable = setmetatable
local select = select
local CreateFrame = CreateFrame
local GetItemInfo = GetItemInfo
local GetItemIcon = GetItemIcon

-- ── "known?" probe ───────────────────────────────────────────────────────────
-- GetItemIcon never derefs string fields, so it is safe on a custom id. A
-- non-nil return means the client has the item's record cached and GetItemInfo
-- can be called on it without crashing.
local function IsItemKnown(itemID)
    if type(itemID) ~= "number" then return false end
    return (GetItemIcon and GetItemIcon(itemID)) ~= nil
end

-- ── ItemQueryListener ─────────────────────────────────────────────────────────
-- Mirrors the modern helper: register a callback against one id or a list of
-- ids; fire it once they are all "known". On a stock client we cannot force a
-- server item fetch safely, so we treat an item as resolvable the moment
-- GetItemIcon reports it (already cached) and otherwise wait for the engine's
-- GET_ITEM_INFO_RECEIVED event (fired when a previously-requested item lands).
ItemQueryListener = {}

local listenerFrame = CreateFrame("Frame")
local watchers = {}          -- array of { ids = {...}, cb = fn, cancelled = bool }
local nextWatcherDelay = nil -- coalesced one-frame re-check (OnUpdate)

local function watcherSatisfied(watcher)
    for i = 1, #watcher.ids do
        if not IsItemKnown(watcher.ids[i]) then
            return false
        end
    end
    return true
end

local function fireWatcher(watcher)
    if watcher.cancelled or watcher.fired then return end
    watcher.fired = true
    -- pass the first id through for the convenience of single-id callers
    if type(watcher.cb) == "function" then
        watcher.cb(watcher.ids[1])
    elseif watcher.cb ~= nil then
        -- functable (metatable __call)
        watcher.cb(watcher.ids[1])
    end
end

local function pumpWatchers()
    local i = 1
    while i <= #watchers do
        local w = watchers[i]
        if w.cancelled or w.fired then
            table.remove(watchers, i)
        elseif watcherSatisfied(w) then
            fireWatcher(w)
            table.remove(watchers, i)
        else
            i = i + 1
        end
    end
    if #watchers == 0 then
        listenerFrame:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
        listenerFrame:SetScript("OnUpdate", nil)
    end
end

listenerFrame:SetScript("OnEvent", function() pumpWatchers() end)

-- Normalize an id or array-of-ids argument into a plain array of numbers.
local function asIDList(ids)
    if type(ids) == "number" then
        return { ids }
    elseif type(ids) == "table" then
        local out = {}
        for i = 1, #ids do
            local v = tonumber(ids[i])
            if v then out[#out + 1] = v end
        end
        return out
    end
    return {}
end

-- Register cb; returns nothing (fire-and-forget). cb(firstID) runs once all ids
-- are known — immediately (next frame) if already cached.
function ItemQueryListener:AddCallback(ids, cb)
    local watcher = { ids = asIDList(ids), cb = cb }
    if #watcher.ids == 0 then
        -- nothing to wait on — fire next frame for consistency with the async path
        if cb then
            listenerFrame:SetScript("OnUpdate", function(self)
                self:SetScript("OnUpdate", nil)
                if type(cb) == "function" then cb() else cb() end
            end)
        end
        return
    end
    if watcherSatisfied(watcher) then
        fireWatcher(watcher)
        return
    end
    watchers[#watchers + 1] = watcher
    listenerFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    -- also poll once next frame in case the engine already had the data but did
    -- not raise the event for our specific id.
    listenerFrame:SetScript("OnUpdate", function(self)
        self:SetScript("OnUpdate", nil)
        pumpWatchers()
    end)
end

-- Same, but returns a cancel token (callable) so the caller can drop the
-- callback if the context changed before it fired.
function ItemQueryListener:AddCancelableCallback(ids, cb)
    local watcher = { ids = asIDList(ids), cb = cb }
    local function cancel()
        watcher.cancelled = true
    end
    if #watcher.ids == 0 then
        if cb then
            listenerFrame:SetScript("OnUpdate", function(self)
                self:SetScript("OnUpdate", nil)
                if not watcher.cancelled then
                    if type(cb) == "function" then cb() else cb() end
                end
            end)
        end
        return cancel
    end
    if watcherSatisfied(watcher) then
        fireWatcher(watcher)
        return cancel
    end
    watchers[#watchers + 1] = watcher
    listenerFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    listenerFrame:SetScript("OnUpdate", function(self)
        self:SetScript("OnUpdate", nil)
        pumpWatchers()
    end)
    return cancel
end

-- ── Item mixin ────────────────────────────────────────────────────────────────
-- Item:CreateFromID(itemID) -> object with the small slice of the modern Item
-- API that the AppearanceUI model mixins actually call.
Item = {}

local ItemProto = {}
local ItemMeta = { __index = ItemProto }

-- Core constructor. Tolerant of BOTH call styles the addon may use:
--   Item.CreateFromID(id)  -> a = Item table-or-nil(unused), b = id
--   Item:CreateFromID(id)  -> a = Item table,                b = id
-- and a defensive lone Item:CreateFromID() where the id arrived as `self`.
local function createItem(a, b)
    local id = b
    if id == nil and type(a) == "number" then
        id = a            -- someone called with a bare number / mismatched style
    end
    local obj = setmetatable({}, ItemMeta)
    obj.itemID = tonumber(id)
    return obj
end

Item.CreateFromID = createItem
-- The modern API also spells it CreateFromItemID; alias it.
Item.CreateFromItemID = createItem

function ItemProto:GetItemID()
    return self.itemID
end

function ItemProto:IsItemEmpty()
    return self.itemID == nil or self.itemID == 0
end

function ItemProto:IsItemDataCached()
    return IsItemKnown(self.itemID)
end

-- Force the engine to fetch the item if it is safe to do so. On a stock client
-- a known item is already cached; an UNKNOWN custom id is NEVER force-fetched
-- (that is the crash path), so Query is a no-op for it — the async listener
-- will resolve it if a later GET_ITEM_INFO_RECEIVED makes it known.
function ItemProto:Query()
    -- intentionally does not touch GetItemInfo on an unknown id (crash-safe)
    return self:IsItemDataCached()
end

-- Fire cb(self) once the item resolves; immediately if already cached. Returns
-- nothing.
function ItemProto:ContinueOnLoad(cb)
    if self:IsItemEmpty() then
        if cb then cb(self) end
        return
    end
    if self:IsItemDataCached() then
        if cb then cb(self) end
        return
    end
    local id = self.itemID
    ItemQueryListener:AddCallback(id, function()
        if cb then cb(self) end
    end)
end

-- Same, but returns a cancel token (callable).
function ItemProto:CancelableContinueOnLoad(cb)
    if self:IsItemEmpty() then
        if cb then cb(self) end
        return function() end
    end
    if self:IsItemDataCached() then
        if cb then cb(self) end
        return function() end
    end
    local id = self.itemID
    return ItemQueryListener:AddCancelableCallback(id, function()
        if cb then cb(self) end
    end)
end

-- Crash-safe accessors. Icon is always safe; the rest only deref string fields
-- once the id is known.
function ItemProto:GetItemIcon()
    if self:IsItemEmpty() then return nil end
    return GetItemIcon(self.itemID)
end

function ItemProto:GetItemName()
    if not self:IsItemDataCached() then return nil end
    return (GetItemInfo(self.itemID))
end

function ItemProto:GetItemQuality()
    if not self:IsItemDataCached() then return nil end
    return select(3, GetItemInfo(self.itemID))
end

function ItemProto:GetItemLink()
    if not self:IsItemDataCached() then return nil end
    return select(2, GetItemInfo(self.itemID))
end

-- ── engine item globals (consumed by AppearanceModelMixin / slot button) ─────

-- The "true" inventory item id at an equip slot. On stock 3.3.5 GetInventoryItemID
-- already returns the real item id; the custom client renamed it to make room for
-- transmog-overridden ids. Provide it if the client did not.
if GetInventoryItemTrueID == nil then
    function GetInventoryItemTrueID(unit, slotID)
        if type(slotID) ~= "number" then return nil end
        return GetInventoryItemID(unit or "player", slotID)
    end
end

-- Numeric InventoryType (0..28) of an item by id. Crash-safe: returns 0 for an
-- unknown id rather than deref-ing it. GetItemInfo's 9th return is the inventory
-- type STRING (e.g. "INVTYPE_HEAD"); map it back to the numeric index.
local INVTYPE_STRING_TO_INDEX = {
    ["INVTYPE_NON_EQUIP"]        = 0,
    ["INVTYPE_HEAD"]             = 1,
    ["INVTYPE_NECK"]             = 2,
    ["INVTYPE_SHOULDER"]         = 3,
    ["INVTYPE_BODY"]             = 4,   -- shirt
    ["INVTYPE_CHEST"]            = 5,
    ["INVTYPE_WAIST"]            = 6,
    ["INVTYPE_LEGS"]             = 7,
    ["INVTYPE_FEET"]             = 8,
    ["INVTYPE_WRIST"]            = 9,
    ["INVTYPE_HAND"]             = 10,
    ["INVTYPE_FINGER"]           = 11,
    ["INVTYPE_TRINKET"]          = 12,
    ["INVTYPE_WEAPON"]           = 13,  -- one-hand
    ["INVTYPE_SHIELD"]           = 14,
    ["INVTYPE_RANGED"]           = 15,  -- bow
    ["INVTYPE_CLOAK"]            = 16,
    ["INVTYPE_2HWEAPON"]         = 17,
    ["INVTYPE_BAG"]              = 18,
    ["INVTYPE_TABARD"]           = 19,
    ["INVTYPE_ROBE"]             = 20,
    ["INVTYPE_WEAPONMAINHAND"]   = 21,
    ["INVTYPE_WEAPONOFFHAND"]    = 22,
    ["INVTYPE_HOLDABLE"]         = 23,
    ["INVTYPE_AMMO"]             = 24,
    ["INVTYPE_THROWN"]           = 25,
    ["INVTYPE_RANGEDRIGHT"]      = 26,  -- gun / crossbow / wand
    ["INVTYPE_QUIVER"]           = 27,
    ["INVTYPE_RELIC"]            = 28,
}

if GetItemInventoryType == nil then
    function GetItemInventoryType(itemID)
        if not IsItemKnown(itemID) then return 0 end
        local invTypeString = select(9, GetItemInfo(itemID))
        return INVTYPE_STRING_TO_INDEX[invTypeString or ""] or 0
    end
end

-- Icon FILE NAME (not path) of an item by id, instantly. The slot button
-- prefixes "Interface\\Icons\\" itself, so we strip any path the engine returns
-- and hand back the bare file name. Crash-safe (GetItemIcon never derefs).
if GetItemIconInstant == nil then
    function GetItemIconInstant(itemID)
        local icon = GetItemIcon and GetItemIcon(itemID)
        if not icon then return nil end
        -- strip a leading "Interface\Icons\" (either slash) so the caller's
        -- own prefix does not double up
        icon = tostring(icon)
        local bare = icon:match("[^\\/]+$")
        return bare or icon
    end
end

-- ── INVTYPE index → equip slot / human string (AppearanceModelMixin) ─────────
-- INVTYPE_INDEX_TO_SLOT[numericInventoryType] = an INVSLOT_* equip slot. Used to
-- decide where to TryOn an item and to branch weapon vs armor display.
INVTYPE_INDEX_TO_SLOT = {
    [1]  = INVSLOT_HEAD,
    [2]  = INVSLOT_NECK,
    [3]  = INVSLOT_SHOULDER,
    [4]  = INVSLOT_BODY,      -- shirt
    [5]  = INVSLOT_CHEST,
    [6]  = INVSLOT_WAIST,
    [7]  = INVSLOT_LEGS,
    [8]  = INVSLOT_FEET,
    [9]  = INVSLOT_WRIST,
    [10] = INVSLOT_HAND,
    [11] = INVSLOT_FINGER1,
    [12] = INVSLOT_TRINKET1,
    [13] = INVSLOT_MAINHAND,  -- one-hand
    [14] = INVSLOT_OFFHAND,   -- shield
    [15] = INVSLOT_RANGED,    -- bow
    [16] = INVSLOT_BACK,
    [17] = INVSLOT_MAINHAND,  -- two-hand
    [19] = INVSLOT_TABARD,
    [20] = INVSLOT_CHEST,     -- robe folds into chest
    [21] = INVSLOT_MAINHAND,
    [22] = INVSLOT_OFFHAND,
    [23] = INVSLOT_OFFHAND,   -- held-in-off-hand
    [25] = INVSLOT_RANGED,    -- thrown
    [26] = INVSLOT_RANGED,    -- gun / crossbow / wand
    [28] = INVSLOT_RANGED,    -- relic
}

-- Human-readable inventory-type label for the GM tooltip ID lines.
INVTYPE_INDEX_TO_STRING = {
    [0]  = "INVTYPE_NON_EQUIP",
    [1]  = "INVTYPE_HEAD",
    [2]  = "INVTYPE_NECK",
    [3]  = "INVTYPE_SHOULDER",
    [4]  = "INVTYPE_BODY",
    [5]  = "INVTYPE_CHEST",
    [6]  = "INVTYPE_WAIST",
    [7]  = "INVTYPE_LEGS",
    [8]  = "INVTYPE_FEET",
    [9]  = "INVTYPE_WRIST",
    [10] = "INVTYPE_HAND",
    [11] = "INVTYPE_FINGER",
    [12] = "INVTYPE_TRINKET",
    [13] = "INVTYPE_WEAPON",
    [14] = "INVTYPE_SHIELD",
    [15] = "INVTYPE_RANGED",
    [16] = "INVTYPE_CLOAK",
    [17] = "INVTYPE_2HWEAPON",
    [18] = "INVTYPE_BAG",
    [19] = "INVTYPE_TABARD",
    [20] = "INVTYPE_ROBE",
    [21] = "INVTYPE_WEAPONMAINHAND",
    [22] = "INVTYPE_WEAPONOFFHAND",
    [23] = "INVTYPE_HOLDABLE",
    [24] = "INVTYPE_AMMO",
    [25] = "INVTYPE_THROWN",
    [26] = "INVTYPE_RANGEDRIGHT",
    [27] = "INVTYPE_QUIVER",
    [28] = "INVTYPE_RELIC",
}
