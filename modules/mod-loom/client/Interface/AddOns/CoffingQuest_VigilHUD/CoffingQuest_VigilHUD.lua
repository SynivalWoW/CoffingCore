--[[ CoffingQuest — The Last Vigil in-run mini-HUD
     A small, movable corner HUD that AUTO-SHOWS the moment the player is in a
     Vigil run and AUTO-HIDES otherwise. Modeled on Project Ascension's Manastorm
     in-run mini-panel. Distinct from the big Loom Hub CoffingQuest_Vigil panel.

     Transport (loom AAM0x9): listens for SS 2410 TOWER_STATE, body
       "<inTower>;<curWave>;<bestWave>;<shards>;<coins>;<bossWave>;<minLevel>;<playerLevel>"
     and on PLAYER_LOGIN sends CS 2410 TOWER_REQUEST_STATE to resync mid-run.

     3.3.5-safe API only. SavedVariables: CoffingQuest_VigilHUD_DB
]]

local PREFIX  = "AAM0x9"
local CS_STATE = 2410   -- TOWER_REQUEST_STATE
local SS_STATE = 2410   -- TOWER_STATE

local function Send(op, body)
    SendAddonMessage(PREFIX, tostring(op) .. "\t" .. (body or ""), "WHISPER", UnitName("player"))
end

-- mirrors CoffingQuest_Vigil's state table
local state = { inTower = 0, wave = 0, best = 0, shards = 0, coins = 0, boss = 0, minLevel = 0, level = 0 }

-- client-side run timer
local runStart = nil   -- GetTime() when inTower first flipped to 1
local locked   = false

-- ── HUD frame ──────────────────────────────────────────────────────────────
local hud = CreateFrame("Frame", "CoffingQuestVigilHUDFrame", UIParent)
hud:SetSize(200, 120)
hud:SetFrameStrata("MEDIUM")
hud:SetClampedToScreen(true)
hud:SetMovable(true)
hud:EnableMouse(true)
hud:RegisterForDrag("LeftButton")
hud:Hide()
if hud.SetBackdrop then
    hud:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    hud:SetBackdropColor(0, 0, 0, 0.78)
    hud:SetBackdropBorderColor(0.55, 0.45, 0.85, 1)
end

hud:SetScript("OnDragStart", function(self)
    if not locked then self:StartMoving() end
end)
hud:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    if CoffingQuest_VigilHUD_DB then
        CoffingQuest_VigilHUD_DB.point    = point
        CoffingQuest_VigilHUD_DB.relPoint = relPoint
        CoffingQuest_VigilHUD_DB.x        = x
        CoffingQuest_VigilHUD_DB.y        = y
    end
end)

-- header
local header = hud:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
header:SetPoint("TOP", 0, -8)
header:SetTextColor(0.78, 0.66, 1)
header:SetText("The Last Vigil")

-- timer (mm:ss)
local timerFS = hud:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
timerFS:SetPoint("TOP", header, "BOTTOM", 0, -4)
timerFS:SetText("00:00")

-- wave line (with BOSS tag)
local waveFS = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
waveFS:SetPoint("TOP", timerFS, "BOTTOM", 0, -6)
waveFS:SetWidth(188); waveFS:SetJustifyH("CENTER")

-- best wave line
local bestFS = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
bestFS:SetPoint("TOP", waveFS, "BOTTOM", 0, -4)
bestFS:SetWidth(188); bestFS:SetJustifyH("CENTER")

-- rewards line
local rewardFS = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
rewardFS:SetPoint("BOTTOM", 0, 8)
rewardFS:SetWidth(188); rewardFS:SetJustifyH("CENTER")

-- ── timer ticker ─────────────────────────────────────────────────────────────
local function FormatTime(t)
    if t < 0 then t = 0 end
    local m = math.floor(t / 60)
    local s = math.floor(t % 60)
    return string.format("%02d:%02d", m, s)
end

hud:SetScript("OnUpdate", function(self, elapsed)
    if runStart then
        timerFS:SetText(FormatTime(GetTime() - runStart))
    end
end)

