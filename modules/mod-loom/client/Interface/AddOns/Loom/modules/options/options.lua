local ADDON_NAME = "Loom"
local OPTIONS_TITLE = "CoffingQuest"
local INTERFACE_TITLE = "Interface"
local BARLAYOUT_TITLE = "Actionbar Management"

local OptionsPanel = {}
local parentFrame
local optionsFrame
local barLayoutFrame

local function CreateParentPanel()
    local frame = CreateFrame("Frame", "ProjectEbonholdOptionsParentPanel", UIParent)
    frame.name = OPTIONS_TITLE

    local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(OPTIONS_TITLE)

    local subtitle = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetText("Configure your character progression settings")

    local hint = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    hint:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -24)
    hint:SetWidth(560)
    hint:SetJustifyH("LEFT")
    hint:SetText("Select a sub-category in the list on the left:\n\n  • Interface — general gameplay and UI options\n  • Actionbar Management — save and switch\n     between action bar layouts")

    return frame
end


local function CreateOptionsFrame()
    local frame = CreateFrame("Frame", "ProjectEbonholdOptionsPanel", UIParent)
    frame.name = INTERFACE_TITLE
    frame.parent = OPTIONS_TITLE

    -- ── Fixed header (title / subtitle / version) stays on the outer frame ──
    local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(INTERFACE_TITLE)

    local subtitle = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetText("General gameplay, perk UI and visual options")

    local version = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    version:SetPoint("TOPRIGHT", -16, -16)
    version:SetText("Version 1.0")

    -- ── Reset button anchored to the bottom of the outer frame ──────────────
    local resetButton = CreateFrame("Button", "ProjectEbonholdResetButton", frame, "UIPanelButtonTemplate")
    resetButton:SetPoint("BOTTOMLEFT", 16, 16)
    resetButton:SetSize(150, 25)
    resetButton:SetText("Reset to Defaults")
    resetButton:SetScript("OnClick", function()
        StaticPopupDialogs["PROJECTEBONHOLD_RESET_SETTINGS"] = {
            text = "Are you sure you want to reset all settings to their default values?",
            button1 = "Yes",
            button2 = "No",
            OnAccept = function()
                ProjectEbonholdOptionsService:ResetToDefaults()
                OptionsPanel:RefreshSettings()
            end,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
        }
        StaticPopup_Show("PROJECTEBONHOLD_RESET_SETTINGS")
    end)

    -- ── ScrollFrame fills the space between header and Reset button ──────────
    local scrollFrame = CreateFrame("ScrollFrame", "ProjectEbonholdOptionsScrollFrame", frame,
        "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT",     frame, "TOPLEFT",  4,  -56)
    scrollFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 46)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetWidth(scrollFrame:GetWidth() or 580)
    scrollChild:SetHeight(1)   -- will be updated once all content is laid out
    scrollFrame:SetScrollChild(scrollChild)

    -- Mouse-wheel forwarding: child frames eat mouse events, so we forward
    -- wheel scrolls from both scrollChild and every interactive widget back
    -- to the scroll frame's built-in handler.
    local function ForwardMouseWheel(self, delta)
        ScrollFrameTemplate_OnMouseWheel(scrollFrame, delta)
    end
    scrollChild:EnableMouseWheel(true)
    scrollChild:SetScript("OnMouseWheel", ForwardMouseWheel)

    -- Helper: call on every CheckButton / Slider / Button parented to scrollChild
    local function HookWheelForward(widget)
        widget:EnableMouseWheel(true)
        widget:SetScript("OnMouseWheel", ForwardMouseWheel)
    end

    -- Adjust scrollChild width when the scroll frame is resized
    scrollFrame:SetScript("OnSizeChanged", function(self, w)
        scrollChild:SetWidth(w)
    end)

    -- All content is now parented to scrollChild
    local p = scrollChild
    local CONTENT_WIDTH = 580  -- effective width for RIGHT anchors
    local yOffset = -10

    -- ── Section: Automatic Restoration ──────────────────────────────────────
    local autoHeader = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    autoHeader:SetPoint("TOPLEFT", 12, yOffset)
    autoHeader:SetText("Automatic Restoration")
    yOffset = yOffset - 30

    local floatingTextCheckbox = CreateFrame("CheckButton", "ProjectEbonholdFloatingTextCheckbox", p,
        "InterfaceOptionsCheckButtonTemplate")
    floatingTextCheckbox:SetPoint("TOPLEFT", 16, yOffset)
    _G[floatingTextCheckbox:GetName() .. "Text"]:SetText("Show floating text for Intensity and Rune Embers")
    floatingTextCheckbox:SetScript("OnClick", function(self)
        local checked = self:GetChecked() == 1
        ProjectEbonholdOptionsService:SetSetting("showFloatingText", checked)
    end)
    frame.floatingTextCheckbox = floatingTextCheckbox
    HookWheelForward(floatingTextCheckbox)

    local floatingTextDesc = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    floatingTextDesc:SetPoint("TOPLEFT", floatingTextCheckbox, "BOTTOMLEFT", 25, -5)
    floatingTextDesc:SetWidth(CONTENT_WIDTH - 60)
    floatingTextDesc:SetJustifyH("LEFT")
    floatingTextDesc:SetTextColor(0.9, 0.9, 0.9)
    floatingTextDesc:SetText(
        "Displays floating text animations when you gain or lose\nIntensity and Rune Embers during your run.")
    yOffset = yOffset - 60

    local hideLevelUpCheckbox = CreateFrame("CheckButton", "ProjectEbonholdHideLevelUpCheckbox", p,
        "InterfaceOptionsCheckButtonTemplate")
    hideLevelUpCheckbox:SetPoint("TOPLEFT", 16, yOffset)
    _G[hideLevelUpCheckbox:GetName() .. "Text"]:SetText("Hide level up notifications")
    hideLevelUpCheckbox:SetScript("OnClick", function(self)
        local checked = self:GetChecked() == 1
        ProjectEbonholdOptionsService:SetSetting("hideLevelUpFrame", checked)
    end)
    frame.hideLevelUpCheckbox = hideLevelUpCheckbox
    HookWheelForward(hideLevelUpCheckbox)

    local hideLevelUpDesc = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    hideLevelUpDesc:SetPoint("TOPLEFT", hideLevelUpCheckbox, "BOTTOMLEFT", 25, -5)
    hideLevelUpDesc:SetWidth(CONTENT_WIDTH - 60)
    hideLevelUpDesc:SetJustifyH("LEFT")
    hideLevelUpDesc:SetTextColor(0.9, 0.9, 0.9)
    hideLevelUpDesc:SetText(
        "Hides the level up frame and spell unlock notifications\nwhen you gain a level.")
    yOffset = yOffset - 60

    -- ── Section: Perk Selection UI ───────────────────────────────────────────
    local perkUIHeader = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    perkUIHeader:SetPoint("TOPLEFT", 12, yOffset)
    perkUIHeader:SetText("Perk Selection UI")
    yOffset = yOffset - 28

    local function AddPerkCheckbox(name, label, desc, settingKey)
        local cb = CreateFrame("CheckButton", "Loom" .. name .. "Checkbox", p,
            "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, yOffset)
        _G[cb:GetName() .. "Text"]:SetText(label)
        cb:SetScript("OnClick", function(self)
            ProjectEbonholdOptionsService:SetSetting(settingKey, self:GetChecked() == 1)
        end)
        frame[name .. "Checkbox"] = cb
        HookWheelForward(cb)

        local d = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        d:SetPoint("TOPLEFT", cb, "BOTTOMLEFT", 25, -3)
        d:SetWidth(CONTENT_WIDTH - 60)
        d:SetJustifyH("LEFT")
        d:SetTextColor(0.9, 0.9, 0.9)
        d:SetText(desc)
        yOffset = yOffset - 46
        return cb
    end

    frame.noPerkFadeCheckbox       = AddPerkCheckbox("NoPerkFade", "Disable reflection/banish fade animations",
        "Removes fade in and fade out transitions from reflection choices and the banish animation.", "noPerkFadeAnimations")

    frame.noRerollConfirmCheckbox  = AddPerkCheckbox("NoRerollConfirm", "Remove Reroll confirmation prompt",
        "Reroll fires immediately without showing a confirmation dialog.", "noRerollConfirm")

    frame.rerollAutoRepopCheckbox  = AddPerkCheckbox("RerollAutoRepop", "Reroll auto-repopulates choices",
        "After a reroll, new reflection choices appear automatically without pressing 'Select a Reflection' again.", "rerollAutoRepopulate")

    frame.echoesLevelUpCheckbox    = AddPerkCheckbox("EchoesLevelUp", "Keep reflections visible when leveling up",
        "New choices from a level-up replace the current ones in-place instead of hiding them.", "echoesVisibleOnLevelUp")

    frame.autoShowEchoesCheckbox   = AddPerkCheckbox("AutoShowEchoes", "Auto-show reflection choices",
        "Reflection choices appear immediately without needing to click 'Select a Reflection'.", "autoShowEchoes")

    frame.perkDirectBanishCheckbox = AddPerkCheckbox("PerkDirectBanish", "Show per-reflection Banish button",
        "Adds a one-click Banish button beneath the Select button on each reflection choice frame.", "perkDirectBanish")

    frame.perkShowSelectCountCheckbox = AddPerkCheckbox("PerkShowSelectCount", "Show count on Select button",
        "Displays the remaining rolls count in parentheses on each Select button.", "perkShowSelectCount")

    -- Scale slider
    local scaleLabel = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    scaleLabel:SetPoint("TOPLEFT", 16, yOffset)
    scaleLabel:SetText("Perk UI Scale: 100%")
    frame.perkUIScaleLabel = scaleLabel
    yOffset = yOffset - 20

    local scaleSlider = CreateFrame("Slider", "ProjectEbonholdPerkUIScaleSlider", p, "OptionsSliderTemplate")
    scaleSlider:SetPoint("TOPLEFT", 16, yOffset)
    scaleSlider:SetWidth(220)
    scaleSlider:SetMinMaxValues(50, 200)
    scaleSlider:SetValueStep(5)
    scaleSlider:SetValue(100)
    _G["ProjectEbonholdPerkUIScaleSliderLow"]:SetText("50%")
    _G["ProjectEbonholdPerkUIScaleSliderHigh"]:SetText("200%")
    _G["ProjectEbonholdPerkUIScaleSliderText"]:SetText("")
    scaleSlider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value / 5 + 0.5) * 5
        scaleLabel:SetText("Perk UI Scale: " .. value .. "%")
        local scale = value / 100
        ProjectEbonholdOptionsService:SetSetting("perkUIScale", scale)
        -- Apply live so the user can see the change immediately
        ProjectEbonholdDB = ProjectEbonholdDB or {}
        ProjectEbonholdDB.perkUIScale = scale
        if ProjectEbonhold and ProjectEbonhold.PerkUI and ProjectEbonhold.PerkUI.ApplyScale then
            ProjectEbonhold.PerkUI.ApplyScale(scale)
        end
    end)
    HookWheelForward(scaleSlider)
    frame.perkUIScaleSlider = scaleSlider

    local scaleDesc = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    scaleDesc:SetPoint("TOPLEFT", scaleSlider, "BOTTOMLEFT", 0, -8)
    scaleDesc:SetWidth(CONTENT_WIDTH - 60)
    scaleDesc:SetJustifyH("LEFT")
    scaleDesc:SetTextColor(0.9, 0.9, 0.9)
    scaleDesc:SetText("Scales the reflection selection frame. Adjustable in Interface > Addons > CoffingQuest.")
    yOffset = yOffset - 55

    -- ── Section: Visual ──────────────────────────────────────────────────────
    local visualHeader = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    visualHeader:SetPoint("TOPLEFT", 12, yOffset)
    visualHeader:SetText("Visual")
    yOffset = yOffset - 28

    frame.TransparentDesignCheckbox = AddPerkCheckbox("TransparentDesign", "Transparent design",
        "Replaces textured backgrounds with a clean, semi-transparent dark overlay on the player run frame, reflections panel, and perk selection cards. Requires /reload to take effect.",
        "transparentDesign")

    -- ── Section: Advanced CVars (Camera / Nameplates / Font / Stance) ───────
    yOffset = yOffset - 10
    if ProjectEbonhold and ProjectEbonhold.CVarOptions then
        yOffset = ProjectEbonhold.CVarOptions.Build(p, yOffset, HookWheelForward, CONTENT_WIDTH)
    end

    -- Set scrollChild height to fit all content
    scrollChild:SetHeight(math.abs(yOffset) + 20)

    frame.refresh = function()
        OptionsPanel:RefreshSettings()
    end

    return frame
