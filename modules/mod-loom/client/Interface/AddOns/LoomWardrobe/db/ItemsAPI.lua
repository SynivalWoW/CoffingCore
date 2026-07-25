-- LoomWardrobe/db/ItemsAPI.lua — ported from AppearanceBuddy (Doodihealz/Corey),
-- itself derived from DressMe (GetLocalPlayer). See CREDITS.txt.
--
-- LoomWardrobe adaptations:
--   * every lookup also iterates the Loom.Forge-generated CQ appendix
--     (ns.itemsCQ, db/ItemsDB_CQ.lua) after the stock dataset;
--   * adds a lazily-built plain-name index (color codes stripped) used by the
--     wardrobe search box and the !LoomShim collect toasts;
--   * exposes a tiny global, LoomWardrobeItemsAPI, so !LoomShim (a separate
--     addon, loads first, resolves at call time) can name toasted appearances.

local addon, ns = ...
local items = ns.items
local itemsCQ = ns.itemsCQ or {}
local databases = { items, itemsCQ }


local function getIndex(array, value)
    for i = 1, #array do
        if array[i] == value then
            return i
        end
    end
    return nil
end

-- "Armor" nests the armor slots one level deeper (ItemsDB heritage layout).
local function sectionFor(db, whatSlot)
    if db[whatSlot] ~= nil then return db[whatSlot] end
    local armor = db["Armor"]
    return armor and armor[whatSlot] or nil
end


-- Returns all the appearances for the given slot/subclass (stock + CQ appendix).
function ns.GetSubclassRecords(whatSlot, whatSubclass)
    assert(type(whatSlot) == "string", "'slot' is mandatory and must be 'string'.")
    assert(type(whatSubclass) == "string", "'subclass' is mandatory and must be 'string' but given `"..tostring(whatSubclass).."`.")
    local out = {}
    for d = 1, #databases do
        local slotData = sectionFor(databases[d], whatSlot)
        local records = slotData and slotData[whatSubclass]
        if records then
            for i = 1, #records do out[#out + 1] = records[i] end
        end
    end
    return out
end


-- Returns the record (ids, names, index, subclass) holding the given itemId for
-- the given slot — i.e. all items sharing its appearance. Searches the stock
-- dataset first, then the CQ appendix.
function ns.FindRecord(whatSlot, whatItem)
    assert(type(whatSlot) == "string", "'slot' is mandatory and must be 'string'.")
    assert(type(whatItem) == "number", "'itemId' is mandatory and must be integer.")
    for d = 1, #databases do
        local slotData = sectionFor(databases[d], whatSlot)
        if slotData then
            for subclass, subclassRecords in pairs(slotData) do
                for _, data in pairs(subclassRecords) do
                    local ids = data[1]
                    local names = data[2]
                    local index = getIndex(ids, whatItem)
                    if index ~= nil then
                        return ids, names, index, subclass
                    end
                end
            end
        end
    end
end


-- ── plain-name index (LoomWardrobe addition) ─────────────────────────────────
-- [itemId] = "Item Name" with quality color codes stripped. Built once, lazily,
-- over the whole dataset (stock + CQ); ~21.6k entries, a one-time cost on first
-- search/toast. Names never touch GetItemInfo (WDB writing is disabled on CQ).
local nameIndex = nil

local function stripColor(s)
    s = tostring(s or "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
    s = s:gsub("|r", "")
    return s
end

local function harvest(t)
    local first = t[1]
    if type(first) == "table" and type(first[1]) == "table" then
        -- records array: each entry = { {itemIds}, {coloredNames} }
        for i = 1, #t do
            local ids, names = t[i][1], t[i][2]
            if type(ids) == "table" and type(names) == "table" then
                for j = 1, #ids do
                    local id = ids[j]
                    if id and nameIndex[id] == nil then
                        nameIndex[id] = stripColor(names[j])
                    end
                end
            end
        end
        return
    end
    for _, v in pairs(t) do
        if type(v) == "table" then harvest(v) end
    end
end

function ns.GetNameIndex()
    if nameIndex == nil then
        nameIndex = {}
        for d = 1, #databases do harvest(databases[d]) end
    end
    return nameIndex
end

function ns.FindName(itemId)
    if type(itemId) ~= "number" then return nil end
    -- Prefer the complete item_template-derived name DB (db/NamesDB_CQ.lua, ~61.8k
    -- entries). The AppearanceBuddy ItemsDB below only covers stock items, so custom
    -- CoffingQuest appearances resolved to nil there -> the wardrobe showed
    -- "Appearance #N" and its search box (which filters by name) returned nothing.
    local n = ns.namesCQ and ns.namesCQ[itemId]
    if n and n ~= "" then return n end
    return ns.GetNameIndex()[itemId]
end


-- ── icon index (2026-07-05) ──────────────────────────────────────────────────
-- displayID -> inventory-icon name, generated from ItemDisplayInfo.dbc into
-- db/IconsDB_CQ.lua (ns.iconsCQ). The wardrobe grid is keyed by displayID
-- (appearanceID == item displayID); GetItemIcon(entry) returns nil for
-- CoffingQuest custom items the client Item.dbc lacks, so the grid showed a red
-- "?" for every cell. FindIcon resolves the icon straight from the DBC data.
function ns.FindIcon(displayID)
    if type(displayID) ~= "number" then return nil end
    local db = ns.iconsCQ
    local ic = db and db[displayID]
    if ic and ic ~= "" then
        return "Interface\\Icons\\" .. ic
    end
    return nil
end


-- ── cross-addon surface (consumed by !LoomShim collect toasts + CQWardrobe) ──
LoomWardrobeItemsAPI = {
    FindName = function(itemId) return ns.FindName(itemId) end,
    FindIcon = function(displayID) return ns.FindIcon(displayID) end,
}
