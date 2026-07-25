--[[ CoffingQuest - Ser Coffington's Tower of Souls client
     Self-contained AAM0x9 transport (chunk-reassembly capable). Live state from
     mod-loom LoomManastorm (MODE_TOWER).

     Opcodes:  CS 2410 request state | CS 2411 enter | CS 2412 leave
               SS 2410 state
     SS 2410 body: "<inTower>;<curWave>;<bestWave>;<shards>;<coins>;<bossWave>;<minLevel>;<playerLevel>"
]]

local PREFIX = "AAM0x9"
local CS_STATE, CS_ENTER, CS_LEAVE = 2410, 2411, 2412
local SS_STATE = 2410
local SHARD_ITEM, COIN_ITEM = 1297308, 1297307   -- Soul-Shards / Ser Coffington's Coins

-- ── state ────────────────────────────────────────────────────────────────────
local state = { inTower = 0, wave = 0, best = 0, shards = 0, coins = 0,
                boss = 0, minLevel = 80, level = 0, valid = false }
local chunkBufs = {}

-- ── transport ────────────────────────────────────────────────────────────────
local function Send(op, body)
    SendAddonMessage(PREFIX, op .. "\t" .. (body or ""), "WHISPER", UnitName("player"))
end

local Dispatch  -- fwd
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
        if buf.n >= buf.tot then
            local full = table.concat(buf.parts); chunkBufs[key] = nil; Dispatch(op, full)
        end
    else
        Dispatch(op, rest)
    end
end

-- ── parse ─────────────────────────────────────────────────────────────────────
local UpdateUI  -- fwd
local function ParseState(body)
    local a, b, c, d, e, f, g, h =
        body:match("^(%d+);(%d+);(%d+);(%d+);(%d+);(%d+);(%d+);(%d+)$")
    if not a then return end
    state.inTower  = tonumber(a); state.wave  = tonumber(b); state.best = tonumber(c)
    state.shards   = tonumber(d); state.coins = tonumber(e); state.boss = tonumber(f)
    state.minLevel = tonumber(g); state.level = tonumber(h); state.valid = true
    UpdateUI()
end

Dispatch = function(op, body)
    if op == SS_STATE then ParseState(body) end
end

-- ── UI ─────────────────────────────────────────────────────────────────────────
local frame

local function BuildFrame()
    frame = CreateFrame("Frame", "CoffingQuestTowerFrame", UIParent)
    frame:SetSize(340, 380)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetMovable(true); frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        CoffingQuestTowerDB = CoffingQuestTowerDB or {}
        CoffingQuestTowerDB.pos = { p, rp, x, y }
    end)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -16)
    title:SetText("|cff9966ffTower of Souls|r")
    local sub = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sub:SetPoint("TOP", title, "BOTTOM", 0, -1)
    sub:SetText("Ser Coffington's Endless Ascent")

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -8, -8)

    frame.waveLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.waveLabel:SetPoint("TOP", sub, "BOTTOM", 0, -16)
    frame.waveLabel:SetText("CURRENT WAVE")

    frame.wave = frame:CreateFontString(nil, "OVERLAY")
    frame.wave:SetFont("Fonts\\FRIZQT__.TTF", 40, "THICKOUTLINE")
    frame.wave:SetPoint("TOP", frame.waveLabel, "BOTTOM", 0, -2)
    frame.wave:SetText("-")

    frame.boss = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.boss:SetPoint("TOP", frame.wave, "BOTTOM", 0, -4)

    frame.best = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.best:SetPoint("TOP", frame.boss, "BOTTOM", 0, -16)
    frame.shardv = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.shardv:SetPoint("TOP", frame.best, "BOTTOM", 0, -7)
    frame.coinv = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.coinv:SetPoint("TOP", frame.shardv, "BOTTOM", 0, -7)

    frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.status:SetPoint("TOP", frame.coinv, "BOTTOM", 0, -14)
    frame.status:SetWidth(290); frame.status:SetJustifyH("CENTER")

    frame.enter = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.enter:SetSize(170, 26); frame.enter:SetPoint("BOTTOM", 0, 28)
    frame.enter:SetText("Enter the Tower")
    frame.enter:SetScript("OnClick", function() Send(CS_ENTER, "") end)

    frame.leave = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.leave:SetSize(170, 26); frame.leave:SetPoint("BOTTOM", 0, 28)
    frame.leave:SetText("Flee the Tower")
    frame.leave:SetScript("OnClick", function()
        StaticPopupDialogs["COFFTOWER_LEAVE"] = {
            text = "Leave the Tower of Souls? This run's wave progress ends (banked Soul-Shards are kept).",
            button1 = YES, button2 = NO, timeout = 0, whileDead = 1, hideOnEscape = 1,
            OnAccept = function() Send(CS_LEAVE, "") end,
        }
        StaticPopup_Show("COFFTOWER_LEAVE")
    end)

    if CoffingQuestTowerDB and CoffingQuestTowerDB.pos then
        local p = CoffingQuestTowerDB.pos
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

    table.insert(UISpecialFrames, "CoffingQuestTowerFrame")
    frame:Hide()
