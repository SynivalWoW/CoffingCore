--[[ CoffingQuest — The Last Vigil panel
     Wave-defense status/queue over the loom AAM0x9 transport. Server: mod-loom-vigil (Tower of Souls).
       CS 2410 TOWER_REQUEST_STATE
       CS 2411 TOWER_ENTER
       CS 2412 TOWER_LEAVE
       SS 2410 TOWER_STATE  body "<inTower>;<curWave>;<bestWave>;<shards>;<coins>;<bossWave>;<minLevel>;<playerLevel>"
     Mirrors CoffingQuest_Torment's structure (frame, class theme, LoomHub embed).

     STANDARD TWO-PANE EMBED (matches perks2.lua reference):
       LEFT  LoomHubContent.optionsPane  (dark, ~38%) = controls: the action button + status line.
       RIGHT LoomHubContent.detailPane   (parchment, ~62%) = icon+title 'The Last Vigil', subtitle,
             class crest, Best Wave + current-run summary, and the full wrapped flavor description.
       Renders BORDERLESS in the host; chrome title/close hidden by LoomHub_GenericEmbed.
       LoomRestore re-parents AND Hide()s every relocated widget so nothing lingers on switch-away.
]]

local PREFIX = "AAM0x9"
local CS_STATE, CS_ENTER, CS_LEAVE = 2410, 2411, 2412
local SS_STATE = 2410

local function Send(op, body)
    SendAddonMessage(PREFIX, tostring(op) .. "\t" .. (body or ""), "WHISPER", UnitName("player"))
end

local state = { inTower = 0, wave = 0, best = 0, shards = 0, coins = 0, boss = 0, minLevel = 0, level = 0 }

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK      = { 0.16, 0.10, 0.04 }   -- dark brown ink for the parchment body
local INK_GOLD = { 0.50, 0.30, 0.05 }   -- deep gold for headers on parchment
local LITE     = { 0.85, 0.85, 0.85 }
local LITE_GOLD = { 1, 0.82, 0 }

-- ── panel ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestVigilFrame", UIParent)
f:SetSize(372, 440)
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
icon:SetTexture("Interface\\Icons\\Spell_Holy_GuardianSpirit")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 6)
title:SetText("The Last Vigil")

-- A second, detail-pane title (the chrome 'title' is hidden on embed). Standalone: hidden.
local detTitle = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
detTitle:SetText("The Last Vigil")
detTitle:Hide()

local subFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
subFS:SetPoint("LEFT", icon, "RIGHT", 10, -12)
subFS:SetWidth(250); subFS:SetJustifyH("LEFT")
subFS:SetText("Endless co-op wave defense.")

-- ── class theming (mirrors Torment: gold-wolf crest + class-colored title/border) ──
local CREST_PATH = "Interface\\AddOns\\CoffingQuest_Vigil\\textures\\classcrest\\"
local crest = f:CreateTexture(nil, "ARTWORK")
crest:SetSize(46, 46)
crest:SetPoint("TOPRIGHT", -34, -14)
crest:Hide()
local _embedded = false
local function ApplyClassTheme()
    local _, classFile = UnitClass("player")
    local c = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if c then
        title:SetTextColor(c.r, c.g, c.b)
        detTitle:SetTextColor(c.r, c.g, c.b)
        if f.SetBackdropBorderColor then f:SetBackdropBorderColor(c.r, c.g, c.b) end
    else
        title:SetTextColor(1, 0.82, 0)
        detTitle:SetTextColor(1, 0.82, 0)
        if f.SetBackdropBorderColor then f:SetBackdropBorderColor(1, 1, 1) end
    end
    if classFile then
        crest:SetTexture(CREST_PATH .. classFile:lower() .. ".blp")
        if crest:GetTexture() then crest:Show() else crest:Hide() end
    else
        crest:Hide()
    end
end

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- ── status block (relocates to the detail/parchment pane on embed) ─────────────
local bestFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
bestFS:SetPoint("TOP", 0, -74)
bestFS:SetWidth(330); bestFS:SetJustifyH("CENTER")

local runFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
runFS:SetPoint("TOP", bestFS, "BOTTOM", 0, -10)
runFS:SetWidth(330); runFS:SetJustifyH("CENTER"); runFS:SetWordWrap(true); runFS:SetSpacing(2)

local descFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
descFS:SetPoint("TOPLEFT", 22, -176)
descFS:SetPoint("RIGHT", f, "RIGHT", -20, 0)
descFS:SetJustifyH("LEFT"); descFS:SetWordWrap(true); descFS:SetSpacing(3)
descFS:SetText(table.concat({
    "|cffffd700Survive endless waves|r outside Icecrown \226\128\148 three packs of twenty enemies per wave, a boss every tenth wave, each wave deadlier than the last.",
    "Clearing waves earns |cffffd700Soul-Shards|r and |cffffd700Coins|r that scale with depth, and your best wave is recorded account-wide. Runs are co-op \226\128\148 bring allies.",
}, "\n\n"))

