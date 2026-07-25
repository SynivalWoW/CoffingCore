local addon, Addon = ...

ProjectEbonhold = ProjectEbonhold or {}
ProjectEbonhold.ObjectivesUI = {}

-- Quest type icon mappings
local QUEST_TYPE_ICONS = {
    [1] = { icon = "Interface\\Icons\\INV_Misc_Map_01", name = "Open World" },
    [2] = { icon = "Interface\\Icons\\INV_Misc_Key_04", name = "Dungeon" },
    [3] = { icon = "Interface\\Icons\\INV_Misc_Head_Dragon_01", name = "Raid" },
    [4] = { icon = "Interface\\Icons\\INV_Misc_Gear_01", name = "Profession" },
}

-- Difficulty mode labels and colors for reward tooltips
local DIFFICULTY_MODES = {
    { xpKey = "normalXp", soulAshKey = "normalSoulAshes", label = "Normal",       color = { 1.00, 1.00, 1.00 } },
    { xpKey = "hc1Xp",    soulAshKey = "hc1SoulAshes",    label = "Hardcore I",   color = { 1.00, 0.73, 0.73 } },
    { xpKey = "hc2Xp",    soulAshKey = "hc2SoulAshes",    label = "Hardcore II",  color = { 1.00, 0.47, 0.47 } },
    { xpKey = "hc3Xp",    soulAshKey = "hc3SoulAshes",    label = "Hardcore III", color = { 1.00, 0.20, 0.20 } },
    { xpKey = "hc4Xp",    soulAshKey = "hc4SoulAshes",    label = "Hardcore IV",  color = { 0.80, 0.00, 0.00 } },
}

local function ShowRewardTooltip(owner, objective)
    if not objective then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")

    local isProfession = (objective.questType or 1) == 4

    if isProfession then
        GameTooltip:AddLine("Rewards", 1, 0.82, 0)
        GameTooltip:AddLine(" ", 1, 1, 1, true)

        -- Show only the normal reward inline (no label)
        local rewardParts = {}
        local playerLevel = UnitLevel("player") or 80
        local xpAmount = objective.normalXp or 0
        if playerLevel >= 80 then
            local goldAmount = math.floor(xpAmount * 6 / 10)
            table.insert(rewardParts, GetCoinTextureString(goldAmount))
        else
            if xpAmount > 0 then
                table.insert(rewardParts, xpAmount .. " XP")
            end
        end
        local soulAshAmount = 0 -- soul-ashes reward retired (Manastorm Cache + level-copper replace it)
        if soulAshAmount > 0 then
            table.insert(rewardParts,
                "|cFF9966FF" ..
                soulAshAmount .. "|r |TInterface\\AddOns\\Loom\\assets\\inv_soulash:14:14|t")
        end
        if #rewardParts > 0 then
            GameTooltip:AddLine(table.concat(rewardParts, "  "), 1, 1, 1)
        end
    else
        GameTooltip:AddLine("Rewards by Difficulty", 1, 0.82, 0)
        GameTooltip:AddLine("Completing the objective on higher difficulties grants better rewards.", 1, 1, 1, true)
        GameTooltip:AddLine(" ", 1, 1, 1, true)

        for _, mode in ipairs(DIFFICULTY_MODES) do
            local xpAmount = objective[mode.xpKey] or 0
            local soulAshAmount = 0 -- soul-ashes reward retired (Manastorm Cache + level-copper replace it)
            if xpAmount > 0 or soulAshAmount > 0 then
                local rewardParts = {}
                local playerLevel = UnitLevel("player") or 80
                if playerLevel >= 80 then
                    local goldAmount = math.floor(xpAmount * 6 / 10)
                    table.insert(rewardParts, GetCoinTextureString(goldAmount))
                else
                    if xpAmount > 0 then
                        table.insert(rewardParts, xpAmount .. " XP")
                    end
                end
                if soulAshAmount > 0 then
                    table.insert(rewardParts,
                        "|cFF9966FF" ..
                        soulAshAmount .. "|r |TInterface\\AddOns\\Loom\\assets\\inv_soulash:14:14|t")
                end
                if #rewardParts > 0 then
                    GameTooltip:AddDoubleLine(mode.label, table.concat(rewardParts, "  "), mode.color[1], mode.color[2],
                        mode.color[3], 1, 1, 1)
                end
            end
        end
    end

    GameTooltip:Show()
end

-- Build the "rewards by difficulty" text as plain strings for the embedded detail pane
-- (the standalone cards use the GameTooltip version above; the two-pane parchment shows
-- the full breakdown inline instead of on hover). Returns an array of { label, reward,
-- color } rows. Same reward math as ShowRewardTooltip — no truncation.
local function BuildRewardLines(objective)
    local lines = {}
    if not objective then return lines end
    local isProfession = (objective.questType or 1) == 4
    local playerLevel = UnitLevel("player") or 80
    local function rewardStr(xpAmount)
        local parts = {}
        if playerLevel >= 80 then
            table.insert(parts, GetCoinTextureString(math.floor((xpAmount or 0) * 6 / 10)))
        elseif (xpAmount or 0) > 0 then
            table.insert(parts, xpAmount .. " XP")
        end
        return table.concat(parts, "  ")
    end
    if isProfession then
        local r = rewardStr(objective.normalXp or 0)
        if r ~= "" then
            lines[#lines + 1] = { label = "Reward", reward = r, color = { 1.00, 1.00, 1.00 } }
        end
    else
        for _, mode in ipairs(DIFFICULTY_MODES) do
            local xpAmount = objective[mode.xpKey] or 0
            if xpAmount > 0 then
                local r = rewardStr(xpAmount)
                if r ~= "" then
                    lines[#lines + 1] = { label = mode.label, reward = r, color = mode.color }
                end
            end
        end
    end
    return lines
end

-- Confirmation popup
StaticPopupDialogs["EBONHOLD_CONFIRM_REROLL"] = {
    text = "Reroll selection?",
    button1 = "Confirm",
    button2 = "Cancel",
    OnShow = function(self)
        if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetRerollCost then
            local cost = ProjectEbonhold.ObjectivesService.GetRerollCost()
            self.text:SetText("Reroll selection for " .. GetCoinTextureString(cost) .. "?")
        end
    end,
    OnAccept = function()
        if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.RequestRerollObjectives then
            ProjectEbonhold.ObjectivesService.RequestRerollObjectives()
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local COLUMNS = 3
local OBJECTIVE_FRAME_WIDTH = 250
local OBJECTIVE_FRAME_HEIGHT = 320
local PADDING = 10
local FRAME_MARGIN = 20

local mainFrame = nil
local objectiveFrames = {}
local isInObjectivesGossip = false

-- Two-pane (Loom Hub) embed state. The standalone frame draws a centered 3-card row;
-- inside the hub it renders BORDERLESS as a LEFT options column (Reroll + a selectable
-- list of the N proposals) and a RIGHT parchment detail pane (the picked proposal's
-- title / objective text / rewards-by-difficulty / Select button). currentObjectives is
-- the live proposal set both views read; embedSelected is the row the detail pane shows.
local currentObjectives = nil
local embedSelected = 1

-- Parchment ink vs dark-surface colors (mirrors perks2's INK/LITE split). The detail
-- pane sits on parchment when embedded, so its text recolors to dark ink / deep gold.
local INK = { 0.16, 0.10, 0.04 }
local INK_GOLD = { 0.50, 0.30, 0.05 }
local INK_DIM = { 0.32, 0.22, 0.10 }

local function CreateObjectiveFrame(parent, index)
    local frame = CreateFrame("Frame", "ObjectiveFrame" .. index, parent)
    frame:SetSize(OBJECTIVE_FRAME_WIDTH, OBJECTIVE_FRAME_HEIGHT)

    -- Determine position: 3 columns, stacked vertically
    local col = ((index - 1) % COLUMNS)
    local row = math.floor((index - 1) / COLUMNS)

    local xOffset = col * (OBJECTIVE_FRAME_WIDTH + PADDING)
    local yOffset = -row * (OBJECTIVE_FRAME_HEIGHT + PADDING)

    -- Calculate total width of all objectives
    local totalWidth = COLUMNS * OBJECTIVE_FRAME_WIDTH + (COLUMNS - 1) * PADDING
    local startX = -totalWidth / 2 + OBJECTIVE_FRAME_WIDTH / 2

    frame:SetPoint("CENTER", parent, "CENTER", startX + xOffset, yOffset - 45)

    -- Background texture for objective
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -4)
    bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -4, 4)
    bg:SetTexture("Interface\\AddOns\\Loom\\assets\\adventureguide")
    bg:SetTexCoord(0, 0.664062, 0.320312, 1)
    frame.bg = bg

    -- Title (Quest name)
    local titleText = frame:CreateFontString(nil, "OVERLAY")
    titleText:SetFont("Fonts\\MORPHEUS.TTF", 16)
    titleText:SetPoint("TOP", frame, "TOP", 0, -70)
    titleText:SetSize(OBJECTIVE_FRAME_WIDTH - 40, 28)
    titleText:SetWordWrap(false)
    titleText:SetJustifyH("CENTER")
    titleText:SetTextColor(0, 0, 0)
    titleText:SetShadowOffset(1, -1)
    titleText:SetShadowColor(0, 0, 0, 0.25)
    frame.titleText = titleText

    -- Objective text
    local objectiveText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    objectiveText:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, -95)
    objectiveText:SetSize(OBJECTIVE_FRAME_WIDTH - 40, 80)
    objectiveText:SetWordWrap(true)
    objectiveText:SetTextColor(0.12, 0.12, 0.12)
    objectiveText:SetShadowOffset(0, 0)
    frame.objectiveText = objectiveText

    -- Select button
    local selectBtn = utils.CreateSimpleCustomButton(frame, "Select", nil, 150, 38)
    selectBtn:SetPoint("BOTTOM", frame, "BOTTOM", 0, 30)
    frame.selectBtn = selectBtn

    -- Reward bag icon (top-left)
    local bagSize = 24
    local rewardBagFrame = CreateFrame("Frame", nil, frame)
    rewardBagFrame:SetSize(bagSize + 8, bagSize + 8)
    rewardBagFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -10)
    rewardBagFrame:SetFrameLevel(frame:GetFrameLevel() + 10)
    rewardBagFrame:EnableMouse(true)

    local bagIcon = rewardBagFrame:CreateTexture(nil, "ARTWORK")
    bagIcon:SetSize(bagSize, bagSize)
    bagIcon:SetPoint("CENTER", rewardBagFrame, "CENTER", 0, 0)
    SetPortraitToTexture(bagIcon, "Interface\\Icons\\INV_Misc_Bag_07")

    local bagBorder = rewardBagFrame:CreateTexture(nil, "OVERLAY")
    bagBorder:SetTexture("Interface\\AddOns\\Loom\\assets\\roundborder")
    bagBorder:SetSize(bagSize + 26, bagSize + 26)
    bagBorder:SetPoint("CENTER", bagIcon, "CENTER", 0, 0)

    rewardBagFrame:SetScript("OnEnter", function(self)
        ShowRewardTooltip(self, self.objectiveData)
    end)
    rewardBagFrame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    rewardBagFrame.icon = bagIcon
    frame.rewardBagFrame = rewardBagFrame

    -- Quest type icon (top-right corner)
    local typeSize = 20
    local typeFrame = CreateFrame("Frame", nil, frame)
    typeFrame:SetSize(typeSize + 8, typeSize + 8)
    typeFrame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -16, -10)
    typeFrame:SetFrameLevel(frame:GetFrameLevel() + 10)
    typeFrame:EnableMouse(true)

    local typeIcon = typeFrame:CreateTexture(nil, "ARTWORK")
    typeIcon:SetSize(typeSize, typeSize)
    typeIcon:SetPoint("CENTER", typeFrame, "CENTER", 0, 0)
    SetPortraitToTexture(typeIcon, "Interface\\Icons\\INV_Misc_Map_01")

    local typeBorder = typeFrame:CreateTexture(nil, "OVERLAY")
    typeBorder:SetTexture("Interface\\AddOns\\Loom\\assets\\roundborder")
    typeBorder:SetSize(typeSize + 26, typeSize + 26)
    typeBorder:SetPoint("CENTER", typeIcon, "CENTER", 0, 0)

    typeFrame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(self.typeName or "Unknown", 1, 0.82, 0)
        GameTooltip:Show()
    end)
    typeFrame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    typeFrame.icon = typeIcon
    frame.typeFrame = typeFrame

    -- Selected text (shown when this objective is active)
    local selectedText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    selectedText:SetPoint("BOTTOM", frame, "BOTTOM", 0, 45)
    selectedText:SetText("Current Objective")
    selectedText:SetTextColor(0.3, 0.9, 0.3)
    selectedText:Hide()
    frame.selectedText = selectedText

    return frame
