local routes = {}
local rank
local panel

local function message(text)
    DEFAULT_CHAT_FRAME:AddMessage("|cff39c5d8Loom checkpoints|r: " .. text)
end

local function refresh()
    if not panel or not panel:IsShown() then return end
    panel.rank:SetText(rank and "Universal checkpoints" or "Awaiting checkpoints from server")
    local count = 0
    for _, route in ipairs(routes) do
        count = count + 1
        local row = panel.rows[count]
        if not row then
            row = CreateFrame("Button", nil, panel.content, "UIPanelButtonTemplate")
            row:SetSize(450, 25)
            row:SetScript("OnClick", function(self)
                if self.route then LoomBridge.send(2957, tostring(self.route.id)) end
            end)
            panel.rows[count] = row
        end
        row.route = route
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", panel.content, "TOPLEFT", 0, -(count - 1) * 27)
        local kind = route.kind == 2 and "Flight" or "Stone"
        local ready = route.faction and route.learned and UnitLevel("player") >= route.level
            and rank and rank >= (route.kind == 2 and 2 or 1)
        row:SetText(kind .. "  " .. route.name .. (route.learned and "" or "  [undiscovered]"))
        row:SetEnabled(ready)
        row:Show()
    end
    for i = count + 1, #panel.rows do panel.rows[i]:Hide() end
    panel.content:SetHeight(math.max(350, count * 27))
end

local function requestSnapshot()
    if panel then panel.status:SetText("Requesting checkpoint catalog...") end
    if not LoomBridge.send(2956) and panel then
        panel.status:SetText("Checkpoint request failed. Is the Loom bridge connected?")
    end
end

local function makePanel()
    if panel then return panel end
    panel = CreateFrame("Frame", "LoomCheckpointsFrame", UIParent)
    panel:SetSize(520, 460)
    panel:SetPoint("CENTER")
    panel:SetFrameStrata("DIALOG")
    panel:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    panel:EnableMouse(true)
    panel:SetMovable(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:Hide()

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -22)
    title:SetText("Checkpoints")
    panel.rank = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    panel.rank:SetPoint("TOPLEFT", 25, -54)
    panel.status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.status:SetPoint("TOPRIGHT", -48, -54)
    panel.status:SetText("Awaiting checkpoint catalog")

    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -5, -6)
    close:SetScript("OnClick", function() panel:Hide() end)

    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 25, -80)
    scroll:SetPoint("BOTTOMRIGHT", -45, 24)
    panel.content = CreateFrame("Frame", nil, scroll)
    panel.content:SetSize(450, 350)
    scroll:SetScrollChild(panel.content)
    panel.rows = {}
    panel:SetScript("OnShow", function() refresh(); requestSnapshot() end)
    return panel
end

LoomBridge.on(2956, function(body)
    if body == "error" then
        message("catalog unavailable; check server migrations and worldserver log")
        if panel then panel.status:SetText("Server rejected checkpoint catalog") end
        return
    end
    local header, remaining = body:match("^([^\n]+)\n?(.*)$")
    if not header then
        if panel then panel.status:SetText("Malformed checkpoint response") end
        return
    end
    local version, level = header:match("^(%d+)\t(%d+)$")
    if version ~= "1" or not level then
        if panel then panel.status:SetText("Unsupported checkpoint response") end
        return
    end
    local parsed = {}
    for line in remaining:gmatch("[^\n]+") do
        local id, kind, name, minLevel, faction, learned =
            line:match("^(%d+)\t([12])\t([^\t]+)\t(%d+)\t([01])\t([01])$")
        if not id then
            if panel then panel.status:SetText("Malformed checkpoint route") end
            return
        end
        parsed[#parsed + 1] = {
            id = tonumber(id), kind = tonumber(kind), name = name,
            level = tonumber(minLevel), faction = faction == "1", learned = learned == "1"
        }
    end
    routes, rank = parsed, tonumber(level)
    if panel then
        local learned = 0
        for _, route in ipairs(routes) do
            if route.learned and route.faction then learned = learned + 1 end
        end
        panel.status:SetText(string.format("%d routes, %d discovered", #routes, learned))
    end
    refresh()
end)

local results = {
    ok = "Travel begun.", destination = "Destination unavailable or terrain unverified.",
    request = "Invalid checkpoint ID.", dead = "Travel unavailable while dead.",
    combat = "Travel unavailable in combat.", instance = "Travel unavailable in an instance or battleground.",
    unlearned = "Discover this meeting stone or flight path first.",
    rank = "Wayfinder rank is too low.", faction = "Checkpoint unavailable to your faction.",
    level = "Checkpoint level requirement not met.", flight = "Travel unavailable during flight or teleport.",
    error = "Checkpoint state unavailable."
}
LoomBridge.on(2958, function(body)
    message(results[body] or "Unknown travel result.")
    requestSnapshot()
end)

SLASH_LOOMCHECKPOINTS1 = "/loomcheckpoints"
SLASH_LOOMCHECKPOINTS2 = "/loomcp"
SlashCmdList.LOOMCHECKPOINTS = function()
    if not LoomBridge.capabilities.checkpoints then
        message("CoAC Loom bridge is not available")
        return
    end
    local frame = makePanel()
    if frame:IsShown() then frame:Hide() else frame:Show() end
end
