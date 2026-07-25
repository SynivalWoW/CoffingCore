-- CoffingQuest_Advancement_Grid :: Grid.lua  (Stage 1+2+3+4 controller)
-- Standalone window "CoffingQuestAdvancementGridFrame" that renders an Ascension-
-- style node grid for ONE advancement category, with live data binding and
-- learn/unlearn actions.
--
-- Data flow mirrors the working CoffingQuest_Advancement panel: request the
-- catalog/known on show, then POLL a light shim-cache signature every 0.4s and
-- rebuild only when it changes (the shim owns the SS opcode parsers; we must NOT
-- re-register them — only one handler per opcode survives).
--
--   STAGE 3 — live data binding (read):
--     * a paged CATEGORY SELECTOR (12-per-page CA.GetCategories() +
--       CA.GetCategoryDisplayInfo, reusing the working panel's pattern) lets the
--       player switch which category the grid shows; switching re-lays-out.
--     * each node's visual state is driven from the shim (Node.SetEntry).
--     * a SUMMARY side strip shows AE/TE held (GetItemCount) + invested
--       (CA.GetGlobalAEInvestment / CA.GetLearnedTE) and per-quality counts/limits
--       (CA.GetQualityInfo / CA.GetQualityLimit).
--     * the 0.4s poll does a cheap STATE refresh (Node.RefreshState per node) when
--       known/rank changes — only re-lays-out when the entry set/category changes.
--
--   STAGE 4 — learn / unlearn actions:
--     * node clicks go through Node.OnClick (learn / shift-unlearn / ctrl-max),
--       gated by CA.CanLearnID / CA.CanUnlearnID, with failure reasons surfaced in
--       the status strip via N.SetStatusSink.
--     * GameTooltip on hover via Node.OnEnter.
--
--   STAGE 5 — hub embed:
--     * f:LoomEmbed(host) / f:LoomRestore() reparent the grid into the Loom Hub
--       content host (no second window) and grow the hub window to
--       f.preferredHubSize on dock, restoring its prior size on undock. The hub's
--       "Advancement" row points at this frame (CoffingQuestAdvancementGridFrame).
--
-- ── DELIBERATE COEXISTENCE: SS 2102 (SEND_ADV_ACTION_RESULT) ──────────────────
-- We DO NOT register SS.SEND_ADV_ACTION_RESULT in this grid. LoomNet.on keeps a
-- SINGLE handler per opcode, and the shim (!LoomShim/advancement.lua) plus the
-- working CoffingQuest_Advancement list panel already own that opcode (they
-- re-request known on the server's reply). Registering it here would clobber
-- theirs. Instead this grid relies on the existing 0.4s shim-cache poll to
-- reflect the result after the server replies — the intended coexistence design.
--
-- ── FIT-TO-VIEWPORT (no scroll / no pan) ─────────────────────────────────────
-- Unlike the Worldsoul skill tree, this grid shows the WHOLE current category at
-- once: there is NO scrolling and NO panning. The Canvas is parented to a plain
-- container Frame ("Viewport") and a single uniform fit SCALE is applied to the
-- Canvas so the entire content bounding-box fits inside the viewport:
--     fit = min(viewW/contentW, viewH/contentH), clamped to a MAX of 1.0
-- (we only ever shrink to fit — never upscale a small category beyond natural
-- size). Canvas:SetScale(fit) is 3.3.5-safe and mouse clicks still register
-- because UIParent's effective-scale chain accounts for the canvas scale.
--
-- The content is also CENTERED in the viewport on BOTH axes at every scale. The
-- Canvas CENTER is anchored to the Viewport CENTER (so SetScale pivots about the
-- viewport center), and ONE shared node-space offset (dx,dy) is applied to EVERY
-- placement — nodes, branch SEGMENTS and branch LINES — so the content's
-- bounding-box center lands on the canvas center. dx,dy are IDENTICAL for nodes
-- and lines (alignment-critical): see RebuildLayout for the derivation.
--
-- 3.3.5 rules: no CreateLine, no SetAtlas (CQAdv_SetAtlas only), no retail
-- mixins/atlas/Enum; plain container Frame (NO SetClipsChildren — not in 3.3.5);
-- schedule via OnUpdate not C_Timer.After; pcall-guarded reads.

if not (LoomNet and LoomAdv and C_CharacterAdvancement) then return end

local CA = C_CharacterAdvancement
local CS, SS = LoomNet.CS, LoomNet.SS
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }

local Layout = CQAdvLayout
local Branch = CQAdvBranch
local Node   = CQAdvNode
local Pool   = CQAdvPool

local ITEM_AE, ITEM_TE = 1278048, 1278049
local CAT_ROWS  = 12   -- categories per page (matches the working panel)
local CAT_ROW_H = 18
local QUAL_ROWS = 8

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestAdvancementGridFrame", UIParent)
f:SetSize(820, 540)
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

-- Ascension advancement backdrop: cover the stock DialogBox fill with Ascension's own
-- painted panel (assets\Interface\CharacterAdvancement\CharacterAdvancementBackgrounds, atlas
-- key "ca-background"). The DialogBox EDGE stays as the border. Sits on BACKGROUND(1), below
-- the Viewport/Canvas child frames that hold the nodes, so nodes overlay it.
do
    local caBg = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    caBg:SetPoint("TOPLEFT", f, "TOPLEFT", 11, -12)
    caBg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 11)
    if CQAdv_SetAtlas and CQAdvAtlas and CQAdvAtlas["ca-background"] then
        CQAdv_SetAtlas(caBg, "ca-background")
    else
        caBg:SetTexture(0.06, 0.05, 0.08, 0.92)   -- dark fallback if the Ascension art is absent
    end
    f.caBg = caBg
