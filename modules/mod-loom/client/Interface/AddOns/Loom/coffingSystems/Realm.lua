--[[ CoffingQuest - Ser Coffington's Realm (Manastorm) standalone client
     A clean self-contained window for the original Manastorm mode, speaking the
     same AAM0x9 protocol the server's LoomManastorm already serves (no shim, no
     LFG panel). Replaces the unlocalized Ascension LFG panel.

     Opcodes:  CS 2400 request state | CS 2401 enter "<level>" | CS 2402 leave
               SS 2400 state | SS 2401 enter-result | SS 2402 leave-result | SS 2404 event
     SS 2400 body (comma): "<in>,<level>,<sid>,<type>,<bossEntry>,<chaotic>,<bossHp%>,<bossDmg%>,<done>,
                            <runStart>,<enemyKills>,<bossKills>,<bossName>"
       fields 10-13 are the extended run-stats tail; tolerate older/shorter payloads.
]]

local PREFIX = "AAM0x9"
local CS_STATE, CS_ENTER, CS_LEAVE = 2400, 2401, 2402
local SS_STATE, SS_ENTER_RESULT, SS_LEAVE_RESULT, SS_EVENT = 2400, 2401, 2402, 2404
local COIN_ITEM, SHARD_ITEM = 1297307, 1297308   -- Ser Coffington's Coins / Soul-Shards
local MAX_LEVEL = 20

local state = {
    inManastorm = 0, level = 0, type = "SOLO", bossHp = 100, done = 0, valid = false,
    runStart = 0, enemyKills = 0, bossKills = 0, bossName = "",
}
local selectedLevel = 1
local chunkBufs = {}

-- ── transport ────────────────────────────────────────────────────────────────
local function Send(op, body)
    SendAddonMessage(PREFIX, op .. "\t" .. (body or ""), "WHISPER", UnitName("player"))
end

local Dispatch
local function OnAddonMessage(prefix, msg)
    if prefix ~= PREFIX or not msg then return end
    local op, rest = msg:match("^(%d+)\t(.*)$")
    if not op then return end
    op = tonumber(op)
    local mid, idx, tot, slice = rest:match("^@([^\t]+)\t(%d+)/(%d+)\t(.*)$")
    if mid then
        idx, tot = tonumber(idx), tonumber(tot)
        local key = op .. "#" .. mid
        local buf = chunkBufs[key]
        if not buf then buf = { tot = tot, parts = {}, n = 0 }; chunkBufs[key] = buf end
        if not buf.parts[idx] then buf.parts[idx] = slice; buf.n = buf.n + 1 end
        if buf.n >= buf.tot then local full = table.concat(buf.parts); chunkBufs[key] = nil; Dispatch(op, full) end
    else
        Dispatch(op, rest)
    end
end

-- ── parse ─────────────────────────────────────────────────────────────────────
local UpdateUI
local OnRunStateChanged