-- ── action button (Enter / Leave by state) — relocates to the options pane ──────
local actionBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
actionBtn:SetSize(220, 28)
actionBtn:SetPoint("BOTTOM", 0, 50)
actionBtn:SetScript("OnClick", function()
    if state.inTower == 1 then Send(CS_LEAVE, "") else Send(CS_ENTER, "") end
end)

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 16)
statusFS:SetWidth(330); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

-- Recolor the detail-pane text for parchment (dark ink) vs standalone-on-dark (light).
local function tintDetail(onParchment)
    local ink  = onParchment and INK or LITE
    detTitle:SetTextColor(onParchment and INK_GOLD[1] or 1, onParchment and INK_GOLD[2] or 0.82, onParchment and INK_GOLD[3] or 0)
    subFS:SetTextColor(unpack(ink))
    descFS:SetTextColor(unpack(ink))
    statusFS:SetTextColor(unpack(onParchment and LITE or LITE))  -- statusFS lives on the dark options pane → always light
    -- bestFS/runFS use embedded |cff color codes, so leave their base color neutral-light;
    -- on parchment force the un-coded portions dark.
    bestFS:SetTextColor(unpack(ink))
    runFS:SetTextColor(unpack(ink))
end
tintDetail(false)

local function Refresh()
    bestFS:SetText("Best Wave: |cffffd700" .. (state.best > 0 and tostring(state.best) or "\226\128\148") .. "|r")
    if state.inTower == 1 then
        local bossTag = (state.boss == 1) and "  |cffff4444(BOSS WAVE)|r" or ""
        runFS:SetText("|cff00ff00In Run|r \226\128\148 Wave |cffffd700" .. state.wave .. "|r" .. bossTag ..
            "\n|cffccccccThis run:|r |cffffd700" .. state.shards .. "|r Soul-Shards  \194\183  |cffffd700" .. state.coins .. "|r Coins")
        actionBtn:SetText("Leave the Tower")
        actionBtn:Enable()
    else
        runFS:SetText("|cffccccccNot currently in a run.|r")
        if state.minLevel > 0 and state.level > 0 and state.level < state.minLevel then
            actionBtn:SetText("Requires Level " .. state.minLevel)
            actionBtn:Disable()
        else
            local guildName = GetGuildInfo("player")
            actionBtn:SetText(guildName and ("For " .. guildName .. "!") or "Enter the Tower")
            actionBtn:Enable()
        end
    end
end

-- ── transport ────────────────────────────────────────────────────────────────
f:RegisterEvent("CHAT_MSG_ADDON")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(_, event, prefix, message)
    if event == "PLAYER_LOGIN" then ApplyClassTheme(); return end
    if event ~= "CHAT_MSG_ADDON" or prefix ~= PREFIX or not message then return end
    local op, body = strsplit("\t", message, 2)
    op = tonumber(op)
    if op == SS_STATE and body and body ~= "" then
        local inTower, wave, best, shards, coins, boss, minLevel, level = strsplit(";", body)
        state.inTower  = tonumber(inTower) or 0
        state.wave     = tonumber(wave) or 0
        state.best     = tonumber(best) or 0
        state.shards   = tonumber(shards) or 0
        state.coins    = tonumber(coins) or 0
        state.boss     = tonumber(boss) or 0
        state.minLevel = tonumber(minLevel) or 0
        state.level    = tonumber(level) or 0
        statusFS:SetText("")
        Refresh()
    end
end)

f:SetScript("OnShow", function() ApplyClassTheme(); statusFS:SetText(""); Send(CS_STATE, "") end)

-- ── Loom Hub embedding (standard two-pane, mirrors perks2.lua) ────────────────
-- COMPLETE set of widgets the panel relocates into the hub on embed. LoomRestore MUST
-- reparent AND Hide() every one of them, or they linger over the next hub view.
--   options pane (LEFT, dark):     actionBtn, statusFS
--   detail  pane (RIGHT, parchment): icon, detTitle, subFS, crest, bestFS, runFS, descFS
local function relocatedWidgets()
    return { actionBtn, statusFS, icon, detTitle, subFS, crest, bestFS, runFS, descFS }
end

-- A scroll frame inside the detail pane so the long flavor text can never be clipped.
local detScroll, detChild
local function ensureDetScroll(det)
    if not detScroll then
        detScroll = CreateFrame("ScrollFrame", "CoffingQuestVigilDetScroll", det, "UIPanelScrollFrameTemplate")
        detChild = CreateFrame("Frame", "CoffingQuestVigilDetChild", detScroll)
        detChild:SetSize(10, 10)
        detScroll:SetScrollChild(detChild)
    end
    detScroll:SetParent(det)
    detChild:SetParent(detScroll)
end

local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = {}
    for _, w in ipairs(relocatedWidgets()) do
        local pts = {}
        for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
        _saved[w] = { parent = w:GetParent(), points = pts, shown = w:IsShown() }
    end