end

-- title + close + status
local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", f, "TOP", 0, -14)
title:SetText("|cff" .. (P.hexGold or "ffc94a") .. "Advancement Grid|r")

local catFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
catFS:SetPoint("TOP", title, "BOTTOM", 0, -2)

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 16)
statusFS:SetWidth(540); statusFS:SetJustifyH("LEFT"); statusFS:SetWordWrap(true)

-- Stage 4: route node action failures/notices into the status strip.
Node.SetStatusSink(function(msg) statusFS:SetText(msg) end)

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)

-- "Full View" pop-out button: shown ONLY while embedded in the Loom Hub. Clicking
-- it pops the grid out into a large standalone window and closes the hub, so a
-- dense category is readable at full size instead of shrunk to fit the hub area.
local fullBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
fullBtn:SetSize(104, 20)
fullBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -12)
fullBtn:SetText("Full View")
fullBtn:SetFrameLevel(f:GetFrameLevel() + 10)
fullBtn:Hide()
fullBtn:SetScript("OnClick", function() f:PopOutFull() end)
fullBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Open the full-size Advancement window")
    GameTooltip:AddLine("Closes the Loom Hub and shows every node at full size.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end)
fullBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- ── layout state ─────────────────────────────────────────────────────────────
local catList    = {}    -- sorted category ids (CA.GetCategories())
local catCounts  = {}    -- [cat] = { known = n, total = n }
local catPage    = 1
local currentCat = nil
-- Talents | Spells filter (R2-12 in-game request: split the grid by node type using the
-- server-streamed is_talent flag, exposed as CA.IsTalentID). "talents" shows talent nodes,
-- "spells" shows ability/spell nodes. Default to talents (the headline of the panel).
local gridFilter = "talents"   -- "talents" | "spells"
local function EntryMatchesFilter(e)
    if not e or e.ID == nil then return true end
    local isTalent = CA.IsTalentID and CA.IsTalentID(e.ID)
    if gridFilter == "talents" then return isTalent == true end
    if gridFilter == "spells"  then return not isTalent end
    return true
end

-- ── Category selector column (paged, 12-per-page; working-panel pattern) ──────
local CAT_X = 18
local catHdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
catHdr:SetPoint("TOPLEFT", CAT_X, -52)
catHdr:SetText("|cff" .. (P.hexGold or "ffc94a") .. "Categories|r")

local function MakeCatRow(width)
    local b = CreateFrame("Button", nil, f)
    b:SetSize(width, CAT_ROW_H)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.35)
    local sel = b:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints(b); sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    sel:SetBlendMode("ADD"); sel:SetVertexColor(1, 0.82, 0); sel:SetAlpha(0); b.sel = sel
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", 4, 0); fs:SetPoint("RIGHT", -4, 0); fs:SetJustifyH("LEFT"); b.fs = fs
    return b
end

local catRows = {}
local RebuildLayout, RefreshCats  -- forward decls
for i = 1, CAT_ROWS do
    local b = MakeCatRow(132)
    b:SetPoint("TOPLEFT", CAT_X, -72 - (i - 1) * CAT_ROW_H)
    b:SetScript("OnClick", function(self)
        if self.cat and self.cat ~= currentCat then
            currentCat = self.cat
            statusFS:SetText("")
            -- Pull this category's FULL entry set on demand (boot only ships a
            -- capped first-paint of the global set); the additive reply merges in
            -- and the 0.4s poll re-lays-out when the entry count for it grows.
            if LoomAdv.RequestCategory then LoomAdv.RequestCategory(self.cat) end
            RebuildLayout()      -- category change → full relayout
        end
    end)
    catRows[i] = b
end

local catPrev = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
catPrev:SetSize(28, 18); catPrev:SetPoint("TOPLEFT", CAT_X, -72 - CAT_ROWS * CAT_ROW_H - 2)
catPrev:SetText("<")
catPrev:SetScript("OnClick", function() catPage = math.max(1, catPage - 1); RefreshCats() end)
local catNext = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
catNext:SetSize(28, 18); catNext:SetPoint("LEFT", catPrev, "RIGHT", 4, 0)
catNext:SetText(">")
catNext:SetScript("OnClick", function() catPage = catPage + 1; RefreshCats() end)
local catPageFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
catPageFS:SetPoint("LEFT", catNext, "RIGHT", 6, 0)

-- ── Talents | Spells type filter (two buttons, R2-12) ─────────────────────────
local filterBtns = {}
local function SetGridFilter(which)
    gridFilter = which
    for key, b in pairs(filterBtns) do
        b.sel:SetAlpha(key == which and 0.6 or 0)
    end
    catPage = 1
    RefreshCats()        -- recount per the active type
    RebuildLayout()      -- repaint the grid with only the matching nodes
end
local function MakeFilterBtn(key, label, xOff)
    local b = CreateFrame("Button", nil, f)
    b:SetSize(64, 20)
    b:SetPoint("TOPLEFT", CAT_X + xOff, -50)
    local sel = b:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints(b); sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    sel:SetBlendMode("ADD"); sel:SetVertexColor(1, 0.82, 0); sel:SetAlpha(0); b.sel = sel
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.25)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetAllPoints(b); fs:SetText(label)
    b:SetScript("OnClick", function() SetGridFilter(key) end)
    filterBtns[key] = b
    return b
end
MakeFilterBtn("talents", "Talents", 0)
MakeFilterBtn("spells",  "Spells",  68)
filterBtns[gridFilter].sel:SetAlpha(0.6)   -- reflect the default (talents) as selected
-- push the Categories header down so the filter buttons sit above it
catHdr:ClearAllPoints()
catHdr:SetPoint("TOPLEFT", CAT_X, -72)
for i = 1, CAT_ROWS do
    catRows[i]:ClearAllPoints()
    catRows[i]:SetPoint("TOPLEFT", CAT_X, -92 - (i - 1) * CAT_ROW_H)
