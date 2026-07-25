-- perks2.lua — CoffingQuest Perks panel (the XP-funded replacement for the Worldsoul
-- "Talents" tree UI). Category tabs + a class-filtered, rankable perk list + a detail pane.
-- Static catalog: CoffingQuest_PerkDatabase (PerkDatabase.lua). State/net: CoffingQuest_Perks.
--
-- TWO-PANE JOURNAL CONTRACT (definitive Loom Hub format, user-confirmed 2026-06-24):
--   LEFT optionsPane (dark, ~38%) = EVERY interactive widget, sized to FIT with no overflow:
--     centered category buttons, the scrolling perk LIST, the XP bar, the
--     "Available Perk XP" readout, Respec, the Siphon checkbox, AND the Rank Up button.
--   RIGHT detailPane (parchment, ~62%) = ONLY read-only DESCRIPTIVE info for the LEFT-CLICKED
--     perk: name, current/max rank, per-rank effect, description, capstone. No interactive
--     widget (button/dropdown/slider/editbox/checkbox/tab) may sit on the parchment.
--   Perk rows render BORDERLESS (no per-row box). Standalone /perks keeps a single frame.

local P = CoffingQuest_Perks
local CATS = CoffingQuest_PerkCategories or { "Offensive", "Defensive", "Support", "Utility", "Class", "Misc" }
local DB = CoffingQuest_PerkDatabase or {}

local ROW_H, VISIBLE = 28, 12
local CLASS_FILE_TO_MASK = {
    WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, DEATHKNIGHT = 32,
    SHAMAN = 64, MAGE = 128, WARLOCK = 256, DRUID = 1024,
}
local function myMask()
    local _, file = UnitClass("player")
    return CLASS_FILE_TO_MASK[file or ""] or 0
end
local function visibleToMe(perk)
    return (perk.classMask or 0) == 0 or bit.band(perk.classMask, myMask()) ~= 0
end

local STD = { bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
              edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
              tile = true, tileSize = 16, edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 } }

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK = { 0.16, 0.10, 0.04 }      -- dark brown ink for the parchment
local INK_GOLD = { 0.50, 0.30, 0.05 } -- deep gold for capstone on parchment
local LITE = { 1, 1, 1 }
local LITE_GOLD = { 1, 0.82, 0 }

local function commaize(n)
    n = tostring(n or 0); local k
    repeat n, k = n:gsub("^(%-?%d+)(%d%d%d)", "%1,%2") until k == 0
    return n
end

-- ── frame ─────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestPerksFrame", UIParent)
f:SetSize(940, 600)
f:SetPoint("CENTER")
f:SetFrameStrata("DIALOG")
f:SetBackdrop(STD); f:SetBackdropColor(0.05, 0.06, 0.09, 0.95)
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -14); title:SetText("CoffingQuest Perks")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- ── category tabs ───────────────────────────────────────────────────────────────
local selectedCat = CATS[1]
local catBtns = {}
for i, cat in ipairs(CATS) do
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(96, 22)
    b:SetPoint("TOPLEFT", 16 + (i - 1) * 100, -74)
    b:SetText(cat)
    b:SetScript("OnClick", function() selectedCat = cat; f.selectedPerk = nil; f:Refresh() end)
    catBtns[cat] = b
end

-- ── LEFT options column: perk list + XP + controls ───────────────────────────────
-- listBG hosts the scrolling list. In standalone it carries its own dark backdrop; in
-- embed it goes borderless (the optionsPane paints the dark bg).
local listBG = CreateFrame("Frame", nil, f)
listBG:SetPoint("TOPLEFT", 14, -106); listBG:SetSize(450, ROW_H * VISIBLE + 8)
listBG:SetBackdrop(STD); listBG:SetBackdropColor(0, 0, 0, 0.35)

local scroll = CreateFrame("ScrollFrame", "CoffingQuestPerksScroll", listBG, "FauxScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", 6, -6); scroll:SetPoint("BOTTOMRIGHT", -26, 6)

