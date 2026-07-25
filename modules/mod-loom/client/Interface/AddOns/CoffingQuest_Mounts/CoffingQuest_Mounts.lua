--[[ CoffingQuest — Unlocked Mounts panel (native)

     A clean CoffingQuest-styled grid of the mounts the player KNOWS, read from the
     stock companion API (GetNumCompanions("MOUNT") / GetCompanionInfo("MOUNT", i)).
     Each cell shows the mount's icon + name; clicking a cell SELECTS it (surfacing a
     persistent detail readout on the right) AND summons it via CallCompanion("MOUNT", i).
     The grid is paged so large collections stay readable.

     A GM-ONLY "Grant All Mounts" button sits at the bottom. It is shown only for
     confirmed GMs — using the SAME dev-status signal the CQAdmin soft-gate uses
     (ProjectEbonhold.IsDevAccount, pushed by the server over SS.SEND_DEV_STATUS and
     cached by the Loom addon; utils.IsDevRealm() wraps it), with UnitIsGM() as a
     belt-and-suspenders fallback. The button fires CS.REQUEST_MOUNT_GRANT_ALL over
     the Loom transport (handled by mod-loom's LoomMounts.cpp), which re-checks GM
     server-side and learns every SKILL_MOUNTS spell; the visibility gate is purely
     a convenience. The server reply (SS.SEND_MOUNT_GRANT_ALL_RESULT "1,<count>" |
     "0,<reason>") drives the status line. learnSpell fires COMPANION_LEARNED, so the
     grid below repaints itself.

     TWO-PANE JOURNAL CONTRACT (grid-shop conversion 2026-06-24):
       LEFT optionsPane (dark, ~38%) = the browsable/clickable COLLECTION + CONTROLS:
         the count header, the paged mount icon GRID (reflowed to fewer columns to fit
         the narrow pane), the prev/next pager, and the GM "Grant All Mounts" button.
       RIGHT detailPane (parchment, ~62%) = DESCRIPTIVE info for the SELECTED mount:
         big icon, name, and the spell tooltip text — FULL wrapped text, no truncation,
         in a scrolling child so long descriptions never clip. Parchment uses dark-ink /
         deep-gold colors; standalone-on-dark uses light text.
       Cells render BORDERLESS into the panes. LoomRestore reparents AND Hide()s every
       relocated widget so nothing lingers when switching hub views (perks2.lua pattern).

     Embeds in the Loom Hub via the shared LoomHub_GenericEmbed helper. The mount grid
     is pure client Lua and works with no shim; only the Grant All button needs the Loom
     transport (!LoomShim, an OptionalDep), so it is wired only when present.

     3.3.5 rules: no SetShown / C_Timer / retail-only APIs; OnUpdate-driven polling.
]]

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK      = { 0.16, 0.10, 0.04 }   -- dark brown ink for the parchment
local INK_GOLD = { 0.50, 0.30, 0.05 }   -- deep gold for headings on parchment
local LITE     = { 0.91, 0.89, 0.93 }
local LITE_GOLD = { 1, 0.82, 0 }

-- ── grid geometry ────────────────────────────────────────────────────────────
-- Standalone uses a wide 4x4 grid; the embed reflows to a narrower 2-wide grid that
-- fits the ~38% options pane (see layoutPanes). Both share the same cells[] pool.
local COLS, ROWS = 4, 4
local PER_PAGE   = COLS * ROWS
local CELL_W, CELL_H = 120, 84
local CELL_GAPX, CELL_GAPY = 8, 8
local GRID_X0, GRID_Y0 = 18, -64

-- embed grid metrics (narrow left pane): 2 columns, taller page
local EMBED_COLS, EMBED_ROWS = 2, 8

-- ── state ─────────────────────────────────────────────────────────────────────
local mounts = {}     -- array of { index=, name=, icon=, spellID= } (index into companion list)
local page   = 1

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestMountsFrame", UIParent)
f:SetSize(560, 460)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()
if f.SetBackdrop then
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
end

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(36, 36); icon:SetPoint("TOPLEFT", 16, -14)
icon:SetTexture("Interface\\Icons\\Ability_Mount_RidingHorse")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Unlocked Mounts")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local countFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
countFS:SetPoint("TOPRIGHT", -30, -22)
countFS:SetJustifyH("RIGHT")

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 14)
statusFS:SetWidth(520); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

