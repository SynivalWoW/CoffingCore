-- ============================================================================
-- LoomPanel.lua — factory + helpers for the shared CoffingQuest panel chrome.
-- See LoomPanel.xml. Build a system window with LoomPanel.Create{...}, then fill
-- panel:GetContent(). Every Synastria-style system + the Loom Hub share this.
-- 3.3.5-safe: no C_Timer / no SetShown; RegisterForDrag + Show/Hide + FauxScroll.
-- ============================================================================

LoomPanel = LoomPanel or {}
local LP = LoomPanel

-- mixed into every created panel frame
local Methods = {}

-- called from LoomPanelTemplate's XML OnLoad (guarded), at instantiation time
function LP.OnPanelLoad(self)
    self:SetClampedToScreen(true)
    self:RegisterForDrag("LeftButton")
    if self.CloseButton then
        self.CloseButton:SetScript("OnClick", function() self:Hide() end)
        local n = self.CloseButton:GetNormalTexture()
        if n then n:SetVertexColor(1.0, 0.55, 0.55) end   -- red-tint to match the set
    end
    local nm = self:GetName()
    if nm then tinsert(UISpecialFrames, nm) end           -- ESC closes
end

-- LoomPanel.Create{ name=, title=, parent=, width=, height=, search=bool,
--   back=bool, onBack=fn, help=fn, onClose=fn, tabs={ {label=,onSelect=}, ... } }
function LP.Create(opts)
    opts = opts or {}
    local name = opts.name or ("LoomPanel" .. tostring(math.random(100000, 999999)))
    local f = CreateFrame("Frame", name, opts.parent or UIParent, "LoomPanelTemplate")
    if opts.width or opts.height then f:SetSize(opts.width or 540, opts.height or 440) end
    for k, v in pairs(Methods) do f[k] = v end
    f._tabs, f._buttons, f._sideRail, f._fauxUpdate = {}, {}, {}, {}
    if opts.title then f:SetTitle(opts.title) end
    if opts.search then f.Search:Show() end
    if opts.back then f:SetBackVisible(true, opts.onBack) end
    if opts.help then f:SetHelp(opts.help) end
    if opts.onClose and f.CloseButton then
        f.CloseButton:SetScript("OnClick", function() f:Hide(); opts.onClose() end)
    end
    if opts.tabs then for _, t in ipairs(opts.tabs) do f:AddTab(t.label, t.onSelect) end end
    return f
end

function Methods:SetTitle(text) if self.TitleText then self.TitleText:SetText(text or "") end end
function Methods:GetContent() return self.Content end

function Methods:SetBackVisible(show, onClick)
    if not self.BackButton then return end
    if show then
        self.BackButton:Show()
        if onClick then self.BackButton:SetScript("OnClick", onClick) end
    else
        self.BackButton:Hide()
    end
end

function Methods:SetHelp(onClick)
    if not self.HelpButton then return end
    self.HelpButton:Show()
    self.HelpButton:SetScript("OnClick", onClick)
end

-- red action button into the bottom-right row, packed right-to-left
function Methods:AddActionButton(text, onClick, width)
    local b = CreateFrame("Button", nil, self.ButtonRow, "LoomPanelButtonTemplate")
    b:SetWidth(width or 100)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    local n = #self._buttons
    if n == 0 then b:SetPoint("RIGHT", self.ButtonRow, "RIGHT", 0, 0)
    else b:SetPoint("RIGHT", self._buttons[n], "LEFT", -6, 0) end
    tinsert(self._buttons, b)
    return b
end

-- top category tab (the chosen Hub nav). onSelect(panel, index)
function Methods:AddTab(label, onSelect)
    local idx = #self._tabs + 1
    local t = CreateFrame("CheckButton", self:GetName().."Tab"..idx, self.TabStrip, "LoomPanelTopTabTemplate")
    if t.Text and t.Text.SetText then t.Text:SetText(label)
    elseif t.SetText then t:SetText(label) end
    if idx == 1 then t:SetPoint("LEFT", self.TabStrip, "LEFT", 0, 0)
    else t:SetPoint("LEFT", self._tabs[idx-1], "RIGHT", 4, 0) end
    t._index = idx
    t:SetScript("OnClick", function(btn)
        self:SelectTab(btn._index)
        if onSelect then onSelect(self, btn._index) end
    end)
    tinsert(self._tabs, t)
    if idx == 1 then self:SelectTab(1) end
    return t
end

function Methods:SelectTab(idx)
    for i, t in ipairs(self._tabs) do if t.SetChecked then t:SetChecked(i == idx) end end
    self._activeTab = idx
end

-- screen-right side-rail action button (icon optional)
function Methods:AddSideRailButton(text, icon, onClick)
    local n = #self._sideRail
    local b = CreateFrame("Button", nil, self, "LoomPanelSideRailButtonTemplate")
    b:SetText(text)
    if icon and b.Icon then b.Icon:SetTexture(icon) end
    b:SetScript("OnClick", onClick)
    if n == 0 then b:SetPoint("TOPLEFT", self, "TOPRIGHT", 8, -4)
    else b:SetPoint("TOP", self._sideRail[n], "BOTTOM", 0, -6) end
    tinsert(self._sideRail, b)
    return b
end

-- bind a FauxScrollFrame list. scroll=FauxScrollFrame, rows=array of
-- LoomPanelListRowTemplate frames, rowH=row height, getCount()->n,
-- fill(row, dataIndex). Returns the update() fn (call after data changes).
function Methods:BindFauxScroll(scroll, rows, rowH, getCount, fill)
    local function update()
        local n = getCount() or 0
        FauxScrollFrame_Update(scroll, n, #rows, rowH)
        local offset = FauxScrollFrame_GetOffset(scroll)
        for i = 1, #rows do
            local di, row = i + offset, rows[i]
            if di <= n then fill(row, di); row:Show() else row:Hide() end
        end
    end
    scroll:SetScript("OnVerticalScroll", function(s, off)
        FauxScrollFrame_OnVerticalScroll(s, off, rowH, update)
    end)
    tinsert(self._fauxUpdate, update)
    return update
end

-- LoomHub docking contract (mirrors the existing GenericEmbed pattern): the Hub
-- reparents the panel into its content host; LoomRestore returns it standalone.
function Methods:LoomEmbed(host)
    self._homeParent = self:GetParent()
    self._homePoints = {}
    for i = 1, self:GetNumPoints() do self._homePoints[i] = { self:GetPoint(i) } end
    self:SetParent(host)
    self:ClearAllPoints()
    self:SetAllPoints(host)
    self:SetMovable(false)
    if self.TitleBg then self.TitleBg:Hide() end          -- Hub draws its own banner
    if self.CloseButton then self.CloseButton:Hide() end
    self:Show()
end

function Methods:LoomRestore()
    self:SetParent(self._homeParent or UIParent)
    self:ClearAllPoints()
    if self._homePoints and #self._homePoints > 0 then
        for _, p in ipairs(self._homePoints) do self:SetPoint(unpack(p)) end
    else
        self:SetPoint("CENTER")
    end
    self:SetMovable(true)
    if self.TitleBg then self.TitleBg:Show() end
    if self.CloseButton then self.CloseButton:Show() end
end
