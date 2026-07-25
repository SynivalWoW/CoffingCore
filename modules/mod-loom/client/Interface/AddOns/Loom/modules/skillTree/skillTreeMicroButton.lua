local addon, Addon = ...
LoadAddOn("Blizzard_TalentUI")
CreateFrame("Button", "SkillTreeMicroButton", MainMenuBarArtFrame, "MainMenuBarMicroButton")


LoadMicroButtonTextures(SkillTreeMicroButton, "Help")


local buttonTexture = [[Interface\AddOns\Loom\assets\inv_soulash]]


local function setupButton()
    -- Match DragonUI's Spellbook micro-button art (the uimicromenu2x sheet) so the
    -- Loom Hub button reads as a native part of DragonUI's micro menu. Texcoords
    -- are lifted from DragonUI's micromenu.lua (UI-HUD-MicroMenu-SpellbookAbilities-*).
    local DUI_MICRO = [[Interface\AddOns\DragonUI\Textures\Micromenu\uimicromenu2x]]
    local UP   = { 0.516602, 0.579102, 0.00195312, 0.162109 }   -- Up   (normal)
    local DOWN = { 0.452148, 0.514648, 0.658203,   0.818359 }   -- Down (pushed)
    local OVER = { 0.452148, 0.514648, 0.822266,   0.982422 }   -- Mouseover (highlight)

    -- Retire the previous Fel Armor inset icon if it was ever created.
    if SkillTreeMicroButton._cqIcon then
        SkillTreeMicroButton._cqIcon:Hide()
        SkillTreeMicroButton:SetScript("OnSizeChanged", nil)
    end

    SkillTreeMicroButton:SetNormalTexture(DUI_MICRO)
    local nt = SkillTreeMicroButton:GetNormalTexture()
    if nt then nt:SetTexCoord(UP[1], UP[2], UP[3], UP[4]) end

    SkillTreeMicroButton:SetPushedTexture(DUI_MICRO)
    local pt = SkillTreeMicroButton:GetPushedTexture()
    if pt then pt:SetTexCoord(DOWN[1], DOWN[2], DOWN[3], DOWN[4]) end

    SkillTreeMicroButton:SetHighlightTexture(DUI_MICRO)
    local ht = SkillTreeMicroButton:GetHighlightTexture()
    if ht then ht:SetTexCoord(OVER[1], OVER[2], OVER[3], OVER[4]); ht:SetBlendMode("ADD") end

    SkillTreeMicroButton.tooltipText = "Loom Hub"
    SkillTreeMicroButton.newbieText = "CoffingQuest's hub for all systems"

    SkillTreeMicroButton:Show()
    UpdateMicroButtons()
end


local function getCoreMicroButtons()
    return {
        CharacterMicroButton,
        SpellbookMicroButton,
        TalentMicroButton,
        AchievementMicroButton,
        QuestLogMicroButton,
        SocialsMicroButton,
        PVPMicroButton,
        LFDMicroButton,
        MainMenuMicroButton,
        HelpMicroButton,
        SkillTreeMicroButton,
    }
end


-- Count how many of DragonUI's own micro buttons are docked into its bar
-- (DragonUI does NOT manage SkillTreeMicroButton, so Loom owns it fully).
local function _DragonUI_NumDockedButtons()
    local menu = _G.pUiMicroMenu
    if not menu then return 0 end
    local n = 0
    local list = {
        CharacterMicroButton, SpellbookMicroButton, TalentMicroButton,
        AchievementMicroButton, QuestLogMicroButton, SocialsMicroButton,
        LFDMicroButton, CollectionsMicroButton, PVPMicroButton,
        PathToAscensionMicroButton, ChallengesMicroButton,
        MainMenuMicroButton, HelpMicroButton,
    }
    for _, b in ipairs(list) do
        if b and b:GetParent() == menu then n = n + 1 end
    end
    return n
end

local _dragonUIReapplyQueued = false