local rows = {}
local function makeRow(i)
    -- Borderless row: a highlightable button spanning the list width (anchored L/R into
    -- the scroll so it tracks the narrow options pane and never overflows). Name on the
    -- left, a thin rank bar under it, rank text on the right. Rank-UP lives on the
    -- parchment (detail pane) per the contract — no per-row button to crowd the column.
    local r = CreateFrame("Button", nil, listBG)
    r:SetHeight(ROW_H - 2)
    r:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -(i - 1) * ROW_H)
    r:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, -(i - 1) * ROW_H)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints(); r.sel:SetTexture(0.45, 0.7, 1.0, 0.18); r.sel:Hide()

    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetPoint("TOPLEFT", 6, -3); r.name:SetPoint("RIGHT", -42, 0); r.name:SetJustifyH("LEFT")

    r.bar = CreateFrame("StatusBar", nil, r)
    r.bar:SetHeight(6)
    r.bar:SetPoint("BOTTOMLEFT", 6, 3); r.bar:SetPoint("RIGHT", -42, 0)
    r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    r.bar:SetStatusBarColor(0.45, 0.7, 1.0); r.bar:SetMinMaxValues(0, 10)
    r.bar.bg = r.bar:CreateTexture(nil, "BACKGROUND")
    r.bar.bg:SetAllPoints(); r.bar.bg:SetTexture(0, 0, 0, 0.5)

    r.rank = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    r.rank:SetPoint("RIGHT", -6, 0)

    r:SetScript("OnClick", function() f.selectedPerk = r.perk; f:Refresh() end)
    return r
end

-- XP bar + "Available Perk XP" readout (left pane). The bar shows spendable progress
-- toward the next selected rank-up cost when a perk is picked, else committed/lifetime.
local xpBar = CreateFrame("StatusBar", nil, f)
xpBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
xpBar:SetStatusBarColor(0.30, 0.85, 0.45)
xpBar.bg = xpBar:CreateTexture(nil, "BACKGROUND")
xpBar.bg:SetAllPoints(); xpBar.bg:SetTexture(0, 0, 0, 0.5)

local xpAvail = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
xpAvail:SetJustifyH("LEFT")
local xpSub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
xpSub:SetJustifyH("LEFT")

local respec = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
respec:SetSize(110, 22); respec:SetText("Respec (free)")
respec:SetScript("OnClick", function()
    StaticPopupDialogs["COFFPERKS_RESPEC"] = StaticPopupDialogs["COFFPERKS_RESPEC"] or {
        text = "Refund all perk ranks? Your Perk XP is kept.", button1 = YES, button2 = NO,
        OnAccept = function() P.Respec() end, timeout = 0, whileDead = true, hideOnEscape = true,
    }
    StaticPopup_Show("COFFPERKS_RESPEC")
end)

local siphon = CreateFrame("CheckButton", "CoffingQuestPerksSiphon", f, "UICheckButtonTemplate")
siphon:SetSize(22, 22)
_G[siphon:GetName() .. "Text"]:SetText("Siphon 10% XP")
_G[siphon:GetName() .. "Text"]:SetFontObject(GameFontHighlightSmall)
siphon:SetScript("OnClick", function(self) P.SetToggle(self:GetChecked() and true or false) end)

-- standalone anchors for the new XP widgets + controls (re-anchored on embed)
xpBar:SetPoint("TOPLEFT", listBG, "BOTTOMLEFT", 0, -8); xpBar:SetSize(300, 12)
xpAvail:SetPoint("TOPLEFT", xpBar, "BOTTOMLEFT", 0, -4)
xpSub:SetPoint("TOPLEFT", xpAvail, "BOTTOMLEFT", 0, -2)
respec:SetPoint("TOPRIGHT", f, "TOPRIGHT", -24, -42)
siphon:SetPoint("TOPRIGHT", respec, "BOTTOMRIGHT", -86, -6)

-- ── RIGHT detail pane (parchment): descriptive info for the clicked perk ──────────
-- FULL DESCRIPTIONS, NO TRUNCATION: the per-rank effect / description / capstone strings
-- are full sentences. They live in a SCROLLING content child so long perks never clip,
-- and each wrapping FontString is width-anchored with SetWordWrap(true) so the whole text
-- flows onto as many lines as it needs (no MaxLines cut, no manual ellipsis).
local detail = CreateFrame("Frame", nil, f)
detail:SetPoint("TOPLEFT", 478, -106); detail:SetPoint("BOTTOMRIGHT", -16, 16)
detail:SetBackdrop(STD); detail:SetBackdropColor(0, 0, 0, 0.35)