-- ── refresh display ──────────────────────────────────────────────────────────
local function Refresh()
    if state.inTower == 1 then
        local bossTag = (state.boss == 1) and "  |cffff4444BOSS|r" or ""
        waveFS:SetText("Wave |cffffd700" .. state.wave .. "|r" .. bossTag)
        bestFS:SetText("Best: |cffffd700" .. (state.best > 0 and state.best or "\226\128\148") .. "|r")
        rewardFS:SetText("|cffffd700" .. state.shards .. "|r Shards  |cffffd700" .. state.coins .. "|r Coins")
        if not hud:IsShown() then hud:Show() end
    else
        hud:Hide()
    end
end

-- ── transport / events ───────────────────────────────────────────────────────
hud:RegisterEvent("ADDON_LOADED")
hud:RegisterEvent("PLAYER_LOGIN")
hud:RegisterEvent("CHAT_MSG_ADDON")
hud:SetScript("OnEvent", function(self, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == "CoffingQuest_VigilHUD" then
            CoffingQuest_VigilHUD_DB = CoffingQuest_VigilHUD_DB or {}
            local db = CoffingQuest_VigilHUD_DB
            locked = db.locked and true or false
            hud:ClearAllPoints()
            if db.point then
                hud:SetPoint(db.point, UIParent, db.relPoint or db.point, db.x or 0, db.y or 0)
            else
                hud:SetPoint("CENTER", UIParent, "CENTER", 250, 120)
            end
        end
        return
    end

    if event == "PLAYER_LOGIN" then
        -- resync if reloaded mid-run (mirror CoffingQuest_Vigil's Send)
        Send(CS_STATE, "")
        return
    end

    -- CHAT_MSG_ADDON: arg1 = prefix, arg2 = message
    if arg1 ~= PREFIX or not arg2 then return end
    local op, body = strsplit("\t", arg2, 2)
    op = tonumber(op)
    if op == SS_STATE and body and body ~= "" then
        local inTower, wave, best, shards, coins, boss, minLevel, level = strsplit(";", body)
        local wasIn = state.inTower
        state.inTower  = tonumber(inTower) or 0
        state.wave     = tonumber(wave) or 0
        state.best     = tonumber(best) or 0
        state.shards   = tonumber(shards) or 0
        state.coins    = tonumber(coins) or 0
        state.boss     = tonumber(boss) or 0
        state.minLevel = tonumber(minLevel) or 0
        state.level    = tonumber(level) or 0

        -- client-side timer: start when inTower flips to 1, reset when it flips to 0
        if state.inTower == 1 and wasIn ~= 1 then
            runStart = GetTime()
            timerFS:SetText("00:00")
        elseif state.inTower == 0 then
            runStart = nil
            timerFS:SetText("00:00")
        end

        Refresh()
    end
end)

-- ── slash /vigilhud (toggle visibility helper + lock) ─────────────────────────
local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffVigil HUD:|r " .. msg)
end

SLASH_VIGILHUD1 = "/vigilhud"
SlashCmdList["VIGILHUD"] = function(arg)
    arg = (arg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if arg == "lock" then
        locked = true
        if CoffingQuest_VigilHUD_DB then CoffingQuest_VigilHUD_DB.locked = true end
        Print("position |cffff4444locked|r.")
    elseif arg == "unlock" then
        locked = false
        if CoffingQuest_VigilHUD_DB then CoffingQuest_VigilHUD_DB.locked = false end
        Print("position |cff00ff00unlocked|r (drag to move).")
    elseif arg == "reset" then
        hud:ClearAllPoints()
        hud:SetPoint("CENTER", UIParent, "CENTER", 250, 120)
        if CoffingQuest_VigilHUD_DB then
            CoffingQuest_VigilHUD_DB.point, CoffingQuest_VigilHUD_DB.relPoint = nil, nil
            CoffingQuest_VigilHUD_DB.x, CoffingQuest_VigilHUD_DB.y = nil, nil
        end
        Print("position reset.")
    else
        -- toggle: force-show for repositioning when not in a run, else hide
        if hud:IsShown() then
            hud:Hide()
        else
            hud:Show()
            if state.inTower ~= 1 then
                waveFS:SetText("|cffcccccc(preview)|r")
                bestFS:SetText("Best: |cffffd700" .. (state.best > 0 and state.best or "\226\128\148") .. "|r")
                rewardFS:SetText("|cffccccccdrag to move\194\183/vigilhud lock|r")
            end
        end
        Print("use |cffffd700/vigilhud lock|r, |cffffd700unlock|r, or |cffffd700reset|r.")
    end
end