local function positionButtons()
    -- DragonUI branch FIRST: dock SkillTreeMicroButton into DragonUI's relocated
    -- micro-bar (_G.pUiMicroMenu) when present, chained after its last button.
    if _G.DragonUI and _G.pUiMicroMenu then
        if InCombatLockdown() then
            if not _dragonUIReapplyQueued then
                _dragonUIReapplyQueued = true
                local f = CreateFrame("Frame")
                f:RegisterEvent("PLAYER_REGEN_ENABLED")
                f:SetScript("OnEvent", function(self)
                    self:UnregisterAllEvents()
                    _dragonUIReapplyQueued = false
                    positionButtons()
                end)
            end
            return
        end

        local menu = _G.pUiMicroMenu
        local DUI = _G.DragonUI
        local mm = DUI.db and DUI.db.profile and DUI.db.profile.micromenu
        local grayscale = mm and mm.grayscale_icons
        local cfg = mm and mm[grayscale and "grayscale" or "normal"]
        local iconSpacing = (cfg and cfg.icon_spacing) or (grayscale and 26 or 15)
        local bw = grayscale and 14 or 32
        local bh = grayscale and 19 or 40

        SkillTreeMicroButton:SetParent(menu)
        SkillTreeMicroButton:SetSize(bw, bh)
        SkillTreeMicroButton:SetHitRectInsets(0, 0, 0, 0)
        SkillTreeMicroButton:ClearAllPoints()
        -- Sit immediately to the RIGHT of the Help Request button (user-requested
        -- position). Fall back to the end-of-bar offset if Help isn't docked yet.
        if HelpMicroButton and HelpMicroButton:GetParent() == menu then
            SkillTreeMicroButton:SetPoint("LEFT", HelpMicroButton, "RIGHT", iconSpacing - bw, 0)
        else
            local n = _DragonUI_NumDockedButtons()
            if n == 0 then n = 11 end
            SkillTreeMicroButton:SetPoint("BOTTOMLEFT", menu, "BOTTOMRIGHT", n * iconSpacing, 55)
        end
        SkillTreeMicroButton:Show()

        -- DragonUI rebuilds its bar shortly after login / on profile change; re-apply
        -- once after a short delay so we re-chain after its (possibly new) last button.
        if not SkillTreeMicroButton._dragonUIReapplyScheduled then
            SkillTreeMicroButton._dragonUIReapplyScheduled = true
            local function reapply()
                SkillTreeMicroButton._dragonUIReapplyScheduled = false
                if _G.DragonUI and _G.pUiMicroMenu then positionButtons() end
            end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.6, reapply)
            else
                local t = CreateFrame("Frame"); t.e = 0
                t:SetScript("OnUpdate", function(self, el)
                    self.e = self.e + el
                    if self.e >= 0.6 then self:SetScript("OnUpdate", nil); reapply() end
                end)
            end
        end
        return
    end

    if Dominos and Dominos.MenuBar then
        local buttons = getCoreMicroButtons()

        function Dominos.MenuBar:NumButtons()
            return #buttons
        end

        function Dominos.MenuBar:AddButton(i)
            local b = buttons[i]
            if b then
                b:SetParent(self.header)
                b:Show()
                self.buttons[i] = b
            end
        end

        local menuBar = Dominos.Frame:Get("menu")
        if menuBar and not InCombatLockdown() then
            menuBar.buttons = buttons
            menuBar:LoadButtons()
            menuBar:Layout()
        end
        return
    end

    if Bartender4 then
        -- Wait for Bartender4 to fully initialize
        C_Timer.After(0.5, function()
            local microMenuModule = Bartender4:GetModule("MicroMenu", true)
            if microMenuModule and microMenuModule.bar then
                local buttons = getCoreMicroButtons()
                -- Hook into Bartender4's button creation
                microMenuModule.bar.buttons = {}

                for i, button in ipairs(buttons) do
                    button:ClearAllPoints()
                    button:SetParent(microMenuModule.bar)
                    button:Show()
                    button:SetFrameLevel(microMenuModule.bar:GetFrameLevel() + 1)
                    microMenuModule.bar.buttons[i] = button
                end

                microMenuModule.button_count = #buttons

                -- Force reposition
                if microMenuModule.bar.LayoutButtons then
                    microMenuModule.bar:LayoutButtons()
                elseif microMenuModule.bar.Layout then
                    microMenuModule.bar:Layout()
                end

                -- Manually position if layout didn't work
                for i, button in ipairs(buttons) do
                    if i == 1 then
                        button:SetPoint("BOTTOMLEFT", microMenuModule.bar, "BOTTOMLEFT", -5, -5)
                    else
                        button:SetPoint("LEFT", buttons[i - 1], "RIGHT", -5, -5)
                    end
                end
            end
        end)
        return
    end

    if UnitHasVehicleUI("player") then
        return
    end

    local buttons = getCoreMicroButtons()

    for i, button in ipairs(buttons) do
        if i == 1 then
            button:SetPoint("BOTTOMLEFT", MainMenuBarArtFrame, "BOTTOMLEFT", 545, 2)
        else
            button:SetPoint("BOTTOMLEFT", buttons[i - 1], "BOTTOMRIGHT", -4, 0)
        end
        button:Show()
    end