-- Field-wise comma split that PRESERVES empty fields (so a trailing empty
-- bossName / older short payloads still index correctly). bossName (field 13)
-- may itself contain commas, so everything past field 12 is treated as its tail.
local function SplitState(body)
    local t = {}
    local maxFixed = 12
    local pos = 1
    while #t < maxFixed do
        local c = string.find(body, ",", pos, true)
        if not c then
            t[#t + 1] = string.sub(body, pos)
            return t
        end
        t[#t + 1] = string.sub(body, pos, c - 1)
        pos = c + 1
    end
    -- Remainder (incl. any commas) is bossName.
    t[#t + 1] = string.sub(body, pos)
    return t
end

local function ParseState(body)
    if not body then return end
    local t = SplitState(body)
    if #t < 9 then return end
    local wasIn = state.inManastorm
    state.inManastorm = tonumber(t[1]) or 0
    state.level       = tonumber(t[2]) or 0
    state.type        = (t[4] ~= nil and t[4] ~= "") and t[4] or "SOLO"
    state.bossHp      = tonumber(t[7]) or 100
    state.done        = tonumber(t[9]) or 0
    -- Extended run-stats tail (fields 10-13); tolerate missing pieces.
    state.runStart    = tonumber(t[10]) or 0
    state.enemyKills  = tonumber(t[11]) or 0
    state.bossKills   = tonumber(t[12]) or 0
    state.bossName    = (t[13] ~= nil) and t[13] or ""
    state.valid       = true
    UpdateUI()
    if OnRunStateChanged then OnRunStateChanged(wasIn, state.inManastorm) end
end

Dispatch = function(op, body)
    if op == SS_STATE then
        ParseState(body)
    elseif op == SS_EVENT or op == SS_ENTER_RESULT or op == SS_LEAVE_RESULT then
        Send(CS_STATE, "")  -- something changed; re-pull authoritative state
    end
end

-- ── UI ─────────────────────────────────────────────────────────────────────────
local frame

local function BuildFrame()
    frame = CreateFrame("Frame", "CoffingQuestRealmFrame", UIParent)
    frame:SetSize(340, 380)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetMovable(true); frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        CoffingQuestRealmDB = CoffingQuestRealmDB or {}
        CoffingQuestRealmDB.pos = { p, rp, x, y }
    end)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -16)
    title:SetText("|cff9966ffSer Coffington's Realm|r")
    local sub = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sub:SetPoint("TOP", title, "BOTTOM", 0, -1)
    sub:SetText("Ser Coffington's Realm - a scaled boss-gauntlet")

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -8, -8)

    frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.status:SetPoint("TOP", sub, "BOTTOM", 0, -16)
    frame.status:SetWidth(300); frame.status:SetJustifyH("CENTER")

    -- boss HP bar (shown while inside)
    frame.hp = CreateFrame("StatusBar", nil, frame)
    frame.hp:SetSize(260, 18); frame.hp:SetPoint("TOP", frame.status, "BOTTOM", 0, -8)
    frame.hp:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    frame.hp:SetStatusBarColor(0.75, 0.15, 0.15)
    frame.hp:SetMinMaxValues(0, 100)
    frame.hp.bg = frame.hp:CreateTexture(nil, "BACKGROUND")
    frame.hp.bg:SetAllPoints(); frame.hp.bg:SetTexture(0, 0, 0, 0.5)
    frame.hp.text = frame.hp:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.hp.text:SetPoint("CENTER")

    -- level selector (shown while outside): [-]  N  [+]
    frame.levelLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.levelLabel:SetPoint("TOP", frame.status, "BOTTOM", 0, -14)
    frame.levelLabel:SetText("Realm Level")

    local dec = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    dec:SetSize(28, 26); dec:SetText("-")
    dec:SetPoint("TOP", frame.levelLabel, "BOTTOM", -60, -4)
    frame.levelVal = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    frame.levelVal:SetPoint("CENTER", dec, "RIGHT", 30, 0)
    local inc = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    inc:SetSize(28, 26); inc:SetText("+")
    inc:SetPoint("LEFT", frame.levelVal, "RIGHT", 18, 0)
    dec:SetScript("OnClick", function() selectedLevel = math.max(1, selectedLevel - 1); UpdateUI() end)
    inc:SetScript("OnClick", function() selectedLevel = math.min(MAX_LEVEL, selectedLevel + 1); UpdateUI() end)
    frame.dec, frame.inc = dec, inc

    -- currency line
    frame.curr = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.curr:SetPoint("BOTTOM", 0, 64)
    frame.curr:SetWidth(300); frame.curr:SetJustifyH("CENTER")

    -- action buttons (only one shown at a time)
    frame.enter = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.enter:SetSize(180, 26); frame.enter:SetPoint("BOTTOM", 0, 28)
    frame.enter:SetText("Enter the Realm")
    frame.enter:SetScript("OnClick", function() Send(CS_ENTER, tostring(selectedLevel)) end)

    frame.leave = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.leave:SetSize(180, 26); frame.leave:SetPoint("BOTTOM", 0, 28)
    frame.leave:SetText("Leave / Forfeit")
    frame.leave:SetScript("OnClick", function()
        StaticPopupDialogs["COFFREALM_LEAVE"] = {
            text = "Leave the Realm? Your current run ends.",
            button1 = YES, button2 = NO, timeout = 0, whileDead = 1, hideOnEscape = 1,
            OnAccept = function() Send(CS_LEAVE, "") end,
        }
        StaticPopup_Show("COFFREALM_LEAVE")
    end)

    if CoffingQuestRealmDB and CoffingQuestRealmDB.pos then
        local p = CoffingQuestRealmDB.pos
        frame:ClearAllPoints(); frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    end
    -- Loom Hub embedding (shared helper lives in LoomHub).
    function frame:LoomEmbed(host)
        if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close, extra = { sub } }) end
        Send(CS_STATE, "")
    end
    function frame:LoomRestore()
        if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    end

    table.insert(UISpecialFrames, "CoffingQuestRealmFrame")
    frame:Hide()
