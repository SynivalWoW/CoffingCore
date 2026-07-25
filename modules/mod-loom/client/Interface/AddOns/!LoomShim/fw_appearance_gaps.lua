--[[ !LoomShim/fw_appearance_gaps.lua  (SLICE — "appearance-gaps")

     Fills the TWO remaining runtime gaps that error when the bundled Ascension
     Ascension_AppearanceUI wardrobe frame is built on a stock 3.3.5a (WotLK
     12340, Lua 5.1) client.

     GAP 1 — FilterDropDownButtonMixin
       fw_templates.xml's FilterDropDownButtonTemplate does
       `MixinAndLoadScripts(self, "FilterDropDownButtonMixin")` in its OnLoad, but
       no earlier slice defines that table, so Mixin() would assert at the first
       instance creation (the Filter + Sorting buttons). We define it here as a
       faithful port of Ascension's SharedXML/FilterDropDown.lua, but BACKED BY
       STOCK 3.3.5 UIDropDownMenu (UIDropDownMenu_Initialize / _CreateInfo /
       _AddButton / ToggleDropDownMenu / CloseDropDownMenus / HideDropDownMenu —
       all native on 3.3.5). Methods the consumer actually drives
       (AppearanceCollectionMixin:CreateFilters):
         CreateFilterInfo, AddFilterOption, AddSubFilterOption, AddCategoryOption,
         AddOptionSpacer, SetSingleOptionMode, ClearFilterExcept, GetFilter,
         HasAnyFilters, RegisterCallback ("OnFilterChanged"/"OnFilterCleared").
       Plus the template OnLoad/OnClick/ClearFilterButton path: OnLoad, Initialize,
       GenerateDropDown, ClearFilters, UpdateClearFilterButton, SetFilter, IsFiltered.

     GAP 2 — GetInventorySlotInfoByID(invSlot)
       AppearanceCategorySlotButtonMixin:SetCategory does
       `local _, icon = GetInventorySlotInfoByID(invSlot)` (it uses the 2nd return,
       the slot texture). Stock 3.3.5 only has GetInventorySlotInfo(slotName). We
       map the numeric INVSLOT_* id -> slot-name string and delegate, preserving
       the (slotId, textureName, checkRelic) return shape the caller relies on.

     CONSTRAINTS honored:
       - Valid Lua 5.1, BOM-free, load-safe at file scope.
       - EVERY global is guarded ("X = X or ..." / rawget existence checks) so a
         real client global or an earlier !LoomShim slice always wins.
       - Depends only on stock 3.3.5 globals that exist at runtime
         (UIDropDownMenu_*, GetInventorySlotInfo, INVSLOT_*, CLOSE) plus framework
         helpers already loaded by earlier slices (GenerateClosure, wipe,
         CallbackRegistryMixin).
]]

local _G = _G

-- ===========================================================================
-- Local fallbacks for two helpers the modern FilterDropDown.lua used that the
-- !LoomShim framework does NOT ship (GetKeysArray, table.Copy). We resolve a
-- real one if present, else use a minimal local. These are file-local so they
-- never leak a partial global over a better implementation elsewhere.
-- ===========================================================================

