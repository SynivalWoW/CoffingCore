--[[ !LoomShim/fw_tabsystem.lua  (SLICE 2 — framework)

     Faithful port of Ascension SharedXML\TabSystem\TabSystemMixin.lua +
     TabSystemTabMixin.lua for stock 3.3.5a.

     The AppearanceUI collection panel is
         CreateFromMixins("NineSlicePanelMixin", "TabSystemMixin")
     and the category tab template mixes in TabSystemTabMixin. The AppearanceUI
     uses: SetTabTemplate, AddTab, EnumerateTabs, SelectFirstEnabledTab,
     SetTabLayout, SelectTab(ID) and the OnTabSelected callback event.

     Dependencies satisfied by the foundation / earlier framework files:
       * CallbackRegistryMixin  (fw_callbackregistry.lua)
       * CreateFramePool        (fw_pools.lua)
       * nop                    (fw_shims.lua)
       * *_FONT_COLOR:WrapText  (fw_uiutil.lua)
       * Region:ClearAndSetPoint / SetShown  (fw_uiutil.lua)
       * tinsert/tremove/wipe/unpack/ipairs/pairs  (WoW globals)

     Lua 5.1, load-safe at file scope. Guarded so a real port (if present) wins.
]]

if type(TabSystemMixin) ~= "table" then

TabSystemMixin = CreateFromMixins(CallbackRegistryMixin)

function TabSystemMixin:OnLoad()
	CallbackRegistryMixin.OnLoad(self)
	self:GenerateCallbackEvents({ "OnTabSelected", "OnTabAdded", "OnTabRemoved" })
	self.tabs = {}
	self.tabPanels = {}
	self.currentTab = nil
	self.tabPoint = { "TOPLEFT", self, "BOTTOMLEFT", 12, 0 }
	self.tabLayout = "HORIZONTAL"
	self.tabPadding = { 0, 0 }
	self.tabLevel = self:GetFrameLevel() + 1
end

function TabSystemMixin:SetTabPoint(...)
	self.tabPoint = { ... }
end

function TabSystemMixin:SetTabLayout(layout)
	self.tabLayout = layout
end

function TabSystemMixin:SetTabLevel(level)
	self.tabLevel = level
end

function TabSystemMixin:SetTabPadding(x, y)
	self.tabPadding = { x, y }
end

function TabSystemMixin:SetTabTemplate(template)
	self.tabTemplate = template
end

function TabSystemMixin:SetTabSelectedSound(sound)
	self.tabSelectedSound = sound
end

function TabSystemMixin:GetCurrentTabID()
	return self.currentTab and self.currentTab:GetTabID()
end

local function ResetTab(tabPool, tab)
	tab.internalTooltipTitle = nil
	tab.internalTooltipText = nil
	tab.tooltipTitle = nil
	tab.tooltipText = nil
	tab:ClearAllPoints()
	tab:Hide()
	tab:SetTabEnabled(true)
end

function TabSystemMixin:AddTab(text, panel, tabID)
	-- this is delayed so we can set template first
	if not self.tabPool then
		self.tabPool = CreateFramePool("CheckButton", self, self.tabTemplate or "TabSystemTabTemplate", ResetTab)
	end
	local newTab = self.tabPool:Acquire()
	-- check if inserting tab or appending tab
	if tabID then
		tinsert(self.tabs, tabID, newTab)
		-- reindex tabs after insertion
		for i = #self.tabs, tabID + 1, -1 do
			self.tabs[i]:SetTabID(i)
			self.tabPanels[i] = self.tabPanels[i - 1]
		end
	else
		tinsert(self.tabs, newTab)
		tabID = #self.tabs
	end

	newTab:SetTabSystem(self)
	newTab:Init(tabID, text)
	newTab:Show()
	self.tabPanels[tabID] = panel

	-- update layout because we may have inserted
	self:UpdateTabLayout()
	self:TriggerEvent("OnTabAdded", tabID, newTab)
	return newTab
end

function TabSystemMixin:UpdateTab(tabID, text, panel)
	local tab = self.tabs[tabID]
	if tab then
		tab:SetTabText(text)
		self.tabPanels[tabID] = panel
		return tab
	end