-- Scroll container: read-only text only (the rank-up button now lives on the LEFT options
-- pane per the definitive format). The scroll fills the whole parchment so long descriptive
-- text can overflow and scroll; nothing interactive is reserved at the bottom.
local DETAIL_PAD = 16
local dScroll = CreateFrame("ScrollFrame", "CoffingQuestPerksDetailScroll", detail, "UIPanelScrollFrameTemplate")
dScroll:SetPoint("TOPLEFT", DETAIL_PAD, -DETAIL_PAD)
dScroll:SetPoint("BOTTOMRIGHT", -DETAIL_PAD - 22, DETAIL_PAD + 34)   -- leave room for scrollbar + the Rank Up button (bottom-right)
local dContent = CreateFrame("Frame", nil, dScroll)
dContent:SetSize(1, 1)
dScroll:SetScrollChild(dContent)

-- Width helper: every wrapping FontString must be sized to the content width so its text
-- wraps within the parchment instead of running off / ellipsising.
local function detailTextWidth()
    local w = dContent:GetWidth()
    if not w or w < 1 then w = dScroll:GetWidth() or 360 end
    return math.max(w, 1)
end

local dName = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dName:SetPoint("TOPLEFT", 0, 0); dName:SetJustifyH("LEFT"); dName:SetWordWrap(true)
local dRank = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
dRank:SetPoint("TOPLEFT", dName, "BOTTOMLEFT", 0, -6); dRank:SetJustifyH("LEFT")

-- section: per-rank effect
local dEffLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dEffLbl:SetPoint("TOPLEFT", dRank, "BOTTOMLEFT", 0, -14); dEffLbl:SetText("Per-Rank Effect"); dEffLbl:SetJustifyH("LEFT")
local dPer = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dPer:SetPoint("TOPLEFT", dEffLbl, "BOTTOMLEFT", 0, -4); dPer:SetJustifyH("LEFT"); dPer:SetWordWrap(true)

-- section: description
local dDescLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dDescLbl:SetPoint("TOPLEFT", dPer, "BOTTOMLEFT", 0, -14); dDescLbl:SetText("Description"); dDescLbl:SetJustifyH("LEFT")
local dDesc = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dDesc:SetPoint("TOPLEFT", dDescLbl, "BOTTOMLEFT", 0, -4); dDesc:SetJustifyH("LEFT"); dDesc:SetWordWrap(true)

-- section: capstone
local dCapLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dCapLbl:SetPoint("TOPLEFT", dDesc, "BOTTOMLEFT", 0, -14); dCapLbl:SetText("Capstone (Rank 10)"); dCapLbl:SetJustifyH("LEFT")
local dCap = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dCap:SetPoint("TOPLEFT", dCapLbl, "BOTTOMLEFT", 0, -4); dCap:SetJustifyH("LEFT"); dCap:SetWordWrap(true)

-- Re-apply the wrap width to every multi-line FontString (call after the pane resizes on
-- embed, and on every paint, so wrapping tracks the live parchment width).
local function sizeDetailText()
    local w = detailTextWidth()
    dName:SetWidth(w); dPer:SetWidth(w); dDesc:SetWidth(w); dCap:SetWidth(w)
    dEffLbl:SetWidth(w); dDescLbl:SetWidth(w); dCapLbl:SetWidth(w)
end

-- Keep the scroll child as wide as the scroll viewport (ScrollFrame doesn't size its child
-- horizontally), then re-wrap the text to the new width.
dScroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 1 then dContent:SetWidth(w) end
    sizeDetailText()
end)
if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end

