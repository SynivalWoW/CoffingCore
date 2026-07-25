--[[ CoffingQuest — Character Advancement panel (native)

     A CoffingQuest-styled front-end for the LoomAdvancement server (mod-loom),
     speaking through the shim's data layer (!LoomShim/advancement.lua):
     that layer caches the ability catalog + this character's known state from
     LoomNet opcodes 2100-2106 and exposes C_CharacterAdvancement / LoomAdv.
     This panel consumes those caches (no wire re-parsing) and acts through
     LoomAdv.Learn / C_CharacterAdvancement.UnlearnID.

     Currencies are real items: Ability Essence 1278048, Talent Essence 1278049.
     Embeds in the Loom Hub via the shared LoomHub_GenericEmbed helper.

     NOTE — LoomNet.on keeps ONE handler per opcode, and the shim already owns
     the SS 2100/2101 catalog/known parsers, so this panel must NOT re-register
     those: it polls the shim cache for changes instead. SS 2102 (action result)
     is re-registered here with the shim's one-line behavior replicated.
]]

if not (LoomNet and LoomAdv and C_CharacterAdvancement) then return end
local CA = C_CharacterAdvancement
local CS, SS = LoomNet.CS, LoomNet.SS
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }

local ITEM_AE, ITEM_TE = 1278048, 1278049

local CAT_ROWS  = 12
local ROW_H     = 18
local QUAL_ROWS = 8

-- R2-4 — paged node view: each talent tree's node list renders as a fixed
-- 10-row x 5-column grid of compact cells (50 nodes per page) that fits the
-- panel, replacing the old full faux-scroll view. Cells fill column-major
-- (down, then right) so the quality/name sort still reads top-to-bottom.
local NODE_ROWS      = 10
local NODE_COLS      = 5
local NODES_PER_PAGE = NODE_ROWS * NODE_COLS    -- 50
local NODE_W         = 82                       -- cell width; 5 columns + gaps fit the panel
local NODE_GAP_X     = 4
local NODE_X0        = 152                      -- grid left edge (the old list column)
local NODE_Y0        = -74                      -- grid top edge

-- R2-5 — two-tab split: the single mixed listing is now "Talents" / "Spells".
-- Routing: the server's per-entry is_talent flag wins whenever it is set; until
-- the talent-flagging migration lands (is_talent is 0 everywhere today) the
-- stock 3.3.5 spec-tree categories (Survival 2 .. Unholy 27) fall back to the
-- Talents tab by category id, so the panel renders correctly against BOTH the
-- current catalog and the deduped/flagged one. Everything else (Tab 0/1,
-- General1 28, Ascension custom 31-94) is Spells.
local TAB_TALENTS, TAB_SPELLS = "talents", "spells"
local STOCK_TALENT_CATS = {}
for c = 2, 27 do STOCK_TALENT_CATS[c] = true end

-- ── view state (data lives in the shim cache) ────────────────────────────────
local catList   = {}    -- sorted category ids (filtered to the active tab)
local catCounts = {}    -- [cat] = { known, total, talents, spells } (talents/spells = cached entry split)
local catPage   = { [TAB_TALENTS] = 1, [TAB_SPELLS] = 1 }
local activeTab = TAB_TALENTS
local selCat    = nil
local lastSel   = {}    -- [tab] = last selected category, restored on tab switch
local entryList = {}    -- sorted entry ids for selCat on the active tab
local nodePage  = {}    -- [tab .. ":" .. cat] = current node page (clamped per tree in Refresh)

-- ── helpers ──────────────────────────────────────────────────────────────────
local function QualityColor(qID)
    local _, r, g, b = CA.GetQualityInfo(qID)
    return r or 1, g or 1, b or 1
end

local function RankOf(id)
    local k = LoomAdv.Known()[id]
    return k and k.rank or 0
end