end

local function SelectObjective(index)
    ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_SELECT_OBJECTIVE, tostring(index))
end

local function UpdateObjectiveFrame(frame, objective, index)
    if not frame or not objective then return end

    -- Update title
    frame.titleText:SetText(objective.title or "")
    frame.titleText:SetTextColor(0, 0, 0)

    -- Update objective text
    frame.objectiveText:SetText(objective.objectiveText or "No objectives")
    frame.objectiveText:SetTextColor(0.12, 0.12, 0.12)

    -- Update reward bag
    if frame.rewardBagFrame then
        frame.rewardBagFrame.objectiveData = objective
        local hasReward = (objective.normalSoulAshes or 0) > 0 or (objective.normalXp or 0) > 0
        if hasReward then
            frame.rewardBagFrame:Show()
        else
            frame.rewardBagFrame:Hide()
        end
    end

    -- Update quest type icon
    if frame.typeFrame then
        local questType = objective.questType or 1
        local typeInfo = QUEST_TYPE_ICONS[questType] or QUEST_TYPE_ICONS[1]
        SetPortraitToTexture(frame.typeFrame.icon, typeInfo.icon)
        frame.typeFrame.typeName = typeInfo.name
        frame.typeFrame:Show()
    end

    -- Setup Select button
    if frame.selectBtn then
        frame.selectBtn:SetScript("OnClick", function()
            SelectObjective(index)
            -- Close properly like the X button
            -- First reset GossipFrame completely before anything else
            if GossipFrame then
                GossipFrame:SetAlpha(1)
                GossipFrame:EnableMouse(true)
                GossipFrame:ClearAllPoints()
                GossipFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
            end
            isInObjectivesGossip = false
            -- Use the close button click to properly close gossip
            if GossipFrameCloseButton then
                GossipFrameCloseButton:Click()
            end
            if mainFrame then
                mainFrame:Hide()
            end
        end)
    end

    frame:Show()
end

