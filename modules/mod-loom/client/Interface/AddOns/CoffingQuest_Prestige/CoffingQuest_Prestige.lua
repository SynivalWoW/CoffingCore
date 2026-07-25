--[[ CoffingQuest — Prestige panel (WS4)
     A stock-UI panel (custom layout, stock textures/icons) over the loom AAM0x9
     transport. Shows the account prestige rank + hardcore-tier unlock thresholds
     and offers the prestige action. Server side: mod-loom LoomPrestige.
       CS 330 REQUEST_PRESTIGE_DATA   CS 331 REQUEST_PRESTIGE_DO
       SS 530 SEND_PRESTIGE_DATA  body "<rank>;<granted>;<req2>;<req3>;<req4>;<minLevel>;<curLevel>"

     TWO-PANE JOURNAL CONTRACT (status panel):
       LEFT optionsPane (dark, ~38%) = CONTROLS: the prestige icon, the rank readout,
         and the "Prestige Now"/"Reach level N" action button.
       RIGHT detailPane (parchment, ~62%) = INFO: the "Torment Difficulty Unlocks"
         header, the 4 Torment threshold lines, the GM-granted line, and the long
         flavor description. Full wrapped text (no truncation) with a scroll fallback.
       On embed the panel renders BORDERLESS and recolors the right-pane text to dark
         ink for the parchment; LoomRestore reparents + Hide()s every relocated widget
         and restores the standalone (dark-bg) light text. Standalone /prestige keeps
         the single dialog frame. (Reference: perks2.lua embed/restore pattern.)
]]

local PREFIX = "AAM0x9"
local CS_DATA, CS_DO = 330, 331
local SS_DATA        = 530

local function Send(op, body)
    SendAddonMessage(PREFIX, tostring(op) .. "\t" .. (body or ""), "WHISPER", UnitName("player"))
end

local state = { rank = 0, granted = 0, req = {2, 5, 7}, minLevel = 80 }

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). The right-pane info
-- text recolors on embed and reverts on restore.
local INK       = { 0.16, 0.10, 0.04 }   -- dark brown ink for the parchment body
local INK_GOLD  = { 0.50, 0.30, 0.05 }   -- deep gold header on the parchment
local INK_GREEN = { 0.10, 0.40, 0.15 }   -- dark green GM-granted line on the parchment
local LITE      = { 1, 1, 1 }
local LITE_GOLD = { 1, 0.84, 0 }
local LITE_GREEN= { 0.4, 1.0, 0.6 }

-- ── panel ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestPrestigeFrame", UIParent)
f:SetSize(340, 320)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()
local STD = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
if f.SetBackdrop then f:SetBackdrop(STD) end

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(40, 40)
icon:SetPoint("TOPLEFT", 18, -16)
icon:SetTexture("Interface\\Icons\\Achievement_Level_80")  -- stock icon
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 6)
title:SetText("Prestige")

local rankFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
rankFS:SetPoint("LEFT", icon, "RIGHT", 10, -12)
rankFS:SetWidth(250)
rankFS:SetJustifyH("LEFT")
rankFS:SetText("Account Prestige Rank: |cffffd7000|r")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local hdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
hdr:SetPoint("TOPLEFT", 20, -68)
hdr:SetText("|cffffd700Torment Difficulty Unlocks|r")

local lines = {}
for i = 1, 4 do
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    -- Relative anchoring (not a fixed pitch) so the wrapped Torment IV line pushes
    -- the following lines down instead of overlapping them.
    if i == 1 then
        fs:SetPoint("TOPLEFT", 28, -86)
    else
        fs:SetPoint("TOPLEFT", lines[i - 1], "BOTTOMLEFT", 0, -8)
    end
    fs:SetWidth(296)
    fs:SetWordWrap(true)
    fs:SetJustifyH("LEFT")
    lines[i] = fs
end

local grantedFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
grantedFS:SetPoint("TOPLEFT", lines[4], "BOTTOMLEFT", 0, -12)
grantedFS:SetWordWrap(true)
grantedFS:SetJustifyH("LEFT")
grantedFS:SetTextColor(unpack(LITE_GREEN))
grantedFS:Hide()

local desc = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
desc:SetPoint("TOPLEFT", 20, -212)
desc:SetPoint("RIGHT", f, "RIGHT", -20, 0)
desc:SetWordWrap(true)
desc:SetJustifyH("LEFT")
desc:SetText("Prestiging resets this character to level 1, raises your account prestige rank by 1, and grants a Token of Prestige. Higher ranks unlock the hardcore difficulties.")

