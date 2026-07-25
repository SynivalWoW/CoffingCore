--[[ CoffingQuest — Warbands panel (native)

     Account-wide progression umbrella. Four tabs:
       • Bank        — the new shared gold ledger (deposit/withdraw) + Realm Bank
                       tab purchase. Vault/Realm Bank's own item grids stay in
                       their existing dedicated panels (Resource Bank / Void
                       Storage) — this tab links out to them rather than
                       re-implementing their grids, to avoid duplicate UI surface.
       • Currency    — Phase 3 (not yet server-populated; shell renders "coming soon").
       • Reputation  — Phase 6/7 (not yet server-populated; shell renders "coming soon").
       • XP Bonus    — Phase 4 (not yet server-populated; shell renders "coming soon").

     Built against LoomComm CS/SS 2026-2040 (see LoomComm.h / !LoomShim/net.lua).
     Embeds in the Loom Hub via LoomHub_GenericEmbed, same contract as every other
     Loom panel (frame:LoomEmbed(host) / frame:LoomRestore()).
]]

if not LoomNet then return end
local CS, SS = LoomNet.CS, LoomNet.SS

-- ── state ──────────────────────────────────────────────────────────────────────
local gold = { copper = 0, tabsUnlocked = 0, nextTabCost = 0 }   -- 0 = no tabs purchased yet (tab 1 costs gold too, 2026-07-03)
local currency = {}     -- { {key, amount}, ... }  (Phase 3)
local reputation = {}   -- { {factionId, standing}, ... }  (Phase 6/7)
local xpBonus = { altCount = 0, pct = 0 }  -- Phase 4
local activeTab = "bank"

local function CopperToStr(c)
    c = math.floor(c or 0)
    local g = math.floor(c / 10000)
    local s = math.floor((c % 10000) / 100)
    local cc = c % 100
    return string.format("%dg %ds %dc", g, s, cc)
end

local Refresh -- forward decl

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestWarbandsFrame", UIParent)
f:SetSize(520, 420)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()
local STD_BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
if f.SetBackdrop then f:SetBackdrop(STD_BACKDROP) end

