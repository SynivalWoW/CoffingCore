--[[ CoffingQuest — Vanity Collection panel (native)

     A unified collection view across the three vanity domains, backed by the
     LoomVanity server aggregator (mod-loom) over LoomNet opcode 2006:
       • Companions — the curated battle-pet catalog, owned + unowned
       • Toys       — the curated toybox, owned + unowned
       • Mounts     — your account-wide collected mounts (click to summon)

     Companions/Toys are bought in the Emporium or earned from loot/Manastorm;
     mounts roam account-wide (LoomMounts ledger). This is a read-only collection
     surface — acquisition lives in the Emporium/Bazaar + loot hooks, and item use
     stays in your bags. Embeds in the Loom Hub via LoomHub_GenericEmbed.

     TWO-PANE JOURNAL CONTRACT (2026-06-24):
       LEFT optionsPane (dark, ~38%) = the browsable collection: the three tab
         buttons (Companions/Toys/Mounts), the 5x4 paged card grid, the pager, and
         the statusFS hint line. Cards render borderless; the grid reflows narrower
         to fit the pane.
       RIGHT detailPane (parchment, ~62%) = the progress summary (Companions x/y,
         Toys x/y, Mounts n) PLUS a persistent per-item readout for the selected
         card (name + Collected / Not collected — find in Emporium/Bazaar/loot).
         Parchment text uses dark-ink / deep-gold colors and the whole readout sits
         in a scroll so nothing truncates. Hover still shows the tooltip; clicking a
         card pins it to the right-side readout.
       LoomRestore reparents AND Hide()s every relocated widget so nothing lingers.
]]

if not LoomNet then return end
local CS, SS = LoomNet.CS, LoomNet.SS

-- ── state (from SS 2006) ──────────────────────────────────────────────────────
local comp, toy, mounts = {}, {}, {}     -- comp/toy = { {entry, owned}, ... }; mounts = { spellId, ... }
local counts = { compO = 0, compT = 0, toyO = 0, toyT = 0, mountO = 0 }
local activeTab = "comp"                  -- "comp" | "toy" | "mount"
local page = 1

local GRID_COLS, GRID_ROWS = 5, 4
local GRID_PER = GRID_COLS * GRID_ROWS    -- 20 cells / page
-- standalone /vanity metrics: a narrower 5-wide grid so the left grid and the
-- right detail readout sit side by side inside the 600-wide frame (the same
-- two-pane shape the hub embed enforces).
local CARD_W, CARD_H, CARD_GAP = 70, 62, 6
local GRID_X, GRID_Y = 18, -96

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK      = { 0.16, 0.10, 0.04 }     -- dark brown ink for the parchment
local INK_GOLD = { 0.50, 0.30, 0.05 }     -- deep gold for headers on parchment
local INK_DIM  = { 0.40, 0.28, 0.10 }     -- muted ink for hints on parchment
local LITE      = { 1, 1, 1 }
local LITE_GOLD = { 1, 0.82, 0 }
local LITE_DIM  = { 0.6, 0.6, 0.6 }

local Refresh   -- forward decl

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestVanityFrame", UIParent)
f:SetSize(600, 460)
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

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(36, 36); icon:SetPoint("TOPLEFT", 16, -14)
icon:SetTexture("Interface\\Icons\\INV_Misc_Gem_Variety_01")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Vanity Collection")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- ── grid host (the browsable collection; reparented into optionsPane on embed) ──
local gridHost = CreateFrame("Frame", nil, f)
gridHost:SetPoint("TOPLEFT", 0, 0); gridHost:SetPoint("BOTTOMRIGHT", 0, 0)

local statusFS = gridHost:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
statusFS:SetPoint("BOTTOM", 0, 16); statusFS:SetWidth(560); statusFS:SetJustifyH("CENTER")
statusFS:SetWordWrap(true)