end
local function restoreSaved()
    if not _saved then return end
    -- Reparent each relocated widget back onto the (about-to-be-hidden) Vigil frame and
    -- restore its standalone anchors, then EXPLICITLY Hide() it so nothing lingers.
    for _, w in ipairs(relocatedWidgets()) do
        local s = _saved[w]
        if s then
            w:SetParent(s.parent or f)
            w:ClearAllPoints()
            for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
        else
            w:SetParent(f)
        end
        w:Hide()
    end
    if detScroll then detScroll:Hide(); detScroll:SetParent(f) end
    if detChild then detChild:SetParent(f) end
    detTitle:Hide()
    tintDetail(false)
end

-- Lay the controls into the LEFT options pane and the description block into the RIGHT
-- detail pane (parchment). All borderless: the panes paint their own backgrounds.
local function layoutPanes(opt, det)
    snapshot()

    -- LEFT (options, dark): the single action button centered, status line beneath it.
    actionBtn:SetParent(opt); actionBtn:ClearAllPoints()
    actionBtn:SetSize(200, 28)
    actionBtn:SetPoint("TOP", opt, "TOP", 0, -24)
    actionBtn:Show()

    statusFS:SetParent(opt); statusFS:ClearAllPoints()
    statusFS:SetPoint("TOPLEFT", opt, "TOPLEFT", 12, -70)
    statusFS:SetPoint("RIGHT", opt, "RIGHT", -12, 0)
    statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)
    statusFS:Show()

    -- RIGHT (detail, parchment): scroll child holds the whole info block, full wrapped text.
    ensureDetScroll(det)
    detScroll:ClearAllPoints()
    detScroll:SetPoint("TOPLEFT", det, "TOPLEFT", 10, -10)
    detScroll:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -28, 10)
    detScroll:Show()
    local cw = math.max(10, (det:GetWidth() or 240) - 44)
    detChild:SetSize(cw, 10)

    icon:SetParent(detChild); icon:ClearAllPoints()
    icon:SetPoint("TOPLEFT", detChild, "TOPLEFT", 2, 0)
    icon:Show()

    detTitle:SetParent(detChild); detTitle:ClearAllPoints()
    detTitle:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -4)
    detTitle:Show()

    subFS:SetParent(detChild); subFS:ClearAllPoints()
    subFS:SetPoint("TOPLEFT", detTitle, "BOTTOMLEFT", 0, -4)
    subFS:SetWidth(cw - 56); subFS:SetJustifyH("LEFT"); subFS:SetWordWrap(true)
    subFS:Show()

    crest:SetParent(detChild); crest:ClearAllPoints()
    crest:SetPoint("TOPRIGHT", detChild, "TOPRIGHT", -2, -2)
    -- visibility decided by ApplyClassTheme()

    bestFS:SetParent(detChild); bestFS:ClearAllPoints()
    bestFS:SetPoint("TOPLEFT", icon, "BOTTOMLEFT", 0, -14)
    bestFS:SetWidth(cw); bestFS:SetJustifyH("LEFT")
    bestFS:Show()

    runFS:SetParent(detChild); runFS:ClearAllPoints()
    runFS:SetPoint("TOPLEFT", bestFS, "BOTTOMLEFT", 0, -8)
    runFS:SetWidth(cw); runFS:SetJustifyH("LEFT"); runFS:SetWordWrap(true); runFS:SetSpacing(2)
    runFS:Show()

    descFS:SetParent(detChild); descFS:ClearAllPoints()
    descFS:SetPoint("TOPLEFT", runFS, "BOTTOMLEFT", 0, -16)
    descFS:SetWidth(cw); descFS:SetJustifyH("LEFT"); descFS:SetWordWrap(true); descFS:SetSpacing(3)
    descFS:Show()

    -- size the scroll child to its content so the scrollbar engages only on overflow
    local h = 56 + 14 + (bestFS:GetStringHeight() or 14) + 8 + (runFS:GetStringHeight() or 14)
              + 16 + (descFS:GetStringHeight() or 80) + 12
    detChild:SetHeight(math.max(h, 10))

    tintDetail(true)
end

function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close }) end
    self:SetBackdrop(nil)
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
        _embedded = true
    end
    ApplyClassTheme()
    statusFS:SetText(""); Send(CS_STATE, ""); Refresh()
    -- re-measure the scroll child after Refresh() set the dynamic strings
    if _embedded and detChild then
        local h = 56 + 14 + (bestFS:GetStringHeight() or 14) + 8 + (runFS:GetStringHeight() or 14)
                  + 16 + (descFS:GetStringHeight() or 80) + 12
        detChild:SetHeight(math.max(h, 10))
    end
end
function f:LoomRestore()
    if _embedded then
        restoreSaved()
        _embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    if f.SetBackdrop then f:SetBackdrop(STD) end
    ApplyClassTheme()
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleVigil()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFVIGIL1 = "/vigil"
SLASH_COFFVIGIL2 = "/lastvigil"
SlashCmdList["COFFVIGIL"] = CoffingQuest_ToggleVigil

Refresh()
