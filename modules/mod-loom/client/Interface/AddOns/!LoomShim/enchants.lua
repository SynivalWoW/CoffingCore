--[[ !LoomShim/enchants.lua

     Client reconstruction of Ascension's mystic-enchant APIs (C_MysticEnchant),
     backed by the mod-loom server (LoomEnchants.cpp) over LoomNet. Server holds
     the seedable catalog + per-account discovered set (+ stacks) + mystic-scroll
     state; this layer caches it and answers the UI synchronously.
]]

local ME = C_MysticEnchant
local CS, SS = LoomNet.CS, LoomNet.SS

local catalog  = {}   -- [spellID] = { SpellID, Name, Description, Quality, MaxStack, Icon }
local order    = {}   -- catalog spell ids in load order (for paging)
local known    = {}   -- [spellID] = stacks
local state    = { scrolls = 0, progress = 0, level = 1, cost = 100000 }

-- addons notified after each catalog parse (see LoomEnchants_OnCatalogUpdate)
local catalogListeners = {}

LoomNet.on(SS.SEND_ENCHANT_CATALOG, function(body)
    catalog, order = {}, {}
    for rec in string.gmatch(body or "", "([^;]+)") do
        local spell, name, desc, quality, maxstack, icon =
            rec:match("(%d+),([^,]*),([^,]*),([^,]*),(%d+),([^,]*)")
        if spell then
            spell = tonumber(spell)
            catalog[spell] = {
                SpellID = spell, Name = name, Description = desc,
                Quality = quality, MaxStack = tonumber(maxstack), Icon = icon,
            }
            table.insert(order, spell)
        end
    end
    for _, fn in ipairs(catalogListeners) do pcall(fn) end
end)

-- ── public accessors ─────────────────────────────────────────────────────────
-- LoomNet.on is LAST-WINS (one handler per opcode): if another addon registers
-- SS.SEND_ENCHANT_CATALOG it steals the push from this shim and starves
-- C_MysticEnchant. Other addons (CoffingQuest_Enchants) must consume the shim's
-- parsed tables through these instead of re-registering the opcode.
function LoomEnchants_GetCatalog() return catalog, order end
function LoomEnchants_OnCatalogUpdate(fn)
    table.insert(catalogListeners, fn)
    if next(catalog) then pcall(fn) end   -- catalog already arrived: fire now
end

LoomNet.on(SS.SEND_ENCHANT_KNOWN, function(body)
    local head, list = body:match("^([^|]*)|(.*)$")
    if head then
        local s, p, l, c = head:match("(%d+),(%d+),(%d+),(%d+)")
        state = { scrolls = tonumber(s) or 0, progress = tonumber(p) or 0,
                  level = tonumber(l) or 1, cost = tonumber(c) or state.cost }
    end
    known = {}
    for rec in string.gmatch(list or "", "([^;]+)") do
        local spell, stacks = rec:match("(%d+):(%d+)")
        if spell then known[tonumber(spell)] = tonumber(stacks) end
    end
end)

LoomNet.on(SS.SEND_MYSTIC_RESULT, function(_body)
    -- "<0|1>|<spell>" — reveal; known/state refresh via SEND_ENCHANT_KNOWN
end)

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    LoomNet.send(CS.REQUEST_ENCHANT_CATALOG, "")
    LoomNet.send(CS.REQUEST_ENCHANT_KNOWN, "")
end)

-- ── helpers ──────────────────────────────────────────────────────────────────
local function infoFor(spellID)
    local c = catalog[spellID]
    if not c then return nil end
    -- return a fresh table carrying the live stack count
    return {
        SpellID = c.SpellID, Name = c.Name, Description = c.Description,
        Quality = c.Quality, MaxStack = c.MaxStack, Icon = c.Icon,
        StackCount = known[spellID] or 0,
    }
end

-- ── C_MysticEnchant ──────────────────────────────────────────────────────────
ME.GetEnchantInfoBySpell = function(spellID) return infoFor(spellID) end
ME.GetEnchantInfoByItem  = function(_itemID) return nil end  -- no item->enchant map seeded
ME.GetProgress           = function() return state.progress, state.level end
ME.GetMysticScrolls      = function() return state.scrolls end
ME.GetMysticScrollCost   = function() return state.cost end
ME.CanEquipSlot          = function(_slot) return true end
ME.CanInspect            = function(_unit) return false end  -- inspect enchants: future work
ME.Inspect               = function(_unit) end
ME.CanPurchaseMysticExtract = function() return GetMoney() >= state.cost end
ME.PurchaseMysticExtract = function() LoomNet.send(CS.REQUEST_BUY_MYSTIC_EXTRACT, "") end

-- QueryEnchants(page, pageSize, search, filters) -> (results, totalCount)
ME.QueryEnchants = function(page, pageSize, search, filters)
    page = page or 1
    pageSize = pageSize or 1
    local onlyKnown = false
    if filters then
        local kf = Enum.ECFilters.RE_FILTER_KNOWN
        for _, f in ipairs(filters) do if f == kf then onlyKnown = true end end
    end
    local s = search and search ~= "" and search:lower() or nil

    -- build the filtered id list
    local matched = {}
    for _, spell in ipairs(order) do
        local c = catalog[spell]
        local ok = true
        if onlyKnown and not known[spell] then ok = false end
        if ok and s and not (c.Name and c.Name:lower():find(s, 1, true)) then ok = false end
        if ok then table.insert(matched, spell) end
    end

    local total = #matched
    local results, base = {}, (page - 1) * pageSize
    for i = 1, pageSize do
        local spell = matched[base + i]
        if spell then table.insert(results, infoFor(spell)) end
    end
    return results, total
end