end

function TabSystemMixin:UpdateTabText(tabID, text)
	local tab = self.tabs[tabID]
	if tab then
		tab:SetTabText(text)
		return tab
	end
end

function TabSystemMixin:RemoveTab(tabID)
	local tab = self.tabs[tabID]
	if tab then
		self.tabPool:Release(tab)
		tremove(self.tabs, tabID)
		self.tabPanels[tabID] = nil
	end

	-- reindex tab and panels
	local length = #self.tabs
	for i = tabID, length do
		self.tabs[i]:SetTabID(i)
		self.tabPanels[i] = self.tabPanels[i + 1]
	end

	self.tabPanels[length + 1] = nil
	self:TriggerEvent("OnTabRemoved", tabID, tab)
	self:UpdateTabLayout()
end

function TabSystemMixin:RemoveAllTabs()
	for tabID, tab in pairs(self.tabs) do
		self:TriggerEvent("OnTabRemoved", tabID, tab)
	end
	wipe(self.tabs)
	wipe(self.tabPanels)
	if self.tabPool then
		self.tabPool:ReleaseAll()
	end
end

function TabSystemMixin:GetTabForPanel(panel)
	for tabID, tabPanel in pairs(self.tabPanels) do
		if type(panel) == "string" then
			if type(tabPanel) == "string" then
				if tabPanel == panel then
					return self.tabs[tabID]
				end
			else
				if _G[panel] and _G[panel] == tabPanel then
					return self.tabs[tabID]
				end
			end
		else
			if type(tabPanel) == "string" then
				if _G[tabPanel] and _G[tabPanel] == panel then
					return self.tabs[tabID]
				end
			else
				if tabPanel == panel then
					return self.tabs[tabID]
				end
			end
		end
	end
end

function TabSystemMixin:HideCurrentPanel()
	if self.currentTab then
		local currentPanel = self.tabPanels[self.currentTab:GetTabID()]
		if type(currentPanel) == "string" then
			currentPanel = _G[currentPanel]
		end
		if currentPanel then
			currentPanel:Hide()
		end
	end
end

function TabSystemMixin:ShowCurrentPanel()
	if self.currentTab then
		local currentPanel = self.tabPanels[self.currentTab:GetTabID()]
		if type(currentPanel) == "string" then
			currentPanel = _G[currentPanel]
		end
		if currentPanel then
			currentPanel:Show()
		end
	end
end

function TabSystemMixin:SelectTab(selectedTab, silent)
	if selectedTab.preClick then
		selectedTab:preClick()
	end

	self.currentTab = selectedTab
	for _, tab in pairs(self.tabs) do
		tab:SetTabSelected(tab == selectedTab)
		local panel = self.tabPanels[tab:GetTabID()]
		local selectedPanel = self.tabPanels[selectedTab:GetTabID()]

		if type(panel) == "string" then
			panel = _G[panel]
		end

		if type(selectedPanel) == "string" then
			selectedPanel = _G[selectedPanel]
		end

		if panel then
			panel:SetShown(panel == selectedPanel or tab == selectedTab)
		end
	end

	if self.tabSelectedSound and not silent then
		PlaySound(self.tabSelectedSound)
	end

	self:TriggerEvent("OnTabSelected", selectedTab:GetTabID(), selectedTab)
end

function TabSystemMixin:SelectTabID(tabID)
	local tab = self.tabs[tabID]
	if tab then
		self:SelectTab(tab)
	end
end

function TabSystemMixin:GetTabWidthConstraints()
	return self.minTabWidth, self.maxTabWidth
end

function TabSystemMixin:SetTabWidthConstraints(minWidth, maxWidth)
	self.minTabWidth = minWidth
	self.maxTabWidth = maxWidth
	self:UpdateTabLayout()
end

function TabSystemMixin:GetTabPadding()
	return unpack(self.tabPadding)
end