local function CreateMainFrame()
    if mainFrame then return mainFrame end

    mainFrame = CreateFrame("Frame", "ObjectivesMainFrame", UIParent)
    mainFrame:SetSize(800, 450)
    mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
    mainFrame:SetFrameStrata("HIGH")
    mainFrame:SetFrameLevel(100)
    mainFrame:EnableMouse(true)
    mainFrame:SetClampedToScreen(true)

    -- Background texture
    local bgTexture = mainFrame:CreateTexture(nil, "BACKGROUND")
    bgTexture:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 4, -4)
    bgTexture:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -4, 4)
    bgTexture:SetTexture("Interface\\AddOns\\Loom\\assets\\dungeonjournaltierbackgrounds5")
    bgTexture:SetTexCoord(0, 0.767578, 0, 0.417969)

    -- Background
    mainFrame:SetBackdrop({
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 }
    })

    -- Title
    local titleStr = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    titleStr:SetPoint("TOP", mainFrame, "TOP", 0, -25)
    titleStr:SetText("OBJECTIVES")
    titleStr:SetTextColor(1, 0.82, 0)
    mainFrame.titleStr = titleStr

    -- Reroll button with gold cost
    local rerollCost = 0
    if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetRerollCost then
        rerollCost = ProjectEbonhold.ObjectivesService.GetRerollCost()
    end
    local rerollBtn = utils.CreateSimpleCustomButton(mainFrame,
        "Reroll Selection  " .. GetCoinTextureString(rerollCost, 10),
        function()
            if ProjectEbonhold.ObjectivesService and
                ProjectEbonhold.ObjectivesService.CanAffordReroll and
                not ProjectEbonhold.ObjectivesService.CanAffordReroll() then
                return
            end
            StaticPopup_Show("EBONHOLD_CONFIRM_REROLL")
        end, 220, 36)
    rerollBtn:SetPoint("TOP", titleStr, "BOTTOM", 0, -14)

    rerollBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Reroll Selection")
        local cost = 0
        if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetRerollCost then
            cost = ProjectEbonhold.ObjectivesService.GetRerollCost()
        end
        GameTooltip:AddLine("Cost: " .. GetCoinTextureString(cost), 1, 0.82, 0)
        if GetMoney() < cost then
            GameTooltip:AddLine("Not enough gold!", 1, 0.2, 0.2)
        end
        GameTooltip:Show()
    end)
    rerollBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    mainFrame.rerollBtn = rerollBtn

    -- Close button
    local closeBtn = CreateFrame("Button", nil, mainFrame, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -5, -5)
    mainFrame.closeBtn = closeBtn

    -- Add to UISpecialFrames for ESC key handling
    tinsert(UISpecialFrames, "ObjectivesMainFrame")

    mainFrame:SetScript("OnHide", function()
        -- Only reset gossip state if we were actually in objectives gossip mode
        if isInObjectivesGossip then
            isInObjectivesGossip = false
            if GossipFrame then
                GossipFrame:SetAlpha(1)
                GossipFrame:EnableMouse(true)
                GossipFrame:ClearAllPoints()
                GossipFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
            end
            -- Use the close button click to properly close gossip
            if GossipFrameCloseButton then
                GossipFrameCloseButton:Click()
            end
        end
    end)

    -- ── Two-pane (Loom Hub) embed widgets ────────────────────────────────────────
    -- Built lazily on first embed. LEFT options column = Reroll button + a vertical
    -- LIST of the N proposals as selectable rows. RIGHT parchment detail pane = the
    -- selected proposal's title, full objective text, rewards-by-difficulty readout,
    -- and its Select button. All borderless; the panes paint their own surfaces.
    local EMBED_ROW_H = 30
    local EMBED_ROWS = 6

    local function BuildEmbedWidgets(self)
        if self.embedBuilt then return end
        self.embedBuilt = true

        -- LEFT: container holding the Reroll button + proposal list ------------------
        local optRoot = CreateFrame("Frame", nil, self)
        self.embedOptRoot = optRoot

        -- Embedded Reroll button (mirrors the standalone rerollBtn behavior).
        local eReroll = utils.CreateSimpleCustomButton(optRoot, "Reroll Selection", function()
            if ProjectEbonhold.ObjectivesService and
                ProjectEbonhold.ObjectivesService.CanAffordReroll and
                not ProjectEbonhold.ObjectivesService.CanAffordReroll() then
                return
            end
            StaticPopup_Show("EBONHOLD_CONFIRM_REROLL")
        end, 200, 30)
        eReroll:SetScript("OnEnter", function(selfBtn)
            GameTooltip:SetOwner(selfBtn, "ANCHOR_BOTTOM")
            GameTooltip:AddLine("Reroll Selection")
            local cost = 0
            if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetRerollCost then
                cost = ProjectEbonhold.ObjectivesService.GetRerollCost()
            end
            GameTooltip:AddLine("Cost: " .. GetCoinTextureString(cost), 1, 0.82, 0)
            if GetMoney() < cost then
                GameTooltip:AddLine("Not enough gold!", 1, 0.2, 0.2)
            end
            GameTooltip:Show()
        end)
        eReroll:SetScript("OnLeave", function() GameTooltip:Hide() end)
        self.embedReroll = eReroll

        -- Proposal list rows (borderless highlightable buttons).
        self.embedRows = {}
        for i = 1, EMBED_ROWS do
            local r = CreateFrame("Button", nil, optRoot)
            r:SetHeight(EMBED_ROW_H - 2)
            r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

            r.sel = r:CreateTexture(nil, "BACKGROUND")
            r.sel:SetAllPoints(); r.sel:SetTexture(0.45, 0.7, 1.0, 0.18); r.sel:Hide()

            r.typeIcon = r:CreateTexture(nil, "ARTWORK")
            r.typeIcon:SetSize(18, 18)
            r.typeIcon:SetPoint("LEFT", 4, 0)

            r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r.name:SetPoint("LEFT", r.typeIcon, "RIGHT", 6, 0)
            r.name:SetPoint("RIGHT", -4, 0)
            r.name:SetJustifyH("LEFT")
            r.name:SetWordWrap(false)

            r.activeMark = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            r.activeMark:SetPoint("RIGHT", -4, 0)
            r.activeMark:SetText("*")
            r.activeMark:SetTextColor(0.3, 0.9, 0.3)
            r.activeMark:Hide()

            r:SetScript("OnClick", function(selfRow)
                embedSelected = selfRow.rowIndex or 1
                self:RefreshEmbed()
            end)
            self.embedRows[i] = r
        end

        -- "no objectives" hint when the proposal list is empty.
        local optHint = optRoot:CreateFontString(nil, "OVERLAY", "GameFontDisable")
        optHint:SetJustifyH("CENTER")
        optHint:SetText("No objectives available.")
        optHint:Hide()
        self.embedOptHint = optHint

        -- RIGHT: parchment detail pane with a scroll for overflow --------------------
        local detRoot = CreateFrame("Frame", nil, self)
        self.embedDetRoot = detRoot

        local DETAIL_PAD = 14
        local dScroll = CreateFrame("ScrollFrame", "LoomObjectivesDetailScroll", detRoot,
            "UIPanelScrollFrameTemplate")
        dScroll:SetPoint("TOPLEFT", DETAIL_PAD, -DETAIL_PAD)
        -- Detail pane is now READ-ONLY: the Select button moved to the LEFT options
        -- pane, so the scroll fills the parchment (just leave room for the scrollbar).
        dScroll:SetPoint("BOTTOMRIGHT", -DETAIL_PAD - 22, DETAIL_PAD)
        local dContent = CreateFrame("Frame", nil, dScroll)
        dContent:SetSize(1, 1)
        dScroll:SetScrollChild(dContent)
        self.embedDetScroll = dScroll
        self.embedDetContent = dContent

        -- Title (full, wrapped).
        local dTitle = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        dTitle:SetPoint("TOPLEFT", 0, 0)
        dTitle:SetJustifyH("LEFT"); dTitle:SetWordWrap(true)
        dTitle:SetTextColor(unpack(INK_GOLD))
        self.embedDetTitle = dTitle

        local dTypeLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        dTypeLbl:SetPoint("TOPLEFT", dTitle, "BOTTOMLEFT", 0, -4)
        dTypeLbl:SetJustifyH("LEFT"); dTypeLbl:SetWordWrap(true)
        dTypeLbl:SetTextColor(unpack(INK_DIM))
        self.embedDetType = dTypeLbl

        -- Objective text (full, wrapped, no truncation).
        local dObjLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        dObjLbl:SetPoint("TOPLEFT", dTypeLbl, "BOTTOMLEFT", 0, -14)
        dObjLbl:SetText("Objective"); dObjLbl:SetJustifyH("LEFT")
        dObjLbl:SetTextColor(unpack(INK_GOLD))
        self.embedDetObjLbl = dObjLbl
        local dObj = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        dObj:SetPoint("TOPLEFT", dObjLbl, "BOTTOMLEFT", 0, -4)
        dObj:SetJustifyH("LEFT"); dObj:SetWordWrap(true)
        dObj:SetTextColor(unpack(INK))
        self.embedDetObj = dObj

        -- Rewards-by-difficulty readout.
        local dRewLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        dRewLbl:SetPoint("TOPLEFT", dObj, "BOTTOMLEFT", 0, -14)
        dRewLbl:SetText("Rewards by Difficulty"); dRewLbl:SetJustifyH("LEFT")
        dRewLbl:SetTextColor(unpack(INK_GOLD))
        self.embedDetRewLbl = dRewLbl
        local dRewNote = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        dRewNote:SetPoint("TOPLEFT", dRewLbl, "BOTTOMLEFT", 0, -4)
        dRewNote:SetJustifyH("LEFT"); dRewNote:SetWordWrap(true)
        dRewNote:SetTextColor(unpack(INK_DIM))
        self.embedDetRewNote = dRewNote
        -- Per-difficulty reward lines (pool of FontStrings, anchored in a chain).
        self.embedDetRewRows = {}
        local prev = dRewNote
        for i = 1, #DIFFICULTY_MODES + 1 do
            local row = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            row:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, i == 1 and -4 or -2)
            row:SetJustifyH("LEFT"); row:SetWordWrap(true)
            row:SetTextColor(unpack(INK))
            row:Hide()
            self.embedDetRewRows[i] = row
            prev = row
        end

        -- Select button — INTERACTIVE, so it lives on the LEFT options pane (parented
        -- to optRoot), NOT on the parchment. It acts on the proposal selected in the
        -- list; anchored under the proposal list in LoomEmbed.
        local eSelect = utils.CreateSimpleCustomButton(optRoot, "Select", nil, 180, 30)
        eSelect:SetScript("OnClick", function()
            local objs = currentObjectives
            if not objs or not objs[embedSelected] then return end
            -- SelectObjective takes a 0-based index (server convention).
            SelectObjective(embedSelected - 1)
        end)
        self.embedSelect = eSelect

        -- Detail hint when nothing is selected.
        local dHint = detRoot:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        dHint:SetPoint("CENTER", 0, 0)
        dHint:SetText("Select a proposal on the left to view its details.")
        dHint:SetTextColor(0.4, 0.28, 0.1)
        self.embedDetHint = dHint

        -- Keep the scroll child as wide as the viewport, then re-wrap the text.
        local function sizeDetailText()
            local w = dContent:GetWidth()
            if not w or w < 1 then w = dScroll:GetWidth() or 360 end
            w = math.max(w, 1)
            dTitle:SetWidth(w); dTypeLbl:SetWidth(w); dObjLbl:SetWidth(w); dObj:SetWidth(w)
            dRewLbl:SetWidth(w); dRewNote:SetWidth(w)
            for _, row in ipairs(self.embedDetRewRows) do row:SetWidth(w) end
        end
        self.embedSizeDetailText = sizeDetailText
        dScroll:SetScript("OnSizeChanged", function(_, w)
            if w and w > 1 then dContent:SetWidth(w) end
            sizeDetailText()
            dContent._fitPending = true
        end)
        if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end

        -- Grow the scroll child to fit the laid-out text (last reward row is the tail).
        dContent:SetScript("OnUpdate", function(c)
            if not c._fitPending then return end
            c._fitPending = nil
            local top = c:GetTop()
            local tail = nil
            for i = #self.embedDetRewRows, 1, -1 do
                if self.embedDetRewRows[i]:IsShown() then tail = self.embedDetRewRows[i] break end
            end
            tail = tail or dObj
            local bottom = tail:GetBottom()
            if top and bottom then
                c:SetHeight(math.max((top - bottom) + 8, 1))
            else
                c:SetHeight(1)
            end
        end)
    end

    -- Paint the embedded two-pane views from currentObjectives + embedSelected.
    function mainFrame:RefreshEmbed()
        if not self.embedBuilt then return end
        local objs = currentObjectives or {}
        local n = #objs
        if embedSelected < 1 then embedSelected = 1 end
        if embedSelected > n then embedSelected = (n > 0) and n or 1 end

        -- Active objective (so the list can mark/lock it, like the standalone cards).
        local activeObjective = nil
        if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetActiveObjective then
            activeObjective = ProjectEbonhold.ObjectivesService.GetActiveObjective()
        end

        -- Reroll cost + affordability.
        if self.embedReroll then
            local rerollCost = 0
            if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetRerollCost then
                rerollCost = ProjectEbonhold.ObjectivesService.GetRerollCost()
            end
            self.embedReroll:SetText("Reroll Selection  " .. GetCoinTextureString(rerollCost, 10))
            local canAfford = not (ProjectEbonhold.ObjectivesService and
                ProjectEbonhold.ObjectivesService.CanAffordReroll and
                not ProjectEbonhold.ObjectivesService.CanAffordReroll())
            if canAfford then self.embedReroll:Enable() else self.embedReroll:Disable() end
        end

        -- LIST rows.
        for i = 1, EMBED_ROWS do
            local r = self.embedRows[i]
            local o = objs[i]
            if o then
                r.rowIndex = i
                r.name:SetText(o.title or ("Objective " .. i))
                local typeInfo = QUEST_TYPE_ICONS[o.questType or 1] or QUEST_TYPE_ICONS[1]
                SetPortraitToTexture(r.typeIcon, typeInfo.icon)
                if i == embedSelected then r.sel:Show() else r.sel:Hide() end
                if activeObjective and o.questId == activeObjective.questId then
                    r.activeMark:Show()
                else
                    r.activeMark:Hide()
                end
                r:Show()
            else
                r.rowIndex = nil
                r:Hide()
            end
        end
        if self.embedOptHint then
            if n == 0 then self.embedOptHint:Show() else self.embedOptHint:Hide() end
        end

        -- DETAIL pane.
        local sel = objs[embedSelected]
        if not sel then
            self.embedDetHint:Show()
            self.embedDetTitle:SetText(""); self.embedDetType:SetText("")
            self.embedDetObjLbl:Hide(); self.embedDetObj:SetText("")
            self.embedDetRewLbl:Hide(); self.embedDetRewNote:SetText("")
            for _, row in ipairs(self.embedDetRewRows) do row:Hide() end
            self.embedSelect:Hide()
            self.embedDetContent:SetHeight(1)
            return
        end
        self.embedDetHint:Hide()
        self.embedDetObjLbl:Show(); self.embedDetRewLbl:Show()
        if self.embedSizeDetailText then self.embedSizeDetailText() end

        self.embedDetTitle:SetText(sel.title or "")
        local typeInfo = QUEST_TYPE_ICONS[sel.questType or 1] or QUEST_TYPE_ICONS[1]
        self.embedDetType:SetText(typeInfo.name or "")
        self.embedDetObj:SetText(sel.objectiveText or "No objectives")

        local isProfession = (sel.questType or 1) == 4
        self.embedDetRewLbl:SetText(isProfession and "Reward" or "Rewards by Difficulty")
        self.embedDetRewNote:SetText(isProfession and ""
            or "Completing the objective on higher difficulties grants better rewards.")
        local rewardLines = BuildRewardLines(sel)
        for i, row in ipairs(self.embedDetRewRows) do
            local rl = rewardLines[i]
            if rl then
                if isProfession then
                    row:SetText(rl.reward)
                else
                    row:SetText(("%s:  %s"):format(rl.label, rl.reward))
                end
                row:SetTextColor(rl.color[1] * 0.55, rl.color[2] * 0.35, rl.color[3] * 0.18)
                if rl.color[1] >= 0.99 and rl.color[2] >= 0.99 then
                    row:SetTextColor(unpack(INK))   -- "Normal"/white maps to plain ink
                end
                row:Show()
            else
                row:SetText(""); row:Hide()
            end
        end

        -- Select button: hide if this proposal is already active; disable if another is.
        local btn = self.embedSelect
        btn:Show()
        if activeObjective and sel.questId == activeObjective.questId then
            btn:SetText("Current Objective")
            btn:Disable()
        elseif activeObjective then
            btn:SetText("Select")
            btn:Disable()
        else
            btn:SetText("Select")
            btn:Enable()
        end

        self.embedDetContent._fitPending = true
    end

    -- ── Loom Hub embedding ───────────────────────────────────────────────────────
    -- Borderless two-pane layout: Reroll + proposal list LEFT (optionsPane, dark),
    -- selected proposal's details RIGHT (detailPane, parchment). The 3 standalone
    -- cards + the standalone Reroll button are hidden while embedded.
    mainFrame.LoomEmbed = function(self, host)
        if LoomHub_GenericEmbed then
            LoomHub_GenericEmbed(self, host, { title = self.titleStr, close = self.closeBtn })
        end
        local content = _G.LoomHubContent
        local opt = content and content.optionsPane
        local det = content and content.detailPane
        if not (opt and det) then return end

        BuildEmbedWidgets(self)
        self._embedded = true

        -- Hide the standalone 3-card row + the standalone Reroll button.
        if self.rerollBtn then self.rerollBtn:Hide() end
        for _, fr in ipairs(objectiveFrames) do fr:Hide() end

        -- LEFT options pane: Reroll on top, proposal list below.
        local optRoot = self.embedOptRoot
        optRoot:SetParent(opt); optRoot:ClearAllPoints()
        optRoot:SetPoint("TOPLEFT", opt, "TOPLEFT", 0, 0)
        optRoot:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", 0, 0)
        optRoot:Show()

        self.embedReroll:ClearAllPoints()
        self.embedReroll:SetPoint("TOP", optRoot, "TOP", 0, -10)
        self.embedReroll:Show()

        -- Anchor each row in a vertical chain under the Reroll button.
        local firstRowTopY = -10 - 30 - 12  -- reroll top offset - reroll height - gap
        for i, r in ipairs(self.embedRows) do
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", optRoot, "TOPLEFT", 8, firstRowTopY - (i - 1) * EMBED_ROW_H)
            r:SetPoint("RIGHT", optRoot, "RIGHT", -8, 0)
        end
        local lastRowTopY = firstRowTopY - (EMBED_ROWS - 1) * EMBED_ROW_H
        self.embedOptHint:ClearAllPoints()
        self.embedOptHint:SetPoint("TOP", optRoot, "TOP", 0, firstRowTopY - 20)

        -- Select action button (LEFT pane), under the proposal list.
        self.embedSelect:ClearAllPoints()
        self.embedSelect:SetPoint("TOP", optRoot, "TOP", 0, lastRowTopY - (EMBED_ROW_H - 2) - 14)
        self.embedSelect:Show()

        -- RIGHT detail pane (parchment), borderless.
        local detRoot = self.embedDetRoot
        detRoot:SetParent(det); detRoot:ClearAllPoints()
        detRoot:SetPoint("TOPLEFT", det, "TOPLEFT", 8, -8)
        detRoot:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -8, 8)
        detRoot:Show()
        if self.embedSizeDetailText then self.embedSizeDetailText() end

        self:RefreshEmbed()
    end
    mainFrame.LoomRestore = function(self)
        -- Re-parent AND Hide() every relocated widget so nothing lingers over the
        -- next hub view, then restore the standalone chrome.
        if self._embedded then
            if self.embedOptRoot then self.embedOptRoot:SetParent(self); self.embedOptRoot:Hide() end
            if self.embedDetRoot then self.embedDetRoot:SetParent(self); self.embedDetRoot:Hide() end
            self._embedded = false
        end
        if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
        -- Standalone chrome: the Reroll button + the 3 cards are repainted by the next
        -- DisplayObjectives; just re-show the Reroll button for a standalone open.
        if self.rerollBtn then self.rerollBtn:Show() end
    end

    return mainFrame