end


SkillTreeMicroButton:SetScript("OnEvent", function(self, event)
    if event == "UPDATE_BINDINGS" or event == "PLAYER_ENTERING_WORLD" then
        setupButton()
        positionButtons()
    end
end)


SkillTreeMicroButton:SetScript("OnClick", function(self, button)
    if button == "LeftButton" then
        SkillTreeMicroButton_StopFlashing()
        SkillTreeMicroButton_HideAlert()
        -- Open the unified Loom Hub (Worldsoul/Talents/Ascendance/Torment/...) rather
        -- than the legacy standalone skill-tree window, for one-click access to everything.
        if type(LoomHub_Toggle) == "function" then
            LoomHub_Toggle()
        elseif SlashCmdList and SlashCmdList["LOOMHUB"] then
            SlashCmdList["LOOMHUB"]("")
        elseif skillTreeFrame then
            if skillTreeFrame:IsShown() then skillTreeFrame:Hide() else skillTreeFrame:Show() end
        end
    end
end)


SkillTreeMicroButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(self.tooltipText, 1, 1, 1)
    if self.newbieText then
        GameTooltip:AddLine(self.newbieText, nil, nil, nil, true)
    end
    GameTooltip:Show()
end)

SkillTreeMicroButton:SetScript("OnLeave", function(self)
    GameTooltip:Hide()
end)


hooksecurefunc("VehicleMenuBar_MoveMicroButtons", function(skinName)
    if not skinName and not UnitHasVehicleUI("player") then
        positionButtons()
    end
end)

if TalentMicroButton then
    TalentMicroButton.minLevel = 1
    TalentMicroButton.disabledTooltip = nil
    -- Neutralize the default UI's level-10 lockout: prevent any future Disable()
    TalentMicroButton.Disable = function() end
    TalentMicroButton:Enable()
    TalentMicroButton:SetScript("OnEvent", nil)

    -- ToggleTalentFrame() early-returns below level 10. Replace the click handler
    -- with one that loads and shows the talent UI directly.
    TalentMicroButton:SetScript("OnClick", function(self)
        if not PlayerTalentFrame then
            local loaded, reason = LoadAddOn("Blizzard_TalentUI")
            if not loaded and DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cffc94aff[CoffingQuest]|r Failed to load Blizzard_TalentUI: " .. tostring(reason))
            end
        end
        if PlayerTalentFrame then
            if PlayerTalentFrame:IsShown() then
                HideUIPanel(PlayerTalentFrame)
            else
                ShowUIPanel(PlayerTalentFrame)
            end
        end
    end)
end

if LFDMicroButton then
    LFDMicroButton.minLevel = 1
    LFDMicroButton.disabledTooltip = nil
    -- Neutralize the default UI's level-15 lockout: prevent any future Disable()
    LFDMicroButton.Disable = function() end
    LFDMicroButton:Enable()
    LFDMicroButton:SetScript("OnEvent", nil)

    -- PVEFrame_ToggleFrame() / ToggleLFDParentFrame can early-return below level 15.
    -- Replace the click handler so all dungeon finder tabs are accessible.
    LFDMicroButton:SetScript("OnClick", function(self)
        if PVEFrame_ToggleFrame then
            PVEFrame_ToggleFrame("GroupFinderFrame")
        elseif ToggleLFDParentFrame then
            ToggleLFDParentFrame()
        end
    end)
end

