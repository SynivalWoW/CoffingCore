AppearanceCollectionMixin = CreateFromMixins("NineSlicePanelMixin", "TabSystemMixin")

-- see bottom of file
local CATEGORY_TAB_LAYOUT_FUNC -- custom layout functions per appearance type
local CATEGORY_TAB_LAYOUT_WIDTH -- extra width from custom layout functions so tabs stay centered

local DefaultFilter = {}
local DefaultSorting = {}

local HideCategories = {
    ["APPEARANCE_TYPE_ITEM_SET"] = true,
    ["APPEARANCE_TYPE_OUTFIT"] = true,
    ["APPEARANCE_TYPE_MOUNT"] = true,
    ["APPEARANCE_TYPE_COMPANION"] = true,
    ["APPEARANCE_TYPE_TOY"] = true,
}

function AppearanceCollectionMixin:OnLoad()
    CallbackRegistryMixin.OnLoad(self)
    NineSlicePanelMixin.OnLoad(self)
    TabSystemMixin.OnLoad(self)
    self:EnableMouseWheel(true)
    self:CreateAppearanceTypeTabs()
    self:CreateCategoryTabs()
    self:CreateFilters()
    self.page = 1
    self.maxPages = 1
    
    AppearanceUI:RegisterCallback("OnAppearanceTypeSelected", self.SetAppearanceType, self)
    AppearanceUI:RegisterCallback("OnCategorySelected", self.SetCategory, self)

    -- Shelf the OnDataUpdate listener registration into OnShow.  OnLoad runs
    -- during XML parse/layout before !LoomAscensionShim has installed
    -- C_AppearanceCollection.OnDataUpdate (its real shim is loaded after
    -- !LoomShim's stub table is created).  Calling it here would pass a nil
    -- function; MixinAndLoadScripts wraps the whole OnLoad in pcall, so the
    -- error is swallowed silently and no listener ever registers — leaving
    -- poke listeners=0 and permanently empty grid.
    -- OnShow runs after all addon Lua has executed, so the real method is
    -- present by then.
    self._dataListenerArmed = false
end

function AppearanceCollectionMixin:CreateAppearanceTypeTabs()
    self:SetTabTemplate("AppearanceTypeTabTemplate")
    self:SetTabSelectedSound(SOUNDKIT.CHARACTER_SHEET_TAB)
    self:SetTabPoint("BOTTOMLEFT", self, "TOPLEFT", 0, -2)
    local tab
    for index, appearanceType in ipairs(C_AppearanceCollection.GetAppearanceTypes()) do
        if appearanceType ~= "APPEARANCE_TYPE_NONE" and appearanceType ~= "APPEARANCE_TYPE_ILLUSION" then
            tab = self:AddTab(_G[appearanceType] or appearanceType)
            tab.appearanceType = appearanceType
        end
    end

    self:RegisterCallback("OnTabSelected", self.OnAppearanceTypeSelected, self)
end

function AppearanceCollectionMixin:CreateCategoryTabs()
    MixinAndLoadScripts(self.Categories, "TabSystemMixin")
    self.Categories:SetTabTemplate("AppearanceCategoryTabTemplate")
    self.Categories:SetTabSelectedSound(SOUNDKIT.CHAT_SCROLL_BUTTON)
    self.Categories:SetTabPadding(4, 0)
    self.Categories:RegisterCallback("OnTabSelected", self.OnCategorySelected, self)
end

function AppearanceCollectionMixin:CreateFilters()
    local filter = self.Filter
    filter:RegisterCallback("OnFilterChanged", GenerateClosure(self.RefreshCategory, self))
    
    local function IsWeaponCategory()
        return self.categoryID == 13 or self.categoryID == 14
    end
    
    local function IsMainHandCategory()
        return self.categoryID == 13
    end
    
    local function IsOffHandCategory()
        return self.categoryID == 14
    end
    
    local function IsArmorCategory()
        return self.categoryID < 12 and self.categoryID > 0
    end
    
    local function IsRangedCategory()
        -- mod-loom's Ranged category is 15 (LoomCollections.cpp's
        -- InvTypeToCategory), not retail's 12 -- this literal was never
        -- remapped when the addon was ported and would never match.
        return self.categoryID == 15
    end
    
    local function IsNotItemSets()
        return self.appearanceType ~= "APPEARANCE_TYPE_ITEM_SET"
    end
    
    local function CanShowThrown()
        return IsRangedCategory() and C_Config.GetBoolConfig("CONFIG_THROWN_WEAPON_APPEARANCES_ENABLED")
    end

    filter:AddFilterOption("FILTER_COLLECTED", filter:CreateFilterInfo(TRANSMOG_COLLECTED))
    filter:AddFilterOption("FILTER_UNCOLLECTED", filter:CreateFilterInfo(TRANSMOG_NOT_COLLECTED))

    -- Web Store / Ethereal Bazaar filter options removed 2026-07-03: CoffingQuest
    -- has neither system (they're retail-Ascension's real-money store and its own
    -- in-game marketplace); the backing shim always returned false/empty for both.

    filter:AddOptionSpacer()
    filter:AddCategoryOption("QUALITY", QUALITY)
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_POOR", filter:CreateFilterInfo("ITEM_QUALITY0_DESC", ITEM_QUALITY_COLORS[0]))
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_NORMAL", filter:CreateFilterInfo("ITEM_QUALITY1_DESC", ITEM_QUALITY_COLORS[1]))
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_UNCOMMON", filter:CreateFilterInfo("ITEM_QUALITY2_DESC", ITEM_QUALITY_COLORS[2]))
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_RARE", filter:CreateFilterInfo("ITEM_QUALITY3_DESC", ITEM_QUALITY_COLORS[3]))
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_EPIC", filter:CreateFilterInfo("ITEM_QUALITY4_DESC", ITEM_QUALITY_COLORS[4]))
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_LEGENDARY", filter:CreateFilterInfo("ITEM_QUALITY5_DESC", ITEM_QUALITY_COLORS[5]))
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_ARTIFACT", filter:CreateFilterInfo("ITEM_QUALITY6_DESC", ITEM_QUALITY_COLORS[6]))
    filter:AddSubFilterOption("QUALITY", "FILTER_ITEM_QUALITY_HEIRLOOM", filter:CreateFilterInfo("ITEM_QUALITY7_DESC", ITEM_QUALITY_COLORS[7]))
    filter:AddOptionSpacer()

    filter:AddFilterOption("FILTER_INVTYPE_MAINHAND", filter:CreateFilterInfo(INVTYPE_WEAPONMAINHAND, nil, nil, IsMainHandCategory))
    filter:AddFilterOption("FILTER_INVTYPE_OFFHAND", filter:CreateFilterInfo(INVTYPE_WEAPONOFFHAND, nil, nil, IsOffHandCategory))
    filter:AddFilterOption("FILTER_WEAPON_AXE", filter:CreateFilterInfo(ITEM_SUBCLASS_2_0, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_AXE2", filter:CreateFilterInfo(ITEM_SUBCLASS_2_1, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_BOW", filter:CreateFilterInfo(ITEM_SUBCLASS_2_2, nil, nil, IsRangedCategory))
    filter:AddFilterOption("FILTER_WEAPON_GUN", filter:CreateFilterInfo(ITEM_SUBCLASS_2_3, nil, nil, IsRangedCategory))
    filter:AddFilterOption("FILTER_WEAPON_MACE", filter:CreateFilterInfo(ITEM_SUBCLASS_2_4, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_MACE2", filter:CreateFilterInfo(ITEM_SUBCLASS_2_5, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_POLEARM", filter:CreateFilterInfo(ITEM_SUBCLASS_2_6, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_SWORD", filter:CreateFilterInfo(ITEM_SUBCLASS_2_7, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_SWORD2", filter:CreateFilterInfo(ITEM_SUBCLASS_2_8, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_STAFF", filter:CreateFilterInfo(ITEM_SUBCLASS_2_10, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_FIST", filter:CreateFilterInfo(ITEM_SUBCLASS_2_13, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_DAGGER", filter:CreateFilterInfo(ITEM_SUBCLASS_2_15, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_SPEAR", filter:CreateFilterInfo(ITEM_SUBCLASS_2_17, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_WEAPON_CROSSBOW", filter:CreateFilterInfo(ITEM_SUBCLASS_2_18, nil, nil, IsRangedCategory))
    filter:AddFilterOption("FILTER_WEAPON_WAND", filter:CreateFilterInfo(ITEM_SUBCLASS_2_19, nil, nil, IsRangedCategory))
    filter:AddFilterOption("FILTER_WEAPON_FISHING_POLE", filter:CreateFilterInfo(ITEM_SUBCLASS_2_20, nil, nil, IsWeaponCategory))
    filter:AddFilterOption("FILTER_ARMOR_CLOTH", filter:CreateFilterInfo(ITEM_SUBCLASS_4_1, nil, nil, IsArmorCategory))
    filter:AddFilterOption("FILTER_ARMOR_LEATHER", filter:CreateFilterInfo(ITEM_SUBCLASS_4_2, nil, nil, IsArmorCategory))
    filter:AddFilterOption("FILTER_ARMOR_MAIL", filter:CreateFilterInfo(ITEM_SUBCLASS_4_3, nil, nil, IsArmorCategory))
    filter:AddFilterOption("FILTER_ARMOR_PLATE", filter:CreateFilterInfo(ITEM_SUBCLASS_4_4, nil, nil, IsArmorCategory))
    filter:AddFilterOption("FILTER_ARMOR_SHIELD", filter:CreateFilterInfo(ITEM_SUBCLASS_4_6, nil, nil, IsOffHandCategory))
    filter:AddFilterOption("FILTER_INVTYPE_HOLDABLE", filter:CreateFilterInfo(ITEM_SUBCLASS_2_14, nil, nil, IsOffHandCategory))
    filter:AddFilterOption("FILTER_WEAPON_THROWN", filter:CreateFilterInfo(ITEM_SUBCLASS_2_16, nil, nil, CanShowThrown()))

    local sortOrder = self.Sorting
    sortOrder:RegisterCallback("OnFilterChanged", GenerateClosure(self.RefreshCategory, self))
    sortOrder:SetSingleOptionMode(true)

    
    sortOrder:AddFilterOption("SORT_RECENTLY_COLLECTED_DESC", filter:CreateFilterInfo(ORDER_BY_RECENT_COLLECTION, nil, nil, IsNotItemSets))
    sortOrder:AddFilterOption("SORT_RECENTLY_COLLECTED_ASC", filter:CreateFilterInfo(ORDER_BY_OLDEST_COLLECTION, nil, nil, IsNotItemSets))

    sortOrder:AddOptionSpacer(IsNotItemSets)

    sortOrder:AddFilterOption("SORT_ALPHABETICAL_ASC", filter:CreateFilterInfo(ORDER_BY_ALPHABETICAL_AZ))
    sortOrder:AddFilterOption("SORT_ALPHABETICAL_DESC", filter:CreateFilterInfo(ORDER_BY_ALPHABETICAL_ZA))

    sortOrder:AddOptionSpacer()

    sortOrder:AddFilterOption("SORT_ID_ASC", filter:CreateFilterInfo(ORDER_BY_APPEARANCE_ID_ASC))
    sortOrder:AddFilterOption("SORT_ID_DESC", filter:CreateFilterInfo(ORDER_BY_APPEARANCE_ID_DESC))
end

function AppearanceCollectionMixin:OnAppearanceTypeSelected(tabID, tab)
    local appearanceType = tab.appearanceType
    AppearanceUI:TriggerEvent("OnAppearanceTypeSelected", appearanceType)
end

function AppearanceCollectionMixin:SetAppearanceType(appearanceType)
    self.appearanceType = appearanceType

    for _, tab in self:EnumerateTabs() do
        tab:SetTabSelected(tab.appearanceType == appearanceType)
    end

    if appearanceType == "APPEARANCE_TYPE_OUTFIT" then
        self.Filter:Hide()
        self.Sorting:Hide()
        self.SearchBox:SetPoint("TOP", self, "TOP", 0, -6)
    else
        self.Filter:Show()
        self.Sorting:Show()
        self.SearchBox:SetPoint("TOP", self, "TOP", -88, -6)
    end

    self.SearchBox:SetText("")

    self:UpdateCategories()
    self.Categories:SelectFirstEnabledTab()
end

function AppearanceCollectionMixin:UpdateCategories()
    self.Categories:RemoveAllTabs()
    local categories
    if self.appearanceType == "APPEARANCE_TYPE_ILLUSION" then
        categories = C_AppearanceCollection.GetCategoriesForType("APPEARANCE_TYPE_ITEM")
    else
        categories = C_AppearanceCollection.GetCategoriesForType(self.appearanceType)
    end

    if CATEGORY_TAB_LAYOUT_FUNC[self.appearanceType] then
        self.Categories:SetTabLayout(CATEGORY_TAB_LAYOUT_FUNC[self.appearanceType])
    else
        self.Categories:SetTabLayout("HORIZONTAL")
    end

    -- item sets and outfits have 1 category, so we hide the category tabs
    local IsHiddenCategories = HideCategories[self.appearanceType]
    
    for _, categoryID in ipairs(categories) do
        local name, icon = C_AppearanceCollection.GetCategoryInfo(categoryID)
        local tab = self.Categories:AddTab(name)
        tab:SetCategory(categoryID, icon)
        tab:SetTooltip(name or "")
        tab:SetFrameLevel(self.Categories:GetFrameLevel() + 1)
        tab:SetScale(1)
        tab.isIllusionTab = nil
        tab.parent = nil
        tab:SetShown(not IsHiddenCategories)

        local illusionCategory = AppearanceUtil.GetCategoryIllusionCategoryID(categoryID)
        if illusionCategory then
            local illusionName, illusionIcon = C_AppearanceCollection.GetCategoryInfo(illusionCategory)
            local illusionTab = self.Categories:AddTab(illusionName)
            illusionTab.isIllusionTab = true
            illusionTab.parent = tab
            illusionTab:SetScale(0.6)
            illusionTab:SetCategory(illusionCategory, illusionIcon)
            illusionTab:SetTooltip(illusionName)
            illusionTab:SetFrameLevel(tab:GetFrameLevel() + 5)
        end
    end
    
    local extraWidth = CATEGORY_TAB_LAYOUT_WIDTH[self.appearanceType] or 0
    self.Categories:SetTabPoint("TOP", self.Categories, "TOP", -((((#categories - 1) * ( self.Categories:GetTabPadding() + 32)) - extraWidth) / 2), -38)
    self.Categories:UpdateTabLayout()
end

function AppearanceCollectionMixin:OnCategorySelected(tabID, tab)
    AppearanceUI:TriggerEvent("OnCategorySelected", tab:GetCategory())
end

function AppearanceCollectionMixin:RefreshCategory()
    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r RefreshCategory catID=" .. tostring(self.categoryID) .. " search=" .. tostring(self.SearchBox:GetText():trim()))
    end
    local filter = self.Filter:HasAnyFilters() and self.Filter:GetFilter() or DefaultFilter
    local sorting = self.Sorting:HasAnyFilters() and self.Sorting:GetFilter() or DefaultSorting
    C_AppearanceCollection.ApplyCategoryFilter(self.categoryID, self.SearchBox:GetText():trim(), filter, sorting)
    local collected, numAppearances = C_AppearanceCollection.GetCollectedCount(self.categoryID)

    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r RefreshCategory collected=" .. tostring(collected) .. " total=" .. tostring(numAppearances))
    end

    self.Progress:SetMinMaxValues(0, numAppearances)
    self.Progress:SetValue(collected)
    self.Progress:SetText(TRANSMOG_COLLECTED .. " " .. collected .. " / " .. numAppearances)

    self.page = 1
    self.maxPages = C_AppearanceCollection.GetCategoryMaxPages()
    self._lastRenderedPages = self.maxPages

    -- If the active category has not finished loading from the server yet, flag a
    -- pending re-render so the OnDataUpdate bridge refreshes us the moment the
    -- catalog page(s) arrive (otherwise the first draw — taken while the request is
    -- still in flight — stays empty forever).
    if C_AppearanceCollection.IsCategoryLoaded then
        self._needsData = not C_AppearanceCollection.IsCategoryLoaded(self.categoryID)
    end

    self:UpdatePage()
end

function AppearanceCollectionMixin:SetCategory(categoryID)
    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r SetCategory catID=" .. tostring(categoryID))
    end
    self.categoryID = categoryID
    for _, tab in self.Categories:EnumerateTabs() do
        tab:SetTabSelected(tab:GetCategory() == categoryID)
    end
    
    CloseDropDownMenus()
    self.Filter:ClearFilterExcept("FILTER_COLLECTED", "FILTER_UNCOLLECTED") -- this will update filter, which will trigger RefreshCategory
    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r SetCategory done")
    end
end

function AppearanceCollectionMixin:UpdatePage()
    local ids = C_AppearanceCollection.GetCategoryAppearances(self.page)
    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r UpdatePage page=" .. tostring(self.page) .. " maxPages=" .. tostring(self.maxPages) .. " idsLen=" .. tostring(#ids))
    end
    self.PageText:SetFormattedText("Page %s / %s", self.page, self.maxPages)
    self._everRendered = true
    self:UpdateAppearances()
end

function AppearanceCollectionMixin:OnMouseWheel(delta)
    if delta < 0 then
        self.PageRightButton:Click()
    else
        self.PageLeftButton:Click()
    end
end 

function AppearanceCollectionMixin:OnShow()
    self:RegisterEvent("APPEARANCE_COLLECTED")
    self:RegisterEvent("APPEARANCE_UNCOLLECTED")
    self:RegisterEvent("VIEWABLE_APPEARANCES_RESET")
    self._everRendered = nil

    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r OnShow; tabID=" .. tostring(self:GetCurrentTabID()) .. " catTabID=" .. tostring(self.Categories and self.Categories:GetCurrentTabID()))
    end

    -- Debug: show data listener state
    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage(string.format("|cffffff00[DEBUG AC]|r OnShow listeners_armed=%s", tostring(self._dataListenerArmed)))
    end

    -- Arm the data listener here (not in OnLoad, which runs before !LoomAscensionShim sets C_AppearanceCollection.OnDataUpdate)
    if not self._dataListenerArmed and C_AppearanceCollection and C_AppearanceCollection.OnDataUpdate then
        local ok, err = pcall(function()
            C_AppearanceCollection.OnDataUpdate(function()
                if not self:IsShown() then return end
                if self.categoryID == nil then return end
                local pages = C_AppearanceCollection.GetCategoryMaxPages()
                if pages ~= self._lastRenderedPages or self._needsData then
                    self._needsData = false
                    self:RefreshCategory()
                end
            end)
        end)
        self._dataListenerArmed = ok
        if DEFAULT_CHAT_FRAME then
            -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r OnDataUpdate arm=" .. tostring(ok))
            if ok then
                -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[DEBUG AC]|r LISTENER ARMED — catalog data will now trigger RefreshCategory")
            end
        end
        if not ok and DEFAULT_CHAT_FRAME then
            -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffff5555[DEBUG AC]|r OnDataUpdate arm FAILED: " .. tostring(err))
        end
    end
    -- [note: no second end here; dispatch_ok block begins below]

    -- Guard the dispatch chain against restricted-context taint faults. If
    -- any co-registrant (e.g. the player-model handler) faults, the
    -- CallbackRegistry swallows the error silently and the page text stays
    -- at its XML default "PAGE %s / %s" with a blank grid. Wrap each step
    -- in pcall so OnShow always reaches the unconditional formatter below.
    local dispatch_ok = true
    if not self:GetCurrentTabID() then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r branch: SelectFirstEnabledTab (appearance type)") end
        dispatch_ok = pcall(self.SelectFirstEnabledTab, self)
    elseif not self.Categories:GetCurrentTabID() then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r branch: SelectFirstEnabledTab (categories)") end
        dispatch_ok = pcall(self.Categories.SelectFirstEnabledTab, self.Categories)
    else
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r branch: UpdatePage") end
        dispatch_ok = pcall(self.UpdatePage, self)
    end

    if DEFAULT_CHAT_FRAME then
        -- (debug spam disabled 2026-07-03, empty-catalog investigation) DEFAULT_CHAT_FRAME:AddMessage("|cffffff00[DEBUG AC]|r dispatch_ok=" .. tostring(dispatch_ok) .. " _everRendered=" .. tostring(self._everRendered))
    end

    if not dispatch_ok or not self._everRendered then
        if self.categoryID == nil and self.Categories and self.Categories.SelectFirstEnabledTab then
            pcall(self.Categories.SelectFirstEnabledTab, self.Categories)
        end
        if self.categoryID ~= nil and not self._everRendered then
            pcall(self.RefreshCategory, self)
        end
        -- Unconditional final page text formatter -- guarantees the XML
        -- default "PAGE %s / %s" never sticks.
        self.page = self.page or 1
        self.maxPages = self.maxPages or 1
        if self.PageText then
            self.PageText:SetFormattedText("Page %s / %s", self.page, self.maxPages)
        end
    end
end

function AppearanceCollectionMixin:OnHide()
    self:UnregisterEvent("APPEARANCE_COLLECTED")
    self:UnregisterEvent("APPEARANCE_UNCOLLECTED")
    self:UnregisterEvent("VIEWABLE_APPEARANCES_RESET")
end

function AppearanceCollectionMixin:VIEWABLE_APPEARANCES_RESET()
    AppearanceUI:TriggerEvent("OnAppearanceTypeSelected", "APPEARANCE_TYPE_ITEM")
end

function AppearanceCollectionMixin:APPEARANCE_COLLECTED()
    PlaySound(SOUNDKIT.UI_VOIDSTORAGE_UNLOCK)
    self:RefreshCategory()
end

function AppearanceCollectionMixin:APPEARANCE_UNCOLLECTED()
    PlaySound(SOUNDKIT.UI_VOIDSTORAGE_DEPOSIT)
    self:RefreshCategory()
end

function AppearanceCollectionMixin:InternalUpdateAppearances(dt)
    self.updateDelay = self.updateDelay - dt
    if self.updateDelay > 0 then
        return
    end

    if self.pendingUpdate then
        local data = tremove(self.pendingUpdate, 1)
        if not data then
            self.pendingUpdate = nil
            self:SetScript("OnUpdate", nil)
            return
        end
        self.updateDelay = 0.01
        local model, appearanceID, isLargerDisplay, setPoint = unpack(data)
        if isLargerDisplay then
            model:SetScale(1.2)
            if setPoint then
                local x = -((5 * ( 16 + 78)) / 2)
                local y = -38
                model:ClearAndSetPoint("TOP", x, y)
            end
            if self.appearanceType == "APPEARANCE_TYPE_ITEM_SET" then
                model:SetAppearanceID(appearanceID, self.categoryID)
            else
                model:SetOutfitDisplay(appearanceID, self.categoryID)
            end
        else
            model:SetScale(1)
            if setPoint then
                local x = -((5 * ( 16 + 78)) / 2)
                local y = -112
                model:ClearAndSetPoint("TOP", x, y)
            end
            model:SetAppearanceID(appearanceID, self.categoryID)
        end

    else
        self.pendingUpdate = {}
        
        local isLargerDisplay = self.appearanceType == "APPEARANCE_TYPE_ITEM_SET" or self.appearanceType == "APPEARANCE_TYPE_OUTFIT"
        self.Progress:SetShown(not isLargerDisplay)
        -- Anti-dim: ensure the collected/progress bar stays legible even if
        -- the inherited template applies a dark backdrop.
        if self.Progress and self.Progress.SetAlpha then
            self.Progress:SetAlpha(1)
        end

        local appearanceIDs = C_AppearanceCollection.GetCategoryAppearances(self.page)
        for i, model in ipairs(self.Models) do
            tinsert(self.pendingUpdate, { model, appearanceIDs[i], isLargerDisplay, i == 1 })
        end
    end
end

function AppearanceCollectionMixin:UpdateAppearances()
    self:MarkDirty()
end

function AppearanceCollectionMixin:MarkDirty()
    self.updateDelay = (self.appearanceType == "APPEARANCE_TYPE_ITEM_SET" or self.appearanceType == "APPEARANCE_TYPE_OUTFIT") and 0.1 or 0
    self.pendingUpdate = nil
    self:SetScript("OnUpdate", AppearanceCollectionMixin.InternalUpdateAppearances)
end

function AppearanceCollectionMixin:NextPage()
    self.page = self.page + 1
    if self.page > self.maxPages then
        self.page = 1
    end
    self:UpdatePage()
end 

function AppearanceCollectionMixin:PreviousPage()
    self.page = self.page - 1
    if self.page < 1 then
        self.page = self.maxPages
    end
    self:UpdatePage()
end 

function AppearanceCollectionMixin:UpdateSearch()
    self:RefreshCategory()
end

local function ItemCategoryLayout(tabIndex, tab, previousTab)
    if tab.isIllusionTab then
        tab:ClearAndSetPoint("CENTER", previousTab, "TOPRIGHT", 0, 0)
    else
        local xOffset = 4
        if tabIndex == 8 then -- wrist (section split)
            xOffset = 16
        elseif tabIndex == 12 then -- ranged (section split)
            xOffset = 16
        elseif tabIndex == 15 then -- off-hand (space for mh illusion)
            xOffset = 12
        end
        tab:ClearAndSetPoint("LEFT", previousTab.parent or previousTab, "RIGHT", xOffset, 0)
    end
end

local function IncarnationTabLayout(tabIndex, tab, previousTab)
    local xOffset = 4
    if tabIndex == 9 then
        xOffset = 16
    end
    tab:ClearAndSetPoint("LEFT", previousTab, "RIGHT", xOffset, 0)
end

CATEGORY_TAB_LAYOUT_FUNC = {
    ["APPEARANCE_TYPE_ITEM"] = ItemCategoryLayout,
    ["APPEARANCE_TYPE_INCARNATION"] = IncarnationTabLayout,
    ["APPEARANCE_TYPE_ILLUSION"] = ItemCategoryLayout,
}

CATEGORY_TAB_LAYOUT_WIDTH = {
    ["APPEARANCE_TYPE_INCARNATION"] = 16,
}