end


local function CreateBarLayoutPanel()
    local frame = CreateFrame("Frame", "ProjectEbonholdBarLayoutPanel", UIParent)
    frame.name = BARLAYOUT_TITLE
    frame.parent = OPTIONS_TITLE

    local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(BARLAYOUT_TITLE)

    local subtitle = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetText("Save and switch between action bar layouts")

    local CONTENT_WIDTH = 380
    local p = frame
    local yOffset = -56

    local barLayoutDesc = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    barLayoutDesc:SetPoint("TOPLEFT", 16, yOffset)
    barLayoutDesc:SetWidth(CONTENT_WIDTH - 40)
    barLayoutDesc:SetJustifyH("LEFT")
    barLayoutDesc:SetTextColor(0.9, 0.9, 0.9)
    barLayoutDesc:SetText("Save the current arrangement of all your action bars under a name, then switch between layouts at any time. Layouts are stored per character.")
    yOffset = yOffset - 46

    -- Save row: edit box + save button
    local nameEdit = CreateFrame("EditBox", "ProjectEbonholdBarLayoutNameEdit", p, "InputBoxTemplate")
    nameEdit:SetPoint("TOPLEFT", 22, yOffset)
    nameEdit:SetSize(160, 22)
    nameEdit:SetAutoFocus(false)
    nameEdit:SetMaxLetters(32)
    nameEdit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    frame.barLayoutNameEdit = nameEdit

    local saveBtn = CreateFrame("Button", "ProjectEbonholdBarLayoutSaveButton", p, "UIPanelButtonTemplate")
    saveBtn:SetPoint("LEFT", nameEdit, "RIGHT", 8, 0)
    saveBtn:SetSize(130, 22)
    saveBtn:SetText("Save Layout")
    frame.barLayoutSaveButton = saveBtn
    yOffset = yOffset - 30

    -- Container for layout rows
    local listContainer = CreateFrame("Frame", nil, p)
    listContainer:SetPoint("TOPLEFT", 22, yOffset)
    listContainer:SetSize(CONTENT_WIDTH - 40, 1)
    frame.barLayoutListContainer = listContainer

    local emptyLabel = listContainer:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    emptyLabel:SetPoint("TOPLEFT", 0, 0)
    emptyLabel:SetText("No saved layouts yet.")
    frame.barLayoutEmptyLabel = emptyLabel

    frame.barLayoutRows = {}

    local function getRow(index)
        local row = frame.barLayoutRows[index]
        if row then return row end

        row = CreateFrame("Frame", nil, listContainer)
        row:SetSize(CONTENT_WIDTH - 40, 24)

        row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        row.name:SetPoint("LEFT", 2, 0)
        row.name:SetWidth(220)
        row.name:SetJustifyH("LEFT")

        row.loadBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.loadBtn:SetSize(80, 22)
        row.loadBtn:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
        row.loadBtn:SetText("Load")

        row.deleteBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.deleteBtn:SetSize(80, 22)
        row.deleteBtn:SetPoint("LEFT", row.loadBtn, "RIGHT", 6, 0)
        row.deleteBtn:SetText("Delete")

        frame.barLayoutRows[index] = row
        return row
    end

    local function refreshLayoutList()
        local svc = ProjectEbonhold and ProjectEbonhold.BarLayoutService
        local names = svc and svc:GetLayoutNames() or {}

        if #names == 0 then
            emptyLabel:Show()
        else
            emptyLabel:Hide()
        end

        for i, layoutName in ipairs(names) do
            local row = getRow(i)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -((i - 1) * 26))
            row.name:SetText(layoutName)
            row.loadBtn:SetScript("OnClick", function()
                StaticPopupDialogs["PROJECTEBONHOLD_LOAD_BAR_LAYOUT"] = {
                    text = "Load layout '" .. layoutName .. "'? This will replace your current action bar contents.",
                    button1 = "Yes",
                    button2 = "No",
                    OnAccept = function()
                        if ProjectEbonhold.BarLayoutService:LoadLayout(layoutName) and DEFAULT_CHAT_FRAME then
                            DEFAULT_CHAT_FRAME:AddMessage("|cffc94aff[CoffingQuest]|r Loaded bar layout: " .. layoutName)
                        end
                    end,
                    timeout = 0,
                    whileDead = true,
                    hideOnEscape = true,
                    preferredIndex = 3,
                }
                StaticPopup_Show("PROJECTEBONHOLD_LOAD_BAR_LAYOUT")
            end)
            row.deleteBtn:SetScript("OnClick", function()
                StaticPopupDialogs["PROJECTEBONHOLD_DELETE_BAR_LAYOUT"] = {
                    text = "Delete layout '" .. layoutName .. "'?",
                    button1 = "Yes",
                    button2 = "No",
                    OnAccept = function()
                        ProjectEbonhold.BarLayoutService:DeleteLayout(layoutName)
                        refreshLayoutList()
                    end,
                    timeout = 0,
                    whileDead = true,
                    hideOnEscape = true,
                    preferredIndex = 3,
                }
                StaticPopup_Show("PROJECTEBONHOLD_DELETE_BAR_LAYOUT")
            end)
            row:Show()
        end

        for i = #names + 1, #frame.barLayoutRows do
            frame.barLayoutRows[i]:Hide()
        end

        local rows = math.max(#names, 1)
        listContainer:SetHeight(rows * 26)
    end

    frame.RefreshBarLayoutList = refreshLayoutList

    saveBtn:SetScript("OnClick", function()
        local svc = ProjectEbonhold.BarLayoutService
        local layoutName = string.trim(nameEdit:GetText() or "")
        if layoutName == "" then
            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cffc94aff[CoffingQuest]|r Enter a name for the layout first.")
            end
            return
        end

        local function doSave()
            svc:SaveLayout(layoutName)
            nameEdit:SetText("")
            nameEdit:ClearFocus()
            refreshLayoutList()
            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cffc94aff[CoffingQuest]|r Saved bar layout: " .. layoutName)
            end
        end

        if svc:HasLayout(layoutName) then
            StaticPopupDialogs["PROJECTEBONHOLD_OVERWRITE_BAR_LAYOUT"] = {
                text = "A layout called '" .. layoutName .. "' already exists. Overwrite it?",
                button1 = "Yes",
                button2 = "No",
                OnAccept = doSave,
                timeout = 0,
                whileDead = true,
                hideOnEscape = true,
                preferredIndex = 3,
            }
            StaticPopup_Show("PROJECTEBONHOLD_OVERWRITE_BAR_LAYOUT")
        else
            doSave()
        end
    end)

    frame:HookScript("OnShow", function() refreshLayoutList() end)

    frame.refresh = function() refreshLayoutList() end

    return frame
end


function OptionsPanel:RefreshSettings()
    if not optionsFrame then return end

    optionsFrame.floatingTextCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("showFloatingText"))
    optionsFrame.hideLevelUpCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("hideLevelUpFrame"))

    -- Perk UI options
    optionsFrame.NoPerkFadeCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("noPerkFadeAnimations"))
    optionsFrame.NoRerollConfirmCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("noRerollConfirm"))
    optionsFrame.RerollAutoRepopCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("rerollAutoRepopulate"))
    optionsFrame.EchoesLevelUpCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("echoesVisibleOnLevelUp"))
    optionsFrame.AutoShowEchoesCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("autoShowEchoes"))
    optionsFrame.PerkDirectBanishCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("perkDirectBanish"))
    optionsFrame.PerkShowSelectCountCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("perkShowSelectCount"))
    optionsFrame.TransparentDesignCheckbox:SetChecked(ProjectEbonholdOptionsService:GetSetting("transparentDesign"))

    local scale = ProjectEbonholdOptionsService:GetSetting("perkUIScale") or 1.0
    local pct = math.floor(scale * 100 + 0.5)
    optionsFrame.perkUIScaleSlider:SetValue(pct)
    optionsFrame.perkUIScaleLabel:SetText("Perk UI Scale: " .. pct .. "%")

    if ProjectEbonhold and ProjectEbonhold.CVarOptions and ProjectEbonhold.CVarOptions.Refresh then
        ProjectEbonhold.CVarOptions.Refresh()
    end

    if barLayoutFrame and barLayoutFrame.RefreshBarLayoutList then
        barLayoutFrame.RefreshBarLayoutList()
    end