-- Rank Up (user format 2026-07-04): the action button now lives at the BOTTOM-RIGHT of the
-- detail pane, directly under the selected perk's information. Parenting it to `detail` means
-- it travels with the detail container automatically on embed/restore — no separate reparent
-- bookkeeping needed (it's removed from relocatedWidgets/layoutPanes below). paintDetail()
-- shows it only when a perk is selected, so it's absent until you pick one.
local dUp = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
dUp:SetSize(200, 26)
dUp:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", -14, 12)
dUp:SetScript("OnClick", function() if f.selectedPerk then P.RankUp(f.selectedPerk.id) end end)

-- a quiet "select a perk" hint shown when nothing is picked
local dHint = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
dHint:SetPoint("CENTER", 0, 0); dHint:SetText("Left-click a perk to view its details.")

-- The detail text frames recolor for the surface they sit on.
local function tintDetail(onParchment)
    local n, g = (onParchment and INK or LITE), (onParchment and INK_GOLD or LITE_GOLD)
    dName:SetTextColor(unpack(g)); dRank:SetTextColor(unpack(n))
    dPer:SetTextColor(unpack(n)); dDesc:SetTextColor(unpack(n))
    dEffLbl:SetTextColor(unpack(g)); dDescLbl:SetTextColor(unpack(g)); dCapLbl:SetTextColor(unpack(g))
    dCap:SetTextColor(unpack(g)); dHint:SetTextColor(onParchment and 0.4 or 1, onParchment and 0.28 or 0.82, onParchment and 0.1 or 0)
end
tintDetail(false)

-- ── data + refresh ──────────────────────────────────────────────────────────────
local function categoryList(cat)
    local out = {}
    for _, perk in ipairs(DB[cat] or {}) do
        if visibleToMe(perk) then out[#out + 1] = perk end
    end
    table.sort(out, function(a, b) return (a.name or "") < (b.name or "") end)
    return out
end

local function nextCost(perk, rank)
    local xp = perk.xp
    if not xp or rank >= (perk.maxRank or 10) then return nil end
    return xp[rank + 1]
end

-- Lead with the class scope, then the perk's own grounded description (from PerkDatabase's
-- desc field, sourced from COFFINGQUEST_PERKS_CATALOG.md). Falls back to a generic line only
-- for perks that predate the description pass.
local function perkDescription(perk)
    local scope = (perk.classMask or 0) == 0 and "Available to all classes." or "Class perk."
    if perk.desc and perk.desc ~= "" then
        return scope .. "  " .. perk.desc
    end
    return scope .. "  Improves with each rank invested; reaches its full power at the capstone."
end

-- Grow the scroll child to fit the laid-out text so the scrollbar can reach the bottom of
-- a long perk (capstone is the last anchored element).
local function fitDetailHeight()
    local bottom = dContent:GetTop() and dCap:GetBottom()
    local top = dContent:GetTop()
    local h
    if bottom and top then h = (top - bottom) + 8 else h = 1 end
    dContent:SetHeight(math.max(h, 1))
end

local function paintDetail()
    local perk = f.selectedPerk
    if not perk then
        dHint:Show()
        dName:SetText(""); dRank:SetText(""); dPer:SetText(""); dDesc:SetText(""); dCap:SetText("")
        dEffLbl:Hide(); dDescLbl:Hide(); dCapLbl:Hide(); dUp:Hide()
        dContent:SetHeight(1)
        return
    end
    dHint:Hide(); dEffLbl:Show(); dDescLbl:Show(); dCapLbl:Show()
    dCapLbl:SetText(("Capstone (Rank %d)"):format(perk.maxRank or 10))   -- dynamic: 2 for signature grants, 10 otherwise
    sizeDetailText()
    local rank = P.RankOf(perk.id)
    dName:SetText(perk.name or "")
    dRank:SetText(("Rank %d / %d"):format(rank, perk.maxRank or 10))
    dPer:SetText(perk.perRank or "")
    dDesc:SetText(perkDescription(perk))
    dCap:SetText(perk.capstone or "")
    local cost = nextCost(perk, rank)
    if cost then
        dUp:SetText("Rank Up  (" .. commaize(cost) .. " XP)")
        if (P.state.spendable or 0) >= cost then dUp:Enable() else dUp:Disable() end
        dUp:Show()
    else
        dUp:SetText(rank > 0 and "Maxed" or "Unavailable"); dUp:Disable(); dUp:Show()
    end
    -- Defer the content-height fit one frame: FontString GetTop/GetBottom only reflect the
    -- freshly wrapped text after the layout pass, and that's what drives the scrollbar.
    dContent._fitPending = true
end

-- one-shot deferred height fit (runs the frame after a paint so wrapped text is measured)
dContent:SetScript("OnUpdate", function(self)
    if self._fitPending then self._fitPending = nil; fitDetailHeight() end
end)

function f:Refresh()
    -- header / XP readouts
    local sp, lt, cm = P.state.spendable or 0, P.state.lifetime or 0, P.state.committed or 0
    xpAvail:SetText(("Available Perk XP:  |cff8fe3ff%s|r"):format(commaize(sp)))
    xpSub:SetText(("%s earned   /   %s committed"):format(commaize(lt), commaize(cm)))
    siphon:SetChecked(P.state.toggle)

    -- XP bar: progress of spendable toward the SELECTED perk's next rank cost. Deliberately
    -- EMPTY (not prefilled) until a perk is picked — the bar is meaningless without a target
    -- rank cost, so before a selection it reads 0 rather than a spendable-vs-lifetime fill.
    local perk = self.selectedPerk
    local cost = perk and nextCost(perk, P.RankOf(perk.id))
    if cost and cost > 0 then
        xpBar:SetMinMaxValues(0, cost); xpBar:SetValue(math.min(sp, cost))
    else
        xpBar:SetMinMaxValues(0, 1); xpBar:SetValue(0)
    end

    -- tab highlight
    for cat, b in pairs(catBtns) do
        if cat == selectedCat then b:LockHighlight() else b:UnlockHighlight() end
    end

    -- list
    local data = categoryList(selectedCat)
    FauxScrollFrame_Update(scroll, #data, VISIBLE, ROW_H)
    local offset = FauxScrollFrame_GetOffset(scroll)
    for i = 1, VISIBLE do
        local r = rows[i] or makeRow(i); rows[i] = r
        local p = data[i + offset]
        if p then
            local rank = P.RankOf(p.id)
            r.perk = p
            r.name:SetText(p.name)
            r.bar:SetMinMaxValues(0, p.maxRank or 10); r.bar:SetValue(rank)
            r.rank:SetText(("%d/%d"):format(rank, p.maxRank or 10))
            if self.selectedPerk and self.selectedPerk.id == p.id then r.sel:Show() else r.sel:Hide() end
            r:Show()
        else
            r.perk = nil; r:Hide()
        end
    end
    paintDetail()
end

scroll:SetScript("OnVerticalScroll", function(self, off)
    FauxScrollFrame_OnVerticalScroll(self, off, ROW_H, function() f:Refresh() end)
end)
P.OnUpdate(function() if f:IsShown() then f:Refresh() end end)

-- ── Loom Hub embedding + opener ─────────────────────────────────────────────────
-- The COMPLETE set of widgets perks2 relocates into the hub's optionsPane/detailPane on
-- embed. LoomRestore MUST reparent AND hide every one of them, or they linger over the
-- next hub view (the 'Defensive' button + the 'Available Perk XP' readout were bleeding
-- through). Keep this list exhaustive: list/scroll bg, detail container, XP bar, both XP
-- readouts, Respec, the Siphon checkbox, and every category button.
local function relocatedWidgets()
    -- dUp is intentionally NOT here: it's now a child of `detail`, so it moves/hides with the
    -- detail container on embed/restore without separate reparent bookkeeping.
    local t = { listBG, detail, xpBar, xpAvail, xpSub, respec, siphon }
    for _, b in pairs(catBtns) do t[#t + 1] = b end
    return t
end

local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = {}
    local function rec(w)
        local pts = {}
        for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
        _saved[w] = { parent = w:GetParent(), points = pts }
    end
    for _, w in ipairs(relocatedWidgets()) do rec(w) end
    _saved._listBGbd = listBG:GetBackdrop()
    _saved._detailbd = detail:GetBackdrop()
end
local function restoreSaved()
    if not _saved then return end
    -- Reparent each relocated widget back onto the (about-to-be-hidden) Perks frame and
    -- restore its standalone anchors. Then EXPLICITLY Hide() it: even if reparenting is
    -- skipped/partial for any widget, nothing is left shown over the next hub view.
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
    if _saved._listBGbd then listBG:SetBackdrop(_saved._listBGbd); listBG:SetBackdropColor(0, 0, 0, 0.35) end
    if _saved._detailbd then detail:SetBackdrop(_saved._detailbd); detail:SetBackdropColor(0, 0, 0, 0.35) end
    tintDetail(false)
end

f._embedded = false

-- Lay the WHOLE left options column out compactly so it fits the narrow (~38%) dark pane
-- with no overflow:  [centered category buttons] / [perk list] / [XP bar] /
-- [Available Perk XP readout] / [Respec + Siphon].  The right parchment hosts only the
-- borderless detail container.
local function layoutPanes(opt, det)
    snapshot()
    local n = #CATS
    local perRow = math.ceil(n / 2)              -- two centered rows of category buttons
    local BW, BH, GAP = 84, 20, 6                 -- button metrics tuned to ~342px pane
    local rowW = perRow * BW + (perRow - 1) * GAP

    for i, cat in ipairs(CATS) do
        local b = catBtns[cat]
        b:SetParent(opt); b:ClearAllPoints()
        local col = (i - 1) % perRow
        local row = math.floor((i - 1) / perRow)
        b:SetSize(BW, BH)
        -- centered within the pane: TOP anchor + horizontal offset from the row's left edge
        b:SetPoint("TOP", opt, "TOP", -(rowW / 2) + BW / 2 + col * (BW + GAP), -8 - row * (BH + 4))
    end
    local catBlockH = 8 + 2 * BH + 4 + 6          -- height consumed by the two button rows

    -- bottom controls: Respec (right) with Siphon under it, then the XP readouts, then bar.
    respec:SetParent(opt); respec:ClearAllPoints()
    respec:SetSize(104, 20)
    respec:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -10, 10)
    siphon:SetParent(opt); siphon:ClearAllPoints()
    siphon:SetPoint("BOTTOMLEFT", opt, "BOTTOMLEFT", 10, 12)

    xpAvail:SetParent(opt); xpAvail:ClearAllPoints()
    xpAvail:SetPoint("BOTTOMLEFT", siphon, "TOPLEFT", -2, 8)
    xpSub:SetParent(opt); xpSub:ClearAllPoints()
    xpSub:SetPoint("TOPLEFT", xpAvail, "BOTTOMLEFT", 0, -1)
    xpSub:SetPoint("RIGHT", opt, "RIGHT", -10, 0); xpSub:SetJustifyH("LEFT")

    xpBar:SetParent(opt); xpBar:ClearAllPoints()
    xpBar:SetHeight(10)
    xpBar:SetPoint("BOTTOMLEFT", xpAvail, "TOPLEFT", 0, 6)
    xpBar:SetPoint("RIGHT", opt, "RIGHT", -10, 0)

    -- Rank Up now lives at the bottom-right of the DETAIL pane (a child of `detail`, set at
    -- creation) — it is NOT re-anchored here anymore. It travels with `detail` into `det` below.

    -- bottom block height = bar + readouts + controls, so the list stops above it (Rank Up is
    -- no longer on this pane, so its height is not reserved here).
    local bottomBlockH = 8 + 30 + 36 + 6

    -- the perk list fills the middle of the options pane (borderless)
    listBG:SetParent(opt); listBG:ClearAllPoints()
    listBG:SetBackdrop(nil)
    listBG:SetPoint("TOPLEFT", opt, "TOPLEFT", 6, -catBlockH)
    listBG:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -6, bottomBlockH)

    -- DETAIL pane (right/parchment): the detail container fills it, borderless + ink text.
    detail:SetParent(det); detail:ClearAllPoints()
    detail:SetBackdrop(nil)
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
        -- Re-SHOW every relocated widget. A prior LoomRestore Hide()s them all (anti-bleed);
        -- layoutPanes only reparents/anchors, so without this the SECOND open leaves the whole
        -- panel blank ("Perks stops loading after initial opening"). First open worked only
        -- because the widgets were still shown-by-default.
        for _, w in ipairs(relocatedWidgets()) do w:Show() end
        self._embedded = true
    end
    P.RequestState(); self:Refresh()
end
function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    self:SetBackdrop(STD); self:SetBackdropColor(0.05, 0.06, 0.09, 0.95)
end

function CoffingQuest_TogglePerks()
    if f:IsShown() then f:Hide(); return end
    f:Show(); P.RequestState(); f:Refresh()
end

SLASH_COFFPERKS1 = "/perks"
SlashCmdList["COFFPERKS"] = function() CoffingQuest_TogglePerks() end