end
catPrev:ClearAllPoints(); catPrev:SetPoint("TOPLEFT", CAT_X, -92 - CAT_ROWS * CAT_ROW_H - 2)

-- ── Summary side strip (right edge) ───────────────────────────────────────────
local SUM_X = -28
local sumHdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
sumHdr:SetPoint("TOPRIGHT", SUM_X, -52)
sumHdr:SetJustifyH("RIGHT")
sumHdr:SetText("|cff" .. (P.hexFrost or "4cc2ff") .. "Summary|r")

local aeVal = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
aeVal:SetPoint("TOPRIGHT", SUM_X, -72); aeVal:SetJustifyH("RIGHT")
local teVal = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
teVal:SetPoint("TOPRIGHT", SUM_X, -88); teVal:SetJustifyH("RIGHT")

local learnedHdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
learnedHdr:SetPoint("TOPRIGHT", SUM_X, -112); learnedHdr:SetJustifyH("RIGHT")
learnedHdr:SetText("|cff" .. (P.hexGold or "ffc94a") .. "Learned by quality|r")

local qualFS = {}
for i = 1, QUAL_ROWS do
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPRIGHT", SUM_X, -128 - (i - 1) * 16); fs:SetJustifyH("RIGHT")
    fs:Hide()
    qualFS[i] = fs
end

local totalFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
totalFS:SetPoint("TOPRIGHT", SUM_X, -128 - QUAL_ROWS * 16 - 6); totalFS:SetJustifyH("RIGHT")