local function CostText(e)
    local parts = {}
    if (e.AECost or 0) > 0 then parts[#parts + 1] = e.AECost .. " AE" end
    if (e.TECost or 0) > 0 then parts[#parts + 1] = e.TECost .. " TE" end
    if (e.CPCost or 0) > 0 then parts[#parts + 1] = e.CPCost .. " CP" end
    if #parts == 0 then return "|cff" .. P.hexMuted .. "free|r" end
    return "|cff" .. P.hexMuted .. table.concat(parts, " ") .. "|r"
end

-- Tab classification (see the R2-5 note above): server flag first, stock
-- spec-tree category fallback second.
local function IsTalentEntry(e)
    return (e.IsTalent or STOCK_TALENT_CATS[e.Category]) and true or false
end

-- Does this category belong on this tab? Cached entries are the best evidence
-- (a mixed category would show on both tabs); a category whose entries have
-- not streamed in yet (per-category fetch) routes by the stock-set fallback so
-- it stays visible and clickable.
local function CatOnTab(cid, tab)
    local c = catCounts[cid]
    if c and c.total > 0 then
        if tab == TAB_TALENTS then return c.talents > 0 end
        return c.spells > 0
    end
    if tab == TAB_TALENTS then return STOCK_TALENT_CATS[cid] == true end
    return not STOCK_TALENT_CATS[cid]
end

-- Node-page state is kept per tab+tree, so each tab pages independently and
-- flipping back to a tree lands on the page you left.
local function PageKey() return activeTab .. ":" .. (selCat or 0) end

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestAdvancementFrame", UIParent)
f:SetSize(750, 460)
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
icon:SetTexture("Interface\\Icons\\Spell_Arcane_Arcane01")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Character Advancement")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local curFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
curFS:SetPoint("TOPRIGHT", -30, -20)
curFS:SetJustifyH("RIGHT")

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 14)
statusFS:SetWidth(710); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

local function ColumnHeader(text, x)
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetPoint("TOPLEFT", x, -56)
    h:SetText(text)
    return h
end
ColumnHeader("|cff" .. P.hexGold .. "Categories|r", 18)
ColumnHeader("|cff" .. P.hexFrost .. "Summary|r", 588)

-- R2-5 — the old "Abilities" column header is now the Talents/Spells toggle.
-- Each tab filters BOTH the category list and the node grid; selection and
-- page state are remembered per tab.
local tabButtons = {}
local function SetTab(tab)
    if tab == activeTab then return end
    lastSel[activeTab] = selCat
    activeTab = tab
    selCat = lastSel[tab]
    f.RebuildCats(); f.RebuildEntries(); f.Refresh()
end
local function MakeTab(label, tab, x)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(66, 20)
    b:SetPoint("TOPLEFT", x, -50)
    b.label = label
    b:SetText(label)
    b:SetScript("OnClick", function() SetTab(tab) end)
    tabButtons[tab] = b
    return b
end
MakeTab("Talents", TAB_TALENTS, NODE_X0)
MakeTab("Spells",  TAB_SPELLS,  NODE_X0 + 70)

-- generic selectable row button
local function MakeRow(width)
    local b = CreateFrame("Button", nil, f)
    b:SetSize(width, ROW_H)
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

-- ── Categories column ────────────────────────────────────────────────────────
local catRows = {}
for i = 1, CAT_ROWS do
    local b = MakeRow(128)
    b:SetPoint("TOPLEFT", 16, -74 - (i - 1) * ROW_H)
    b:SetScript("OnClick", function(self)
        if self.cat then
            selCat = self.cat
            f.RebuildEntries()
            f.Refresh()
        end
    end)
    catRows[i] = b
end
local catPrev = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
catPrev:SetSize(28, 18); catPrev:SetPoint("TOPLEFT", 16, -74 - CAT_ROWS * ROW_H - 2)
catPrev:SetText("<")
catPrev:SetScript("OnClick", function() catPage[activeTab] = math.max(1, catPage[activeTab] - 1); f.Refresh() end)
local catNext = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
catNext:SetSize(28, 18); catNext:SetPoint("LEFT", catPrev, "RIGHT", 4, 0)
catNext:SetText(">")
catNext:SetScript("OnClick", function() catPage[activeTab] = catPage[activeTab] + 1; f.Refresh() end)
local catPageFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
catPageFS:SetPoint("LEFT", catNext, "RIGHT", 6, 0)

-- ── Abilities column (paged 10x5 node grid) ──────────────────────────────────
local gridArea = CreateFrame("Frame", nil, f)
gridArea:SetPoint("TOPLEFT", NODE_X0, NODE_Y0)
gridArea:SetSize(NODE_COLS * NODE_W + (NODE_COLS - 1) * NODE_GAP_X, NODE_ROWS * ROW_H)
gridArea:EnableMouseWheel(true)

-- Step the current tree's page. The lower bound clamps here; the upper bound
-- clamps against that tree's page count in Refresh (clamp is per tab+tree).
local function FlipPage(step)
    if not selCat then return end
    local key = PageKey()
    local p = (nodePage[key] or 1) + step
    if p < 1 then p = 1 end
    nodePage[key] = p
    f.Refresh()
end
gridArea:SetScript("OnMouseWheel", function(_, delta) FlipPage(-delta) end)

local function RowClick(self)
    local id = self.entry
    if not id then return end
    local e = LoomAdv.GetEntry(id)
    if not e then return end
    if IsShiftKeyDown() then
        local ok, why = CA.CanUnlearnID(id)
        if not ok then
            statusFS:SetText("|cffff8080" .. (why or "Cannot unlearn.") .. "|r")
            return
        end
        CA.UnlearnID(id)
        statusFS:SetText("|cff" .. P.hexFrost .. "Unlearning " .. (e.Name or id) .. "...|r")
    else
        local ok, why = LoomAdv.CanLearn(id)
        if not ok then
            statusFS:SetText("|cffff8080" .. (why or "Cannot learn.") .. "|r")
            return
        end
        LoomAdv.Learn(id)
        statusFS:SetText("|cff" .. P.hexFrost .. "Learning " .. (e.Name or id) .. "...|r")
    end
end

local function RowEnter(self)
    local id = self.entry
    if not id then return end
    local e = LoomAdv.GetEntry(id)
    if not e then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local spell = e.Spells and e.Spells[1]
    if spell and GetSpellInfo(spell) then
        GameTooltip:SetHyperlink("spell:" .. spell)
    else
        local r, g, b = QualityColor(e.Quality)
        GameTooltip:SetText(e.Name or ("Entry " .. id), r, g, b)
    end
    local rank = RankOf(id)
    GameTooltip:AddLine(string.format("Rank %d/%d", rank, e.MaxRank or 1), 1, 1, 1)
    local k = LoomAdv.Known()[id]
    if k and k.locked then GameTooltip:AddLine("Locked", 0.48, 0.45, 0.5) end
    GameTooltip:AddLine(CostText(e))
    GameTooltip:AddLine("Click to learn" .. (rank > 0 and " — Shift-click to unlearn" or ""),
        0.3, 0.76, 1)
    GameTooltip:Show()
end

local nodeCells = {}
for i = 1, NODES_PER_PAGE do
    local col = math.floor((i - 1) / NODE_ROWS)
    local row = (i - 1) - col * NODE_ROWS
    local b = MakeRow(NODE_W)
    b:SetPoint("TOPLEFT", NODE_X0 + col * (NODE_W + NODE_GAP_X), NODE_Y0 - row * ROW_H)
    b:SetScript("OnClick", RowClick)
    b:SetScript("OnEnter", RowEnter)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:EnableMouseWheel(true)
    b:SetScript("OnMouseWheel", function(_, delta) FlipPage(-delta) end)
    local rank = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    rank:SetPoint("RIGHT", -3, 0); rank:SetWidth(30); rank:SetJustifyH("RIGHT")
    b.fs:SetPoint("RIGHT", -34, 0)
    b.rank = rank
    nodeCells[i] = b
end

local nodePrev = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
nodePrev:SetSize(28, 18)
nodePrev:SetPoint("TOPLEFT", NODE_X0, NODE_Y0 - NODE_ROWS * ROW_H - 4)
nodePrev:SetText("<")
nodePrev:SetScript("OnClick", function() FlipPage(-1) end)
local nodeNext = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
nodeNext:SetSize(28, 18); nodeNext:SetPoint("LEFT", nodePrev, "RIGHT", 4, 0)
nodeNext:SetText(">")
nodeNext:SetScript("OnClick", function() FlipPage(1) end)
local nodePageFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
nodePageFS:SetPoint("LEFT", nodeNext, "RIGHT", 6, 0)

local emptyFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
emptyFS:SetPoint("CENTER", gridArea, "CENTER", 0, 0)
emptyFS:SetWidth(200); emptyFS:SetJustifyH("CENTER"); emptyFS:SetWordWrap(true)
emptyFS:SetText("Waiting for the ability catalog from the server...\n\nIf nothing arrives in a few seconds, click Refresh.")
emptyFS:Hide()

-- ── Summary column ───────────────────────────────────────────────────────────
local aeHdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
aeHdr:SetPoint("TOPLEFT", 588, -74)
aeHdr:SetText("|cff" .. P.hexGold .. "Ability Essence|r")
local aeVal = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
aeVal:SetPoint("TOPLEFT", 596, -90)

local teHdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
teHdr:SetPoint("TOPLEFT", 588, -112)
teHdr:SetText("|cff" .. P.hexFrost .. "Talent Essence|r")
local teVal = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
teVal:SetPoint("TOPLEFT", 596, -128)

local learnedHdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
learnedHdr:SetPoint("TOPLEFT", 588, -156)
learnedHdr:SetText("|cff" .. P.hexGold .. "Learned|r")

local qualFS = {}
for i = 1, QUAL_ROWS do
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", 596, -174 - (i - 1) * 16)
    fs:Hide()
    qualFS[i] = fs
end

local totalFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
totalFS:SetPoint("TOPLEFT", 588, -174 - QUAL_ROWS * 16 - 6)

local refreshBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
refreshBtn:SetSize(120, 22)
refreshBtn:SetPoint("BOTTOMRIGHT", -28, 44)
refreshBtn:SetText("Refresh")

-- ── rebuilds (read the shim cache into view lists) ───────────────────────────
function f.RebuildCats()
    catCounts = {}
    local known = LoomAdv.Known()
    for id, e in pairs(LoomAdv.Entries()) do
        local c = catCounts[e.Category]
        if not c then c = { known = 0, total = 0, talents = 0, spells = 0 }; catCounts[e.Category] = c end
        c.total = c.total + 1
        if known[id] then c.known = c.known + 1 end
        if IsTalentEntry(e) then c.talents = c.talents + 1 else c.spells = c.spells + 1 end
    end
    -- category list filtered to the active tab (CA.GetCategories is sorted)
    catList = {}
    for _, cid in ipairs(CA.GetCategories()) do
        if CatOnTab(cid, activeTab) then catList[#catList + 1] = cid end
    end
    local found = false
    for _, cid in ipairs(catList) do if cid == selCat then found = true; break end end
    if not found then selCat = catList[1] end
end

function f.RebuildEntries()
    entryList = {}
    if not selCat then return end
    -- Make sure the selected tree is fully streamed: the boot header only ships
    -- a capped first-paint of the catalog. The shim dedupes this to one request
    -- per category per header refresh, and the 0.4s cache poll below picks up
    -- the merged entries when they arrive.
    if LoomAdv.RequestCategory then LoomAdv.RequestCategory(selCat) end
    local entries = LoomAdv.Entries()
    local wantTalents = (activeTab == TAB_TALENTS)
    for id, e in pairs(entries) do
        if e.Category == selCat and IsTalentEntry(e) == wantTalents then
            entryList[#entryList + 1] = id
        end
    end
    table.sort(entryList, function(a, b)
        local ea, eb = entries[a], entries[b]
        if ea.Quality ~= eb.Quality then return ea.Quality < eb.Quality end
        return (ea.Name or "") < (eb.Name or "")
    end)
end

-- ── refresh ──────────────────────────────────────────────────────────────────
function f.Refresh()
    local known = LoomAdv.Known()
    local aeHeld, teHeld = GetItemCount(ITEM_AE), GetItemCount(ITEM_TE)

    curFS:SetText(string.format("|cff%sAE|r |cffffffff%d|r   |cff%sTE|r |cffffffff%d|r",
        P.hexGold, aeHeld, P.hexFrost, teHeld))

    -- tabs (active = gold + held down)
    for tab, b in pairs(tabButtons) do
        if tab == activeTab then
            b:SetText("|cff" .. P.hexGold .. b.label .. "|r")
            b:SetButtonState("PUSHED", true)
        else
            b:SetText(b.label)
            b:SetButtonState("NORMAL", false)
        end
    end

    -- categories (paged per tab)
    local maxPage = math.max(1, math.ceil(#catList / CAT_ROWS))
    if catPage[activeTab] > maxPage then catPage[activeTab] = maxPage end
    catPageFS:SetText(catPage[activeTab] .. "/" .. maxPage)
    for i = 1, CAT_ROWS do
        local b = catRows[i]
        local cid = catList[(catPage[activeTab] - 1) * CAT_ROWS + i]
        if cid then
            local cname = CA.GetCategoryDisplayInfo(cid)
            local cnt = catCounts[cid] or { known = 0, total = 0 }
            b.fs:SetText(cname .. "  |cff" .. P.hexMuted .. cnt.known .. "/" .. cnt.total .. "|r")
            b.cat = cid
            b.sel:SetAlpha(cid == selCat and 0.5 or 0)
            b:Show()
        else
            b:Hide(); b.cat = nil
        end
    end

    -- node grid (paged per tab+tree: 10 rows x 5 columns, 50 nodes a page)
    local haveCatalog = next(LoomAdv.Entries()) ~= nil
    if haveCatalog then emptyFS:Hide() else emptyFS:Show() end
    local pageKey = PageKey()
    local nodePages = math.max(1, math.ceil(#entryList / NODES_PER_PAGE))
    local page = selCat and (nodePage[pageKey] or 1) or 1
    if page > nodePages then page = nodePages end
    if page < 1 then page = 1 end
    if selCat then nodePage[pageKey] = page end
    nodePageFS:SetText("Page " .. page .. "/" .. nodePages)
    local base = (page - 1) * NODES_PER_PAGE
    for i = 1, NODES_PER_PAGE do
        local b = nodeCells[i]
        local id = entryList[base + i]
        local e = id and LoomAdv.GetEntry(id)
        if e then
            local k = known[id]
            local rank = k and k.rank or 0
            local maxR = e.MaxRank or 1
            local lockTag = (k and k.locked) and "*" or ""
            b.fs:SetText(e.Name or ("Entry " .. id))
            b.fs:SetTextColor(QualityColor(e.Quality))
            if rank >= maxR then
                b.rank:SetText("|cff" .. P.hexGold .. rank .. "/" .. maxR .. lockTag .. "|r")
            elseif rank > 0 then
                b.rank:SetText("|cffffffff" .. rank .. "/" .. maxR .. lockTag .. "|r")
            else
                b.rank:SetText("|cff" .. P.hexMuted .. rank .. "/" .. maxR .. "|r")
            end
            b.entry = id
            b:Show()
        else
            b:Hide(); b.entry = nil
        end
    end

    -- summary
    aeVal:SetText(string.format("held |cffffffff%d|r  |cff%sinvested %d|r",
        aeHeld, P.hexMuted, CA.GetGlobalAEInvestment()))
    teVal:SetText(string.format("held |cffffffff%d|r  |cff%sinvested %d|r",
        teHeld, P.hexMuted, CA.GetLearnedTE()))

    local qc, totalKnown = {}, 0
    for id in pairs(known) do
        local e = LoomAdv.GetEntry(id)
        if e then
            qc[e.Quality] = (qc[e.Quality] or 0) + 1
            totalKnown = totalKnown + 1
        end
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

local function RebuildAll()
    f.RebuildCats(); f.RebuildEntries(); f.Refresh()
end

-- ── server traffic ───────────────────────────────────────────────────────────
local function RequestState(force)
    if force or next(LoomAdv.Entries()) == nil then
        LoomNet.send(CS.REQUEST_ADV_CATALOG, "")
    end
    LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
end

refreshBtn:SetScript("OnClick", function()
    RequestState(true)
    statusFS:SetText("|cff" .. P.hexFrost .. "Requested fresh data from the server.|r")
end)

-- Action results (SS 2102): UNWIRED. LoomNet.on keeps ONE handler per opcode, so
-- this panel must NOT re-register SS.SEND_ADV_ACTION_RESULT — doing so would
-- clobber the shim's canonical 2102 handler (advancement.lua), which the new
-- Advancement Grid relies on as the sole runtime owner. This panel is now a
-- /advancement debug fallback only; it still reflects action results through its
-- own 0.4s shim-cache poll below (RebuildAll on signature change), so removing
-- the handler costs it nothing. Do NOT restore this registration.
-- (Was: LoomNet.on(SS.SEND_ADV_ACTION_RESULT, ...) re-sending REQUEST_ADV_KNOWN
--  and writing a status line.)

-- The shim owns the SS 2100/2101 parsers, so detect cache changes by polling a
-- light signature while the panel is shown (OnUpdate only runs when visible).
local pollAcc, lastSig = 0, nil
f:SetScript("OnUpdate", function(_, dt)
    pollAcc = pollAcc + dt
    if pollAcc < 0.4 then return end
    pollAcc = 0
    local ec, kc, rsum = 0, 0, 0
    for _ in pairs(LoomAdv.Entries()) do ec = ec + 1 end
    for _, k in pairs(LoomAdv.Known()) do kc = kc + 1; rsum = rsum + (k.rank or 0) end
    local sig = ec .. ":" .. kc .. ":" .. rsum
    if sig ~= lastSig then
        lastSig = sig
        RebuildAll()
    end
end)

-- bag changes update the essence counts (AE/TE are real items)
f:RegisterEvent("BAG_UPDATE")
f:SetScript("OnEvent", function(_, e) if e == "BAG_UPDATE" and f:IsShown() then f.Refresh() end end)

f:SetScript("OnShow", function()
    statusFS:SetText("")
    RequestState(false)
    RebuildAll()
end)

-- ── Loom Hub embedding ───────────────────────────────────────────────────────
function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close }) end
    statusFS:SetText(""); RequestState(false); RebuildAll()
end
function f:LoomRestore()
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleAdvancement()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFADVANCEMENT1 = "/advancement"
SlashCmdList["COFFADVANCEMENT"] = CoffingQuest_ToggleAdvancement

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Advancement|r loaded \226\128\148 /advancement")