function TabSystemMixin:UpdateTabLayout()
	local lastTab
	for tabID, tab in pairs(self.tabs) do
		tab:SetFrameLevel(self.tabLevel)
		tab:UpdateWidth()
		if tab:IsShown() then
			if not lastTab then
				tab:ClearAndSetPoint(unpack(self.tabPoint))
			else
				if type(self.tabLayout) == "function" then
					self.tabLayout(tabID, tab, lastTab)
				elseif self.tabLayout == "HORIZONTAL" then
					tab:ClearAndSetPoint("LEFT", lastTab, "RIGHT", self:GetTabPadding())
				else
					tab:ClearAndSetPoint("TOP", lastTab, "BOTTOM", self:GetTabPadding())
				end
			end
			lastTab = tab
		end
	end
end

function TabSystemMixin:SelectFirstEnabledTab()
	for _, tab in pairs(self.tabs) do
		if tab:IsTabEnabled() then
			self:SelectTab(tab, true)
			return
		end
	end

	-- we didnt find a tab, blank panel i guess
	if self.currentTab then
		local currentPanel = self.tabPanels[self.currentTab:GetTabID()]
		if type(currentPanel) == "string" then
			currentPanel = _G[currentPanel]
		end
		if currentPanel then
			currentPanel:Hide()
		end
		self.currentTab = nil
	end
end

function TabSystemMixin:GetPanelForTabID(tabID)
	local panel = self.tabPanels[tabID]
	if type(panel) == "string" then
		panel = _G[panel]
	end
	return panel
end

function TabSystemMixin:GetTabByID(tabID)
	return self.tabs[tabID]
end

function TabSystemMixin:SetTabEnabled(tabID, enabled, reason)
	local tab = self.tabs[tabID]
	if tab then
		tab:SetTabEnabled(enabled, reason)
		if not enabled and tab == self.currentTab then
			self:SelectFirstEnabledTab()
		end
	end
end

function TabSystemMixin:HideTabs()
	for _, tab in pairs(self.tabs) do
		tab:Hide()
	end
end

function TabSystemMixin:ShowTabs()
	for _, tab in pairs(self.tabs) do
		tab:Show()
	end
end

function TabSystemMixin:HideTabID(tabID)
	local tab = self.tabs[tabID]
	if tab then
		tab:Hide()
	end
	if self:IsVisible() then
		self:UpdateTabLayout()
	end
end

function TabSystemMixin:ShowTabID(tabID)
	local tab = self.tabs[tabID]
	if tab then
		tab:Show()
	end
	if self:IsVisible() then
		self:UpdateTabLayout()
	end
end

function TabSystemMixin:EnumerateTabs()
	return ipairs(self.tabs)
end

function TabSystemMixin:CanSelectTabID(tabID)
	local tab = self.tabs[tabID]
	if tab then
		return tab:IsTabEnabled() and tab:IsShown()
	end
end

function TabSystemMixin:CanSelectCurrentTab()
	return self.currentTab and self.currentTab:IsTabEnabled() and self.currentTab:IsShown()
end

end -- TabSystemMixin guard

--------------------------------------------------------------------------------
-- TabSystemTabMixin (faithful port)
--------------------------------------------------------------------------------
if type(TabSystemTabMixin) ~= "table" then

TabSystemTabMixin = {}

function TabSystemTabMixin:Init(tabID, text)
	self:SetTabID(tabID)
	self.tabText = text
	self:SetTabText(text)
end

function TabSystemTabMixin:SetTooltipAnchor(anchor)
	self.tooltipAnchor = anchor
end

function TabSystemTabMixin:SetTabSelected(selected)
	if self.isSelected and not selected then
		self:OnDeselected()
	elseif not self.isSelected and selected then
		self:OnSelected()
	end
	self:SetEnabled(not selected and not self.forceDisabled)
	self.isSelected = selected
	self:SetChecked(selected)
	local tooltip = GameTooltip or GlueTooltip
	if tooltip and tooltip:IsOwned(self) then
		tooltip:Hide()
	end
	if self.UpdateButton then
		self:UpdateButton()
	end
end

function TabSystemTabMixin:SetTabText(text)
	self.tabText = text
	if self.Text then
		self.Text:SetText(text)
	end
	self:UpdateWidth()
end