end

-- ── Run-stats HUD (CoffingQuestRealmRunFrame) ──────────────────────────────────
-- A compact, draggable, DragonUI-friendly panel shown only while inManastorm==1.
-- Mirrors the snap/position-persistence approach of player_run_ui.lua.
local GOLD  = "ffc94a"   -- CoffingQuest gold
local FROST = "4cc2ff"   -- CoffingQuest frost
local SNAP_THRESHOLD = 25

local runFrame
local runTimer   = { localStart = nil, serverOffset = nil }
local runMoney   = { startCopper = nil }

local function FormatClock(sec)
    sec = math.max(0, math.floor(sec or 0))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%d:%02d", m, s)
end

-- Returns gold/silver/copper colored money string from a copper amount.
local function FormatMoney(copper)
    copper = math.max(0, math.floor(copper or 0))
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    return string.format("|cffffd700%d|rg |cffc7c7c7%d|rs |cffeda55f%d|rc", g, s, c)
end

local function RunElapsed()
    -- Prefer the server runStart anchored to a local time() offset captured on
    -- first receipt; fall back to a purely local count-up.
    if state.runStart and state.runStart > 0 and runTimer.serverOffset then
        return (time() + runTimer.serverOffset) - state.runStart
    end
    if runTimer.localStart then
        return GetTime() - runTimer.localStart
    end
    return 0
end

local function SaveRunPos()
    if not runFrame then return end
    local left, top = runFrame:GetLeft(), runFrame:GetTop()
    if left and top then
        CoffingQuestRealmDB = CoffingQuestRealmDB or {}
        CoffingQuestRealmDB.runPos = { left = left, top = top }
    end
end

local function RestoreRunPos()
    if not runFrame then return end
    CoffingQuestRealmDB = CoffingQuestRealmDB or {}
    local p = CoffingQuestRealmDB.runPos
    if p and type(p.left) == "number" and type(p.top) == "number" then
        runFrame:ClearAllPoints()
        runFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", p.left, p.top)
    end
end

-- Snap the run HUD's edge to the main Realm window when dragged near it.
local function TrySnapRun()
    if not runFrame or not frame or not frame:IsShown() then return end
    local rl, rr, rt = runFrame:GetLeft(), runFrame:GetRight(), runFrame:GetTop()
    local fl, fr = frame:GetLeft(), frame:GetRight()
    if not (rl and fl) then return end
    if math.abs(rl - fr) <= SNAP_THRESHOLD then
        runFrame:ClearAllPoints()
        runFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", fr + 6, rt)
    elseif math.abs(rr - fl) <= SNAP_THRESHOLD then
        runFrame:ClearAllPoints()
        runFrame:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", fl - 6, rt)
    end
end

local function RunRow(parent, anchor, labelText)
    local lbl = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
    lbl:SetText(labelText)
    lbl:SetTextColor(0.7, 0.7, 0.7)
    local val = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    val:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -6)
    val:SetJustifyH("RIGHT")
    return lbl, val
end