end

UpdateUI = function()
    if not frame then return end
    local s = state

    local shardIcon = (GetItemIcon and GetItemIcon(SHARD_ITEM)) or "Interface\\Icons\\INV_Misc_Gem_Amethyst_02"
    local coinIcon  = (GetItemIcon and GetItemIcon(COIN_ITEM))  or "Interface\\Icons\\INV_Misc_Coin_01"
    frame.best:SetText(string.format("Best Wave:  |cffffd700%d|r", s.best))
    frame.shardv:SetText(string.format("Soul-Shards   |T%s:16:16:0:0|t |cff00ccff%d|r", shardIcon, s.shards))
    frame.coinv:SetText(string.format("Coins   |T%s:16:16:0:0|t |cffffd700%d|r", coinIcon, s.coins))

    if s.inTower == 1 then
        frame.waveLabel:SetText("CURRENT WAVE")
        if s.wave > 0 then frame.wave:SetText(tostring(s.wave)) else frame.wave:SetText("...") end
        if s.boss == 1 then
            frame.wave:SetTextColor(1.0, 0.30, 0.30)
            frame.boss:SetText("|cffff4444>>  CHAMPION WAVE  <<|r")
        else
            frame.wave:SetTextColor(1.0, 0.82, 0.0)
            local toBoss = (s.wave % 10 == 0) and 0 or (10 - (s.wave % 10))
            frame.boss:SetText(string.format("|cffaaaaaaChampion in %d wave%s|r", toBoss, toBoss == 1 and "" or "s"))
        end
        frame.enter:Hide(); frame.leave:Show()
        frame.status:SetText("|cff88ff88You are climbing the Tower. Slay every foe to advance.|r")
    else
        frame.waveLabel:SetText("NOT IN THE TOWER")
        frame.wave:SetText("-"); frame.wave:SetTextColor(0.6, 0.6, 0.6)
        frame.boss:SetText("")
        frame.leave:Hide(); frame.enter:Show()
        if s.valid and s.level >= s.minLevel then
            frame.enter:Enable()
            frame.status:SetText("Endless waves inside Icecrown Citadel.\nA Champion rises every 10th wave.")
        else
            frame.enter:Disable()
            frame.status:SetText(string.format("|cffff5555Requires level %d.|r", s.minLevel))
        end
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
        CoffingQuestTowerDB = CoffingQuestTowerDB or {}
    elseif event == "CHAT_MSG_ADDON" then
        OnAddonMessage(a1, a2)
    end
end)

SLASH_COFFTOWER1 = "/tower"
SLASH_COFFTOWER2 = "/towerofsouls"
SlashCmdList["COFFTOWER"] = Toggle

-- expose for a micro-button / the Manastorm queue to open it
CoffingQuest_ToggleTower = Toggle