-- ── tabs ──────────────────────────────────────────────────────────────────────
local TABS = { { key = "comp", label = "Companions" }, { key = "toy", label = "Toys" }, { key = "mount", label = "Mounts" } }
local tabButtons = {}
do
    local tx = 16
    for _, t in ipairs(TABS) do
        local b = CreateFrame("Button", nil, gridHost, "UIPanelButtonTemplate")
        b:SetSize(110, 22); b:SetPoint("TOPLEFT", tx, -58)
        b.key = t.key; b:SetText(t.label)
        b:SetScript("OnClick", function(self) activeTab = self.key; page = 1; f.selected = nil; Refresh() end)
        tabButtons[#tabButtons + 1] = b
        tx = tx + 114
    end
end

-- ── grid cards ─────────────────────────────────────────────────────────────────
local cards = {}
for i = 1, GRID_PER do
    local b = CreateFrame("Button", nil, gridHost)
    b:SetSize(CARD_W, CARD_H)

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.30)

    local border = b:CreateTexture(nil, "BACKGROUND")
    border:SetPoint("TOPLEFT", 18, -2); border:SetPoint("TOPRIGHT", -18, -2); border:SetHeight(40)
    border:SetTexture("Interface\\Buttons\\WHITE8X8"); border:Hide(); b.border = border

    local sel = b:CreateTexture(nil, "BORDER")
    sel:SetAllPoints(b); sel:SetTexture("Interface\\Buttons\\WHITE8X8")
    sel:SetVertexColor(0.45, 0.7, 1.0, 0.20); sel:Hide(); b.sel = sel

    local iconTex = b:CreateTexture(nil, "ARTWORK")
    iconTex:SetSize(38, 38); iconTex:SetPoint("TOP", 0, -3)
    iconTex:SetTexCoord(0.07, 0.93, 0.07, 0.93); iconTex:Hide(); b.iconTex = iconTex

    local nameFS = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nameFS:SetPoint("TOPLEFT", 2, -44); nameFS:SetPoint("BOTTOMRIGHT", -2, 2)
    nameFS:SetJustifyH("CENTER"); nameFS:SetJustifyV("TOP"); nameFS:SetWordWrap(true); b.nameFS = nameFS

    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    cards[i] = b
end

-- ── pager ──────────────────────────────────────────────────────────────────────
local prevBtn = CreateFrame("Button", nil, gridHost, "UIPanelButtonTemplate")
prevBtn:SetSize(28, 22); prevBtn:SetText("<")
prevBtn:SetScript("OnClick", function() page = math.max(1, page - 1); Refresh() end)
local nextBtn = CreateFrame("Button", nil, gridHost, "UIPanelButtonTemplate")
nextBtn:SetSize(28, 22); nextBtn:SetPoint("LEFT", prevBtn, "RIGHT", 6, 0); nextBtn:SetText(">")
nextBtn:SetScript("OnClick", function() page = page + 1; Refresh() end)
local pageFS = gridHost:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
pageFS:SetPoint("LEFT", nextBtn, "RIGHT", 10, 0)

-- Reflow the grid (cards + pager) for a given cell size and origin. Called by the
-- standalone layout and again, with narrower cells, when embedded into optionsPane.
local function layoutGrid(cw, ch, gap, ox, oy)
    CARD_W, CARD_H, CARD_GAP, GRID_X, GRID_Y = cw, ch, gap, ox, oy
    for i = 1, GRID_PER do
        local col = (i - 1) % GRID_COLS
        local row = math.floor((i - 1) / GRID_COLS)
        local b = cards[i]
        b:SetSize(cw, ch)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", gridHost, "TOPLEFT", ox + col * (cw + gap), oy - row * (ch + gap))
        b.border:ClearAllPoints()
        b.border:SetPoint("TOPLEFT", b, "TOPLEFT", math.max(6, math.floor(cw * 0.16)), -2)
        b.border:SetPoint("TOPRIGHT", b, "TOPRIGHT", -math.max(6, math.floor(cw * 0.16)), -2)
    end
    local pagerY = oy - GRID_ROWS * (ch + gap) - 4
    prevBtn:ClearAllPoints()
    prevBtn:SetPoint("TOPLEFT", gridHost, "TOPLEFT", ox, pagerY)
end
layoutGrid(CARD_W, CARD_H, CARD_GAP, GRID_X, GRID_Y)

-- ── RIGHT detail pane (parchment): progress summary + selected-card readout ──────
-- Standalone hosts this on the frame (right column); on embed it reparents to the
-- detailPane. FULL wrapped text in a scroll so nothing truncates.
local detail = CreateFrame("Frame", nil, f)
detail:SetPoint("TOPRIGHT", -16, -52); detail:SetSize(180, 380)
local DETAIL_STD_BACKDROP = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 },
}
if detail.SetBackdrop then detail:SetBackdrop(DETAIL_STD_BACKDROP); detail:SetBackdropColor(0, 0, 0, 0.35) end

local DETAIL_PAD = 12
local dScroll = CreateFrame("ScrollFrame", "CoffingQuestVanityDetailScroll", detail, "UIPanelScrollFrameTemplate")
dScroll:SetPoint("TOPLEFT", DETAIL_PAD, -DETAIL_PAD)
dScroll:SetPoint("BOTTOMRIGHT", -DETAIL_PAD - 22, DETAIL_PAD)
local dContent = CreateFrame("Frame", nil, dScroll)
dContent:SetSize(1, 1)
dScroll:SetScrollChild(dContent)