local function BuildRunFrame()
    if runFrame then return runFrame end

    runFrame = CreateFrame("Frame", "CoffingQuestRealmRunFrame", UIParent)
    runFrame:SetSize(220, 188)
    runFrame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -120, -240)
    runFrame:SetFrameStrata("MEDIUM")
    runFrame:SetMovable(true)
    runFrame:EnableMouse(true)
    runFrame:SetClampedToScreen(true)
    runFrame:RegisterForDrag("LeftButton")
    runFrame:SetScript("OnDragStart", runFrame.StartMoving)
    runFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        TrySnapRun()
        SaveRunPos()
    end)
    runFrame:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    runFrame:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
    runFrame:SetBackdropBorderColor(0.30, 0.76, 1.0, 0.8)  -- frost edge

    -- Title
    local title = runFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", runFrame, "TOPLEFT", 12, -10)
    title:SetText("|cff" .. GOLD .. "Realm Run|r")
    runFrame.title = title

    -- Level + group type (top-right of header)
    local lvl = runFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lvl:SetPoint("TOPRIGHT", runFrame, "TOPRIGHT", -12, -11)
    lvl:SetJustifyH("RIGHT")
    runFrame.levelText = lvl

    -- Boss name
    local bossName = runFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bossName:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    bossName:SetPoint("RIGHT", runFrame, "RIGHT", -12, 0)
    bossName:SetJustifyH("LEFT")
    bossName:SetTextColor(1, 1, 1)
    runFrame.bossName = bossName

    -- Boss HP bar
    local hp = CreateFrame("StatusBar", nil, runFrame)
    hp:SetSize(196, 14)
    hp:SetPoint("TOPLEFT", bossName, "BOTTOMLEFT", 0, -4)
    hp:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    hp:SetStatusBarColor(0.75, 0.15, 0.15)
    hp:SetMinMaxValues(0, 100)
    hp.bg = hp:CreateTexture(nil, "BACKGROUND")
    hp.bg:SetAllPoints(); hp.bg:SetTexture(0, 0, 0, 0.6)
    hp.text = hp:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hp.text:SetPoint("CENTER")
    runFrame.hp = hp

    -- Stat rows
    local _, timeVal   = RunRow(runFrame, hp, "Time")
    runFrame.timeVal = timeVal
    local _, killsVal  = RunRow(runFrame, timeVal, "Enemies / Bosses")
    runFrame.killsVal = killsVal
    local _, goldVal   = RunRow(runFrame, killsVal, "Gold this run")
    runFrame.goldVal = goldVal
    local _, gphVal    = RunRow(runFrame, goldVal, "Gold / hour")
    runFrame.gphVal = gphVal

    -- Live ticker for the elapsed clock + gold/hour (cheap, ~4 Hz).
    runFrame.accum = 0
    runFrame:SetScript("OnUpdate", function(self, elapsed)
        self.accum = (self.accum or 0) + elapsed
        if self.accum < 0.25 then return end
        self.accum = 0
        local sec = RunElapsed()
        self.timeVal:SetText("|cff" .. FROST .. FormatClock(sec) .. "|r")
        if runMoney.startCopper then
            local delta = GetMoney() - runMoney.startCopper
            self.goldVal:SetText(FormatMoney(delta))
            local hrs = sec / 3600
            local perHour = (hrs > 0.0008) and (delta / hrs) or 0  -- ~3s min
            self.gphVal:SetText(FormatMoney(perHour) .. "|cff888888/hr|r")
        end
    end)

    RestoreRunPos()
    C_Timer.After(0.5, RestoreRunPos)

    table.insert(UISpecialFrames, "CoffingQuestRealmRunFrame")
    runFrame:Hide()
    return runFrame
end

local function UpdateRunStats()
    if not runFrame then return end
    local s = state
    runFrame.levelText:SetText(string.format("|cff%sLvl %d|r |cff888888%s|r", GOLD, s.level, s.type))
    local bn = (s.bossName and s.bossName ~= "") and s.bossName or "Boss"
    runFrame.bossName:SetText("|cff" .. FROST .. bn .. "|r")
    runFrame.hp:SetValue(s.bossHp)
    runFrame.hp.text:SetText(s.done == 1 and "Defeated!" or string.format("%d%%", math.floor(s.bossHp + 0.5)))
    runFrame.killsVal:SetText(string.format("|cffffffff%d|r |cff888888/|r |cff%s%d|r", s.enemyKills, GOLD, s.bossKills))
    -- Time + gold are refreshed by the OnUpdate ticker; seed them immediately too.
    local sec = RunElapsed()
    runFrame.timeVal:SetText("|cff" .. FROST .. FormatClock(sec) .. "|r")
    if runMoney.startCopper then
        local delta = GetMoney() - runMoney.startCopper
        runFrame.goldVal:SetText(FormatMoney(delta))
    end
end

