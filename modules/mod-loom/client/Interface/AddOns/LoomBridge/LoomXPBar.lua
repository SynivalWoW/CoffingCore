-- Secondary-class XP bar. It is inserted between the reputation bar and the
-- native XP bar, and adopts the host bar's width, height and scale so the
-- three bars read as one stack on the default UI and on DragonUI.
local classNames = {
    [1]="Warrior", [2]="Paladin", [3]="Hunter", [4]="Rogue", [5]="Priest",
    [6]="Death Knight", [7]="Shaman", [8]="Mage", [9]="Warlock", [10]="Hero",
    [11]="Druid", [12]="Barbarian", [13]="Witch Doctor", [14]="Felsworn",
    [15]="Witch Hunter", [16]="Stormbringer", [17]="Knight of Xoroth",
    [18]="Guardian", [19]="Templar", [20]="Bloodmage", [21]="Ranger",
    [22]="Chronomancer", [23]="Necromancer", [24]="Pyromancer", [25]="Cultist",
    [26]="Starcaller", [27]="Sun Cleric", [28]="Tinker", [29]="Venomancer",
    [30]="Reaper", [31]="Primalist", [32]="Runemaster",
}

local GAP = 2
local state, repHost
local bar = CreateFrame("StatusBar", "LoomSecondaryXPBar", UIParent)
bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
bar:SetStatusBarColor(0.22, 0.62, 1, 1)
bar:SetMinMaxValues(0, 1)
bar:SetValue(0)
bar:SetFrameStrata("MEDIUM")
bar:SetClampedToScreen(true)
bar:EnableMouse(true)
bar:Hide()
bar:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 10,
    insets = {left = 2, right = 2, top = 2, bottom = 2},
})
bar:SetBackdropColor(0.02, 0.02, 0.03, 0.94)
bar:SetBackdropBorderColor(0.34, 0.31, 0.25, 1)

bar.label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
bar.label:SetPoint("CENTER", bar, "CENTER", 0, 0)
bar.label:SetTextColor(0.96, 0.96, 0.96)
bar.label:SetShadowOffset(1, -1)

local function visible(frame)
    if not frame then return false end
    local shown
    if frame.IsVisible then
        shown = frame:IsVisible()
    elseif frame.IsShown then
        shown = frame:IsShown()
    end
    return shown and (not frame.GetAlpha or frame:GetAlpha() > 0.01)
end

-- DragonUI replaces both bars; retailui leaves its own frames active inside
-- DragonUI containers. Pick whichever pair is currently on screen.
local function hostXP()
    local dragon = _G.DragonUI_XPBar
    if visible(dragon) then return dragon end
    local native = _G.MainMenuExpBar
    if visible(native) then return native end
    return dragon or native
end

-- DragonUI parents each bar inside a FULLSCREEN editor container. Moving the
-- inner bar alone leaves its edit-mode box behind; move the container instead
-- so the outline and the bar stay locked together.
local function anchorFrame(frame)
    local parent = frame and frame:GetParent()
    -- DragonUI's CreateUIFrame containers carry both a NineSlice and an
    -- editorText label. The inner bar itself carries neither.
    if parent and parent.NineSlice and parent.editorText then return parent end
    return frame
end

-- DragonUI parks the stock reputation bar at alpha 0. Prefer the frame or
-- editor container that is actually on screen, or the visible bar stays put
-- while the parked one is moved.
local function repUsable(frame)
    if not frame then return false end
    if visible(frame) then return true end
    local holder = anchorFrame(frame)
    return holder ~= frame and visible(holder)
end

local function hostRep(xp)
    local first, second
    if xp == _G.DragonUI_XPBar then
        first, second = _G.DragonUI_RepBar, _G.ReputationWatchBar
    else
        first, second = _G.ReputationWatchBar, _G.DragonUI_RepBar
    end
    if repUsable(first) then return first end
    return second or first
end

local stacking
local function capturePoints(frame)
    if frame.__loomPoints then return end
    local points = {}
    local count = frame.GetNumPoints and frame:GetNumPoints() or 0
    for index = 1, count do
        local point, relativeTo, relativePoint, x, y = frame:GetPoint(index)
        if point then points[#points + 1] = {point, relativeTo, relativePoint, x, y} end
    end
    frame.__loomPoints = points
end

local function restorePoints(frame)
    local points = frame.__loomPoints
    if not points then return end
    -- Restoring fires the SetPoint hook; do not let it re-stack halfway
    -- through the original anchor list. An empty list still clears Loom's
    -- anchor so the frame returns to its parent/default position.
    local previous = stacking
    stacking = true
    frame:ClearAllPoints()
    for _, entry in ipairs(points) do
        frame:SetPoint(entry[1], entry[2], entry[3], entry[4], entry[5])
    end
    stacking = previous
    frame.__loomPoints = nil
end

-- DragonUI shows its NineSlice while the editor is open. Re-stacking during
-- a drag would snap the box out from under the cursor, so defer until the
-- outline hides again.
local function editorOpen(frame)
    local slice = frame and frame.NineSlice
    if not slice then return false end
    for _, part in pairs(slice) do
        if part:IsShown() then return true end
    end
    return false
end

-- Removing the secondary track must undo the re-anchor too. If the editor is
-- open, wait for it to close instead of moving the outline under the cursor.
local function restoreOrDefer(frame)
    if editorOpen(frame) then
        frame.__loomRestorePending = true
        frame.__loomStackPending = nil
        return
    end
    frame.__loomRestorePending = nil
    frame.__loomStackPending = nil
    restorePoints(frame)
end

local function stack()
    local xp = hostXP()
    if not xp then
        if repHost then
            restoreOrDefer(repHost)
            repHost = nil
        end
        bar:SetParent(UIParent)
        bar:SetScale(1)
        bar:ClearAllPoints()
        bar:SetWidth(220)
        bar:SetHeight(12)
        if MainMenuBar then
            bar:SetPoint("BOTTOMLEFT", MainMenuBar, "TOPLEFT", 0, 4)
        else
            bar:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 180)
        end
        return
    end

    local scale = xp:GetEffectiveScale()
    local parentScale = UIParent:GetEffectiveScale()
    if parentScale and parentScale > 0 then
        bar:SetParent(UIParent)
        bar:SetScale(scale / parentScale)
    end
    bar:SetWidth(math.max(120, xp:GetWidth()))
    bar:SetHeight(math.max(8, xp:GetHeight()))
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMLEFT", xp, "TOPLEFT", 0, GAP)
    bar:SetFrameStrata(xp:GetFrameStrata())
    bar:SetFrameLevel(xp:GetFrameLevel() + 2)

    local rep = anchorFrame(hostRep(xp))
    if rep and state then
        if repHost and repHost ~= rep then
            restoreOrDefer(repHost)
            repHost = nil
        end
        if editorOpen(rep) then
            rep.__loomStackPending = true
        else
            stacking = true
            capturePoints(rep)
            rep:ClearAllPoints()
            rep:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", 0, GAP)
            stacking = nil
            repHost = rep
        end
    elseif repHost then
        restoreOrDefer(repHost)
        repHost = nil
    end