local btn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
btn:SetSize(180, 26)
btn:SetPoint("BOTTOM", 0, 20)
btn:SetText("Prestige Now")
btn:SetScript("OnClick", function()
    if UnitLevel("player") < (state.minLevel or 80) then return end
    StaticPopup_Show("COFFINGQUEST_PRESTIGE_CONFIRM")
end)

StaticPopupDialogs["COFFINGQUEST_PRESTIGE_CONFIRM"] = {
    text = "Prestige now?\nThis resets |cffff6666this character to level 1|r and grants +1 account prestige rank.",
    button1 = YES, button2 = NO,
    OnAccept = function() Send(CS_DO, "") end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

local function Refresh()
    rankFS:SetText("Account Prestige Rank: |cffffd700" .. state.rank .. "|r")
    lines[1]:SetText("Torment I  —  " .. state.req[1] .. " prestiges")
    lines[2]:SetText("Torment II  —  " .. state.req[2] .. " prestiges")
    lines[3]:SetText("Torment III  —  " .. state.req[3] .. " prestiges")
    lines[4]:SetText("Torment IV  —  clear every Classic\226\134\146Northrend dungeon on Torment III")
    if state.granted and state.granted > 0 then
        grantedFS:SetText("GM-granted hardcore access up to tier " .. state.granted)
        grantedFS:Show()
    else
        grantedFS:Hide()
    end
    local lvl = UnitLevel("player")
    if lvl >= (state.minLevel or 80) then
        btn:Enable(); btn:SetText("Prestige Now")
    else
        btn:Disable(); btn:SetText("Reach level " .. (state.minLevel or 80))
    end
end

-- ── transport ────────────────────────────────────────────────────────────────
f:RegisterEvent("CHAT_MSG_ADDON")
f:SetScript("OnEvent", function(_, event, prefix, message)
    if event ~= "CHAT_MSG_ADDON" or prefix ~= PREFIX or not message then return end
    local op, body = strsplit("\t", message, 2)
    if tonumber(op) ~= SS_DATA or not body then return end
    local rank, granted, r2, r3, r4, minLvl = strsplit(";", body)
    state.rank     = tonumber(rank) or 0
    state.granted  = tonumber(granted) or 0
    state.req      = { tonumber(r2) or 2, tonumber(r3) or 5, tonumber(r4) or 7 }
    state.minLevel = tonumber(minLvl) or 80
    Refresh()
end)

f:SetScript("OnShow", function() Send(CS_DATA, "") end)

-- ── Loom Hub embedding (two-pane journal) ────────────────────────────────────
-- The COMPLETE set of widgets this panel relocates into the hub's optionsPane /
-- detailPane on embed. LoomRestore MUST reparent AND Hide() every one of them, or
-- they linger over the next hub view. Keep this list exhaustive.
--   LEFT (controls): icon, rankFS, btn.
--   RIGHT (info):    hdr, lines[1..4], grantedFS, desc  (+ the scroll wrapper).
local function relocatedWidgets()
    return { icon, rankFS, btn, hdr, lines[1], lines[2], lines[3], lines[4], grantedFS, desc }
end

local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = {}
    for _, w in ipairs(relocatedWidgets()) do
        local pts = {}
        for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
        _saved[w] = { parent = w:GetParent(), points = pts }
    end
end

-- Detail-pane scroll (created lazily on first embed) so the info ladder + flavor text
-- can never be clipped if the parchment is short. The info FontStrings are reparented
-- onto its scrollChild on embed.
local detScroll, detChild
local function ensureDetailScroll(det)
    if detScroll then return end
    detScroll = CreateFrame("ScrollFrame", "CoffingQuestPrestigeDetailScroll", det, "UIPanelScrollFrameTemplate")
    detChild = CreateFrame("Frame", "CoffingQuestPrestigeDetailChild", detScroll)
    detChild:SetSize(10, 10)
    detScroll:SetScrollChild(detChild)
end

-- Recolor the right-pane info text: dark ink on the parchment (embed=true) or the
-- original light colors when standalone (embed=false).
local function tintInfo(parchment)
    if parchment then
        hdr:SetText("|cff7f4d0fTorment Difficulty Unlocks|r")
        for _, fs in ipairs(lines) do fs:SetTextColor(unpack(INK)) end
        grantedFS:SetTextColor(unpack(INK_GREEN))
        desc:SetTextColor(unpack(INK))
    else
        hdr:SetText("|cffffd700Torment Difficulty Unlocks|r")
        for _, fs in ipairs(lines) do fs:SetTextColor(unpack(LITE)) end
        grantedFS:SetTextColor(unpack(LITE_GREEN))
        desc:SetTextColor(0.5, 0.5, 0.5)   -- GameFontDisableSmall default grey
    end
end

f._embedded = false

local function layoutPanes(opt, det)
    snapshot()
    ensureDetailScroll(det)

    -- LEFT options pane (dark, ~38%): icon + rank readout at top, action button at bottom.
    icon:SetParent(opt); icon:ClearAllPoints()
    icon:SetPoint("TOP", opt, "TOP", 0, -16)

    rankFS:SetParent(opt); rankFS:ClearAllPoints()
    rankFS:SetPoint("TOP", icon, "BOTTOM", 0, -12)
    rankFS:SetPoint("LEFT", opt, "LEFT", 10, 0)
    rankFS:SetPoint("RIGHT", opt, "RIGHT", -10, 0)
    rankFS:SetWidth(0)            -- let the L/R anchors drive width
    rankFS:SetWordWrap(true)
    rankFS:SetJustifyH("CENTER")

    btn:SetParent(opt); btn:ClearAllPoints()
    btn:SetPoint("BOTTOM", opt, "BOTTOM", 0, 16)

    -- RIGHT detail pane (parchment, ~62%): scrolled info ladder + flavor text.
    detScroll:ClearAllPoints()
    detScroll:SetPoint("TOPLEFT", det, "TOPLEFT", 10, -10)
    detScroll:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -28, 10)
    detScroll:Show()
    local cw = math.max(10, det:GetWidth() - 46)
    detChild:SetWidth(cw)

    hdr:SetParent(detChild); hdr:ClearAllPoints()
    hdr:SetPoint("TOPLEFT", detChild, "TOPLEFT", 4, -4)

    for i, fs in ipairs(lines) do
        fs:SetParent(detChild); fs:ClearAllPoints()
        fs:SetWidth(cw - 16)
        if i == 1 then
            fs:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 8, -10)
        else
            fs:SetPoint("TOPLEFT", lines[i - 1], "BOTTOMLEFT", 0, -8)
        end
    end

    grantedFS:SetParent(detChild); grantedFS:ClearAllPoints()
    grantedFS:SetWidth(cw - 16)
    grantedFS:SetPoint("TOPLEFT", lines[4], "BOTTOMLEFT", 0, -12)

    desc:SetParent(detChild); desc:ClearAllPoints()
    desc:SetWidth(cw - 8)
    desc:SetPoint("TOPLEFT", grantedFS, "BOTTOMLEFT", -8, -14)

    tintInfo(true)