end

function OptionsPanel:Initialize()
    ProjectEbonholdOptionsService:Initialize()

    -- One-time CVar defaults (Font Rendering on, Stance Patch on). Safe to
    -- call before the panels exist; it only touches CVars + saved vars.
    if ProjectEbonhold and ProjectEbonhold.CVarOptions and ProjectEbonhold.CVarOptions.ApplyInitialDefaults then
        ProjectEbonhold.CVarOptions.ApplyInitialDefaults()
    end

    parentFrame    = CreateParentPanel()
    optionsFrame   = CreateOptionsFrame()
    barLayoutFrame = CreateBarLayoutPanel()

    InterfaceOptions_AddCategory(parentFrame)
    InterfaceOptions_AddCategory(optionsFrame)
    InterfaceOptions_AddCategory(barLayoutFrame)

    self:RefreshSettings()


    SLASH_PROJECTEBONHOLD1 = "/projectebonhold"
    SLASH_PROJECTEBONHOLD2 = "/peb"
    SlashCmdList["PROJECTEBONHOLD"] = function(msg)
        InterfaceOptionsFrame_OpenToCategory(optionsFrame)
        InterfaceOptionsFrame_OpenToCategory(optionsFrame)
    end

    -- print("|cff00ff00[Project Ebonhold]|r Options loaded. Type /peb to open settings.")
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, addonName)
    if addonName == ADDON_NAME then
        OptionsPanel:Initialize()
        self:UnregisterEvent("ADDON_LOADED")
    end
end)