-- table.Copy: a shallow copy (the original used it to snapshot each info table
-- before inserting it into the dropdown list so later edits don't alias).
local function ShallowCopy(src)
    if type(src) ~= "table" then return src end
    local t = {}
    for k, v in pairs(src) do
        t[k] = v
    end
    return t
end

local tableCopy = (type(_G.table) == "table" and type(_G.table.Copy) == "function")
    and _G.table.Copy
    or ShallowCopy

-- GetKeysArray: return an array of a table's keys (used by GetFilterKeys).
local getKeysArray = (type(_G.GetKeysArray) == "function") and _G.GetKeysArray or function(tbl)
    local keys = {}
    if type(tbl) == "table" then
        for k in pairs(tbl) do
            keys[#keys + 1] = k
        end
    end
    return keys
end

-- wipe is shimmed globally by fw_shims.lua; resolve defensively anyway.
local wipeTable = (type(_G.wipe) == "function") and _G.wipe or function(t)
    for k in pairs(t) do t[k] = nil end
    return t
end

-- UIDropDownMenu_RefreshChecks exists on Cataclysm+ but NOT on stock 3.3.5.
-- The modern mixin called it after every filter mutation to repaint open
-- submenu checkmarks; on 3.3.5 the menu re-runs its init func on next open, so
-- a no-op is correct (and we still call the real one if a client provides it).
local function RefreshDropDownChecks()
    local fn = rawget(_G, "UIDropDownMenu_RefreshChecks")
    if type(fn) == "function" then
        fn()
    end
end

-- ===========================================================================
-- GAP 1 — FilterDropDownButtonMixin
-- Guard: only define when nobody (real client / earlier slice) already did.
-- ===========================================================================

if type(rawget(_G, "FilterDropDownButtonMixin")) ~= "table" then

    -- Build on CallbackRegistryMixin (provided by fw_callbackregistry.lua) so
    -- :RegisterCallback / :TriggerEvent work exactly like the real source.
    local base = rawget(_G, "CallbackRegistryMixin")
    local FilterDropDownButtonMixin
    if type(base) == "table" and type(_G.CreateFromMixins) == "function" then
        FilterDropDownButtonMixin = _G.CreateFromMixins(base)
    else
        -- Extremely defensive: framework not loaded (should never happen given
        -- TOC order). Provide minimal stand-ins so the file still loads.
        FilterDropDownButtonMixin = {}
        if type(base) == "table" then
            for k, v in pairs(base) do FilterDropDownButtonMixin[k] = v end
        end
    end
    _G.FilterDropDownButtonMixin = FilterDropDownButtonMixin

    function FilterDropDownButtonMixin:OnLoad()
        if rawget(_G, "CallbackRegistryMixin") and CallbackRegistryMixin.OnLoad then
            CallbackRegistryMixin.OnLoad(self)
        end
        self.singleOptionMode = false
        self.filters = {}
        self.defaults = {}
        self.dropdownInfo = {
            { text = (rawget(_G, "CLOSE") or "Close"), func = function() CloseDropDownMenus() end, notCheckable = true }
        }
        self.menuLists = {}
        if self.GenerateCallbackEvents then
            self:GenerateCallbackEvents({ "OnFilterChanged", "OnFilterCleared" })
        end
    end

    function FilterDropDownButtonMixin:Initialize()
        if not self.initialized then
            self.initialized = true
            UIDropDownMenu_Initialize(self.DropDown, GenerateClosure(self.GenerateDropDown, self), "MENU", 1)
        end
    end

    function FilterDropDownButtonMixin:SetSingleOptionMode(singleOptionMode)
        self.singleOptionMode = singleOptionMode and true or false
    end

    -- Init func for stock 3.3.5 UIDropDownMenu. On 3.3.5 the init func is called
    -- with (frame, level, menuList) where menuList == UIDROPDOWNMENU_MENU_VALUE
    -- (we propagate the parent key via info.value below, which 3.3.5 hands back
    -- here as menuList). Falls back to the global UIDROPDOWNMENU_MENU_VALUE.
    function FilterDropDownButtonMixin:GenerateDropDown(dropdown, level, menuList)
        level = level or 1
        if menuList == nil then
            menuList = rawget(_G, "UIDROPDOWNMENU_MENU_VALUE")
        end
        if level == 1 then
            for _, info in ipairs(self.dropdownInfo) do
                if not info.condition or info.condition() then
                    info.isRadio = info.func and self.singleOptionMode
                    UIDropDownMenu_AddButton(info, level)
                end
            end
        elseif menuList and self.menuLists[menuList] then
            for _, info in ipairs(self.menuLists[menuList]) do
                if not info.condition or info.condition() then
                    info.isRadio = info.func and self.singleOptionMode
                    UIDropDownMenu_AddButton(info, level)
                end
            end
        end
    end

    function FilterDropDownButtonMixin:IsFiltered(key)
        if next(self.filters) then
            return self.filters[key]
        else
            return self.defaults[key]
        end
    end

    function FilterDropDownButtonMixin:IsFilteredFind(partialKey)
        for key in pairs(self.filters) do
            if string.find(key, partialKey, 1, true) then
                return true
            end
        end
    end

    function FilterDropDownButtonMixin:HasAnyFilters()
        local hasFilters = false
        for k, v in pairs(self.filters) do
            if self.defaults[k] ~= v then
                hasFilters = true
                break
            end
        end
        return hasFilters
    end

    function FilterDropDownButtonMixin:GetFilter()
        if next(self.filters) then
            return self.filters
        else
            return self.defaults
        end
    end

    function FilterDropDownButtonMixin:GetFilterKeys()
        if next(self.filters) then
            return getKeysArray(self.filters)
        else
            return getKeysArray(self.defaults)
        end
    end

    function FilterDropDownButtonMixin:UpdateClearFilterButton()
        if self.ClearFilterButton then
            self.ClearFilterButton:SetShown(self:HasAnyFilters())
        end
    end

    function FilterDropDownButtonMixin:SetFilterInternal(key, value)
        self.filters[key] = value and value or nil
        if self.menuLists[key] then
            for _, subInfo in ipairs(self.menuLists[key]) do
                self:SetFilterInternal(subInfo.arg1, value)
            end
        end
    end

    function FilterDropDownButtonMixin:SetFilter(key, value)
        self:SetFilterInternal(key, value)
        self:TriggerEvent("OnFilterChanged", key, value)
        self:UpdateClearFilterButton()
        RefreshDropDownChecks()
    end

    function FilterDropDownButtonMixin:SetToSingleFilter(key)
        wipeTable(self.filters)
        self:SetFilter(key, true)
    end

    function FilterDropDownButtonMixin:AddDefaultFilter(key)
        self.defaults[key] = true
    end

    function FilterDropDownButtonMixin:RemoveDefaultFilter(key)
        self.defaults[key] = nil
    end

    function FilterDropDownButtonMixin:ClearFilters()
        wipeTable(self.filters)
        self:TriggerEvent("OnFilterChanged")
        self:TriggerEvent("OnFilterCleared")
        self:UpdateClearFilterButton()
        RefreshDropDownChecks()
    end

    function FilterDropDownButtonMixin:ClearFilterExcept(...)
        local savedValues = {}
        for i = 1, select("#", ...) do
            local key = select(i, ...)
            savedValues[key] = self.filters[key]
        end
        wipeTable(self.filters)
        for key, value in pairs(savedValues) do
            self.filters[key] = value
        end
        self:TriggerEvent("OnFilterChanged")
        self:TriggerEvent("OnFilterCleared")
        self:UpdateClearFilterButton()
        RefreshDropDownChecks()
    end

    function FilterDropDownButtonMixin:ClearDropDown()
        wipeTable(self.dropdownInfo)
        wipeTable(self.menuLists)
        self.filters = {}
        self.dropdownInfo = {
            { text = (rawget(_G, "CLOSE") or "Close"), func = function() CloseDropDownMenus() end, notCheckable = true }
        }
        self.menuLists = {}
    end

    function FilterDropDownButtonMixin:CreateFilterInfo(text, color, icon, condition, tooltip)
        local info = UIDropDownMenu_CreateInfo()
        text = _G[text] or text
        info.text = (color and color.WrapText and color:WrapText(text)) or text
        info.condition = condition
        if tooltip then
            info.tooltipTitle = info.text
            info.tooltipText = _G[tooltip] or tooltip
        end
        info.keepShownOnClick = 1
        if icon then
            if icon:find("\\") then
                info.icon = icon
            else
                -- stock 3.3.5 has no atlas support; keep the field so a future
                -- atlas-aware shim can use it, but it is harmless/ignored here.
                info.iconAtlas = icon
            end
        end
        return info
    end

    function FilterDropDownButtonMixin:GetDropDownInfoByKey(key)
        for index, info in pairs(self.dropdownInfo) do
            if info.arg1 == key then
                return info
            end
            if info.menuList then
                for _, subInfo in ipairs(self.menuLists[info.menuList]) do
                    if subInfo.arg1 == key then
                        return subInfo
                    end
                end
            end
        end
    end

    function FilterDropDownButtonMixin:AddFilterOption(filterKey, info)
        info.arg1 = filterKey
        info.checked = function()
            return self:IsFiltered(filterKey)
        end
        if info.func then
            local func = info.func
            info.func = function(_, key)
                func()
                key = key or filterKey
                if self.singleOptionMode then
                    if not self:IsFiltered(key) then
                        self:SetToSingleFilter(key)
                    else
                        self:SetFilter(key, not self:IsFiltered(key))
                    end
                else
                    self:SetFilter(key, not self:IsFiltered(key))
                end
            end
        else
            info.func = function(_, key)
                key = key or filterKey
                if self.singleOptionMode then
                    if not self:IsFiltered(key) then
                        self:SetToSingleFilter(key)
                    else
                        self:SetFilter(key, not self:IsFiltered(key))
                    end
                else
                    self:SetFilter(key, not self:IsFiltered(key))
                end
            end
        end
        -- insert at end (but not +1) to keep the close button at the bottom
        table.insert(self.dropdownInfo, #self.dropdownInfo, tableCopy(info))
    end

    function FilterDropDownButtonMixin:AddCategoryOption(filterKey, name, tooltip, icon)
        local info = UIDropDownMenu_CreateInfo()
        info.text = _G[name] or name
        info.arg1 = filterKey
        if tooltip then
            info.tooltipTitle = info.text
            info.tooltipText = _G[tooltip] or tooltip
        end
        info.tooltip = tooltip
        if icon then
            if icon:find("\\") then
                info.icon = icon
            else
                info.iconAtlas = icon
            end
        end
        -- insert at end (but not +1) to keep the close button at the bottom
        table.insert(self.dropdownInfo, #self.dropdownInfo, tableCopy(info))
    end

    function FilterDropDownButtonMixin:AddOptionSpacer(condition)
        -- insert at end (but not +1) to keep the close button at the bottom
        local info = UIDropDownMenu_CreateInfo()
        info.hasArrow = false
        info.isTitle = true
        info.notCheckable = true
        info.condition = condition
        table.insert(self.dropdownInfo, #self.dropdownInfo, tableCopy(info))
    end

    function FilterDropDownButtonMixin:AddHeader(text, condition)
        -- insert at end (but not +1) to keep the close button at the bottom
        local info = UIDropDownMenu_CreateInfo()
        info.hasArrow = false
        info.isTitle = true
        info.notCheckable = true
        info.condition = condition
        info.text = text
        table.insert(self.dropdownInfo, #self.dropdownInfo, tableCopy(info))
    end

    function FilterDropDownButtonMixin:AddSubFilterOption(parentFilterKey, subMenuKey, info)
        local parentInfo = self:GetDropDownInfoByKey(parentFilterKey)
        if not parentInfo then
            return
        end

        parentInfo.hasArrow = true
        parentInfo.menuList = parentFilterKey
        -- stock 3.3.5 dispatches submenus via info.value (handed back to the init
        -- func as menuList / UIDROPDOWNMENU_MENU_VALUE). Mirror menuList onto value.
        parentInfo.value = parentFilterKey

        if not self.menuLists[parentFilterKey] then
            self.menuLists[parentFilterKey] = {}

            -- parent is checked if any of its subfilters (or sub-subfilters) is set
            parentInfo.checked = function()
                if self:IsFiltered(parentInfo.arg1) then
                    return true
                end
                for _, subInfo in ipairs(self.menuLists[parentFilterKey]) do
                    if self.menuLists[subInfo.arg1] then
                        for _, subSubInfo in ipairs(self.menuLists[subInfo.arg1]) do
                            if self:IsFiltered(subSubInfo.arg1) then
                                return true
                            end
                        end
                    end
                    if self:IsFiltered(subInfo.arg1) then
                        return true
                    end
                end
                return false
            end
        end

        info.arg1 = subMenuKey
        info.checked = function()
            return self:IsFiltered(subMenuKey)
        end
        if info.func then
            local func = info.func
            info.func = function(_, key)
                func()
                key = key or subMenuKey
                self:SetFilter(key, not self:IsFiltered(key))
            end
        else
            info.func = function(_, key)
                key = key or subMenuKey
                self:SetFilter(key, not self:IsFiltered(key))
            end
        end
        table.insert(self.menuLists[parentFilterKey], tableCopy(info))
    end

end

-- ===========================================================================
-- GAP 2 — GetInventorySlotInfoByID(invSlot)
-- Map a numeric WotLK INVSLOT_* id -> slot-name string, then delegate to the
-- stock 3.3.5 GetInventorySlotInfo(slotName), preserving its return shape:
--   slotId (number), textureName (string), checkRelic (boolean)
-- The consumer (AppearanceCategorySlotButtonMixin:SetCategory) uses the 2nd
-- return (textureName) as the empty-slot icon.
-- Guard: only define when nobody (real client / earlier slice) already did.
-- ===========================================================================

if type(rawget(_G, "GetInventorySlotInfoByID")) ~= "function" then

    -- Resolve INVSLOT_* numeric ids defensively: prefer the real client globals
    -- (they exist on 3.3.5), fall back to the canonical WotLK numbering 1..19.
    local function inv(name, default)
        local v = rawget(_G, name)
        if type(v) == "number" then return v end
        return default
    end

    -- numeric id -> the slot-name string GetInventorySlotInfo expects.
    local ID_TO_SLOTNAME = {
        [inv("INVSLOT_HEAD",      1)]  = "HeadSlot",
        [inv("INVSLOT_NECK",      2)]  = "NeckSlot",
        [inv("INVSLOT_SHOULDER",  3)]  = "ShoulderSlot",
        [inv("INVSLOT_BODY",      4)]  = "ShirtSlot",     -- body == shirt
        [inv("INVSLOT_CHEST",     5)]  = "ChestSlot",
        [inv("INVSLOT_WAIST",     6)]  = "WaistSlot",
        [inv("INVSLOT_LEGS",      7)]  = "LegsSlot",
        [inv("INVSLOT_FEET",      8)]  = "FeetSlot",
        [inv("INVSLOT_WRIST",     9)]  = "WristSlot",
        [inv("INVSLOT_HAND",      10)] = "HandsSlot",
        [inv("INVSLOT_FINGER1",   11)] = "Finger0Slot",
        [inv("INVSLOT_FINGER2",   12)] = "Finger1Slot",
        [inv("INVSLOT_TRINKET1",  13)] = "Trinket0Slot",
        [inv("INVSLOT_TRINKET2",  14)] = "Trinket1Slot",
        [inv("INVSLOT_BACK",      15)] = "BackSlot",
        [inv("INVSLOT_MAINHAND",  16)] = "MainHandSlot",
        [inv("INVSLOT_OFFHAND",   17)] = "SecondaryHandSlot",
        [inv("INVSLOT_RANGED",    18)] = "RangedSlot",
        [inv("INVSLOT_TABARD",    19)] = "TabardSlot",
    }

    function _G.GetInventorySlotInfoByID(invSlot)
        local slotName = ID_TO_SLOTNAME[invSlot]
        if not slotName then
            return nil
        end
        if type(rawget(_G, "GetInventorySlotInfo")) == "function" then
            return GetInventorySlotInfo(slotName)   -- slotId, textureName, checkRelic
        end
        return nil
    end

end