local function detailTextWidth()
    local w = dContent:GetWidth()
    if not w or w < 1 then w = dScroll:GetWidth() or 160 end
    return math.max(w, 1)
end

-- progress summary block
local sumLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
sumLbl:SetPoint("TOPLEFT", 0, 0); sumLbl:SetJustifyH("LEFT"); sumLbl:SetWordWrap(true)
sumLbl:SetText("Collection")
local sumFS = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
sumFS:SetPoint("TOPLEFT", sumLbl, "BOTTOMLEFT", 0, -8); sumFS:SetJustifyH("LEFT"); sumFS:SetWordWrap(true)

-- a divider gap, then the selected-card readout
local selLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
selLbl:SetPoint("TOPLEFT", sumFS, "BOTTOMLEFT", 0, -16); selLbl:SetJustifyH("LEFT"); selLbl:SetText("Selected")
local selName = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
selName:SetPoint("TOPLEFT", selLbl, "BOTTOMLEFT", 0, -4); selName:SetJustifyH("LEFT"); selName:SetWordWrap(true)
local selInfo = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
selInfo:SetPoint("TOPLEFT", selName, "BOTTOMLEFT", 0, -6); selInfo:SetJustifyH("LEFT"); selInfo:SetWordWrap(true)

local function sizeDetailText()
    local w = detailTextWidth()
    sumLbl:SetWidth(w); sumFS:SetWidth(w); selLbl:SetWidth(w); selName:SetWidth(w); selInfo:SetWidth(w)
end

dScroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 1 then dContent:SetWidth(w) end
    sizeDetailText()
end)
if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end

local function fitDetailHeight()
    local top = dContent:GetTop()
    local bottom = selInfo:GetBottom()
    local h = (top and bottom) and ((top - bottom) + 8) or 1
    dContent:SetHeight(math.max(h, 1))
end
dContent:SetScript("OnUpdate", function(self)
    if self._fitPending then self._fitPending = nil; fitDetailHeight() end
end)

-- recolor the parchment vs dark surfaces
local function tintDetail(onParchment)
    local g = onParchment and INK_GOLD or LITE_GOLD
    local n = onParchment and INK or LITE
    local d = onParchment and INK_DIM or LITE_DIM
    sumLbl:SetTextColor(unpack(g)); selLbl:SetTextColor(unpack(g))
    sumFS:SetTextColor(unpack(n)); selName:SetTextColor(unpack(g)); selInfo:SetTextColor(unpack(n))
    statusFS:SetTextColor(unpack(d))
end
tintDetail(false)

-- ── helpers ──────────────────────────────────────────────────────────────────
local function ItemName(entry)
    -- CRASH GATE: GetItemInfo string-derefs + hard-crashes the 3.3.5 client on a server-only custom id.
    -- GetItemIcon is safe on any id; only deref when it resolves. Caller renders "#entry" when nil.
    if not (entry and GetItemIcon and GetItemIcon(entry)) then return nil end
    local n, _, q = GetItemInfo(entry)
    return n, q
end
local function ItemIcon(entry)
    return GetItemIcon and GetItemIcon(entry) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- the list of cells for the active tab; each = { icon, name, owned, kind, id }
local function ActiveList()
    local out = {}
    if activeTab == "mount" then
        for _, sid in ipairs(mounts) do
            local n, _, _, _, _, _, _, _, _, tex = GetSpellInfo(sid)
            out[#out + 1] = { id = sid, kind = "mount", owned = true,
                              name = n or ("Mount " .. sid), icon = tex or "Interface\\Icons\\Ability_Mount_RidingHorse" }
        end
    else
        local src = (activeTab == "comp") and comp or toy
        for _, e in ipairs(src) do
            local n = ItemName(e.entry)
            out[#out + 1] = { id = e.entry, kind = activeTab, owned = e.owned,
                              name = n or ("#" .. e.entry), icon = ItemIcon(e.entry) }
        end
    end
    return out
end

-- Paint the right-side selected-card readout from f.selected (or a prompt when none).
local function paintSelected()
    local d = f.selected
    if not d then
        selName:SetText("")
        selInfo:SetText("Click a card to view its collection status here.")
        dContent._fitPending = true
        return
    end
    selName:SetText(d.name)
    if d.kind == "mount" then
        selInfo:SetText("Mount — collected. Summon it from your Mounts panel; it roams account-wide.")
    elseif d.owned then
        selInfo:SetText("Collected. Use it from your bags.")
    else
        selInfo:SetText("Not collected — find it in the Emporium, Bazaar, or as loot.")
    end
    dContent._fitPending = true
