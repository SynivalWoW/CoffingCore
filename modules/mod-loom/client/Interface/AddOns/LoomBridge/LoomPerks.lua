local catalog = {}
local selectedId
local balance = "0"
local walletMode = "character"
local canPurchase = false
local pendingOperation
local panels = {}

LoomPerks = {}

local categories = { "Offensive", "Defensive", "Support", "Class", "Utility" }

local function splitTabs(line)
    local fields = {}
    for field in (line .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

local function readSnapshot(body)
    local lines = {}
    for line in (body .. "\n"):gmatch("([^\n]*)\n") do
        if line ~= "" then lines[#lines + 1] = line end
    end
    local header = lines[1] and splitTabs(lines[1])
    if not header or (header[1] ~= "1" and header[1] ~= "2")
        or (header[2] ~= "0" and header[2] ~= "1")
        or not header[3] or not header[3]:match("^%d+$") then return false end

    local nextCatalog = {}
    for index = 2, #lines do
        local fields = splitTabs(lines[index])
        local id, category = tonumber(fields[1]), tonumber(fields[2])
        local rank, maxRank, cost = tonumber(fields[6]), tonumber(fields[7]), tonumber(fields[8])
        if not id or not category or category < 0 or category > 4 or not rank or not maxRank
            or not cost or not fields[3] or not fields[4] or not fields[5] or not fields[9]
            or (fields[9] ~= "0" and fields[9] ~= "1") then return false end
        nextCatalog[#nextCatalog + 1] = {
            id = id, category = category, name = fields[3], description = fields[4],
            icon = fields[5], rank = rank, maxRank = maxRank, cost = cost,
            purchasable = fields[9] == "1", capstone = fields[10], capstoneText = fields[11]
        }
    end
    catalog = nextCatalog
    balance = header[3]
    walletMode = header[2] == "1" and "account" or "character"
    canPurchase = header[1] == "2"
    return true
end

local function selectedPerk()
    for _, perk in ipairs(catalog) do
        if perk.id == selectedId then return perk end
    end
end

local function operationId()
    return string.format("%08x%08x%08x%08x", math.random(0, 0x7fffffff),
        math.random(0, 0x7fffffff), math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
end

local function canUpgrade(perk)
    return perk and canPurchase and perk.purchasable and perk.rank < perk.maxRank
        and perk.cost > 0 and (tonumber(balance) or 0) >= perk.cost
        and not pendingOperation and LoomBridge.capabilities.perks
end

local function upgrade(perk)
    if not canUpgrade(perk) or selectedPerk() ~= perk then return end
    pendingOperation = operationId()
    if not LoomBridge.send(2954, tostring(perk.id) .. "\t" .. pendingOperation) then
        pendingOperation = nil
    end
end

local function confirmUpgrade(perk)
    if not canUpgrade(perk) then return end
    local id = perk.id
    StaticPopupDialogs.LOOM_PERK_UPGRADE = {
        text = perk.name .. ": buy rank " .. (perk.rank + 1) .. " for " .. perk.cost .. " Loom Threads?",
        button1 = ACCEPT, button2 = CANCEL, timeout = 0, whileDead = true, hideOnEscape = true,
        OnAccept = function()
            local current = selectedPerk()
            if current and current.id == id and current.rank == perk.rank and current.cost == perk.cost then
                upgrade(current)
            end
        end,
    }
    StaticPopup_Show("LOOM_PERK_UPGRADE")
end

local function label(parent, text, size, x, y, width)
    local font = parent:CreateFontString(nil, "OVERLAY", size or "GameFontNormal")
    font:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    if width then font:SetWidth(width) end
    font:SetJustifyH("LEFT")
    font:SetText(text)
    return font
end

local function panelBackdrop(frame)
    if LoomApplyTheme then LoomApplyTheme(frame); return end
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
end

function LoomPerks.ApplyTheme()
    for _, panel in ipairs(panels) do
        panelBackdrop(panel)
        panelBackdrop(panel.themeDetail)
        panelBackdrop(panel.themeList)
    end
end

local function refresh(panel)
    if not panel or not panel:IsShown() then return end
    panel.wallet:SetText("Loom Threads (" .. walletMode .. "): " .. balance)
    local perk = selectedPerk()
    if perk then
        panel.icon:SetTexture(perk.icon)
        panel.name:SetText(perk.name)
        panel.rank:SetText("Rank " .. perk.rank .. " / " .. perk.maxRank)
        panel.description:SetText(perk.description)
        local capstone = perk.capstone and perk.capstone ~= "" and perk.capstoneText
        if capstone then
            local state = not perk.purchasable and " (preview)" or
                (perk.rank >= perk.maxRank and " (active)" or (" (automatic at rank " .. perk.maxRank .. ")"))
            panel.capstone:SetText(perk.capstone .. state .. "\n" .. perk.capstoneText)
        else
            panel.capstone:SetText("")
        end
        if not perk.purchasable then
            panel.cost:SetText("Effect not implemented; upgrade locked")
        elseif not canPurchase then
            panel.cost:SetText("Upgrades paused until the updated worldserver is running")
        elseif perk.rank >= perk.maxRank then
            panel.cost:SetText("Maximum rank")
        else
            panel.cost:SetText("Next rank: " .. perk.cost .. " Loom Threads")
        end
        panel.upgrade:SetEnabled(not not canUpgrade(perk))
    else
        panel.icon:SetTexture(nil)
        panel.name:SetText("Select a Perk")
        panel.rank:SetText("")
        panel.description:SetText("Choose a Perk from the catalog to inspect its effect and ranks.")
        panel.capstone:SetText("")
        panel.cost:SetText("")
        panel.upgrade:SetEnabled(false)
    end

    local term = panel.search:GetText():lower()
    local shown = 0
    for _, entry in ipairs(catalog) do
        if (panel.category == nil or panel.category == entry.category)
            and (term == "" or entry.name:lower():find(term, 1, true)) then
            shown = shown + 1
            local button = panel.buttons[shown]
            if not button then
                button = CreateFrame("Button", nil, panel.content)
                button:SetSize(108, 112)
                button.texture = button:CreateTexture(nil, "ARTWORK")
                button.texture:SetSize(54, 54)
                button.texture:SetPoint("TOP", button, "TOP", 0, -7)
                button.title = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                button.title:SetWidth(100)
                button.title:SetPoint("TOP", button.texture, "BOTTOM", 0, -4)
                button.count = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                button.count:SetPoint("BOTTOM", button, "BOTTOM", 0, 5)
                button:SetScript("OnClick", function(self, mouseButton)
                    selectedId = self.perk.id
                    if mouseButton == "LeftButton" then
                        panel.context:Hide()
                        confirmUpgrade(self.perk)
                    else
                        panel.context.perk = self.perk
                        local enabled = not not canUpgrade(self.perk)
                        panel.context.rankUp:SetEnabled(enabled)
                        panel.context.rankUp.label:SetTextColor(enabled and 1 or 0.5,
                            enabled and 1 or 0.5, enabled and 1 or 0.5)
                        panel.context:ClearAllPoints()
                        panel.context:SetPoint("TOPLEFT", self, "TOPRIGHT", 0, 0)
                        panel.context:Show()
                    end
                    for _, visiblePanel in ipairs(panels) do refresh(visiblePanel) end
                end)
                button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
                button:SetScript("OnEnter", function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:AddLine(self.perk.name, 1, 0.82, 0)
                    GameTooltip:AddLine(self.perk.description, 1, 1, 1, true)
                    GameTooltip:AddLine("Left-click: upgrade; right-click: actions", 0.7, 0.7, 0.7)
                    GameTooltip:Show()
                end)
                button:SetScript("OnLeave", function() GameTooltip:Hide() end)
                panel.buttons[shown] = button
            end
            button.perk = entry
            button.texture:SetTexture(entry.icon)
            button.texture:SetDesaturated(not entry.purchasable)
            button.title:SetText(entry.name)
            button.count:SetText(entry.rank .. "/" .. entry.maxRank)
            button:ClearAllPoints()
            button:SetPoint("TOPLEFT", panel.content, "TOPLEFT",
                ((shown - 1) % 5) * 112, -math.floor((shown - 1) / 5) * 116)
            button:Show()
        end
    end
    for index = shown + 1, #panel.buttons do panel.buttons[index]:Hide() end
    panel.content:SetHeight(math.max(440, math.ceil(shown / 5) * 116))
end

function LoomPerks.CreatePanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    panel.buttons = {}
    panelBackdrop(panel)
    label(panel, "Perks", "GameFontNormalLarge", 24, -20)
    panel.wallet = label(panel, "Loom Threads: loading...", "GameFontHighlight", 24, -50, 320)

    local detail = CreateFrame("Frame", nil, panel)
    panel.themeDetail = detail
    detail:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -82)
    detail:SetPoint("BOTTOMRIGHT", panel, "BOTTOMLEFT", 345, 16)
    panelBackdrop(detail)
    panel.icon = detail:CreateTexture(nil, "ARTWORK")
    panel.icon:SetSize(56, 56)
    panel.icon:SetPoint("TOPLEFT", detail, "TOPLEFT", 20, -20)
    panel.name = label(detail, "Select a Perk", "GameFontNormalLarge", 86, -23, 230)
    panel.rank = label(detail, "", "GameFontHighlight", 86, -50, 220)
    panel.description = label(detail, "", "GameFontHighlight", 20, -100, 290)
    panel.description:SetJustifyV("TOP")
    panel.capstone = label(detail, "", "GameFontHighlight", 20, -235, 290)
    panel.cost = label(detail, "", "GameFontNormal", 20, -380, 290)
    panel.upgrade = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
    panel.upgrade:SetSize(160, 28)
    panel.upgrade:SetPoint("BOTTOM", detail, "BOTTOM", 0, 22)
    panel.upgrade:SetText("Upgrade Perk")
    panel.upgrade:SetScript("OnClick", function() confirmUpgrade(selectedPerk()) end)

    local list = CreateFrame("Frame", nil, panel)
    panel.themeList = list
    list:SetPoint("TOPLEFT", panel, "TOPLEFT", 361, -82)
    list:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -16, 16)
    panelBackdrop(list)
    label(list, "Acquirable Perks", "GameFontNormalLarge", 16, -16)
    panel.search = CreateFrame("EditBox", nil, list, "InputBoxTemplate")
    panel.search:SetSize(190, 22)
    panel.search:SetPoint("TOPRIGHT", list, "TOPRIGHT", -22, -16)
    panel.search:SetAutoFocus(false)
    panel.search:SetScript("OnTextChanged", function() refresh(panel) end)
    panel.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    panel.category = nil
    for index, title in ipairs(categories) do
        local button = CreateFrame("Button", nil, list, "UIPanelButtonTemplate")
        button:SetSize(105, 22)
        button:SetPoint("TOPLEFT", list, "TOPLEFT", 16 + (index - 1) * 108, -48)
        button:SetText(title)
        button:SetScript("OnClick", function()
            if panel.category == index - 1 then panel.category = nil
            else panel.category = index - 1 end
            refresh(panel)
        end)
    end
    panel.scroll = CreateFrame("ScrollFrame", nil, list, "UIPanelScrollFrameTemplate")
    panel.scroll:SetPoint("TOPLEFT", list, "TOPLEFT", 16, -82)
    panel.scroll:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -34, 18)
    panel.content = CreateFrame("Frame", nil, panel.scroll)
    panel.content:SetWidth(565)
    panel.content:SetHeight(440)
    panel.scroll:SetScrollChild(panel.content)
    panel.context = CreateFrame("Frame", nil, UIParent)
    panel.context:SetSize(144, 58)
    panel.context:SetFrameStrata("FULLSCREEN_DIALOG")
    panel.context:SetFrameLevel(100)
    panel.context:EnableMouse(true)
    panel.context:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    })
    panel.context:SetBackdropColor(0.03, 0.03, 0.03, 0.96)
    panel.context:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)
    panel.context:Hide()
    local function menuItem(title, y)
        local button = CreateFrame("Button", nil, panel.context)
        button:SetSize(130, 22)
        button:SetPoint("TOPLEFT", panel.context, "TOPLEFT", 7, y)
        button.label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.label:SetPoint("LEFT", button, "LEFT", 6, 0)
        button.label:SetText(title)
        button:SetScript("OnEnter", function(self) self.label:SetTextColor(1, 0.82, 0) end)
        button:SetScript("OnLeave", function(self) self.label:SetTextColor(1, 1, 1) end)
        return button
    end
    local inspect = menuItem("Inspect", -6)
    inspect:SetScript("OnClick", function() panel.context:Hide() end)
    local rankUp = menuItem("Upgrade", -30)
    panel.context.rankUp = rankUp
    rankUp:SetScript("OnClick", function()
        confirmUpgrade(panel.context.perk)
        panel.context:Hide()
        refresh(panel)
    end)
    panel:SetScript("OnShow", function()
        if LoomBridge.capabilities.perks then LoomBridge.send(2953) end
        refresh(panel)
    end)
    panel:SetScript("OnHide", function() panel.context:Hide() end)
    panels[#panels + 1] = panel
    return panel
end

LoomBridge.on(2953, function(body)
    if readSnapshot(body) then
        for _, panel in ipairs(panels) do refresh(panel) end
    elseif body == "error" then
        DEFAULT_CHAT_FRAME:AddMessage("|cff39c5d8Loom|r: Perk catalog could not be loaded.")
    end
end)

LoomBridge.on(2955, function(body)
    pendingOperation = nil
    local messages = {
        ok = "Perk rank updated.", funds = "Not enough Loom Threads.", capped = "Perk is at maximum rank.",
        unavailable = "That Perk is not yet available.", error = "Perk upgrade failed; no rank granted.",
        pending = "Rank payment was saved, but its effect could not refresh. Relog before purchasing again."
    }
    DEFAULT_CHAT_FRAME:AddMessage("|cff39c5d8Loom|r: " .. (messages[body] or messages.error))
    for _, panel in ipairs(panels) do refresh(panel) end
end)

SLASH_LOOMPERKS1 = "/loomperks"
SlashCmdList.LOOMPERKS = function()
    if not LoomPerks.preview then
        local frame = CreateFrame("Frame", "LoomPerksPreview", UIParent)
        frame:Hide()
        frame:SetSize(1000, 650)
        frame:SetPoint("CENTER")
        frame:SetFrameStrata("DIALOG")
        frame:SetMovable(true)
        frame:EnableMouse(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", frame.StartMoving)
        frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
        LoomPerks.CreatePanel(frame)
        local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        LoomPerks.preview = frame
    end
    if LoomPerks.preview:IsShown() then LoomPerks.preview:Hide() else LoomPerks.preview:Show() end
end