end

local function refresh()
    stack()
    if not state then
        bar:Hide()
        return
    end
    local name = classNames[state.class] or ("Class " .. state.class)
    bar:SetMinMaxValues(0, math.max(1, state.next))
    bar:SetValue(math.min(state.xp, math.max(1, state.next)))
    if state.level >= state.max then
        bar.label:SetText("Secondary " .. name .. "  |  Level " .. state.level .. " (max)")
    else
        bar.label:SetText("Secondary " .. name .. "  |  Level " .. state.level .. "  |  "
            .. state.xp .. "/" .. state.next)
    end
    bar:Show()
end

bar:SetScript("OnEnter", function(self)
    if not state then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Secondary class experience")
    GameTooltip:AddLine((classNames[state.class] or ("Class " .. state.class)) .. ": level "
        .. state.level .. "/" .. state.max, 1, 1, 1)
    if state.level < state.max then
        GameTooltip:AddLine(state.xp .. " / " .. state.next .. " XP", 0.8, 0.8, 0.8)
    end
    GameTooltip:Show()
end)
bar:SetScript("OnLeave", function() GameTooltip:Hide() end)

LoomBridge.on(2968, function(body)
    if body == "0" then
        state = nil
        bar:Hide()
        local rep = repHost
        repHost = nil
        if rep then
            rep.__loomStackPending = nil
            restoreOrDefer(rep)
        end
        return
    end
    local class, level, xp, nextXp, maximum = body:match("^1\t(%d+)\t(%d+)\t(%d+)\t(%d+)\t(%d+)$")
    class, level, xp, nextXp, maximum = tonumber(class), tonumber(level), tonumber(xp),
        tonumber(nextXp), tonumber(maximum)
    if not class or class < 1 or class > 32 or not level or level < 1 or level > 255
        or not xp or not nextXp or nextXp < 0 or not maximum or maximum < level or maximum > 255 then
        return
    end
    state = {class = class, level = level, xp = xp, next = nextXp, max = maximum}
    refresh()
end)

local function reanchor()
    if state then refresh() else stack() end
end

-- Both hosts can re-anchor their reputation bar after a style change or a
-- faction update. Catch that and restore the three-bar stack.
local function hookRep(frame)
    if not frame or frame.__loomStackHooked then return end
    frame.__loomStackHooked = true
    frame:HookScript("OnShow", function(self)
        if self.__loomRestorePending and not editorOpen(self) then
            self.__loomRestorePending = nil
            self.__loomStackPending = nil
            restorePoints(self)
            if state and not stacking then stack() end
        elseif not stacking and state then
            stack()
        end
    end)
    if frame.NineSlice then
        frame:HookScript("OnUpdate", function(self, elapsed)
            self.__loomEditorPoll = (self.__loomEditorPoll or 0) + elapsed
            if self.__loomEditorPoll < 0.25 then return end
            self.__loomEditorPoll = 0
            local open = editorOpen(self)
            if not open then
                if self.__loomRestorePending then
                    self.__loomRestorePending = nil
                    self.__loomStackPending = nil
                    restorePoints(self)
                    if state and not stacking then stack() end
                elseif state and not stacking
                    and (self.__loomStackPending or self.__loomEditorWasOpen) then
                    self.__loomStackPending = nil
                    stack()
                elseif not state then
                    self.__loomStackPending = nil
                end
            end
            self.__loomEditorWasOpen = open
        end)
    end
    if hooksecurefunc then
        hooksecurefunc(frame, "SetPoint", function()
            if stacking or not state then return end
            if editorOpen(frame) then
                frame.__loomStackPending = true
                return
            end
            local xp = hostXP()
            if xp and anchorFrame(hostRep(xp)) == frame then stack() end
        end)
    end
end

local function reanchorHosts()
    local xp = hostXP()
    hookRep(anchorFrame(xp and hostRep(xp)))
    hookRep(anchorFrame(_G.DragonUI_RepBar))
    hookRep(anchorFrame(_G.ReputationWatchBar))
    reanchor()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_XP_UPDATE")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("UPDATE_FACTION")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LOGIN" then
        LoomBridge.send(2969, "")
    end
    reanchorHosts()
end)

reanchorHosts()