end

local function restoreSaved()
    if not _saved then return end
    -- Reparent each relocated widget back onto the (about-to-be-hidden) Prestige frame
    -- and restore its standalone anchors. Then EXPLICITLY Hide() it: even if reparenting
    -- is skipped/partial for any widget, nothing is left shown over the next hub view.
    for _, w in ipairs(relocatedWidgets()) do
        local s = _saved[w]
        w:SetParent((s and s.parent) or f)
        w:ClearAllPoints()
        if s and s.points and s.points[1] then
            for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
        end
        w:Hide()
    end
    -- restore standalone widths that layoutPanes overrode
    rankFS:SetWidth(250); rankFS:SetJustifyH("LEFT")
    for _, fs in ipairs(lines) do fs:SetWidth(296) end
    tintInfo(false)
    if detScroll then detScroll:Hide() end
end

-- ── Loom Hub embedding (shared helper lives in LoomHub) ──────────────────────
function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close }) end
    if self.SetBackdrop then self:SetBackdrop(nil) end
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    Send(CS_DATA, ""); Refresh()
end
function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    if self.SetBackdrop then self:SetBackdrop(STD) end
end

-- ── public toggle + slash (so a hub button can call it) ──────────────────────
function CoffingQuest_TogglePrestige()
    if f:IsShown() then f:Hide() else f:Show() end
end

SLASH_COFFPRESTIGE1 = "/prestige"
SLASH_COFFPRESTIGE2 = "/coffingprestige"
SlashCmdList["COFFPRESTIGE"] = CoffingQuest_TogglePrestige