end

function Refresh()
    -- tab highlight
    for _, b in ipairs(tabButtons) do
        if b.key == activeTab then b:LockHighlight() else b:UnlockHighlight() end
    end
    -- progress summary (right pane)
    sumFS:SetText(string.format(
        "Companions  |cffffffff%d/%d|r\nToys  |cffffffff%d/%d|r\nMounts  |cffffffff%d|r",
        counts.compO, counts.compT, counts.toyO, counts.toyT, counts.mountO))

    local list = ActiveList()
    local total = #list
    local maxPage = math.max(1, math.ceil(total / GRID_PER))
    if page > maxPage then page = maxPage end
    if page < 1 then page = 1 end
    local base = (page - 1) * GRID_PER

    for i = 1, GRID_PER do
        local b = cards[i]
        local d = list[base + i]
        if d then
            b.iconTex:SetTexture(d.icon); b.iconTex:SetDesaturated(not d.owned); b.iconTex:Show()
            b.nameFS:SetText(d.name)
            if d.owned then
                b.nameFS:SetTextColor(1, 1, 1)
                b.border:SetVertexColor(0.2, 0.7, 0.2); b.border:SetAlpha(0.18); b.border:Show()
            else
                b.nameFS:SetTextColor(0.5, 0.5, 0.5)
                b.border:Hide()
            end
            b.data = d
            if f.selected and f.selected.kind == d.kind and f.selected.id == d.id then b.sel:Show() else b.sel:Hide() end
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if self.data.kind == "mount" then
                    GameTooltip:SetText(self.data.name, 1, 1, 1)
                    GameTooltip:AddLine("Mount — collected (summon from your Mounts panel)", 0.4, 0.8, 1, true)
                elseif self.data.owned then
                    GameTooltip:SetText(self.data.name, 0.2, 1, 0.2)
                    GameTooltip:AddLine("Collected", 0.4, 0.8, 0.4)
                else
                    GameTooltip:SetText(self.data.name, 0.6, 0.6, 0.6)
                    GameTooltip:AddLine("Not collected — find it in the Emporium, Bazaar, or as loot.", 1, 0.82, 0, true)
                end
                GameTooltip:Show()
            end)
            -- Click pins the card to the persistent right-side readout. (Mount summon
            -- stays in the dedicated Mounts panel — CastSpellByName / CallCompanion are
            -- protected and can't be driven from a tainted addon OnClick.)
            b:SetScript("OnClick", function(self) f.selected = self.data; Refresh() end)
            b:RegisterForClicks("LeftButtonUp")
            b:Show()
        else
            b.data = nil
            b.iconTex:Hide(); b.nameFS:SetText(""); b.border:Hide(); b.sel:Hide()
            b:SetScript("OnEnter", nil)
            b:SetScript("OnClick", nil)
            b:Hide()
        end
    end
    pageFS:SetText(string.format("Page %d / %d", page, maxPage))
    statusFS:SetText("Companions & Toys: buy in the Emporium or earn from loot.  Mounts roam account-wide.")
    paintSelected()
end
f.Refresh = Refresh

-- ── server push ───────────────────────────────────────────────────────────────
LoomNet.on(SS.SEND_VANITY, function(body)
    local head, rest = (body or ""):match("^([^|]*)|(.*)$")
    if head then
        local cO, cT, tO, tT, mO = head:match("(%d+)/(%d+),(%d+)/(%d+),(%d+)")
        counts = { compO = tonumber(cO) or 0, compT = tonumber(cT) or 0,
                   toyO = tonumber(tO) or 0, toyT = tonumber(tT) or 0, mountO = tonumber(mO) or 0 }
    end
    comp, toy, mounts = {}, {}, {}
    for section in (rest or ""):gmatch("([^;]+)") do
        local tag, data = section:match("^(%a):(.*)$")
        if tag == "C" then
            for e, o in data:gmatch("(%d+):(%d+)") do comp[#comp + 1] = { entry = tonumber(e), owned = (o == "1") } end
        elseif tag == "T" then
            for e, o in data:gmatch("(%d+):(%d+)") do toy[#toy + 1] = { entry = tonumber(e), owned = (o == "1") } end
        elseif tag == "M" then
            for s in data:gmatch("(%d+)") do mounts[#mounts + 1] = tonumber(s) end
        end
    end
    Refresh()
end)

local function RequestState() LoomNet.send(CS.REQUEST_VANITY, "") end

f:SetScript("OnShow", function() RequestState(); Refresh() end)

-- item-cache fill can make names resolve a moment after the push; repaint on it.
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:SetScript("OnEvent", function() if f:IsShown() then Refresh() end end)

-- ── Loom Hub embedding ───────────────────────────────────────────────────────
-- Snapshot the standalone parent + anchors of every widget we relocate, so
-- LoomRestore can reparent AND Hide() them and nothing lingers over the next view.
local function relocatedWidgets()
    return { gridHost, detail }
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
    -- remember the standalone grid metrics so we can restore the wide layout
    _saved._grid = { CARD_W, CARD_H, CARD_GAP, GRID_X, GRID_Y }
end

local function restoreSaved()
    if not _saved then return end
    for _, w in ipairs(relocatedWidgets()) do
        local s = _saved[w]
        w:SetParent(s and s.parent or f)
        w:ClearAllPoints()
        if s then for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end end
        w:Hide()
    end
    -- restore the wide standalone grid + parchment-off colors + standalone chrome
    if _saved._grid then layoutGrid(unpack(_saved._grid)) end
    do  -- restore standalone tab row (3 abreast across the top, full width)
        local tx = 16
        for _, b in ipairs(tabButtons) do
            b:SetSize(110, 22); b:ClearAllPoints()
            b:SetPoint("TOPLEFT", gridHost, "TOPLEFT", tx, -58)
            tx = tx + 114
        end
    end
    if detail.SetBackdrop then detail:SetBackdrop(DETAIL_STD_BACKDROP); detail:SetBackdropColor(0, 0, 0, 0.35) end
    statusFS:ClearAllPoints()
    statusFS:SetPoint("BOTTOM", gridHost, "BOTTOM", 0, 16); statusFS:SetWidth(560)
    tintDetail(false)
end

f._embedded = false

-- Reflow into the two panes: the grid host (tabs + 5x4 cards + pager + status hint)
-- fills the narrow dark optionsPane; the detail (progress + selected readout) fills
-- the parchment detailPane.
local function layoutPanes(opt, det)
    snapshot()

    -- LEFT: grid host fills the options pane, borderless.
    gridHost:SetParent(opt); gridHost:ClearAllPoints()
    gridHost:SetPoint("TOPLEFT", opt, "TOPLEFT", 0, 0)
    gridHost:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", 0, 0)

    -- tabs across the top of the narrow pane (smaller, three abreast)
    local paneW = opt:GetWidth(); if not paneW or paneW < 1 then paneW = 340 end
    local tabW = math.max(64, math.floor((paneW - 8 - 2 * 6) / 3))
    local tx = 6
    for _, b in ipairs(tabButtons) do
        b:SetSize(tabW, 20); b:ClearAllPoints()
        b:SetPoint("TOPLEFT", gridHost, "TOPLEFT", tx, -8)
        tx = tx + tabW + 6
    end

    -- reflow the 5x4 grid to fit the narrow pane width
    local gridGap = 4
    local usable = paneW - 12 - (GRID_COLS - 1) * gridGap
    local cw = math.max(40, math.floor(usable / GRID_COLS))
    local ch = math.floor(cw * 1.08)
    layoutGrid(cw, ch, gridGap, 6, -34)

    -- status hint pinned to the bottom of the options pane, wrapped to the pane
    statusFS:ClearAllPoints()
    statusFS:SetPoint("BOTTOMLEFT", gridHost, "BOTTOMLEFT", 6, 8)
    statusFS:SetPoint("BOTTOMRIGHT", gridHost, "BOTTOMRIGHT", -6, 8)
    statusFS:SetWidth(0)

    -- RIGHT: progress + selected readout fill the parchment, borderless + ink text.
    detail:SetParent(det); detail:ClearAllPoints()
    if detail.SetBackdrop then detail:SetBackdrop(nil) end
    detail:SetPoint("TOPLEFT", det, "TOPLEFT", 8, -8)
    detail:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -8, 8)
    tintDetail(true)
    sizeDetailText()
end

function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close }) end
    self:SetBackdrop(nil)
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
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
function CoffingQuest_ToggleVanity()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFVANITY1 = "/vanity"
SLASH_COFFVANITY2 = "/coffvanity"
SlashCmdList["COFFVANITY"] = CoffingQuest_ToggleVanity

DEFAULT_CHAT_FRAME:AddMessage("|cffc94aFFCoffingQuest Vanity|r loaded \226\128\148 /vanity")