hooksecurefunc("UpdateMicroButtons", function()
    if TalentMicroButton then
        TalentMicroButton.minLevel = 1
        TalentMicroButton.disabledTooltip = nil
        TalentMicroButton:Enable()
    end

    if LFDMicroButton then
        LFDMicroButton.minLevel = 1
        LFDMicroButton.disabledTooltip = nil
        LFDMicroButton:Enable()
    end

    if skillTreeFrame and skillTreeFrame:IsShown() then
        SkillTreeMicroButton:SetButtonState("PUSHED", 1)
    else
        SkillTreeMicroButton:SetButtonState("NORMAL")
    end
end)


local isFlashing = false
local flashFrame = CreateFrame("Frame")
local flashState = false

local function startFlashing()
    if isFlashing then return end
    isFlashing = true
    flashState = false
    flashFrame.timer = 0

    flashFrame:SetScript("OnUpdate", function(self, elapsed)
        if ProjectEbonhold_IsClosing then self:SetScript("OnUpdate", nil) return end
        if not UIParent:IsShown() then return end
        elapsed = math.min(elapsed, 0.1) -- Cap elapsed to prevent freeze after alt-tab
        self.timer = self.timer + elapsed
        if self.timer >= 0.5 then
            self.timer = 0
            flashState = not flashState
            if flashState then
                SkillTreeMicroButton:LockHighlight()
            else
                SkillTreeMicroButton:UnlockHighlight()
            end
        end
    end)
end

local function stopFlashing()
    isFlashing = false
    flashFrame:SetScript("OnUpdate", nil)
    SkillTreeMicroButton:UnlockHighlight()
end


function SkillTreeMicroButton_StartFlashing()
    startFlashing()
end

function SkillTreeMicroButton_StopFlashing()
    stopFlashing()
end

SkillTreeMicroButton.Alert = CreateFrame("Frame", "SkillTreeMicroButtonAlert", UIParent, "GlowBoxTemplate")
SkillTreeMicroButton.Alert:SetSize(220, 85)
SkillTreeMicroButton.Alert:SetPoint("BOTTOM", SkillTreeMicroButton, "TOP", 0, 10)
SkillTreeMicroButton.Alert:SetFrameStrata("DIALOG")
SkillTreeMicroButton.Alert:SetFrameLevel(10)
SkillTreeMicroButton.Alert:EnableMouse(true)
SkillTreeMicroButton.Alert:Hide()

SkillTreeMicroButton.Alert.Text = SkillTreeMicroButton.Alert:CreateFontString(nil, "OVERLAY", "GameFontHighlightLeft")
SkillTreeMicroButton.Alert.Text:SetJustifyV("TOP")
SkillTreeMicroButton.Alert.Text:SetSize(188, 0)
SkillTreeMicroButton.Alert.Text:SetPoint("TOPLEFT", 16, -24)
SkillTreeMicroButton.Alert.Text:SetText(
    "You have unspent allocation points for various systems.")

SkillTreeMicroButton.Alert.CloseButton = CreateFrame("Button", nil, SkillTreeMicroButton.Alert, "UIPanelCloseButton")
SkillTreeMicroButton.Alert.CloseButton:SetPoint("TOPRIGHT", 6, 6)
SkillTreeMicroButton.Alert.CloseButton:SetScript("OnClick", function()
    SkillTreeMicroButton.Alert:Hide()
end)

SkillTreeMicroButton.Alert.Arrow = CreateFrame("Frame", nil, SkillTreeMicroButton.Alert, "GlowBoxArrowTemplate")
SkillTreeMicroButton.Alert.Arrow:SetPoint("TOP", SkillTreeMicroButton.Alert, "BOTTOM", 0, 4)


function SkillTreeMicroButton_ShowAlert()
    if SkillTreeMicroButton.Alert then
        SkillTreeMicroButton.Alert:Show()
    end
end

function SkillTreeMicroButton_HideAlert()
    if SkillTreeMicroButton.Alert then
        SkillTreeMicroButton.Alert:Hide()
    end
end

SkillTreeMicroButton:RegisterEvent("UPDATE_BINDINGS")
SkillTreeMicroButton:RegisterEvent("PLAYER_ENTERING_WORLD")
SkillTreeMicroButton:Hide()