end

local function DisplayObjectives(objectives)
    -- Cache the live proposal set so the two-pane embed (and a reroll refresh that
    -- arrives while embedded) can repaint its list/detail from the same data.
    currentObjectives = objectives

    -- Don't show if player is interacting with taxi/flight path
    if TaxiFrame and TaxiFrame:IsShown() then
        return
    end

    -- Allow drawing while in the Objectives-Board gossip OR when the board is
    -- already on screen — the SS 101 refresh after a reroll arrives outside the
    -- gossip handshake (e.g. via a Hub-opened board) and must still redraw the
    -- three shown proposals. While embedded in the Loom Hub the standalone frame is
    -- hidden (its content is reparented into the hub panes), so also allow the
    -- redraw whenever we're embedded.
    local embedded = mainFrame and mainFrame._embedded
    if not isInObjectivesGossip and not embedded and mainFrame and not mainFrame:IsShown() then
        return
    end

    if not objectives or #objectives == 0 then
        if mainFrame then
            mainFrame:Hide()
        end
        -- Repaint the (now empty) embed views too.
        if mainFrame and mainFrame._embedded and mainFrame.RefreshEmbed then
            mainFrame:RefreshEmbed()
        end
        return
    end

    -- Create main frame if needed
    if not mainFrame then
        CreateMainFrame()
    end

    -- Create/update objective frames
    for i = 1, #objectives do
        if not objectiveFrames[i] then
            objectiveFrames[i] = CreateObjectiveFrame(mainFrame, i)
        end
        UpdateObjectiveFrame(objectiveFrames[i], objectives[i], i - 1)
    end

    -- Hide extra frames
    for i = #objectives + 1, #objectiveFrames do
        objectiveFrames[i]:Hide()
    end

    -- Close QuestLogDetailFrame if open
    if QuestLogDetailFrame and QuestLogDetailFrame:IsShown() then
        HideUIPanel(QuestLogDetailFrame)
    end

    -- Check if player already has an active objective
    local activeObjective = nil
    if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetActiveObjective then
        activeObjective = ProjectEbonhold.ObjectivesService.GetActiveObjective()
    end

    -- Hide button and show "Selected" text for selected objective, disable buttons for others
    for i = 1, #objectives do
        if activeObjective and objectives[i].questId == activeObjective.questId then
            -- Selected objective: hide button, show "Selected" text
            if objectiveFrames[i].selectBtn then
                objectiveFrames[i].selectBtn:Hide()
            end
            if objectiveFrames[i].selectedText then
                objectiveFrames[i].selectedText:Show()
            end
        elseif activeObjective then
            -- Other objectives when one is active: disable buttons
            if objectiveFrames[i].selectBtn then
                objectiveFrames[i].selectBtn:Show()
                objectiveFrames[i].selectBtn:Disable()
            end
            if objectiveFrames[i].selectedText then
                objectiveFrames[i].selectedText:Hide()
            end
        else
            -- No active objective: enable all buttons
            if objectiveFrames[i].selectBtn then
                objectiveFrames[i].selectBtn:Show()
                objectiveFrames[i].selectBtn:Enable()
            end
            if objectiveFrames[i].selectedText then
                objectiveFrames[i].selectedText:Hide()
            end
        end
    end

    -- Enable/disable reroll button based on gold and update cost text
    if mainFrame.rerollBtn then
        local rerollCost = 0
        if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetRerollCost then
            rerollCost = ProjectEbonhold.ObjectivesService.GetRerollCost()
        end
        mainFrame.rerollBtn:SetText("Reroll Selection  " .. GetCoinTextureString(rerollCost, 10))

        local canAfford = not (ProjectEbonhold.ObjectivesService and
            ProjectEbonhold.ObjectivesService.CanAffordReroll and
            not ProjectEbonhold.ObjectivesService.CanAffordReroll())
        if canAfford then
            mainFrame.rerollBtn:Enable()
        else
            mainFrame.rerollBtn:Disable()
        end
    end

    -- While embedded in the Loom Hub the standalone frame stays hidden (the hub host
    -- owns the visible surface); just repaint the two-pane views. Otherwise show the
    -- standalone frame as before.
    if mainFrame._embedded then
        if mainFrame.RefreshEmbed then mainFrame:RefreshEmbed() end
    else
        mainFrame:Show()
    end
