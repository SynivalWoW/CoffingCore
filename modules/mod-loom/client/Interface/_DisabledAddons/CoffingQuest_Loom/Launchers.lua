--[[ CoffingQuest - Loom Launchers
     Bolts quick-launch buttons (Ser Coffington's Realm + Tower of Souls +
     Worldsoul) onto the Manastorm queue panel and the Echoes browser, without
     editing their source. The Worldsoul tree window has its OWN tab strip
     (Rune Embers / Ascendance / Talents), so it is NOT attached here.

       * Ascension_Manastorm is LoadOnDemand     -> hook ADDON_LOADED.
       * Echoes browser (PerkBrowserFrame) is lazy-> hook PerkBrowser.Show().
]]

local REALM_LABEL = "|cff9966ffSer Coffington's Realm|r"
local TOWER_LABEL = "|cff9966ffTower of Souls|r"
local WS_LABEL    = "|cff66ccffWorldsoul|r"
local REALM_TIP   = "Open Ser Coffington's Realm.\n|cffaaaaaaScaled Manastorm boss-gauntlet, Lv1+ - also /realm|r"
local TOWER_TIP   = "Open Ser Coffington's Tower of Souls.\n|cffaaaaaaEndless Lv80 waves - also /tower|r"
local WS_TIP      = "Open the Worldsoul hub (Rune Embers / Ascendance / Talents).\n|cffaaaaaaAlso /worldsoul|r"

local function OpenRealm()
    if CoffingQuest_ToggleRealm then CoffingQuest_ToggleRealm()
    else UIErrorsFrame:AddMessage("|cffff5555Realm UI not loaded.|r", 1, 0.3, 0.3, 1, 3) end
end

local function OpenTower()
    if CoffingQuest_ToggleTower then CoffingQuest_ToggleTower()
    else UIErrorsFrame:AddMessage("|cffff5555Tower UI not loaded.|r", 1, 0.3, 0.3, 1, 3) end
end

-- Worldsoul hub: prefer the Rune Embers tree (ProjectEbonhold); fall back to the
-- Ascendance grid if the tree addon is absent.
local function OpenWorldsoul()
    if CoffingQuest_ShowRuneEmbers then CoffingQuest_ShowRuneEmbers()
    elseif CoffingQuest_ToggleCoA then CoffingQuest_ToggleCoA()
    else UIErrorsFrame:AddMessage("|cffff5555Worldsoul UI not loaded.|r", 1, 0.3, 0.3, 1, 3) end
end

local function NewButton(parent, w, label, onClick, tip)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 22)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(tip, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function AttachManastorm()
    local f = ManastormQueueFrame
    if not f or f.cqLaunchers then return end
    f.cqLaunchers = true

    local header = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 378, -14)
    header:SetText("|cff88ccffCoffingQuest|r")

    local realm = NewButton(f, 150, REALM_LABEL, OpenRealm, REALM_TIP)
    realm:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
    local tower = NewButton(f, 150, TOWER_LABEL, OpenTower, TOWER_TIP)
    tower:SetPoint("TOPLEFT", realm, "BOTTOMLEFT", 0, -4)
    local ws = NewButton(f, 150, WS_LABEL, OpenWorldsoul, WS_TIP)
    ws:SetPoint("TOPLEFT", tower, "BOTTOMLEFT", 0, -4)
end

local function AttachEchoes()
    local f = PerkBrowserFrame
    if not f or f.cqLaunchers then return end
    f.cqLaunchers = true

    -- Toolbar just above the Echoes browser's top-left edge (browser is 470 wide).
    local realm = NewButton(f, 136, REALM_LABEL, OpenRealm, REALM_TIP)
    realm:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 4, 2)
    local tower = NewButton(f, 136, TOWER_LABEL, OpenTower, TOWER_TIP)
    tower:SetPoint("LEFT", realm, "RIGHT", 4, 0)
    local ws = NewButton(f, 136, WS_LABEL, OpenWorldsoul, WS_TIP)
    ws:SetPoint("LEFT", tower, "RIGHT", 4, 0)
end

-- The Echoes browser (PerkBrowserFrame) is created lazily on first open, so hook
-- its Show() once; our buttons then attach the first time the browser appears.
local echoesHooked = false
local function HookEchoes()
    if echoesHooked then return end
    if ProjectEbonhold and ProjectEbonhold.PerkBrowser and ProjectEbonhold.PerkBrowser.Show then
        echoesHooked = true
        hooksecurefunc(ProjectEbonhold.PerkBrowser, "Show", function() AttachEchoes() end)
    end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("ADDON_LOADED")
boot:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" then
        if name == "Ascension_Manastorm" then AttachManastorm()
        elseif name == "ProjectEbonhold" then HookEchoes() end
    elseif event == "PLAYER_LOGIN" then
        if IsAddOnLoaded and IsAddOnLoaded("Ascension_Manastorm") then AttachManastorm() end
        HookEchoes()
    end
end)

SLASH_COFFWORLDSOUL1 = "/worldsoul"
SlashCmdList["COFFWORLDSOUL"] = OpenWorldsoul