-- ── grid host ─────────────────────────────────────────────────────────────────
-- All cells live on this container so the WHOLE grid reparents into the options pane
-- in one move (and restores in one move). The pager + count ride along with it.
local gridHost = CreateFrame("Frame", nil, f)
gridHost:SetPoint("TOPLEFT", 0, 0); gridHost:SetPoint("BOTTOMRIGHT", 0, 0)

-- forward declares so cell OnClick can reach selection/paint
local SelectMount

-- ── mount cells ───────────────────────────────────────────────────────────────
local cells = {}
for i = 1, PER_PAGE do
    local b = CreateFrame("Button", nil, gridHost)
    b:SetSize(CELL_W, CELL_H)

    if b.SetBackdrop then
        b:SetBackdrop({
            bgFile   = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12,
            insets   = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        b:SetBackdropColor(0.08, 0.09, 0.12, 0.92)
        b:SetBackdropBorderColor(0.40, 0.34, 0.16, 0.75)
    end

    local img = b:CreateTexture(nil, "ARTWORK")
    img:SetSize(40, 40); img:SetPoint("TOP", 0, -8)
    img:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.img = img

    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("BOTTOMLEFT", 4, 6); fs:SetPoint("BOTTOMRIGHT", -4, 6)
    fs:SetHeight(26); fs:SetJustifyH("CENTER"); fs:SetJustifyV("TOP"); fs:SetWordWrap(true)
    b.fs = fs

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.35)

    -- selection glow (shown for the currently selected cell)
    local sel = b:CreateTexture(nil, "OVERLAY")
    sel:SetAllPoints(b); sel:SetTexture("Interface\\Buttons\\CheckButtonHilight")
    sel:SetBlendMode("ADD"); sel:SetAlpha(0.6); sel:Hide()
    b.sel = sel

    b:SetScript("OnClick", function(self)
        if not self.mountName then return end
        -- SELECT (drives the right-hand detail readout) + summon (nice-to-have)
        if SelectMount then SelectMount(self.mountData) end
        if self.mountIndex and type(CallCompanion) == "function" then
            CallCompanion("MOUNT", self.mountIndex)
        end
    end)
    b:SetScript("OnEnter", function(self)
        if not self.mountName then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.spellID and type(GameTooltip.SetHyperlink) == "function" then
            GameTooltip:SetHyperlink("spell:" .. self.spellID)
        else
            GameTooltip:SetText(self.mountName, 1, 0.82, 0)
        end
        GameTooltip:AddLine("Click to view & summon this mount.", 0.6, 0.8, 0.6, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    cells[i] = b
end

-- ── paging controls ───────────────────────────────────────────────────────────
local prevBtn = CreateFrame("Button", nil, gridHost, "UIPanelButtonTemplate")
prevBtn:SetSize(28, 20)
prevBtn:SetPoint("BOTTOMLEFT", 18, 36)
prevBtn:SetText("<")
prevBtn:SetScript("OnClick", function() page = math.max(1, page - 1); f.Refresh() end)

local nextBtn = CreateFrame("Button", nil, gridHost, "UIPanelButtonTemplate")
nextBtn:SetSize(28, 20)
nextBtn:SetPoint("LEFT", prevBtn, "RIGHT", 4, 0)
nextBtn:SetText(">")
nextBtn:SetScript("OnClick", function() page = page + 1; f.Refresh() end)

local pageFS = gridHost:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
pageFS:SetPoint("LEFT", nextBtn, "RIGHT", 8, 0)

local emptyFS = gridHost:CreateFontString(nil, "OVERLAY", "GameFontDisable")
emptyFS:SetPoint("CENTER", 0, 10)
emptyFS:SetWidth(420); emptyFS:SetJustifyH("CENTER"); emptyFS:SetWordWrap(true)
emptyFS:Hide()

-- ── GM-only "Grant All Mounts" button ─────────────────────────────────────────
-- Visible only for confirmed GMs. We reuse the in-codebase dev-status signal the
-- CQAdmin soft-gate uses (server push -> ProjectEbonhold.IsDevAccount), with the
-- native UnitIsGM() as a fallback. The button fires CS.REQUEST_MOUNT_GRANT_ALL over
-- the Loom transport; mod-loom's LoomMounts.cpp re-checks GM (GetSecurity >=
-- SEC_GAMEMASTER) before learning anything, so a non-GM who somehow fires it gets
-- nothing. !LoomShim is an OptionalDep — the button is only wired when LoomNet is
-- present (the mount grid itself does not need it).
local LoomNet = LoomNet
local CS = LoomNet and LoomNet.CS
local SS = LoomNet and LoomNet.SS

local function IsGM()
    if type(ProjectEbonhold) == "table" and ProjectEbonhold.IsDevAccount == true then
        return true
    end
    if type(utils) == "table" and type(utils.IsDevRealm) == "function" then
        local ok, res = pcall(utils.IsDevRealm)
        if ok and res == true then return true end
    end
    if type(UnitIsGM) == "function" then
        local ok, res = pcall(UnitIsGM, "player")
        if ok and res then return true end
    end
    return false
end

local grantBtn = CreateFrame("Button", nil, gridHost, "UIPanelButtonTemplate")
grantBtn:SetSize(150, 22)
grantBtn:SetPoint("BOTTOMRIGHT", -18, 36)
grantBtn:SetText("Grant All Mounts")
grantBtn:SetScript("OnClick", function()
    if not IsGM() then return end
    if not (LoomNet and CS and CS.REQUEST_MOUNT_GRANT_ALL) then
        statusFS:SetText(Color("ff8080", "Loom transport unavailable \226\128\148 cannot grant mounts."))
        return
    end
    LoomNet.send(CS.REQUEST_MOUNT_GRANT_ALL, "")
    statusFS:SetText(Color("33ff99", "Granting all mounts \226\128\148 they will appear shortly."))
end)
grantBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Grant All Mounts", 1, 0.82, 0)
    GameTooltip:AddLine("GM-only. Learns every mount in the server catalog onto this character.", 0.9, 0.9, 0.9, true)
    GameTooltip:Show()
end)
grantBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
grantBtn:Hide()

local function UpdateGMButton()
    if IsGM() then grantBtn:Show() else grantBtn:Hide() end
end

-- Server reply to CS.REQUEST_MOUNT_GRANT_ALL: "1,<count>" on success, else
-- "0,<reason>" ("perm" = not GM). The learnSpell calls also fire COMPANION_LEARNED,
-- which our event handler turns into a grid refresh, so we only update the status.
if LoomNet and SS and SS.SEND_MOUNT_GRANT_ALL_RESULT then
    LoomNet.on(SS.SEND_MOUNT_GRANT_ALL_RESULT, function(body)
        local ok, rest = tostring(body or ""):match("^(%d+),?(.*)$")
        if ok == "1" then
            statusFS:SetText(Color("33ff99", "Granted all mounts (" .. (rest or "0") .. " new)."))
        else
            local reason = rest or ""
            local msg = (reason == "perm") and "GM only." or ("Grant failed: " .. reason)
            statusFS:SetText(Color("ff8080", msg))
        end
    end)
end

-- ── RIGHT detail pane (parchment): descriptive info for the SELECTED mount ────────
-- FULL TEXT, NO TRUNCATION: the spell tooltip lines are read off the hidden scanner
-- tooltip and laid out as a wrapping FontString in a SCROLLING child so even long
-- mount descriptions flow onto as many lines as they need (no MaxLines, no ellipsis).
local detail = CreateFrame("Frame", nil, f)
detail:SetPoint("TOPLEFT", 478, -64); detail:SetPoint("BOTTOMRIGHT", -16, 16)

local DETAIL_PAD = 14
local dIcon = detail:CreateTexture(nil, "ARTWORK")
dIcon:SetSize(48, 48); dIcon:SetPoint("TOPLEFT", DETAIL_PAD, -DETAIL_PAD)
dIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
dIcon:Hide()

local dName = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dName:SetPoint("TOPLEFT", dIcon, "TOPRIGHT", 10, -4)
dName:SetPoint("RIGHT", detail, "RIGHT", -DETAIL_PAD, 0)
dName:SetJustifyH("LEFT"); dName:SetWordWrap(true)

-- scrolling description region under the header
local dScroll = CreateFrame("ScrollFrame", "CoffingQuestMountsDetailScroll", detail, "UIPanelScrollFrameTemplate")
dScroll:SetPoint("TOPLEFT", DETAIL_PAD, -(DETAIL_PAD + 56))
dScroll:SetPoint("BOTTOMRIGHT", -(DETAIL_PAD + 22), DETAIL_PAD)
local dContent = CreateFrame("Frame", nil, dScroll)
dContent:SetSize(1, 1)
dScroll:SetScrollChild(dContent)

local dDesc = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dDesc:SetPoint("TOPLEFT", 0, 0); dDesc:SetJustifyH("LEFT"); dDesc:SetWordWrap(true)

-- "select a mount" hint shown when nothing is picked
local dHint = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
dHint:SetPoint("CENTER", 0, 0)
dHint:SetText("Click a mount on the left to view its details and summon it.")
dHint:SetWidth(300); dHint:SetJustifyH("CENTER"); dHint:SetWordWrap(true)

-- hidden scanner tooltip used to read a mount spell's full description text
local scanTip = CreateFrame("GameTooltip", "CoffingQuestMountsScanTip", nil, "GameTooltipTemplate")
scanTip:SetOwner(UIParent, "ANCHOR_NONE")

local function spellDescription(spellID)
    if not spellID or type(scanTip.SetHyperlink) ~= "function" then return nil end
    scanTip:ClearLines()
    local ok = pcall(scanTip.SetHyperlink, scanTip, "spell:" .. spellID)
    if not ok then return nil end
    local out = {}
    local nLines = scanTip:NumLines() or 0
    for i = 2, nLines do   -- line 1 is the name (already shown as the heading)
        local fsLine = _G["CoffingQuestMountsScanTipTextLeft" .. i]
        local t = fsLine and fsLine:GetText()
        if t and t ~= "" then out[#out + 1] = t end
    end
    if #out == 0 then return nil end
    return table.concat(out, "\n")
end

local function detailTextWidth()
    local w = dContent:GetWidth()
    if not w or w < 1 then w = dScroll:GetWidth() or 320 end
    return math.max(w, 1)
end

local function sizeDetailText()
    local w = detailTextWidth()
    dDesc:SetWidth(w)
end

dScroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 1 then dContent:SetWidth(w) end
    sizeDetailText()
end)
if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end

-- grow the scroll child to fit the laid-out text so the bar can reach the bottom
local function fitDetailHeight()
    local top, bottom = dContent:GetTop(), dDesc:GetBottom()
    local h = (top and bottom) and ((top - bottom) + 8) or 1
    dContent:SetHeight(math.max(h, 1))
end
dContent:SetScript("OnUpdate", function(self)
    if self._fitPending then self._fitPending = nil; fitDetailHeight() end
end)

-- The detail text recolors for the surface it sits on (parchment ink vs dark light).
local function tintDetail(onParchment)
    local n, g = (onParchment and INK or LITE), (onParchment and INK_GOLD or LITE_GOLD)
    dName:SetTextColor(unpack(g))
    dDesc:SetTextColor(unpack(n))
    dHint:SetTextColor(onParchment and 0.4 or 0.9, onParchment and 0.28 or 0.88, onParchment and 0.1 or 0.93)
end
tintDetail(false)

-- ── selection + detail paint ──────────────────────────────────────────────────
local selectedMount = nil

local function paintDetail()
    local m = selectedMount
    if not m then
        dHint:Show()
        dIcon:Hide(); dName:SetText(""); dDesc:SetText("")
        dContent:SetHeight(1)
        return
    end
    dHint:Hide()
    dIcon:SetTexture(m.icon or "Interface\\Icons\\Ability_Mount_RidingHorse"); dIcon:Show()
    dName:SetText(m.name or "")
    sizeDetailText()
    local desc = spellDescription(m.spellID)
    if not desc or desc == "" then
        desc = "A mount you have learned. Click its tile on the left to summon it."
    end
    dDesc:SetText(desc)
    dContent._fitPending = true
end

-- assigned to the forward-declared upvalue so cell OnClick can call it
SelectMount = function(m)
    selectedMount = m
    paintDetail()
    if f.Refresh then f.Refresh() end
end

-- ── data refresh ──────────────────────────────────────────────────────────────
local function RebuildMounts()
    mounts = {}
    if type(GetNumCompanions) ~= "function" then return end
    local n = GetNumCompanions("MOUNT") or 0
    for i = 1, n do
        -- GetCompanionInfo -> creatureID, creatureName, creatureSpellID, icon, isSummoned
        local _, cname, cspell, cicon = GetCompanionInfo("MOUNT", i)
        mounts[#mounts + 1] = {
            index   = i,
            name    = cname or ("Mount " .. i),
            icon    = cicon or "Interface\\Icons\\Ability_Mount_RidingHorse",
            spellID = cspell,
        }
    end
    table.sort(mounts, function(a, b) return (a.name or "") < (b.name or "") end)
end

-- active grid metrics: wide (standalone) vs narrow (embedded)
local function gridMetrics()
    if f._embedded then
        return EMBED_COLS, EMBED_ROWS, EMBED_COLS * EMBED_ROWS
    end
    return COLS, ROWS, PER_PAGE
end

function f.Refresh()
    UpdateGMButton()

    local cols, rows, perPage = gridMetrics()
    local total  = #mounts
    local maxPage = math.max(1, math.ceil(total / perPage))
    if page > maxPage then page = maxPage end
    if page < 1 then page = 1 end

    countFS:SetText(Color(P.hexGold, total) .. Color(P.hexMuted, " mounts"))
    pageFS:SetText(page .. " / " .. maxPage)

    if total == 0 then
        emptyFS:SetText(Color(P.hexMuted,
            "You don't know any mounts yet. Learn a mount, or use Grant All Mounts (GM) to unlock the full catalog."))
        emptyFS:Show()
    else
        emptyFS:Hide()
    end

    local base = (page - 1) * perPage
    -- keep selection valid against the current list
    local selStillKnown = false
    for i = 1, PER_PAGE do
        local b = cells[i]
        local m = (i <= perPage) and mounts[base + i] or nil
        if m then
            b.img:SetTexture(m.icon)
            b.fs:SetText(m.name)
            b.mountIndex = m.index
            b.mountName  = m.name
            b.spellID    = m.spellID
            b.mountData  = m
            if selectedMount and selectedMount.index == m.index then
                b.sel:Show(); selStillKnown = true
            else
                b.sel:Hide()
            end
            b:Show()
        else
            b.mountIndex = nil; b.mountName = nil; b.spellID = nil; b.mountData = nil
            b.sel:Hide()
            b:Hide()
        end
    end

    if page > 1 then prevBtn:Enable() else prevBtn:Disable() end
    if page < maxPage then nextBtn:Enable() else nextBtn:Disable() end
end

-- (re)lay the cell grid for the active metrics (standalone wide vs embedded narrow)
local function layoutGrid(x0, y0)
    local cols, rows, perPage = gridMetrics()
    for i = 1, PER_PAGE do
        local b = cells[i]
        b:ClearAllPoints()
        if i <= perPage then
            local col = (i - 1) % cols
            local row = math.floor((i - 1) / cols)
            b:SetPoint("TOPLEFT", gridHost, "TOPLEFT",
                       x0 + col * (CELL_W + CELL_GAPX),
                       y0 - row * (CELL_H + CELL_GAPY))
        end
    end
end
layoutGrid(GRID_X0, GRID_Y0)

local function RequestState()
    RebuildMounts()
    -- drop a stale selection if that mount is no longer known
    if selectedMount then
        local found = false
        for _, m in ipairs(mounts) do if m.index == selectedMount.index then found = true; break end end
        if not found then selectedMount = nil end
    end
    f.Refresh()
    paintDetail()
end

-- ── events ────────────────────────────────────────────────────────────────────
-- COMPANION_LEARNED / COMPANION_UNLEARNED / COMPANION_UPDATE fire when the mount
-- list changes (e.g. after a Grant All). Refresh while shown so the grid stays live.
f:RegisterEvent("COMPANION_LEARNED")
f:RegisterEvent("COMPANION_UNLEARNED")
f:RegisterEvent("COMPANION_UPDATE")
f:SetScript("OnEvent", function(self, event)
    if self:IsShown() then RequestState() end
end)

f:SetScript("OnShow", function() statusFS:SetText(""); RequestState() end)

-- ── Loom Hub embedding (two-pane) ─────────────────────────────────────────────
-- Standalone anchors of the relocated widgets are captured once, then restored on
-- LoomRestore. The COMPLETE set of widgets we move into the hub panes: the grid host
-- (carrying every cell + pager + count + Grant All), and the detail container.
local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = {}
    local function rec(w)
        local pts = {}
        for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
        _saved[w] = { parent = w:GetParent(), points = pts }
    end
    rec(gridHost); rec(detail)
    rec(countFS); rec(prevBtn); rec(nextBtn); rec(pageFS); rec(grantBtn)
end
local function restoreSaved()
    if not _saved then return end
    for _, w in ipairs({ gridHost, detail, countFS, prevBtn, nextBtn, pageFS, grantBtn }) do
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
    -- restore standalone wide grid + anchors
    f._embedded = false
    layoutGrid(GRID_X0, GRID_Y0)
    prevBtn:ClearAllPoints(); prevBtn:SetPoint("BOTTOMLEFT", gridHost, "BOTTOMLEFT", 18, 36)
    grantBtn:ClearAllPoints(); grantBtn:SetPoint("BOTTOMRIGHT", gridHost, "BOTTOMRIGHT", -18, 36)
    countFS:ClearAllPoints(); countFS:SetPoint("TOPRIGHT", f, "TOPRIGHT", -30, -22)
    gridHost:Show()   -- standalone host is always shown with the frame
    tintDetail(false)
end

f._embedded = false

-- Lay the LEFT options pane (count header + narrow grid + pager + Grant All) and the
-- RIGHT detail pane (selected-mount readout), both borderless.
local function layoutPanes(opt, det)
    snapshot()

    -- grid host fills the whole options pane; everything inside is anchored to it.
    gridHost:SetParent(opt); gridHost:ClearAllPoints()
    gridHost:SetPoint("TOPLEFT", opt, "TOPLEFT", 0, 0)
    gridHost:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", 0, 0)
    gridHost:Show()

    -- count header (top of the options pane)
    countFS:SetParent(gridHost); countFS:ClearAllPoints()
    countFS:SetPoint("TOPRIGHT", gridHost, "TOPRIGHT", -14, -12)

    -- pager + Grant All along the bottom of the options pane
    prevBtn:SetParent(gridHost); prevBtn:ClearAllPoints()
    prevBtn:SetPoint("BOTTOMLEFT", gridHost, "BOTTOMLEFT", 12, 12)
    grantBtn:SetParent(gridHost); grantBtn:ClearAllPoints()
    grantBtn:SetSize(132, 22)
    grantBtn:SetPoint("BOTTOMRIGHT", gridHost, "BOTTOMRIGHT", -12, 12)

    -- reflow the grid into the narrow pane (2 columns), starting under the header
    f._embedded = true
    layoutGrid(10, -34)

    -- DETAIL pane (right/parchment): the detail container fills it, borderless + ink.
    detail:SetParent(det); detail:ClearAllPoints()
    detail:SetPoint("TOPLEFT", det, "TOPLEFT", 8, -8)
    detail:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -8, 8)
    tintDetail(true)
    sizeDetailText()
end

function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close, extra = { icon } }) end
    if self.SetBackdrop then self:SetBackdrop(nil) end
    if icon then icon:Hide() end
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    statusFS:SetText(""); RequestState()
end
function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    if icon then icon:Show() end
end

-- ── public toggle + slash ─────────────────────────────────────────────────────
function CoffingQuest_ToggleMounts()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFMOUNTS1 = "/mounts"
SLASH_COFFMOUNTS2 = "/coffmounts"
SlashCmdList["COFFMOUNTS"] = CoffingQuest_ToggleMounts

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Mounts") .. " loaded \226\128\148 /mounts")