-- Phase 9 (2026-07-03): Xal'atath palette, GROUNDED in real pixel data sampled
-- from the reference zip's Interface/AddOns/Texturen/*.png (17 files: Chat,
-- Minimap, Bar, Bar2, Playerframe, etc. — median-cut quantized, alpha-filtered).
-- Consistent findings: a dark void-purple/near-black base (~#17131A-#19161F,
-- Chat/Minimap/Quests/abarsq all agree), a warm gold/bronze accent (~#AE7545-
-- #B59265, Bar/Bar2/Pframe), and a violet-magenta secondary accent (~#62425F-
-- #956F82, micro.png) — NOT teal. Last night's first pass guessed a teal
-- secondary before these source files were available; corrected here now that
-- real data exists. Color-only still — no texture assets used (see below for
-- why the actual texture-based login/char-select reskin needed its own pass).
local XAL_VOID   = { 24/255, 22/255, 30/255, 0.92 }    -- #17131E void-purple/black backdrop
local XAL_BORDER = { 98/255, 66/255, 95/255, 1.0 }     -- #62425F violet-magenta border
local XAL_GOLD   = { 174/255, 117/255, 69/255 }        -- #AE7545 warm gold/bronze (title, headers)
local XAL_VIOLET = { 149/255, 111/255, 130/255 }       -- #956F82 secondary violet (was XAL_TEAL)
if f.SetBackdropColor then f:SetBackdropColor(unpack(XAL_VOID)) end
if f.SetBackdropBorderColor then f:SetBackdropBorderColor(unpack(XAL_BORDER)) end

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(36, 36); icon:SetPoint("TOPLEFT", 16, -14)
icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_17")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Warbands")
title:SetTextColor(unpack(XAL_GOLD))

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- content host (reparented into the Hub's content pane on embed)
local host = CreateFrame("Frame", nil, f)
host:SetPoint("TOPLEFT", 0, 0); host:SetPoint("BOTTOMRIGHT", 0, 0)

-- ── tabs ──────────────────────────────────────────────────────────────────────
local TABS = {
    { key = "bank",  label = "Bank" },
    { key = "curr",  label = "Currency" },
    { key = "rep",   label = "Reputation" },
    { key = "xp",    label = "XP Bonus" },
}
local tabButtons = {}
do
    local tx = 16
    for _, t in ipairs(TABS) do
        local b = CreateFrame("Button", nil, host, "UIPanelButtonTemplate")
        b:SetSize(110, 22); b:SetPoint("TOPLEFT", tx, -58)
        b.key = t.key; b:SetText(t.label)
        b:SetScript("OnClick", function(self) activeTab = self.key; Refresh() end)
        tabButtons[#tabButtons + 1] = b
        tx = tx + 114
    end
end

-- ── Bank tab widgets ─────────────────────────────────────────────────────────
local bankPane = CreateFrame("Frame", nil, host)
bankPane:SetPoint("TOPLEFT", 16, -92); bankPane:SetPoint("BOTTOMRIGHT", -16, 16)

local goldLbl = bankPane:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
goldLbl:SetPoint("TOPLEFT", 0, 0); goldLbl:SetJustifyH("LEFT")
goldLbl:SetText("Warband Gold")
goldLbl:SetTextColor(unpack(XAL_GOLD))

local goldFS = bankPane:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
goldFS:SetPoint("TOPLEFT", goldLbl, "BOTTOMLEFT", 0, -6); goldFS:SetJustifyH("LEFT")

local amountBox = CreateFrame("EditBox", nil, bankPane, "InputBoxTemplate")
amountBox:SetSize(120, 20)
amountBox:SetPoint("TOPLEFT", goldFS, "BOTTOMLEFT", 6, -14)
amountBox:SetAutoFocus(false)
amountBox:SetNumeric(true)
amountBox:SetText("")

local amountHint = bankPane:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
amountHint:SetPoint("LEFT", amountBox, "RIGHT", 8, 0)
amountHint:SetText("gold (whole numbers)")

local function EnteredCopper()
    local g = tonumber(amountBox:GetText())
    if not g or g <= 0 then return 0 end
    return math.floor(g) * 10000
end

local depositBtn = CreateFrame("Button", nil, bankPane, "UIPanelButtonTemplate")
depositBtn:SetSize(90, 22)
depositBtn:SetPoint("TOPLEFT", amountBox, "BOTTOMLEFT", -6, -10)
depositBtn:SetText("Deposit")
depositBtn:SetScript("OnClick", function()
    local c = EnteredCopper()
    if c > 0 then LoomNet.send(CS.REQUEST_WARBAND_GOLD_DEPOSIT, tostring(c)) end
end)

local withdrawBtn = CreateFrame("Button", nil, bankPane, "UIPanelButtonTemplate")
withdrawBtn:SetSize(90, 22)
withdrawBtn:SetPoint("LEFT", depositBtn, "RIGHT", 8, 0)
withdrawBtn:SetText("Withdraw")
withdrawBtn:SetScript("OnClick", function()
    local c = EnteredCopper()
    if c > 0 then LoomNet.send(CS.REQUEST_WARBAND_GOLD_WITHDRAW, tostring(c)) end
end)

local tabsLbl = bankPane:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
tabsLbl:SetPoint("TOPLEFT", depositBtn, "BOTTOMLEFT", 6, -22)
tabsLbl:SetText("Realm Bank Tabs")
tabsLbl:SetTextColor(unpack(XAL_GOLD))

local tabsFS = bankPane:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
tabsFS:SetPoint("TOPLEFT", tabsLbl, "BOTTOMLEFT", 0, -6); tabsFS:SetJustifyH("LEFT")
tabsFS:SetWidth(440); tabsFS:SetWordWrap(true)

local buyTabBtn = CreateFrame("Button", nil, bankPane, "UIPanelButtonTemplate")
buyTabBtn:SetSize(160, 22)
buyTabBtn:SetPoint("TOPLEFT", tabsFS, "BOTTOMLEFT", 0, -10)
buyTabBtn:SetScript("OnClick", function()
    if gold.tabsUnlocked < 5 then
        LoomNet.send(CS.REQUEST_WARBAND_TAB_PURCHASE, tostring(gold.tabsUnlocked + 1))
    end
end)

local linksLbl = bankPane:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
linksLbl:SetPoint("TOPLEFT", buyTabBtn, "BOTTOMLEFT", 0, -18)
linksLbl:SetWidth(440); linksLbl:SetJustifyH("LEFT"); linksLbl:SetWordWrap(true)
linksLbl:SetTextColor(unpack(XAL_VIOLET))
linksLbl:SetText("Vault (Resource Bank) and Realm Bank item storage open in their own panels — " ..
                  "|cff4cc2ff/resourcebank|r and |cff4cc2ff/voidstorage|r.")

-- ── Currency / Reputation / XP Bonus tabs (shells — populated in later phases) ──
local currPane = CreateFrame("Frame", nil, host)
currPane:SetPoint("TOPLEFT", 16, -92); currPane:SetPoint("BOTTOMRIGHT", -16, 16)
local currFS = currPane:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
currFS:SetPoint("TOPLEFT", 0, 0); currFS:SetWidth(460); currFS:SetJustifyH("LEFT"); currFS:SetWordWrap(true)

local repPane = CreateFrame("Frame", nil, host)
repPane:SetPoint("TOPLEFT", 16, -92); repPane:SetPoint("BOTTOMRIGHT", -16, 16)
local repFS = repPane:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
repFS:SetPoint("TOPLEFT", 0, 0); repFS:SetWidth(460); repFS:SetJustifyH("LEFT"); repFS:SetWordWrap(true)

local xpPane = CreateFrame("Frame", nil, host)
xpPane:SetPoint("TOPLEFT", 16, -92); xpPane:SetPoint("BOTTOMRIGHT", -16, 16)
local xpFS = xpPane:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
xpFS:SetPoint("TOPLEFT", 0, 0); xpFS:SetWidth(460); xpFS:SetJustifyH("LEFT"); xpFS:SetWordWrap(true)

local statusFS = host:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
statusFS:SetPoint("BOTTOM", 0, 16); statusFS:SetWidth(480); statusFS:SetJustifyH("CENTER")
statusFS:SetWordWrap(true)

-- ── refresh ──────────────────────────────────────────────────────────────────
function Refresh()
    for _, b in ipairs(tabButtons) do
        if b.key == activeTab then b:LockHighlight() else b:UnlockHighlight() end
    end
    bankPane:Hide(); currPane:Hide(); repPane:Hide(); xpPane:Hide()

    if activeTab == "bank" then
        bankPane:Show()
        goldFS:SetText(CopperToStr(gold.copper))
        local lines = {}
        for i = 1, 5 do
            if i <= gold.tabsUnlocked then
                lines[#lines + 1] = "|cff33ff99Tab " .. i .. ": unlocked|r"
            else
                lines[#lines + 1] = "|cff888888Tab " .. i .. ": locked|r"
            end
        end
        tabsFS:SetText(table.concat(lines, "   "))
        if gold.tabsUnlocked >= 5 then
            buyTabBtn:SetText("All tabs unlocked")
            buyTabBtn:Disable()
        else
            buyTabBtn:SetText("Unlock Tab " .. (gold.tabsUnlocked + 1) .. " (" .. CopperToStr(gold.nextTabCost) .. ")")
            buyTabBtn:Enable()
        end
    elseif activeTab == "curr" then
        currPane:Show()
        if #currency == 0 then
            currFS:SetText("No Warband Currencies configured yet.")
        else
            local lines = {}
            for _, c in ipairs(currency) do lines[#lines + 1] = c.key .. ": " .. c.amount end
            currFS:SetText(table.concat(lines, "\n"))
        end
    elseif activeTab == "rep" then
        repPane:Show()
        if #reputation == 0 then
            repFS:SetText("No Warband Reputation synced yet.")
        else
            local lines = {}
            for _, r in ipairs(reputation) do lines[#lines + 1] = "Faction " .. r.factionId .. ": " .. r.standing end
            repFS:SetText(table.concat(lines, "\n"))
        end
    elseif activeTab == "xp" then
        xpPane:Show()
        xpFS:SetText(string.format("Max-level alts on this account: %d\nXP bonus to leveling characters: +%d%%",
                                    xpBonus.altCount, xpBonus.pct))
    end
end
f.Refresh = Refresh

-- ── server push ───────────────────────────────────────────────────────────────
LoomNet.on(SS.SEND_WARBAND_GOLD_STATE, function(body)
    local c, t, n = (body or ""):match("^(%d+),(%d+),(%d+)$")
    if c then
        gold.copper = tonumber(c) or 0
        gold.tabsUnlocked = tonumber(t) or 0
        gold.nextTabCost = tonumber(n) or 0
    end
    Refresh()
end)

LoomNet.on(SS.SEND_WARBAND_CURRENCY_STATE, function(body)
    currency = {}
    for key, amt in (body or ""):gmatch("([^,;]+),(%d+)") do
        currency[#currency + 1] = { key = key, amount = tonumber(amt) or 0 }
    end
    if activeTab == "curr" then Refresh() end
end)

LoomNet.on(SS.SEND_WARBAND_REPUTATION_STATE, function(body)
    reputation = {}
    for fid, standing in (body or ""):gmatch("(%d+),(-?%d+)") do
        reputation[#reputation + 1] = { factionId = tonumber(fid), standing = tonumber(standing) }
    end
    if activeTab == "rep" then Refresh() end
end)

LoomNet.on(SS.SEND_WARBAND_XP_BONUS_STATE, function(body)
    local a, p = (body or ""):match("^(%d+),(%d+)$")
    if a then xpBonus = { altCount = tonumber(a) or 0, pct = tonumber(p) or 0 } end
    if activeTab == "xp" then Refresh() end
end)

LoomNet.on(SS.SEND_WARBAND_RESULT, function(body)
    local ok, msg = (body or ""):match("^(%d),(.*)$")
    if msg and msg ~= "" then
        local color = (ok == "1") and "|cff33ff99" or "|cffff4444"
        DEFAULT_CHAT_FRAME:AddMessage(color .. "[Warbands] " .. msg .. "|r")
    end
end)

local function RequestState()
    LoomNet.send(CS.REQUEST_WARBAND_GOLD_STATE, "")
    LoomNet.send(CS.REQUEST_WARBAND_CURRENCY_STATE, "")
    LoomNet.send(CS.REQUEST_WARBAND_REPUTATION_STATE, "")
    LoomNet.send(CS.REQUEST_WARBAND_XP_BONUS_STATE, "")
end

f:SetScript("OnShow", function() RequestState(); Refresh() end)

-- ── Discord Rich Presence hook (Phase 8) ────────────────────────────────────
-- CoffingQuest_RichPresence's RichPresence.lua reads this global, if present,
-- to add a short Warbands summary alongside the existing Embers small-text
-- (Lua-only, no DLL change — see COFFINGQUEST_WARBANDS_PLAN.md §Phase 8).
-- Request state once at login (not just when the panel is opened) so the data
-- is already warm the first time Discord asks for it.
local loginFrame = CreateFrame("Frame")
loginFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
loginFrame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_ENTERING_WORLD")
    RequestState()
end)

function CoffingQuest_GetWarbandsPresenceExtra()
    if gold.copper == 0 and xpBonus.pct == 0 then return nil end   -- nothing gathered yet
    local g = math.floor((gold.copper or 0) / 10000)
    if xpBonus.pct and xpBonus.pct > 0 then
        return string.format("Warband %dg +%d%%XP", g, xpBonus.pct)
    end
    return string.format("Warband %dg", g)
end

-- ── Warbound visual distinction (2026-07-03) ────────────────────────────────
-- NOT a new core item-quality/bind-type enum — those are small fixed values
-- baked into the compiled client AND server; a genuinely new value would need
-- both recompiled and risks breaking tooltip rendering for every item project-
-- wide, not just Warbound ones. Same engineering call this codebase already
-- made for the "forged" loot tiers (mod-loom-loot's mod_loom_loot.cpp): fake
-- DBC-id tricks caused phantom stat lines on the client, so that system does
-- pure Lua tooltip-text + name-color instead. Reusing that exact pattern here.
--
-- Catalog arrives once via SS 2042 (full push at login), cached as a local set
-- so the tooltip hook is a pure Lua-side lookup — no per-tooltip round trip.
local warboundEntries = {}   -- [itemEntry] = true

local WARBOUND_COLOR = { 1.0, 0.647, 0.0 }   -- distinct orange-gold, not any stock quality color
local WARBOUND_LINE  = "|cffffa500Warbound Until Equipped|r"

local function EntryFromLink(link)
    if not link then return nil end
    local id = link:match("item:(%d+)")
    return id and tonumber(id)
end

local function TagWarboundTooltip(tip)
    local _, link = tip:GetItem()
    local entry = EntryFromLink(link)
    if not entry or not warboundEntries[entry] then return end

    local nameFS = _G[tip:GetName() .. "TextLeft1"]
    if nameFS then nameFS:SetTextColor(unpack(WARBOUND_COLOR)) end

    -- Avoid stacking the line twice if the tooltip is refreshed in place.
    for i = 2, tip:NumLines() do
        local fs = _G[tip:GetName() .. "TextLeft" .. i]
        if fs and fs:GetText() == "Warbound Until Equipped" then return end
    end
    tip:AddLine(WARBOUND_LINE)
    tip:Show()
end

hooksecurefunc(GameTooltip, "SetBagItem", function(self) TagWarboundTooltip(self) end)
hooksecurefunc(GameTooltip, "SetInventoryItem", function(self, unit, slot)
    if unit == "player" and slot and slot <= 19 then TagWarboundTooltip(self) end
end)
hooksecurefunc(GameTooltip, "SetHyperlink", function(self) TagWarboundTooltip(self) end)
hooksecurefunc(GameTooltip, "SetLootItem", function(self) TagWarboundTooltip(self) end)
hooksecurefunc(GameTooltip, "SetQuestItem", function(self) TagWarboundTooltip(self) end)
hooksecurefunc(GameTooltip, "SetMerchantItem", function(self) TagWarboundTooltip(self) end)

LoomNet.on(SS.SEND_WARBOUND_CATALOG, function(body)
    warboundEntries = {}
    for entry in (body or ""):gmatch("(%d+)") do
        warboundEntries[tonumber(entry)] = true
    end
end)

-- ── Loom Hub embedding ───────────────────────────────────────────────────────
local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = { parent = host:GetParent(), points = {} }
    for i = 1, host:GetNumPoints() do _saved.points[i] = { host:GetPoint(i) } end
end
local function restoreSaved()
    if not _saved then return end
    host:SetParent(_saved.parent)
    host:ClearAllPoints()
    for _, p in ipairs(_saved.points) do host:SetPoint(unpack(p)) end
end

f._embedded = false

function f:LoomEmbed(hostFrame)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, hostFrame, { title = title, close = close }) end
    self:SetBackdrop(nil)
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    if opt then
        snapshot()
        host:SetParent(opt); host:ClearAllPoints()
        host:SetPoint("TOPLEFT", opt, "TOPLEFT", 0, 0)
        host:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", 0, 0)
        self._embedded = true
    end
    RequestState(); Refresh()
end

function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    if self.SetBackdrop then self:SetBackdrop(STD_BACKDROP) end
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleWarbands()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFWARBANDS1 = "/warbands"
SlashCmdList["COFFWARBANDS"] = CoffingQuest_ToggleWarbands

DEFAULT_CHAT_FRAME:AddMessage("|cffc94aFFCoffingQuest Warbands|r loaded \226\128\148 /warbands")