end

local function HideObjectives()
    if mainFrame then
        mainFrame:Hide()
    end
end

local function ToggleObjectives()
    if mainFrame and mainFrame:IsShown() then
        HideObjectives()
    else
        if ProjectEbonhold.ObjectivesService then
            local objectives = ProjectEbonhold.ObjectivesService.GetCurrentObjectives()
            DisplayObjectives(objectives)
        end
    end
end

-- Export UI functions
ProjectEbonhold.ObjectivesUI.DisplayObjectives = DisplayObjectives
ProjectEbonhold.ObjectivesUI.HideObjectives = HideObjectives
ProjectEbonhold.ObjectivesUI.ToggleObjectives = ToggleObjectives
ProjectEbonhold.ObjectivesUI.GetMainFrame = function() return mainFrame end

-- Global opener for the Loom Hub (the frame is created lazily)
CoffingQuest_ToggleObjectives = ToggleObjectives

-- Hub-safe opener: DisplayObjectives() is gated on the Objectives-Board gossip
-- (isInObjectivesGossip) and early-returns when no objectives are active — both
-- gates leave the frame uncreated, which would dead-end the Loom Hub row. This
-- creates the frame unconditionally and paints whatever state we have.
function CoffingQuest_ShowObjectivesPanel()
    if not mainFrame then
        CreateMainFrame()
    end
    local objectives = ProjectEbonhold.ObjectivesService
        and ProjectEbonhold.ObjectivesService.GetCurrentObjectives() or nil
    if objectives and #objectives > 0 then
        -- bypass the gossip gate just for this explicit open
        local was = isInObjectivesGossip
        isInObjectivesGossip = true
        DisplayObjectives(objectives)
        isInObjectivesGossip = was
    else
        mainFrame:Show()
    end
    return mainFrame
end

-- ============================================
-- OBJECTIVE TRACKER (displayed next to quest tracker)
-- ============================================
local trackerFrame = nil

