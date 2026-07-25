--[[ CoffingQuest - Ser Coffington's Realm (Manastorm) standalone client
     A clean self-contained window for the original Manastorm mode, speaking the
     same AAM0x9 protocol the server's LoomManastorm already serves (no shim, no
     LFG panel). Replaces the unlocalized Ascension LFG panel.

     Opcodes:  CS 2400 request state | CS 2401 enter "<level>" | CS 2402 leave
               SS 2400 state | SS 2401 enter-result | SS 2402 leave-result | SS 2404 event
     SS 2400 body (comma): "<in>,<level>,<sid>,<type>,<bossEntry>,<chaotic>,<bossHp%>,<bossDmg%>,<done>"
]]

local PREFIX = "AAM0x9"
local CS_STATE, CS_ENTER, CS_LEAVE = 2400, 2401, 2402
local SS_STATE, SS_ENTER_RESULT, SS_LEAVE_RESULT, SS_EVENT = 2400, 2401, 2402, 2404
local COIN_ITEM, SHARD_ITEM = 1297307, 1297308   -- Ser Coffington's Coins / Soul-Shards
local MAX_LEVEL = 20

local state = { inManastorm = 0, level = 0, type = "SOLO", bossHp = 100, done = 0, valid = false }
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
local function ParseState(body)
    local t = {}
    for part in string.gmatch(body, "([^,]+)") do t[#t + 1] = part end
    if #t < 9 then return end
    state.inManastorm = tonumber(t[1]) or 0
    state.level       = tonumber(t[2]) or 0
    state.type        = t[4] or "SOLO"
    state.bossHp      = tonumber(t[7]) or 100
    state.done        = tonumber(t[9]) or 0
    state.valid       = true
    UpdateUI()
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
    sub:SetText("The Manastorm - a scaled boss-gauntlet")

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
    frame.levelLabel:SetText("Manastorm Level")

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
    frame.enter:SetText("Enter the Manastorm")
    frame.enter:SetScript("OnClick", function() Send(CS_ENTER, tostring(selectedLevel)) end)

    frame.leave = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.leave:SetSize(180, 26); frame.leave:SetPoint("BOTTOM", 0, 28)
    frame.leave:SetText("Leave / Forfeit")
    frame.leave:SetScript("OnClick", function()
        StaticPopupDialogs["COFFREALM_LEAVE"] = {
            text = "Leave the Manastorm? Your current run ends.",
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
        frame.status:SetText(string.format("|cff88ff88In the Manastorm|r  -  Level |cffffd700%d|r  (%s)", s.level, s.type))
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