-- RefreshSummary(): recompute the currency + per-quality strip. Cheap; called from
-- the poll AND on bag updates.
local function RefreshSummary()
    local aeHeld, teHeld = GetItemCount(ITEM_AE), GetItemCount(ITEM_TE)
    local aeInv, teInv = 0, 0
    pcall(function() aeInv = CA.GetGlobalAEInvestment() or 0 end)
    pcall(function() teInv = CA.GetLearnedTE() or 0 end)
    aeVal:SetText(string.format("|cff%sAE|r |cffffffff%d|r  |cff%sinv %d|r",
        P.hexGold or "ffc94a", aeHeld, P.hexMuted or "7a7280", aeInv))
    teVal:SetText(string.format("|cff%sTE|r |cffffffff%d|r  |cff%sinv %d|r",
        P.hexFrost or "4cc2ff", teHeld, P.hexMuted or "7a7280", teInv))

    -- per-quality counts / limits (mirrors the working panel)
    local known = LoomAdv.Known()
    local qc, totalKnown = {}, 0
    for id in pairs(known) do
        local e = LoomAdv.GetEntry(id)
        if e then qc[e.Quality] = (qc[e.Quality] or 0) + 1; totalKnown = totalKnown + 1 end
    end
    local qids = {}
    for q in pairs(qc) do qids[#qids + 1] = q end
    table.sort(qids)
    for i = 1, QUAL_ROWS do
        local fs = qualFS[i]
        local q = qids[i]
        if q then
            local qname, r, g, b = CA.GetQualityInfo(q)
            local lim = CA.GetQualityLimit(q)
            fs:SetText(string.format("%s: %d%s", qname or ("Quality " .. q), qc[q],
                (lim and lim > 0) and ("/" .. lim) or ""))
            fs:SetTextColor(r or 1, g or 1, b or 1)
            fs:Show()
        else
            fs:Hide()
        end
    end
    totalFS:SetText("Total learned: |cffffffff" .. totalKnown .. "|r")
end

-- RefreshCats(): rebuild the category counts + paged selector buttons.
RefreshCats = function()
    catList = {}
    pcall(function() catList = CA.GetCategories() or {} end)

    -- per-category known/total counts (working-panel pattern)
    catCounts = {}
    local known = LoomAdv.Known()
    for id, e in pairs(LoomAdv.Entries()) do
        if EntryMatchesFilter(e) then          -- count only nodes of the active type
            local c = catCounts[e.Category]
            if not c then c = { known = 0, total = 0 }; catCounts[e.Category] = c end
            c.total = c.total + 1
            if known[id] then c.known = c.known + 1 end
        end
    end

    -- keep currentCat valid
    local found = false
    for _, cid in ipairs(catList) do if cid == currentCat then found = true; break end end
    if not found then currentCat = catList[1] end

    local maxPage = math.max(1, math.ceil(#catList / CAT_ROWS))
    if catPage > maxPage then catPage = maxPage end
    catPageFS:SetText(catPage .. "/" .. maxPage)
    for i = 1, CAT_ROWS do
        local b = catRows[i]
        local cid = catList[(catPage - 1) * CAT_ROWS + i]
        if cid then
            local cname = CA.GetCategoryDisplayInfo(cid) or ("Category " .. cid)
            local cnt = catCounts[cid] or { known = 0, total = 0 }
            b.fs:SetText(cname .. "  |cff" .. (P.hexMuted or "7a7280") ..
                cnt.known .. "/" .. cnt.total .. "|r")
            b.cat = cid
            b.sel:SetAlpha(cid == currentCat and 0.5 or 0)
            b:Show()
        else
            b:Hide(); b.cat = nil
        end
    end
end

-- ── fit-to-viewport container (plain Frame + centered Canvas child) ──────────
-- The Viewport occupies the same rect the old ScrollFrame did (TOPLEFT
-- GRID_LEFT,-52 / BOTTOMRIGHT -150,40), but it is a plain container Frame — no
-- ScrollFrame, no scroll child, no pan. The Canvas is a fixed-size frame whose
-- CENTER is pinned to the Viewport CENTER so Canvas:SetScale(fit) shrinks the
-- content about the viewport center. No clipping API is used (the fit guarantees
-- content never overflows the viewport, and SetClipsChildren does not exist in
-- 3.3.5).
local GRID_LEFT = CAT_X + 132 + 16   -- right of the category column
local Viewport = CreateFrame("Frame", "CQAdvGridViewport", f)
Viewport:SetPoint("TOPLEFT", GRID_LEFT, -52)
Viewport:SetPoint("BOTTOMRIGHT", -150, 40)   -- leave room for the summary strip

-- Fixed, content-independent canvas. Its size is large enough to hold any
-- category at natural (1.0) scale; centering math anchors content to its own
-- center, so the absolute size only needs to be "big enough" and constant. We
-- pin CENTER->CENTER so SetScale pivots about the viewport center.
local CANVAS_W, CANVAS_H = 2000, 2000
local Canvas = CreateFrame("Frame", "CQAdvGridCanvas", Viewport)
Canvas:SetSize(CANVAS_W, CANVAS_H)
Canvas:SetPoint("CENTER", Viewport, "CENTER", 0, 0)

-- ── pools ────────────────────────────────────────────────────────────────────
local nodePool = Pool.New(function(i) return Node.Build(i, Canvas) end)
local segPool  = Pool.New(function() return Branch.NewSegment(Canvas) end)
local linePool = Pool.New(function() return Branch.NewLine(Canvas) end,
                          function(en) Branch.HideLine(en) end)

-- Every placement (nodes / segments / lines) is anchored relative to the Canvas
-- TOP-center in the SAME node-space coordinate system (x symmetric around 0, y
-- positive top-down). A single shared offset (dx,dy) — computed per category in
-- RebuildLayout — is added to every placement so the content's bounding-box
-- center lands on the canvas center; the canvas center is in turn pinned to the
-- viewport center (above), so the content ends up centered in the viewport.

-- ── connection topology (CLIENT-DERIVED, DECORATIVE ONLY) ─────────────────────
-- The server emits NO authored links today (LoomAdvancement.cpp serializes no L|
-- lines, so entry.ConnectedNodes is always empty). These connection lines are
-- therefore CLIENT-DERIVED and purely VISUAL: learning is NOT gated on them (see
-- the free-pick decouple in !LoomShim/advancement.lua and the Stage-4 note above).
--
-- Topology rule (client-derived): each node links UP to the nearest occupied node
-- exactly one Row above it, preferring the same Column then an adjacent Column.
-- This produces a readable tree-ish lattice from the real Row/Column data without
-- any server round-trip. The router (Layout.GetConnectionOrder) then L-routes each
-- parent->child pair against the collision map.
--
-- FUTURE HOOK: if/when a server "authored topology" pass lands (a links table +
-- L| emission), flip USE_SERVER_LINKS to true — the shim already parses L| into
-- entry.ConnectedNodes, and BuildLinks will consume that real topology instead.
local USE_SERVER_LINKS = false   -- server emits no L| yet; keep client-derived

-- BuildLinks(entryList, filled) -> { {parent=e, child=e}, ... }
-- filled is the Layout.BuildFilled cell index (filled[col0][row] = entry).
local function BuildLinks(entryList, filled)
    local links = {}

    if USE_SERVER_LINKS then
        -- Authored topology path (inert until the server emits L|). Each entry's
        -- ConnectedNodes lists peer entry IDs; draw a link to every connected node
        -- that is also on THIS page (present in the entry set).
        local present = {}
        for _, e in ipairs(entryList) do present[e.ID] = e end
        local seen = {}
        for _, e in ipairs(entryList) do
            for _, nid in ipairs(e.ConnectedNodes or {}) do
                local other = present[nid]
                if other then
                    local key = (e.ID < nid) and (e.ID .. ":" .. nid) or (nid .. ":" .. e.ID)
                    if not seen[key] then
                        seen[key] = true
                        links[#links + 1] = { parent = other, child = e }
                    end
                end
            end
        end
        return links
    end

    -- Client-derived (decorative) topology: link UP one Row, same/adjacent Column.
    for _, e in ipairs(entryList) do
        local c0, r = Layout.NodePos(e)
        local target = nil
        for _, dc in ipairs({ 0, -1, 1 }) do
            local col = filled[c0 + dc]
            if col and col[r - 1] then target = col[r - 1]; break end
        end
        if target then links[#links + 1] = { parent = target, child = e } end
    end
    return links
end

RebuildLayout = function()
    nodePool:Reset()
    segPool:Reset()
    linePool:Reset()

    RefreshCats()
    RefreshSummary()

    if #catList == 0 then
        catFS:SetText("|cff" .. (P.hexMuted or "7a7280") .. "Waiting for catalog...|r")
        nodePool:Release(); segPool:Release(); linePool:Release()
        return
    end

    -- Ensure the category being laid out has had its FULL entry set pulled. The
    -- initial currentCat (RefreshCats picks catList[1]) and any poll-driven switch
    -- route through here, so a single guarded request covers every entry path.
    if currentCat and LoomAdv.RequestCategory then LoomAdv.RequestCategory(currentCat) end

    local catName = "Category " .. tostring(currentCat)
    pcall(function()
        local nm = CA.GetCategoryDisplayInfo(currentCat)
        if nm then catName = nm end
    end)
    catFS:SetText("|cff" .. (P.hexFrost or "4cc2ff") .. catName .. "|r")

    -- collect entries for the current category
    pcall(function() CA.SetFilteredEntriesByCategory(currentCat) end)
    local count = 0
    pcall(function() count = CA.GetNumFilteredEntriesByCategory(currentCat) or 0 end)

    local entryList = {}
    for i = 1, count do
        local e
        pcall(function() e = CA.GetFilteredEntryAtIndexByCategory(currentCat, i) end)
        if e and EntryMatchesFilter(e) then entryList[#entryList + 1] = e end
    end

    if #entryList == 0 then
        catFS:SetText("|cff" .. (P.hexMuted or "7a7280") .. catName .. " (no entries)|r")
        nodePool:Release(); segPool:Release(); linePool:Release()
        statusFS:SetText("")
        return
    end

    -- FilledNodes[col0][row]=entry: shared collision/placement index (Layout owns
    -- the canonical cell math now, so routing and node placement agree on keys).
    local filled = Layout.BuildFilled(entryList)

    -- ── FIT + CENTER MATH (shared by nodes, segments AND lines) ───────────────
    -- Content bounds in node-space: x is symmetric around the canvas top-center;
    -- y is positive, growing downward. NODE_HALF pads the bounds by half a node so
    -- the node art (28px) is fully inside the fit, not just the node CENTERS.
    local minX, maxX, minY, maxY = Layout.ComputeBounds(entryList)
    local NODE_HALF = 18   -- ~half node + ring slop, in node-space px
    local contentW = (maxX - minX) + NODE_HALF * 2
    local contentH = (maxY - minY) + NODE_HALF * 2

    -- viewport size (use 1 as a floor to avoid divide-by-zero before first layout)
    local viewW = math.max(1, Viewport:GetWidth() or 0)
    local viewH = math.max(1, Viewport:GetHeight() or 0)

    -- single uniform fit scale, clamped to MAX 1.0 (only shrink, never upscale).
    local fit = math.min(viewW / contentW, viewH / contentH)
    if fit > 1 then fit = 1 end
    if fit <= 0 then fit = 1 end
    Canvas:SetScale(fit)
    f._lastFit = fit

    -- Shared node-space offset (dx,dy): place the content bounding-box CENTER on
    -- the canvas center. The canvas CENTER is pinned to the viewport CENTER, so
    -- this also centers the content in the viewport (at every scale).
    --   * Node center X (canvas) = canvasCenterX + (x + dx). The content X-center
    --     is (minX+maxX)/2; to put it on canvasCenterX → dx = -((minX+maxX)/2).
    --   * Node center Y (canvas) = canvasTop - (y + dy). The canvas vertical
    --     center is CANVAS_H/2 below the top, so we want the content Y-center
    --     ((minY+maxY)/2) + dy = CANVAS_H/2 → dy = CANVAS_H/2 - (minY+maxY)/2.
    -- dx,dy are applied IDENTICALLY to nodes and lines (in node-space), guaranteeing
    -- pixel alignment after the uniform SetScale (which scales them together).
    local dx = -((minX + maxX) / 2)
    local dy = (CANVAS_H / 2) - ((minY + maxY) / 2)

    -- 1) draw connection segments FIRST (BACKGROUND), so nodes overlay them.
    --    Lines are client-derived + DECORATIVE only (learning is not gated on them).
    local links = BuildLinks(entryList, filled)
    for _, lk in ipairs(links) do
        local pc, pr = Layout.NodePos(lk.parent)
        local cc, cr = Layout.NodePos(lk.child)
        local order = Layout.GetConnectionOrder(filled, pc, pr, cc, cr)
        if order then
            local curC, curR = pc, pr
            for _, step in ipairs(order) do
                if step.direction == "left"  then curC = curC - 1
                elseif step.direction == "right" then curC = curC + 1
                elseif step.direction == "up"    then curR = curR - 1
                elseif step.direction == "down"  then curR = curR + 1 end
                local lx, lay = Layout.LinePos(curC, curR)
                -- LinePos' anchorY already NEGATES node-space y, so a +dy shift in
                -- node-space becomes -dy here; the x shift is +dx (same as nodes).
                local tex = segPool:Acquire()
                Branch.SetSegmentAtlas(tex, Branch.SegmentAtlasFor(step), lx + dx, lay - dy)
            end
        else
            local _, _, px, py = Layout.NodePos(lk.parent)
            local _, _, cx, cy = Layout.NodePos(lk.child)
            -- ConfigureLineTop takes node-space x,y (it negates y internally), so
            -- we shift both ends by the SAME (dx,dy) the nodes use.
            local entry = linePool:Acquire()
            Branch.ConfigureLineTop(entry, px + dx, py + dy, cx + dx, cy + dy, 3)
        end
    end

    -- 2) draw nodes on top (same shared dx,dy as the lines above)
    for _, e in ipairs(entryList) do
        local _, _, x, y = Layout.NodePos(e)
        local btn = nodePool:Acquire()
        Node.SetEntry(btn, e, x + dx, y + dy)
    end

    -- hide unused tails
    nodePool:Release()
    segPool:Release()
    linePool:Release()

    statusFS:SetText("|cff" .. (P.hexMuted or "7a7280") .. #entryList ..
        " nodes \226\128\148 fit to view|r")
end

-- RefreshStates(): cheap per-node state refresh (NO relayout). Walks the live
-- pooled nodes and re-reads known/rank/locked. Used by the 0.4s poll when only
-- the known/rank signature changed (entry set/category unchanged).
local function RefreshStates()
    for i = 1, nodePool.used do
        local btn = nodePool.items[i]
        if btn then Node.RefreshState(btn) end
    end
    RefreshSummary()
    RefreshCats()
end

-- EVENT-DRIVEN fast path: the shim fires CA.OnKnownChanged the instant known[]
-- changes — both on an optimistic local learn and on the authoritative server
-- push (SS.SEND_ADV_KNOWN). Refresh node state immediately so the clicked node
-- updates with no visible lag. The 0.4s OnUpdate poll below is KEPT as a fallback
-- (e.g. if the grid mounts before the shim, or an event is missed). Only repaint
-- when shown to avoid wasted work while hidden.
if CA.RegisterKnownChanged then
    CA.RegisterKnownChanged(function()
        if f:IsShown() then RefreshStates() end
    end)
end

-- ── server traffic ───────────────────────────────────────────────────────────
local function RequestState(force)
    if force or next(LoomAdv.Entries()) == nil then
        LoomNet.send(CS.REQUEST_ADV_CATALOG, "")
    end
    LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
end

-- ── re-fit on viewport resize ─────────────────────────────────────────────────
-- The grid is embedded into the Loom Hub at a different size than the standalone
-- window, and the hub window can be resized. When the Viewport's rect changes we
-- must re-fit (rescale + recenter). A full RebuildLayout is the simplest correct
-- path (it recomputes fit + dx,dy and re-places everything); we guard against
-- re-entrancy and zero-size so an OnSizeChanged storm cannot thrash every frame.
local refitting = false
local function RefitToViewport()
    if refitting then return end
    if not f:IsShown() then return end
    local w, h = Viewport:GetWidth() or 0, Viewport:GetHeight() or 0
    if w < 2 or h < 2 then return end            -- ignore degenerate/zero sizes
    if not currentCat then return end            -- nothing laid out yet
    refitting = true
    RebuildLayout()                              -- recomputes fit + dx,dy + places
    refitting = false
end
Viewport:SetScript("OnSizeChanged", RefitToViewport)

-- ── OnUpdate: 0.4s signature poll (no pan/scroll anymore) ─────────────────────
-- The poll distinguishes two kinds of change via a composite signature:
--   * entry/category signature changed (catalog grew, category switched elsewhere)
--       → full RebuildLayout()
--   * only the known/rank signature changed (a learn/unlearn landed)
--       → cheap RefreshStates() (state only; no relayout), as the spec requires.
local pollAcc, lastEntrySig, lastKnownSig = 0, nil, nil
f:SetScript("OnUpdate", function(_, dt)
    if not UIParent:IsShown() then return end
    if ProjectEbonhold_IsClosing then return end
    dt = math.min(dt, 0.1)   -- alt-tab safety

    -- 0.4s shim-cache signature poll
    pollAcc = pollAcc + dt
    if pollAcc < 0.4 then return end
    pollAcc = 0

    local ec, kc, rsum = 0, 0, 0
    local ok = pcall(function()
        for _ in pairs(LoomAdv.Entries()) do ec = ec + 1 end
        for _, k in pairs(LoomAdv.Known()) do kc = kc + 1; rsum = rsum + (k.rank or 0) end
    end)
    if not ok then return end

    local entrySig = ec .. ":" .. tostring(currentCat)
    local knownSig = kc .. ":" .. rsum
    if entrySig ~= lastEntrySig then
        -- catalog/category changed → full relayout
        lastEntrySig = entrySig
        lastKnownSig = knownSig
        RebuildLayout()
    elseif knownSig ~= lastKnownSig then
        -- only known/rank changed → cheap state refresh (no relayout)
        lastKnownSig = knownSig
        RefreshStates()
    end
end)

f:SetScript("OnShow", function()
    statusFS:SetText("")
    lastEntrySig = nil; lastKnownSig = nil   -- force a rebuild on next poll tick
    RequestState(false)
    RebuildLayout()
end)

f:SetScript("OnHide", function()
    nodePool:HideAll()
    segPool:HideAll()
    linePool:HideAll()
end)

-- bag changes update the essence counts (AE/TE are real items)
f:RegisterEvent("BAG_UPDATE")
f:SetScript("OnEvent", function(_, e) if e == "BAG_UPDATE" and f:IsShown() then RefreshSummary() end end)

-- ── Loom Hub embedding (S5) — DEFINITIVE TWO-PANE FORMAT ──────────────────────
-- Definitive Loom Hub rule (user-confirmed, non-negotiable): the LEFT pane
-- (host.optionsPane, dark) holds EVERY interactive element, and the RIGHT pane
-- (host.detailPane, parchment) holds ONLY read-only content. For this tree panel:
--   * LEFT  (optionsPane): the Talents|Spells filter buttons, the paged Categories
--     column + its <,> pager, the clickable node GRID (Viewport+Canvas — each node
--     Button learns/refunds), and the "Full View" pop-out button. ALL interactive.
--   * RIGHT (detailPane, parchment): the read-only Summary strip (sumHdr, AE/TE
--     currency, learned-by-quality rows, total) and the read-only status line.
-- NOTHING interactive ever lands on the parchment. f itself fills the whole content
-- host as a transparent container; the two host panes (shown by LoomHub) supply the
-- dark/parchment book backgrounds, and we reparent each widget onto the correct pane.
-- LoomRestore reparents every relocated widget back to f and restores its standalone
-- anchor so nothing lingers on the panes after undock.
f.preferredHubSize = { w = 960, h = 660 }   -- match the hub's two-pane footprint

-- The set of interactive widgets relocated into optionsPane (LEFT) and the set of
-- read-only widgets relocated into detailPane (RIGHT). Captured once so LoomRestore
-- can re-parent + re-anchor every one of them with no lingering frames.
local LEFT_WIDGETS  = { Viewport, fullBtn, catHdr, catPrev, catNext, catPageFS }
for _, b in ipairs(catRows) do LEFT_WIDGETS[#LEFT_WIDGETS + 1] = b end
for _, b in pairs(filterBtns) do LEFT_WIDGETS[#LEFT_WIDGETS + 1] = b end
local RIGHT_WIDGETS = { sumHdr, aeVal, teVal, learnedHdr, totalFS, statusFS }
for _, fs in ipairs(qualFS) do RIGHT_WIDGETS[#RIGHT_WIDGETS + 1] = fs end

-- snapshot the standalone anchors of every relocatable widget once, so LoomRestore
-- can put each one back exactly where it started.
local function SnapshotStandalonePoints()
    if f._standaloneSaved then return end
    f._standaloneSaved = {}
    local all = {}
    for _, w in ipairs(LEFT_WIDGETS)  do all[#all + 1] = w end
    for _, w in ipairs(RIGHT_WIDGETS) do all[#all + 1] = w end
    for _, w in ipairs(all) do
        local pts = {}
        for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
        f._standaloneSaved[w] = pts
    end
end

function f:LoomEmbed(host)
    if not host then return end
    SnapshotStandalonePoints()
    if not self._loomSaved then
        self._loomSaved = {
            parent   = self:GetParent(),
            strata   = self:GetFrameStrata(),
            w = self:GetWidth(), h = self:GetHeight(),
            movable  = self:IsMovable(),
            backdrop = (self.GetBackdrop and self:GetBackdrop()) or nil,
            points   = {},
        }
        for i = 1, self:GetNumPoints() do self._loomSaved.points[i] = { self:GetPoint(i) } end
    end
    self.loomEmbedded = true

    -- Grow the hub window to fit the grid, remembering its prior size so we can
    -- shrink it back when this system is undocked.
    local hub = _G.LoomHubFrame
    if hub and self.preferredHubSize then
        if not self._hubSizeSaved then
            self._hubSizeSaved = { w = hub:GetWidth(), h = hub:GetHeight() }
        end
        if hub:GetWidth() < self.preferredHubSize.w then hub:SetWidth(self.preferredHubSize.w) end
        if hub:GetHeight() < self.preferredHubSize.h then hub:SetHeight(self.preferredHubSize.h) end
    end

    -- f is a transparent full-host container; the two panes (shown by LoomHub) draw
    -- the dark/parchment backgrounds and host the relocated widgets.
    self:SetParent(host)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    self:SetMovable(false)
    if self.SetToplevel then self:SetToplevel(false) end
    self:SetFrameStrata(host:GetFrameStrata())
    if self.SetBackdrop then self:SetBackdrop(nil) end   -- panes frame the content
    title:Hide(); close:Hide()                            -- hub supplies title + close

    local opt, det = host.optionsPane, host.detailPane
    if opt then opt:Show() end
    if det then det:Show() end
    self._loomOpt, self._loomDet = opt, det

    -- ── LEFT pane (optionsPane): ALL interactive widgets ─────────────────────
    -- Layout inside optionsPane: filter buttons across the top, the Categories
    -- column down the left, and the clickable node grid (Viewport) filling the
    -- rest. The Full View button sits at the pane's bottom.
    if opt then
        local OPT_PAD = 10
        -- filter buttons (top row)
        if filterBtns.talents then
            filterBtns.talents:SetParent(opt); filterBtns.talents:ClearAllPoints()
            filterBtns.talents:SetPoint("TOPLEFT", opt, "TOPLEFT", OPT_PAD, -OPT_PAD)
        end
        if filterBtns.spells then
            filterBtns.spells:SetParent(opt); filterBtns.spells:ClearAllPoints()
            filterBtns.spells:SetPoint("LEFT", filterBtns.talents, "RIGHT", 4, 0)
        end
        -- Categories header + rows + pager (left column of the pane)
        catHdr:SetParent(opt); catHdr:ClearAllPoints()
        catHdr:SetPoint("TOPLEFT", opt, "TOPLEFT", OPT_PAD, -OPT_PAD - 26)
        for i = 1, CAT_ROWS do
            local b = catRows[i]
            b:SetParent(opt); b:ClearAllPoints()
            b:SetPoint("TOPLEFT", opt, "TOPLEFT", OPT_PAD, -OPT_PAD - 46 - (i - 1) * CAT_ROW_H)
        end
        catPrev:SetParent(opt); catPrev:ClearAllPoints()
        catPrev:SetPoint("TOPLEFT", opt, "TOPLEFT", OPT_PAD, -OPT_PAD - 48 - CAT_ROWS * CAT_ROW_H)
        catNext:SetParent(opt); catNext:ClearAllPoints()
        catNext:SetPoint("LEFT", catPrev, "RIGHT", 4, 0)
        catPageFS:SetParent(opt); catPageFS:ClearAllPoints()
        catPageFS:SetPoint("LEFT", catNext, "RIGHT", 6, 0)
        -- Full View button (bottom of the pane)
        fullBtn:SetParent(opt); fullBtn:ClearAllPoints()
        fullBtn:SetPoint("BOTTOMLEFT", opt, "BOTTOMLEFT", OPT_PAD, OPT_PAD)
        fullBtn:SetFrameLevel(opt:GetFrameLevel() + 10)
        fullBtn:Show()
        -- the clickable node grid fills the rest of the pane (right of the
        -- Categories column, above the Full View button). fit-to-view rescales it.
        Viewport:SetParent(opt); Viewport:ClearAllPoints()
        Viewport:SetPoint("TOPLEFT", opt, "TOPLEFT", OPT_PAD + 150, -OPT_PAD - 26)
        Viewport:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -OPT_PAD, OPT_PAD + 24)
    end

    -- ── RIGHT pane (detailPane, parchment): ONLY read-only content ───────────
    -- Summary strip down the top, then the status line at the bottom. All are
    -- read-only FontStrings; descriptions wrap full (no truncation).
    if det then
        local DET_PAD = 12
        sumHdr:SetParent(det); sumHdr:ClearAllPoints()
        sumHdr:SetPoint("TOPLEFT", det, "TOPLEFT", DET_PAD, -DET_PAD)
        sumHdr:SetJustifyH("LEFT")
        aeVal:SetParent(det); aeVal:ClearAllPoints()
        aeVal:SetPoint("TOPLEFT", det, "TOPLEFT", DET_PAD, -DET_PAD - 20); aeVal:SetJustifyH("LEFT")
        teVal:SetParent(det); teVal:ClearAllPoints()
        teVal:SetPoint("TOPLEFT", det, "TOPLEFT", DET_PAD, -DET_PAD - 36); teVal:SetJustifyH("LEFT")
        learnedHdr:SetParent(det); learnedHdr:ClearAllPoints()
        learnedHdr:SetPoint("TOPLEFT", det, "TOPLEFT", DET_PAD, -DET_PAD - 60); learnedHdr:SetJustifyH("LEFT")
        for i = 1, QUAL_ROWS do
            local fs = qualFS[i]
            fs:SetParent(det); fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", det, "TOPLEFT", DET_PAD, -DET_PAD - 76 - (i - 1) * 16); fs:SetJustifyH("LEFT")
        end
        totalFS:SetParent(det); totalFS:ClearAllPoints()
        totalFS:SetPoint("TOPLEFT", det, "TOPLEFT", DET_PAD, -DET_PAD - 76 - QUAL_ROWS * 16 - 6)
        totalFS:SetJustifyH("LEFT")
        statusFS:SetParent(det); statusFS:ClearAllPoints()
        statusFS:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", DET_PAD, DET_PAD)
        statusFS:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -DET_PAD, DET_PAD)
        statusFS:SetJustifyH("LEFT"); statusFS:SetWordWrap(true)
    end

    self:Show()   -- OnShow refreshes + RebuildLayout against the embedded panes
end

function f:LoomRestore()
    self.loomEmbedded = false
    local s = self._loomSaved
    title:Show(); close:Show()
    fullBtn:Hide()   -- standalone IS the full view; no pop-out button needed there

    -- Re-parent every relocated widget back to f and restore its standalone anchor
    -- so NOTHING lingers on the (now-hidden) panes.
    local saved = self._standaloneSaved
    local function Restore(w)
        w:SetParent(f); w:ClearAllPoints()
        local pts = saved and saved[w]
        if pts and pts[1] then
            for _, p in ipairs(pts) do w:SetPoint(unpack(p)) end
        end
    end
    for _, w in ipairs(LEFT_WIDGETS)  do Restore(w) end
    for _, w in ipairs(RIGHT_WIDGETS) do Restore(w) end
    statusFS:SetWidth(540); statusFS:SetJustifyH("LEFT"); statusFS:SetWordWrap(true)
    fullBtn:SetFrameLevel(f:GetFrameLevel() + 10)

    -- hide the panes we revealed for the embed (so a later full-host panel is clean)
    if self._loomOpt then self._loomOpt:Hide() end
    if self._loomDet then self._loomDet:Hide() end
    self._loomOpt, self._loomDet = nil, nil

    -- shrink the hub window back to whatever it was before we grew it
    local hub = _G.LoomHubFrame
    if hub and self._hubSizeSaved then
        hub:SetWidth(self._hubSizeSaved.w)
        hub:SetHeight(self._hubSizeSaved.h)
        self._hubSizeSaved = nil
    end

    self:SetParent((s and s.parent) or UIParent)
    self:ClearAllPoints()
    if s and s.points and s.points[1] then
        for _, p in ipairs(s.points) do self:SetPoint(unpack(p)) end
    else
        self:SetPoint("CENTER")
    end
    if s then
        self:SetWidth(s.w); self:SetHeight(s.h)
        self:SetFrameStrata(s.strata or "HIGH")
        self:SetMovable(s.movable)
    end
    if self.SetToplevel then self:SetToplevel(false) end
    if self.SetBackdrop then
        self:SetBackdrop((s and s.backdrop) or {
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 11, right = 12, top = 12, bottom = 11 },
        })
    end
    self:Hide()
end

-- ── "Full View" pop-out (S5b) ─────────────────────────────────────────────────
-- For a dense category the embedded fit-to-view shrinks icons. The Full View
-- button pops the grid OUT of the hub into a large standalone window (a big
-- fraction of the screen, so fit-to-view there keeps icons readable) and CLOSES
-- the Loom Hub. We lean on the hub's own OnHide → UndockCurrent → LoomRestore to
-- perform the undock, then just enlarge + show; closing the full window hides it
-- and the hub is reopened normally afterwards.
local FULL_SCREEN_FRACTION = 0.92
function f:PopOutFull()
    local hub = _G.LoomHubFrame
    if hub and hub:IsShown() then
        hub:Hide()             -- OnHide → UndockCurrent → self:LoomRestore() undocks us
    elseif self.loomEmbedded then
        self:LoomRestore()     -- not in a visible hub; undock directly
    end

    -- enlarge to a big centered standalone window; OnShow/OnSizeChanged re-fit it
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    local w = math.max(820, math.min(sw - 40, sw * FULL_SCREEN_FRACTION))
    local h = math.max(540, math.min(sh - 40, sh * FULL_SCREEN_FRACTION))
    self:ClearAllPoints()
    self:SetPoint("CENTER")
    self:SetSize(w, h)
    self:SetMovable(true)
    if self.SetToplevel then self:SetToplevel(true) end
    self:Show()
end

-- ── public toggle + slash ─────────────────────────────────────────────────────
function CoffingQuest_ToggleAdvancementGrid()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_CQADVGRID1 = "/advgrid"
SlashCmdList["CQADVGRID"] = CoffingQuest_ToggleAdvancementGrid

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest|r Advancement Grid loaded \226\128\148 /advgrid")