local function CreateTrackerFrame()
    if trackerFrame then return trackerFrame end

    local iconSize = 30
    trackerFrame = CreateFrame("Frame", "ObjectiveTrackerFrame", WatchFrame)
    trackerFrame:SetSize(iconSize + 50, iconSize + 50)
    trackerFrame:SetPoint("RIGHT", WatchFrame, "TOPLEFT", 0, 10)
    trackerFrame:SetFrameStrata("HIGH")

    -- Rotating light texture behind the icon (layer 1 - background)
    local lightTexture = trackerFrame:CreateTexture(nil, "BACKGROUND")
    lightTexture:SetTexture("Interface\\AddOns\\Loom\\assets\\progression_bar")
    lightTexture:SetTexCoord(0.023438, 0.210938, 0.283203, 0.478516)
    lightTexture:SetSize(iconSize + 44, iconSize + 44)
    lightTexture:SetPoint("CENTER", trackerFrame, "CENTER", 0, 0)
    lightTexture:SetBlendMode("ADD")
    trackerFrame.lightTexture = lightTexture

    -- Animation for rotation
    local animGroup = lightTexture:CreateAnimationGroup()
    local rotation = animGroup:CreateAnimation("Rotation")
    rotation:SetDegrees(360)
    rotation:SetDuration(8)
    animGroup:SetLooping("REPEAT")
    animGroup:Play()
    trackerFrame.animGroup = animGroup

    -- Reward icon (layer 2 - artwork)
    local rewardIcon = trackerFrame:CreateTexture(nil, "ARTWORK")
    rewardIcon:SetSize(iconSize, iconSize)
    rewardIcon:SetPoint("CENTER", trackerFrame, "CENTER", 0, 0)
    trackerFrame.rewardIcon = rewardIcon

    -- Border around the icon (layer 3 - overlay sublevel 1)
    local border = trackerFrame:CreateTexture(nil, "OVERLAY", nil, 1)
    border:SetTexture("Interface\\AddOns\\Loom\\assets\\roundborder")
    border:SetSize(iconSize + 40, iconSize + 40)
    border:SetPoint("CENTER", rewardIcon, "CENTER", 0, 0)
    border:SetVertexColor(0.3, 0.9, 0.3)
    trackerFrame.border = border

    -- Small bonus icon at bottom (layer 4 - overlay sublevel 7)
    local bonusBadge = trackerFrame:CreateTexture(nil, "OVERLAY", nil, 7)
    bonusBadge:SetSize(16, 16)
    bonusBadge:SetPoint("BOTTOMRIGHT", rewardIcon, "BOTTOMRIGHT", 12, -12)
    bonusBadge:SetTexture("Interface\\AddOns\\Loom\\assets\\objecticons")
    bonusBadge:SetTexCoord(0.128906, 0.250000, 0.250000, 0.375000)
    trackerFrame.bonusBadge = bonusBadge

    -- Make frame interactive for tooltip
    trackerFrame:EnableMouse(true)
    trackerFrame:SetScript("OnEnter", function(self)
        if trackerFrame.bonusSpellId and trackerFrame.bonusSpellId > 0 then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            -- CRASH GATE: SetHyperlink on a server-only bonus spell absent from the client Spell.dbc
            -- hard-crashes the 3.3.5 client. Gate on GetSpellInfo; fall back to a plain reward line.
            if GetSpellInfo(trackerFrame.bonusSpellId) then
                GameTooltip:SetHyperlink("spell:" .. trackerFrame.bonusSpellId)
            else
                GameTooltip:SetText(trackerFrame.bonusRewardName or "Objective Reward", 1, 1, 1)
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Complete your objective without dying to earn this reward.", 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    trackerFrame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    -- Reward bag icon (below the bonus icon)
    local trackerBagSize = 26
    local trackerBagFrame = CreateFrame("Frame", nil, trackerFrame)
    trackerBagFrame:SetSize(trackerBagSize + 8, trackerBagSize + 8)
    trackerBagFrame:SetPoint("TOP", trackerFrame, "BOTTOM", 0, -4)
    trackerBagFrame:SetFrameStrata("LOW")
    trackerBagFrame:SetFrameLevel(trackerFrame:GetFrameLevel() + 1)
    trackerBagFrame:EnableMouse(true)

    local trackerBagIcon = trackerBagFrame:CreateTexture(nil, "ARTWORK")
    trackerBagIcon:SetSize(trackerBagSize, trackerBagSize)
    trackerBagIcon:SetPoint("CENTER", trackerBagFrame, "CENTER", 0, 0)
    SetPortraitToTexture(trackerBagIcon, "Interface\\Icons\\INV_Misc_Bag_07")

    local trackerBagBorder = trackerBagFrame:CreateTexture(nil, "OVERLAY")
    trackerBagBorder:SetTexture("Interface\\AddOns\\Loom\\assets\\roundborder")
    trackerBagBorder:SetSize(trackerBagSize + 30, trackerBagSize + 30)
    trackerBagBorder:SetPoint("CENTER", trackerBagIcon, "CENTER", 0, 0)
    trackerBagBorder:SetVertexColor(0.9, 0.7, 0.2)

    trackerBagFrame:SetScript("OnEnter", function(self)
        ShowRewardTooltip(self, self.objectiveData)
    end)
    trackerBagFrame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    trackerBagFrame.icon = trackerBagIcon
    trackerBagFrame:Hide()
    trackerFrame.rewardBagFrame = trackerBagFrame

    -- Tracked objective line shown in the watch frame: title (header) plus the
    -- objective text, which already carries the live "(p/N)" progress suffix from
    -- the server (SS 102). Anchored just under the rotating reward icon.
    local headerText = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    headerText:SetPoint("TOPLEFT", trackerFrame, "BOTTOMLEFT", 0, -2)
    headerText:SetWidth(200)
    headerText:SetJustifyH("LEFT")
    headerText:SetTextColor(1, 0.82, 0)   -- quest-header gold
    trackerFrame.headerText = headerText

    local objLine = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    objLine:SetPoint("TOPLEFT", headerText, "BOTTOMLEFT", 8, -2)
    objLine:SetWidth(192)
    objLine:SetJustifyH("LEFT")
    objLine:SetTextColor(0.85, 0.85, 0.85)
    trackerFrame.objLine = objLine

    trackerFrame:Hide()
    return trackerFrame
end

local function UpdateTracker(objective)
    if not trackerFrame then
        CreateTrackerFrame()
    end

    if not objective then
        trackerFrame:Hide()
        -- Drop the world-map pin too when the objective is cleared/completed.
        ProjectEbonhold.ObjectivesUI.RefreshWaypoint()
        return
    end

    -- Update reward
    if objective.bonusSpellId and objective.bonusSpellId > 0 then
        local spellName, _, spellIcon = GetSpellInfo(objective.bonusSpellId)
        SetPortraitToTexture(trackerFrame.rewardIcon, spellIcon)
        trackerFrame.bonusSpellId = objective.bonusSpellId
        trackerFrame.rewardIcon:Show()
        trackerFrame.border:Show()
        trackerFrame.bonusBadge:Show()
        trackerFrame.lightTexture:Show()
    else
        trackerFrame.rewardIcon:Hide()
        trackerFrame.border:Hide()
        trackerFrame.bonusBadge:Hide()
        trackerFrame.lightTexture:Hide()
    end

    -- Update reward bag
    if trackerFrame.rewardBagFrame then
        trackerFrame.rewardBagFrame.objectiveData = objective
        local hasReward = (objective.normalSoulAshes or 0) > 0 or (objective.normalXp or 0) > 0
        if hasReward then
            trackerFrame.rewardBagFrame:Show()
        else
            trackerFrame.rewardBagFrame:Hide()
        end
    end

    -- Tracked objective line (title + progress text) in the watch frame.
    if trackerFrame.headerText then
        trackerFrame.headerText:SetText(objective.title or "Objective")
    end
    if trackerFrame.objLine then
        trackerFrame.objLine:SetText("- " .. (objective.objectiveText or ""))
    end

    trackerFrame:Show()

    -- Refresh the world-map waypoint pin for this objective's target. Called
    -- unconditionally: RefreshWaypoint lazy-hides while the map is closed and
    -- the map-open hooks below redraw it. (RefreshWaypoint is defined later in
    -- this file, but UpdateTracker only runs from events after load completes.)
    ProjectEbonhold.ObjectivesUI.RefreshWaypoint()
end

ProjectEbonhold.ObjectivesUI.UpdateTracker = UpdateTracker
ProjectEbonhold.ObjectivesUI.GetTrackerFrame = function() return trackerFrame end

-- ============================================
-- WORLD-MAP WAYPOINT PIN (ported from checkpoint.lua)
-- ============================================
-- The server sends the target spawn as a server map id (0 Eastern Kingdoms /
-- 1 Kalimdor / 530 Outland / 571 Northrend) plus raw continent world coords
-- (creature.position_x / position_y). The world map renders zones/continents
-- keyed by GetCurrentMapAreaID(), and worldMapRects gives, for each such area,
-- the continent-coordinate bounding box of that map view. So we convert raw
-- world coords straight to a 0-1 map-relative position with the same rect math
-- the checkpoint system uses — we just skip checkpoint's ConvertToContinentCoords
-- step because our coordinates are already absolute continent coords (whereas
-- checkpoints are stored as 0-1 zone-relative and must be expanded first).

-- continent bounding boxes + every zone, keyed by world-map area id; bounds are
-- in continent (world) coordinate space. Mirrors checkpoint.lua's worldMapRects.
local objWorldMapRects = {
    [31]  = { left = 1535.41663, right = -1935.41663, top = -7939.583, bottom = -10254.166 },
    [15]  = { left = 18171.97, right = -22569.21, top = 11176.3438, bottom = -15973.3438 },
    [14]  = { left = 17066.6, right = -19733.21, top = 12799.9, bottom = -11733.3 },
    [5]   = { left = -1962.5, right = -7250.0, top = 1808.333, bottom = -1716.667 },
    [10]  = { left = 2047.917, right = -3089.583, top = -272.9167, bottom = -3697.917 },
    [12]  = { left = 2622.917, right = -7510.417, top = 1612.5, bottom = -5143.75 },
    [16]  = { left = 783.3333, right = -2016.667, top = 1500.0, bottom = -366.6667 },
    [17]  = { left = -866.6666, right = -4466.667, top = -133.3333, bottom = -2533.333 },
    [18]  = { left = -2079.167, right = -4566.667, top = -5889.583, bottom = -7547.917 },
    [20]  = { left = -1241.667, right = -4591.667, top = -10566.67, bottom = -12800.0 },
    [21]  = { left = 3033.333, right = -1485.417, top = 3837.5, bottom = 824.9999 },
    [22]  = { left = 3450.0, right = -750.0, top = 1666.667, bottom = -1133.333 },
    [23]  = { left = 416.6667, right = -3883.333, top = 3366.667, bottom = 500.0 },
    [24]  = { left = -2287.5, right = -6318.75, top = 3704.167, bottom = 1016.667 },
    [25]  = { left = 1066.667, right = -2133.333, top = 400.0, bottom = -1733.333 },
    [27]  = { left = -1575.0, right = -5425.0, top = 1466.667, bottom = -1100.0 },
    [28]  = { left = 1802.083, right = -3122.917, top = -3877.083, bottom = -7150.417 },
    [29]  = { left = -322.9167, right = -2554.167, top = -6100.0, bottom = -7587.5 },
    [30]  = { left = -266.6667, right = -3195.833, top = -7031.25, bottom = -8983.333 },
    [33]  = { left = -833.3333, right = -3333.333, top = -9866.666, bottom = -11533.33 },
    [35]  = { left = 833.3333, right = -1866.667, top = -9716.666, bottom = -11516.67 },
    [36]  = { left = -1993.75, right = -4752.083, top = -4487.5, bottom = -6327.083 },
    [37]  = { left = -1570.833, right = -3741.667, top = -8575.0, bottom = -10022.92 },
    [38]  = { left = 2220.833, right = -4150.417, top = -11168.75, bottom = -15422.92 },
    [39]  = { left = -2222.917, right = -4516.667, top = -9620.833, bottom = -11150.0 },
    [40]  = { left = 3016.667, right = -483.3333, top = -9400.0, bottom = -11733.33 },
    [41]  = { left = -389.5833, right = -4525.0, top = -2147.917, bottom = -4904.167 },
    [42]  = { left = 3814.583, right = -1277.083, top = 11831.25, bottom = 8437.5 },
    [43]  = { left = 2941.667, right = -3508.333, top = 8333.333, bottom = 3966.667 },
    [44]  = { left = 1700.0, right = -4066.667, top = 4672.917, bottom = 829.1666 },
    [62]  = { left = -433.3333, right = -4833.333, top = -3966.667, bottom = -6900.0 },
    [82]  = { left = 3245.833, right = -1637.5, top = 2916.667, bottom = -339.5833 },
    [102] = { left = 4233.333, right = -262.5, top = 452.0833, bottom = -2545.833 },
    [122] = { left = 5441.667, right = -1508.333, top = -2366.667, bottom = -7000.0 },
    [142] = { left = -974.9999, right = -6225.0, top = -2033.333, bottom = -5533.333 },
    [162] = { left = -218.75, right = -7118.75, top = -5875.0, bottom = -10475.0 },
    [182] = { left = -3277.083, right = -8347.916, top = 5341.667, bottom = 1950.417 },
    [183] = { left = 1501.667, right = -4108.333, top = 7133.333, bottom = 3300.0 },
    [202] = { left = 533.3333, right = -3166.667, top = -5966.667, bottom = -8433.333 },
    [242] = { left = -1381.25, right = -3689.583, top = 8491.666, bottom = 6952.083 },
    [262] = { left = 2537.5, right = -945.834, top = -5958.334, bottom = -8281.25 },
    [282] = { left = -316.6667, right = -7416.667, top = 8533.333, bottom = 3800.0 },
    [302] = { left = 1722.917, right = -14.58333, top = -7995.833, bottom = -9154.166 },
    [322] = { left = -3680.501, right = -5083.206, top = 2273.877, bottom = 1338.461 },
    [342] = { left = -713.5914, right = -1504.216, top = -4569.241, bottom = -5096.846 },
    [363] = { left = 516.6666, right = -527.0833, top = -849.9999, bottom = -1545.833 },
    [382] = { left = 2938.363, right = 1880.03, top = 10238.32, bottom = 9532.587 },
    [383] = { left = 873.1926, right = -86.1824, top = 1877.945, bottom = 1237.841 },
    [402] = { left = 1781.25, right = -2456.25, top = 1085.417, bottom = -1739.583 },
    -- Outland (MapID 530)
    [463] = { left = -4487.5, right = -9412.5, top = 11041.67, bottom = 7758.333 },
    [464] = { left = -5283.333, right = -8583.333, top = 8266.666, bottom = 6066.667 },
    [465] = { left = -10500, right = -14570.83, top = -2793.75, bottom = -5508.333 },
    [466] = { left = 5539.583, right = 375, top = 1481.25, bottom = -1962.5 },
    [467] = { left = 12996.04, right = -4468.039, top = 5821.359, bottom = -5821.359 },
    [468] = { left = 9475, right = 4447.917, top = 1935.417, bottom = -1416.667 },
    [472] = { left = -11066.37, right = -12123.14, top = -3609.683, bottom = -4314.371 },
    [474] = { left = 4225, right = -1275, top = -1947.917, bottom = -5614.583 },
    [476] = { left = 8845.833, right = 3420.833, top = 4408.333, bottom = 791.6666 },
    [477] = { left = -10075, right = -13337.5, top = -758.3333, bottom = -2933.333 },
    [478] = { left = 10295.83, right = 4770.833, top = 41.66666, bottom = -3641.667 },
    [479] = { left = 7083.333, right = 1683.333, top = -999.9999, bottom = -4600 },
    [480] = { left = 5483.333, right = -91.66666, top = 5456.25, bottom = 1739.583 },
    [481] = { left = -6400.75, right = -7612.208, top = 10153.71, bottom = 9346.938 },
    [482] = { left = 6135.259, right = 4829.009, top = -1473.954, bottom = -2344.788 },
    [500] = { left = -5302.083, right = -8629.166, top = 13568.75, bottom = 11350 },
    -- Northrend (MapID 571)
    [486] = { left = 9217.152, right = -8534.246, top = 10593.38, bottom = -1240.89 },
    [487] = { left = 8570.833, right = 2806.25, top = 4897.917, bottom = 1054.167 },
    [489] = { left = 3627.083, right = -1981.25, top = 5575, bottom = 1835.417 },
    [491] = { left = -1110.417, right = -6360.417, top = 5516.667, bottom = 2016.667 },
    [492] = { left = -1397.917, right = -7443.75, top = 3116.667, bottom = -914.5833 },
    [493] = { left = 5443.75, right = -827.0833, top = 9427.083, bottom = 5245.833 },
    [494] = { left = 6929.167, right = 2572.917, top = 7287.5, bottom = 4383.333 },
    [496] = { left = 1841.667, right = -5270.833, top = 10197.92, bottom = 5456.25 },
    [497] = { left = -600, right = -5593.75, top = 7668.75, bottom = 4339.583 },
    [502] = { left = 4329.167, right = 1354.167, top = 5716.667, bottom = 3733.333 },
    [511] = { left = 1443.75, right = -1279.167, top = 6502.083, bottom = 4687.5 },
    [542] = { left = 2797.917, right = -879.1666, top = 10781.25, bottom = 8329.166 },
}

-- Which world-map area ids belong to each server (continent) map id. A pin is
-- only considered for the currently-viewed map if that map is on the matching
-- continent — this stops a target whose coords happen to land inside an
-- identically-shaped rect on the wrong continent from drawing a false pin.
local serverMapContinents = {
    [0]   = { 14, 15 },   -- Eastern Kingdoms (cont 14) — 15 included defensively
    [1]   = { 14, 15 },   -- Kalimdor (cont 15)
    [530] = { 466, 467 }, -- Outland
    [571] = { 485, 486 }, -- Northrend (485/486 continent variants)
}

local function ConvertToMapRelativeCoords(targetMapId, absX, absY)
    local rect = objWorldMapRects[targetMapId]
    if not rect then
        return nil, nil
    end
    local x = (absX - rect.left) / (rect.right - rect.left)
    local y = (absY - rect.top) / (rect.bottom - rect.top)
    return x, y
end

local function IsInsideRect(mapId, absX, absY)
    local rect = objWorldMapRects[mapId]
    if not rect then
        return false
    end
    local minX = math.min(rect.left, rect.right)
    local maxX = math.max(rect.left, rect.right)
    local minY = math.min(rect.top, rect.bottom)
    local maxY = math.max(rect.top, rect.bottom)
    return absX >= minX and absX <= maxX and absY >= minY and absY <= maxY
end

local waypointTooltip = CreateFrame("GameTooltip", "LoomObjectiveWaypointTooltip", nil, "GameTooltipTemplate")
waypointTooltip:SetFrameStrata("TOOLTIP")
waypointTooltip:SetClampedToScreen(true)

local objectiveMapPin = nil

local function AcquireWaypointPin()
    local pinParent = WorldMapButton or WorldMapDetailFrame
    if objectiveMapPin then
        if pinParent and objectiveMapPin:GetParent() ~= pinParent then
            objectiveMapPin:SetParent(pinParent)
        end
        return objectiveMapPin
    end
    if not pinParent then return nil end

    local pin = CreateFrame("Button", "LoomObjectiveWaypointPin", pinParent)
    pin:SetSize(26, 26)
    pin:EnableMouse(true)
    pin:SetFrameStrata("FULLSCREEN_DIALOG")
    pin:SetHitRectInsets(-8, -8, -8, -8)
    pin:SetToplevel(true)
    if WorldMapDetailFrame then
        pin:SetFrameLevel(WorldMapDetailFrame:GetFrameLevel() + 20)
    end

    pin.rotatingTex = pin:CreateTexture(nil, "BACKGROUND")
    pin.rotatingTex:SetSize(34, 34)
    pin.rotatingTex:SetPoint("CENTER", pin, "CENTER", 0, 0)
    pin.rotatingTex:SetTexture("Interface\\AddOns\\Loom\\assets\\progression_bar")
    pin.rotatingTex:SetTexCoord(0.023438, 0.210938, 0.283203, 0.478516)
    pin.rotatingTex:SetBlendMode("ADD")
    local rotAnim = pin.rotatingTex:CreateAnimationGroup()
    rotAnim:SetLooping("REPEAT")
    local rot = rotAnim:CreateAnimation("Rotation")
    rot:SetDegrees(360)
    rot:SetDuration(8)
    rotAnim:Play()

    pin.icon = pin:CreateTexture(nil, "ARTWORK")
    pin.icon:SetAllPoints(pin)
    pin.icon:SetTexture("Interface\\Minimap\\ObjectIcons")
    pin.icon:SetTexCoord(0.5, 0.625, 0, 0.25)   -- the skull/target marker

    pin.highlight = pin:CreateTexture(nil, "HIGHLIGHT")
    pin.highlight:SetAllPoints(pin)
    pin.highlight:SetTexture("Interface\\Minimap\\ObjectIcons")
    pin.highlight:SetTexCoord(0.5, 0.625, 0, 0.25)
    pin.highlight:SetBlendMode("ADD")
    pin.highlight:SetAlpha(0.4)

    pin:SetScript("OnEnter", function(self)
        waypointTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
        waypointTooltip:ClearLines()
        waypointTooltip:AddLine(self.objTitle or "Objective Target", 1, 0.82, 0)
        if self.objText and self.objText ~= "" then
            waypointTooltip:AddLine(self.objText, 1, 1, 1, true)
        end
        waypointTooltip:AddLine("Your objective target is found here.", 0.6, 1, 0.6, true)
        waypointTooltip:Show()
    end)
    pin:SetScript("OnLeave", function()
        waypointTooltip:Hide()
    end)

    objectiveMapPin = pin
    return pin
end

local function GetActiveObjective()
    if ProjectEbonhold.ObjectivesService and ProjectEbonhold.ObjectivesService.GetActiveObjective then
        return ProjectEbonhold.ObjectivesService.GetActiveObjective()
    end
    return nil
end

function ProjectEbonhold.ObjectivesUI.RefreshWaypoint()
    -- No active objective, or a legacy record without the location tail (which
    -- parses as coords 0,0): nothing to pin. NOTE: targetMapId 0 is Eastern
    -- Kingdoms — a perfectly valid target map — so only the all-zero coordinate
    -- pair marks a missing location, never the map id.
    local objective = GetActiveObjective()
    if not objective or not objective.targetMapId
        or not objective.targetX or not objective.targetY
        or (objective.targetX == 0 and objective.targetY == 0) then
        if objectiveMapPin then objectiveMapPin:Hide() end
        return
    end

    -- Lazy render: while the world map is closed just keep the pin hidden — the
    -- objective's location stays in ObjectivesService (targetMapId/targetX/
    -- targetY), and the WORLD_MAP_UPDATE handler / map OnShow hooks below re-run
    -- this on map open. WorldMapFrame:IsShown() is the reliable check: a child
    -- frame such as WorldMapDetailFrame keeps its own shown flag set while the
    -- map is closed.
    if not WorldMapDetailFrame
        or not (WorldMapFrame and WorldMapFrame:IsShown()) then
        if objectiveMapPin then objectiveMapPin:Hide() end
        return
    end

    local currentMapId = GetCurrentMapAreaID and GetCurrentMapAreaID() or 0

    -- The world map continent index (1 Kalimdor / 2 Eastern Kingdoms /
    -- 3 Outland / 4 Northrend) that the target's server map id belongs to. Used
    -- to keep a zone-view pin from drawing while the player is browsing a zone on
    -- the wrong continent (whose rect could coincidentally contain the coords).
    local serverMapToContinentIndex = {
        [1]   = 1,   -- Kalimdor
        [0]   = 2,   -- Eastern Kingdoms
        [530] = 3,   -- Outland
        [571] = 4,   -- Northrend
    }
    local wantedContinent = serverMapToContinentIndex[objective.targetMapId]
    local currentContinent = GetCurrentMapContinent and GetCurrentMapContinent() or 0

    -- Draw on the continent overview view that matches the target's continent...
    local continents = serverMapContinents[objective.targetMapId]
    local continentOK = false
    if continents then
        for _, areaId in ipairs(continents) do
            if currentMapId == areaId then continentOK = true break end
        end
    end
    -- ...or on a zone-level view (same continent) whose rect contains the target.
    local insideZone = (not wantedContinent or currentContinent == wantedContinent)
        and IsInsideRect(currentMapId, objective.targetX, objective.targetY)

    if not (continentOK or insideZone) then
        if objectiveMapPin then objectiveMapPin:Hide() end
        return
    end

    local relX, relY = ConvertToMapRelativeCoords(currentMapId, objective.targetX, objective.targetY)
    if not relX or not relY or relX < 0 or relX > 1 or relY < 0 or relY > 1 then
        if objectiveMapPin then objectiveMapPin:Hide() end
        return
    end

    local pin = AcquireWaypointPin()
    if not pin then return end

    local mapFrame = WorldMapDetailFrame
    local width = mapFrame:GetWidth()
    local height = mapFrame:GetHeight()
    pin.objTitle = objective.title
    pin.objText = objective.objectiveText
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", mapFrame, "TOPLEFT", relX * width, -relY * height)
    pin:Show()