local function StartRun()
    BuildRunFrame()
    -- Anchor the server runStart to local clock once, so elapsed survives state gaps.
    if state.runStart and state.runStart > 0 then
        if not runTimer.serverOffset then runTimer.serverOffset = state.runStart - time() end
    end
    if not runTimer.localStart then runTimer.localStart = GetTime() end
    if not runMoney.startCopper then runMoney.startCopper = GetMoney() end
    runFrame.accum = 0.5  -- force an immediate ticker pass
    UpdateRunStats()
    runFrame:Show()
end

local function EndRun()
    runTimer.localStart  = nil
    runTimer.serverOffset = nil
    runMoney.startCopper = nil
    if runFrame then runFrame:Hide() end
end

-- Called by ParseState after every authoritative state update.
OnRunStateChanged = function(wasIn, nowIn)
    if nowIn == 1 then
        StartRun()
        UpdateRunStats()
    else
        EndRun()
    end
end

-- Server SendEvent hooks (defensive: wrap in pcall in case the client build
-- doesn't know these custom event names). Authoritative hide still comes from
-- inManastorm==0, so these are just for snappier feedback.
do
    local evt = CreateFrame("Frame")
    local ok = pcall(function()
        evt:RegisterEvent("MANASTORM_RUN_FAILED")
        evt:RegisterEvent("MANASTORM_LEVEL_COMPLETED")
    end)
    if ok then
        evt:SetScript("OnEvent", function(_, event)
            if event == "MANASTORM_RUN_FAILED" then
                EndRun()
            end
            -- Either way, re-pull authoritative state to refresh stats / dissolve.
            Send(CS_STATE, "")
        end)
    end
end

local function SetLevelSelectShown(show)
    local f = frame
    if show then f.levelLabel:Show(); f.levelVal:Show(); f.dec:Show(); f.inc:Show()
    else f.levelLabel:Hide(); f.levelVal:Hide(); f.dec:Hide(); f.inc:Hide() end
end

UpdateUI = function()
    if not frame then return end
    local s = state

    local coinIcon  = (GetItemIcon and GetItemIcon(COIN_ITEM))  or "Interface\\Icons\\INV_Misc_Coin_01"
    local shardIcon = (GetItemIcon and GetItemIcon(SHARD_ITEM)) or "Interface\\Icons\\INV_Misc_Gem_Amethyst_02"
    frame.curr:SetText(string.format("|T%s:16:16:0:0|t |cffffd700%d|r   |T%s:16:16:0:0|t |cff00ccff%d|r",
        coinIcon, (GetItemCount and GetItemCount(COIN_ITEM)) or 0,
        shardIcon, (GetItemCount and GetItemCount(SHARD_ITEM)) or 0))

    if s.inManastorm == 1 then
        frame.status:SetText(string.format("|cff88ff88In the Realm|r  -  Level |cffffd700%d|r  (%s)", s.level, s.type))
        SetLevelSelectShown(false)
        frame.hp:Show()
        frame.hp:SetValue(s.bossHp)
        frame.hp.text:SetText(s.done == 1 and "Defeated!" or string.format("Boss  %d%%", math.floor(s.bossHp + 0.5)))
        frame.enter:Hide(); frame.leave:Show()
    else
        frame.status:SetText("Summon a scaled boss-gauntlet anywhere in the world.\nHigher levels hit harder - and pay more.")
        frame.hp:Hide()
        SetLevelSelectShown(true)
        frame.levelVal:SetText(tostring(selectedLevel))
        frame.enter:Show(); frame.leave:Hide()
    end
end

-- ── toggle + bootstrap ─────────────────────────────────────────────────────────
local function Toggle()
    if not frame then BuildFrame() end
    if frame:IsShown() then frame:Hide()
    else frame:Show(); Send(CS_STATE, "") end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("CHAT_MSG_ADDON")
boot:SetScript("OnEvent", function(_, event, a1, a2)
    if event == "PLAYER_LOGIN" then
        if RegisterAddonMessagePrefix then RegisterAddonMessagePrefix(PREFIX) end
        CoffingQuestRealmDB = CoffingQuestRealmDB or {}
    elseif event == "CHAT_MSG_ADDON" then
        OnAddonMessage(a1, a2)
    end
end)

SLASH_COFFREALM1 = "/realm"
SLASH_COFFREALM2 = "/manastorm"
SlashCmdList["COFFREALM"] = Toggle

CoffingQuest_ToggleRealm = Toggle