function TabSystemTabMixin:SetTabEnabled(enabled, tooltipTitle, ...)
	self.forceDisabled = not enabled
	self:SetEnabled(enabled)
	if not enabled then
		self.isSelected = false
		self:SetChecked(false)
	end
	if not self.tabText then
		return
	end
	local text = enabled and self.tabText or DISABLED_FONT_COLOR:WrapText(self.tabText)

	if enabled and self.tabText and self.isSelected then
		text = HIGHLIGHT_FONT_COLOR:WrapText(self.tabText)
	end

	if self.Text then
		self.Text:SetText(text)
	end
	if not enabled then
		if tooltipTitle then
			self.tooltipTitle = RED_FONT_COLOR:WrapText(tooltipTitle)
			self:SetTooltip(tooltipTitle, ...)
		end
	else
		self.tooltipTitle = self.internalTooltipTitle
		self.tooltipText = self.internalTooltipText
	end
	if self.UpdateButton then
		self:UpdateButton()
	end
end

function TabSystemTabMixin:IsTabEnabled()
	return not self.forceDisabled
end

function TabSystemTabMixin:SetTooltip(title, ...)
	self.internalTooltipTitle = not self.forceDisabled and title
	self.tooltipTitle = title
	local tooltipText = ...
	if type(tooltipText) == "function" then
		self.internalTooltipText = not self.forceDisabled and tooltipText
		self.tooltipText = tooltipText
	else
		self.internalTooltipText = not self.forceDisabled and { ... }
		self.tooltipText = { ... }
	end
end

function TabSystemTabMixin:OnEnter()
	if self.tooltipTitle then
		GameTooltip:SetOwner(self, self.tooltipAnchor or "ANCHOR_RIGHT")
		if type(self.tooltipTitle) == "function" then
			GameTooltip:SetText(self.tooltipTitle(), 1, 1, 1)
		else
			GameTooltip:SetText(self.tooltipTitle, 1, 1, 1)
		end

		if self.tooltipText then
			local tooltipText
			if type(self.tooltipText) == "function" then
				tooltipText = { self.tooltipText() }
			else
				tooltipText = self.tooltipText
			end
			for i, text in ipairs(tooltipText) do
				GameTooltip:AddLine(text, nil, nil, nil, true)
			end
		end

		GameTooltip:Show()
	end
end

function TabSystemTabMixin:OnLeave()
	GameTooltip:Hide()
end

function TabSystemTabMixin:OnShow()
	self:UpdateWidth()
end

function TabSystemTabMixin:SetTextPadding(value)
	self.textPadding = value
	if self:IsShown() then
		self:UpdateWidth()
	end
end

function TabSystemTabMixin:UpdateWidth()
	local sidesWidth
	if self.leftAtlasInfo and self.rightAtlasInfo then
		sidesWidth = (self.leftAtlasInfo.width + self.rightAtlasInfo.width) / 2
	else
		sidesWidth = 0
	end

	local textWidthValue = (self.Text and self.Text:GetWidth()) or 0
	local width = sidesWidth + textWidthValue + (self.textPadding and self.textPadding or 0)
	local minTabWidth, maxTabWidth = self:GetTabSystem():GetTabWidthConstraints()
	local textWidth

	if maxTabWidth and width > maxTabWidth then
		width = maxTabWidth
		textWidth = width - 10
	elseif minTabWidth and width < minTabWidth then
		width = minTabWidth
		textWidth = width - 10
	end

	if width and width > 0 then
		self:SetWidth(width)
	end
end

function TabSystemTabMixin:GetTabSystem()
	return self.tabSystem or self:GetParent()
end

function TabSystemTabMixin:SetTabSystem(tabSystem)
	self.tabSystem = tabSystem
end

function TabSystemTabMixin:SetTabID(tabID)
	self.tabID = tabID
end

function TabSystemTabMixin:GetTabID()
	return self.tabID
end

function TabSystemTabMixin:OnClick()
	self:GetTabSystem():SelectTab(self)
end

function TabSystemTabMixin:SetPreClick(callback)
	self.preClick = callback
end

TabSystemTabMixin.OnSelected = nop
TabSystemTabMixin.OnDeselected = nop

end -- TabSystemTabMixin guard