end

-- Redraw the pin whenever the world map view changes.
local waypointEventFrame = CreateFrame("Frame")
waypointEventFrame:RegisterEvent("WORLD_MAP_UPDATE")
waypointEventFrame:RegisterEvent("WORLD_MAP_NAME_UPDATE")
waypointEventFrame:SetScript("OnEvent", function()
    ProjectEbonhold.ObjectivesUI.RefreshWaypoint()
end)

if WorldMapDetailFrame then
    WorldMapDetailFrame:HookScript("OnShow", function()
        ProjectEbonhold.ObjectivesUI.RefreshWaypoint()
    end)
    WorldMapDetailFrame:HookScript("OnHide", function()
        if objectiveMapPin then objectiveMapPin:Hide() end
        waypointTooltip:Hide()
    end)
end

-- Hook the world map frame itself as well: WorldMapDetailFrame's own shown
-- flag never toggles when the map opens/closes (only the parent's does), so
-- this is what guarantees a pin selected while the map was closed gets drawn
-- on the next map open.
if WorldMapFrame then
    WorldMapFrame:HookScript("OnShow", function()
        ProjectEbonhold.ObjectivesUI.RefreshWaypoint()
    end)
    WorldMapFrame:HookScript("OnHide", function()
        if objectiveMapPin then objectiveMapPin:Hide() end
        waypointTooltip:Hide()
    end)
end

local gossipEventFrame = CreateFrame("Frame")
gossipEventFrame:RegisterEvent("GOSSIP_SHOW")
gossipEventFrame:RegisterEvent("GOSSIP_CLOSED")
gossipEventFrame:SetScript("OnEvent", function(self, event)
    if event == "GOSSIP_SHOW" then
        -- Only process if GossipFrame is actually visible (real gossip interaction)
        if not GossipFrame or not GossipFrame:IsShown() then
            return
        end

        local npcName = GossipFrameNpcNameText and GossipFrameNpcNameText:GetText()
        if npcName == "Objectives Board" then
            isInObjectivesGossip = true
            if GossipFrame then
                GossipFrame:SetAlpha(0)
                GossipFrame:EnableMouse(false)
                GossipFrame:ClearAllPoints()
                GossipFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMRIGHT", 1000, -1000)
            end
            if ProjectEbonhold.ObjectivesService then
                local objectives = ProjectEbonhold.ObjectivesService.GetCurrentObjectives()
                if objectives and #objectives > 0 then
                    DisplayObjectives(objectives)
                end
            end
        else
            if isInObjectivesGossip then
                isInObjectivesGossip = false
                HideObjectives()
            end
        end
    elseif event == "GOSSIP_CLOSED" then
        local wasInObjectivesGossip = isInObjectivesGossip
        isInObjectivesGossip = false
        if wasInObjectivesGossip and GossipFrame then
            GossipFrame:SetAlpha(1)
            GossipFrame:EnableMouse(true)
            GossipFrame:ClearAllPoints()
            GossipFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
        end
        if wasInObjectivesGossip then
            HideObjectives()
        end
    end
end)

-- Note: ObjectivesMainFrame is added to UISpecialFrames in CreateMainFrame()
-- This ensures ESC key handling only applies after the frame exists

-- Close objectives when other UI panels open
local function CloseObjectivesIfOpen()
    if mainFrame and mainFrame:IsShown() then
        -- Reset GossipFrame properly
        if GossipFrame then
            GossipFrame:SetAlpha(1)
            GossipFrame:EnableMouse(true)
            GossipFrame:ClearAllPoints()
            GossipFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
        end
        isInObjectivesGossip = false
        if GossipFrameCloseButton then
            GossipFrameCloseButton:Click()
        end
        mainFrame:Hide()
    end
end

local framesToWatch = {
    "CharacterFrame",
    "TalentFrame",
    "SpellBookFrame",
    "QuestLogFrame",
    "QuestLogDetailFrame",
    "FriendsFrame",
    "PVPFrame",
    "AchievementFrame",
    "GuildFrame",
    "LFGParentFrame",
    "PlayerTalentFrame",
    "LFDParentFrame",
    "WorldMapFrame",
    "GameMenuFrame",
}

for _, frameName in ipairs(framesToWatch) do
    local frame = _G[frameName]
    if frame then
        frame:HookScript("OnShow", CloseObjectivesIfOpen)
    end
end
