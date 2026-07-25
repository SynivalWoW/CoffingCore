--[[ CoffingQuest — Character Advancement (class-picker · spells LEFT / talents RIGHT)

     THE Loom Hub "Advancement" panel (replaces the abandoned Ascension CA window).
     Flow: pick a class -> its SPELL nodes list on the LEFT, TALENT nodes on the
     RIGHT. Both columns are interactive (click = learn, shift-click = unlearn),
     with node detail on hover. Two interactive columns intentionally relaxes the
     Hub's "right pane read-only" rule; detail lives on the tooltip instead.

     Pure front-end over the shim data layer (!LoomShim/advancement.lua):
       CA.GetSpellsByClass(class) / CA.GetTalentsByClass(class)  -> entry-object lists
       LoomAdv.Learn / LoomAdv.CanLearn / CA.UnlearnID / CA.CanUnlearnID
     No wire re-parsing; the shim owns the SS 2100/2101 catalog/known parsers and
     streams the full 7747-entry catalog category-by-category over ~8s after login,
     so this panel polls the shim cache (0.4s, only while shown) to repaint as data
     and known-state arrive. Currencies are real items: AE 1278048 / TE 1278049.

     Embeds in the Loom Hub via LoomHub_GenericEmbed (fills the whole content host;
     the two columns are drawn relative to the frame CENTER so they flex to the
     host width). Slash /advca. Sibling /advancement panel is the debug fallback.
]]

if not (LoomNet and LoomAdv and C_CharacterAdvancement) then return end
local CA = C_CharacterAdvancement
local CS = LoomNet.CS
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }

local ITEM_AE, ITEM_TE = 1278048, 1278049
local LIST_ROWS = 15
local ROW_H     = 18

-- Canonical order for the class picker: the 10 base classes first, then any other
-- catalog classes (hero specs, Reborn variants) appended alphabetically.
local BASE_ORDER = { "Warrior", "Paladin", "Hunter", "Rogue", "Priest",
                     "DeathKnight", "Shaman", "Mage", "Warlock", "Druid" }

-- ── view state (data lives in the shim cache) ────────────────────────────────
local selClass       = nil
local classList      = {}   -- ordered distinct catalog classes present
local spellEntries   = {}   -- entry objects for selClass (IsTalent == false)
local talentEntries  = {}   -- entry objects for selClass (IsTalent == true)
local lastClassSig   = nil  -- detect catalog growth to rebuild the picker

-- ── helpers ──────────────────────────────────────────────────────────────────
local function PrettyClass(c)
    if not c then return "?" end
    return (c:gsub("(%l)(%u)", "%1 %2"))   -- "DeathKnight"->"Death Knight", "RebornRogue"->"Reborn Rogue"
end

local function ClassToken(c)
    -- catalog class string -> client file token ("Mage"->"MAGE", "RebornMage"->"MAGE")
    local t = ClassConversions and ClassConversions.ClassDBCToFile and ClassConversions.ClassDBCToFile[c]
    return t or (c and c:upper()) or nil
end

local function ClassColor(c)
    local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[ClassToken(c) or ""]
    if col then return col.r, col.g, col.b end
    return 1.0, 0.82, 0.0   -- gold fallback for hero classes with no RAID color
end

local function QualityColor(qID)
    local _, r, g, b = CA.GetQualityInfo(qID)
    return r or 1, g or 1, b or 1
end

local function CostText(e)
    local parts = {}
    if (e.AECost or 0) > 0 then parts[#parts + 1] = e.AECost .. " AE" end
    if (e.TECost or 0) > 0 then parts[#parts + 1] = e.TECost .. " TE" end
    if (e.CPCost or 0) > 0 then parts[#parts + 1] = e.CPCost .. " CP" end
    if #parts == 0 then return "|cff" .. P.hexMuted .. "free|r" end
    return "|cff" .. P.hexMuted .. table.concat(parts, " ") .. "|r"
end

local function RankOf(id)
    local k = LoomAdv.Known()[id]
    return k and k.rank or 0
end

-- The player's own catalog class (default selection). Robust to the base-vs-Reborn
-- token remap: match a PRESENT class whose file token equals the player's token,
-- else the util lookup if it lands on a present class, else the first present class.
local function DefaultClass()
    local _, token = UnitClass("player")   -- e.g. "MAGE"
    if token then
        for _, c in ipairs(classList) do
            if (ClassToken(c) == token) or (c:upper() == token) then return c end
        end
        local dbc = CharacterAdvancementUtil and CharacterAdvancementUtil.GetClassDBCByFile
                    and CharacterAdvancementUtil.GetClassDBCByFile(token)
        if dbc then
            for _, c in ipairs(classList) do if c == dbc then return c end end
        end
    end
    return classList[1]
end

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestAdvancementCAFrame", UIParent)
f:SetSize(720, 512)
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
icon:SetTexture("Interface\\Icons\\Achievement_Level_80"); icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0); title:SetText("Character Advancement")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local essFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
essFS:SetPoint("TOPRIGHT", -30, -18); essFS:SetJustifyH("RIGHT")

local pickerLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
pickerLabel:SetPoint("TOPLEFT", 16, -50)
pickerLabel:SetText("|cff" .. P.hexFrost .. "Choose a class to grab spells & talents from:|r")

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 14); statusFS:SetWidth(680); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

-- ── class picker (wrapping button grid) ───────────────────────────────────────
local pickerArea = CreateFrame("Frame", nil, f)
pickerArea:SetPoint("TOPLEFT", 16, -64)
pickerArea:SetPoint("TOPRIGHT", -16, -64)
pickerArea:SetHeight(24)
local classBtns = {}

-- ── generic selectable row ────────────────────────────────────────────────────
local function MakeRow(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(ROW_H)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.35)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", 4, 0); fs:SetPoint("RIGHT", -36, 0); fs:SetJustifyH("LEFT"); b.fs = fs
    local rank = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    rank:SetPoint("RIGHT", -4, 0); rank:SetWidth(30); rank:SetJustifyH("RIGHT"); b.rank = rank
    return b
end

local function RowClick(self)
    local id = self.entry
    if not id then return end
    local e = LoomAdv.GetEntry(id)
    if not e then return end
    if IsShiftKeyDown() then
        local ok, why = CA.CanUnlearnID(id)
        if not ok then statusFS:SetText("|cffff8080" .. (why or "Cannot unlearn.") .. "|r"); return end
        CA.UnlearnID(id)
        statusFS:SetText("|cff" .. P.hexFrost .. "Unlearning " .. (e.Name or id) .. "...|r")
    else
        local ok, why = LoomAdv.CanLearn(id)
        if not ok then statusFS:SetText("|cffff8080" .. (why or "Cannot learn.") .. "|r"); return end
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
    GameTooltip:AddLine("Click to learn" .. (rank > 0 and "  —  Shift-click to unlearn" or ""), 0.3, 0.76, 1)
    GameTooltip:Show()
end

-- ── a column (header + LIST_ROWS rows + paging) ───────────────────────────────
local function BuildColumn(headerText, headerHex)
    local col = CreateFrame("Frame", nil, f)
    col.offset = 0
    local hdr = col:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hdr:SetPoint("TOPLEFT", 2, 0); hdr:SetText("|cff" .. headerHex .. headerText .. "|r")
    local function Scroll(delta) col.offset = col.offset - delta; f.Refresh() end   -- wheel up -> toward top
    col:EnableMouseWheel(true)
    col:SetScript("OnMouseWheel", function(_, d) Scroll(d) end)
    col.rows = {}
    for i = 1, LIST_ROWS do
        local b = MakeRow(col)
        b:SetPoint("TOPLEFT", col, "TOPLEFT", 2, -22 - (i - 1) * ROW_H)
        b:SetPoint("RIGHT", col, "RIGHT", -2, 0)
        b:SetScript("OnClick", RowClick)
        b:SetScript("OnEnter", RowEnter)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:EnableMouseWheel(true)                                   -- wheel over a row still scrolls the column
        b:SetScript("OnMouseWheel", function(_, d) Scroll(d) end)
        col.rows[i] = b
    end
    col.posFS = col:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    col.posFS:SetPoint("BOTTOMLEFT", col, "BOTTOMLEFT", 2, 2)
    col.empty = col:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    col.empty:SetPoint("TOP", 0, -60); col.empty:SetWidth(200); col.empty:SetJustifyH("CENTER")
    col.empty:SetWordWrap(true)
    return col
end

-- Columns are anchored relative to the frame CENTER so they split the width
-- evenly and flex when the panel is embedded (host width) vs standalone.
local leftCol  = BuildColumn("Spells",  P.hexGold)
local rightCol = BuildColumn("Talents", P.hexFrost)
leftCol:SetPoint("TOPLEFT", pickerArea, "BOTTOMLEFT", 0, -8)
leftCol:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -6, 34)
rightCol:SetPoint("TOPRIGHT", pickerArea, "BOTTOMRIGHT", 0, -8)
rightCol:SetPoint("BOTTOMLEFT", f, "BOTTOM", 6, 34)

-- ── build the class list from the catalog (distinct e.Class present) ───────────
function f.RebuildClasses()
    local seen = {}
    for _, e in pairs(LoomAdv.Entries()) do
        if e.Class then seen[e.Class] = true end
    end
    classList = {}
    local rank = {}
    for i, c in ipairs(BASE_ORDER) do rank[c] = i end
    for c in pairs(seen) do classList[#classList + 1] = c end
    table.sort(classList, function(a, b)
        local ra, rb = rank[a], rank[b]
        if ra and rb then return ra < rb end
        if ra then return true end
        if rb then return false end
        return a < b
    end)
    if not selClass or not seen[selClass] then selClass = DefaultClass() end
end

-- lay out the wrapping class-button grid; re-anchor picker height (columns follow)
function f.LayoutPicker()
    for _, b in ipairs(classBtns) do b:Hide() end
    local BW, BH, GX, GY = 104, 20, 4, 4   -- wider so long class names (Reborn Death Knight) fit
    local areaW = pickerArea:GetWidth() or 680
    if areaW < 1 then areaW = 680 end
    local perRow = math.max(1, math.floor((areaW + GX) / (BW + GX)))
    for i, c in ipairs(classList) do
        local b = classBtns[i]
        if not b then
            b = CreateFrame("Button", nil, pickerArea, "UIPanelButtonTemplate")
            b:SetSize(BW, BH)
            classBtns[i] = b
        end
        local col = (i - 1) % perRow
        local row = math.floor((i - 1) / perRow)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", pickerArea, "TOPLEFT", col * (BW + GX), -(row * (BH + GY)))
        local r, g, bl = ClassColor(c)
        b:SetText(PrettyClass(c))
        local t = b:GetFontString()
        if t then
            t:SetFont(STANDARD_TEXT_FONT, 9)   -- smaller so long names fit the button width
            t:SetPoint("LEFT", 3, 0); t:SetPoint("RIGHT", -3, 0); t:SetJustifyH("CENTER")
            t:SetTextColor(r, g, bl)
        end
        b._class = c
        b:SetScript("OnClick", function(self)
            selClass = self._class
            leftCol.offset, rightCol.offset = 0, 0
            f.RebuildEntries(); f.Refresh()
        end)
        b:Show()
    end
    local rows = math.max(1, math.ceil(#classList / perRow))
    pickerArea:SetHeight(rows * (BH + GY) - GY + 2)
end

function f.RebuildEntries()
    spellEntries  = selClass and CA.GetSpellsByClass(selClass)  or {}
    talentEntries = selClass and CA.GetTalentsByClass(selClass) or {}
end

-- ── paint a single column ─────────────────────────────────────────────────────
local function PaintColumn(col, list, tabLabel)
    local known = LoomAdv.Known()
    local maxOff = math.max(0, #list - LIST_ROWS)
    if col.offset > maxOff then col.offset = maxOff end
    if col.offset < 0 then col.offset = 0 end
    col.empty:Hide()
    local base = col.offset
    for i = 1, LIST_ROWS do
        local b = col.rows[i]
        local e = list[base + i]
        if e then
            local id = e.ID
            local k = known[id]
            local rank = k and k.rank or 0
            local maxR = e.MaxRank or 1
            local lockTag = (k and k.locked) and "*" or ""
            b.fs:SetText(e.Name or ("Entry " .. id))
            b.fs:SetTextColor(QualityColor(e.Quality))
            if rank >= maxR and rank > 0 then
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
    if #list == 0 then
        local haveCatalog = next(LoomAdv.Entries()) ~= nil
        col.empty:SetText(haveCatalog
            and ("|cff" .. P.hexMuted .. "No " .. tabLabel .. " for this class.|r")
            or "|cff7a7280Waiting for the catalog from the server...|r")
        col.empty:Show()
        col.posFS:SetText("")
    elseif #list > LIST_ROWS then
        col.posFS:SetText(string.format("|cff%s%d-%d of %d  ·  scroll|r", P.hexMuted,
            base + 1, math.min(base + LIST_ROWS, #list), #list))
    else
        col.posFS:SetText("|cff" .. P.hexMuted .. #list .. " total|r")
    end
end

-- ── refresh ────────────────────────────────────────────────────────────────────
function f.Refresh()
    -- picker selection highlight + essence readout
    for _, b in ipairs(classBtns) do
        if b._class == selClass then b:LockHighlight() else b:UnlockHighlight() end
    end
    local aeAvail = CA.GetPendingRemainingAE and CA.GetPendingRemainingAE() or 0
    local teAvail = CA.GetPendingRemainingTE and CA.GetPendingRemainingTE() or 0
    essFS:SetText(string.format("|cff%sAbility Essence|r |cffffffff%d|r    |cff%sTalent Essence|r |cffffffff%d|r",
        P.hexGold, aeAvail, P.hexFrost, teAvail))
    PaintColumn(leftCol,  spellEntries,  "spells")
    PaintColumn(rightCol, talentEntries, "talents")
end

local function RebuildAll()
    f.RebuildClasses(); f.LayoutPicker(); f.RebuildEntries(); f.Refresh()
end

-- ── server traffic (shim owns the parsers; just prod for a fresh pull) ─────────
local function RequestState(force)
    if force or next(LoomAdv.Entries()) == nil then LoomNet.send(CS.REQUEST_ADV_CATALOG, "") end
    LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
end

-- Poll the shim cache while shown: the catalog streams in category-by-category
-- (~8s) and known-state changes after learn/unlearn; repaint on a light signature.
local pollAcc, lastSig = 0, nil
f:SetScript("OnUpdate", function(_, dt)
    pollAcc = pollAcc + dt
    if pollAcc < 0.4 then return end
    pollAcc = 0
    local ec, kc, rsum, classCount = 0, 0, 0, 0
    local seen = {}
    for _, e in pairs(LoomAdv.Entries()) do
        ec = ec + 1
        if e.Class and not seen[e.Class] then seen[e.Class] = true; classCount = classCount + 1 end
    end
    for _, k in pairs(LoomAdv.Known()) do kc = kc + 1; rsum = rsum + (k.rank or 0) end
    local sig = ec .. ":" .. kc .. ":" .. rsum .. ":" .. classCount
    if sig ~= lastSig then
        lastSig = sig
        -- rebuild the picker only when the CLASS set grew (cheap otherwise)
        if classCount ~= (lastClassSig or -1) then
            lastClassSig = classCount
            f.RebuildClasses(); f.LayoutPicker()
        end
        f.RebuildEntries(); f.Refresh()
    end
end)

-- AE/TE are real items — refresh the essence readout on bag changes
f:RegisterEvent("BAG_UPDATE")
f:SetScript("OnEvent", function(_, e) if e == "BAG_UPDATE" and f:IsShown() then f.Refresh() end end)

-- Re-flow the class picker when the frame's width changes (standalone -> embedded
-- into the wider Hub host). Columns follow automatically via their CENTER anchors.
f:SetScript("OnSizeChanged", function(self)
    if self:IsShown() and #classList > 0 then self.LayoutPicker() end
end)

f:SetScript("OnShow", function()
    statusFS:SetText("")
    RequestState(false)
    lastSig = nil; lastClassSig = nil
    RebuildAll()
end)

-- ── Loom Hub embedding ───────────────────────────────────────────────────────
function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close, extra = { icon } }) end
    -- SELF-CONTAINED full-host panel: HIDE the hub's two panes. ShowSystem shows them
    -- and ApplyClickThrough raises them 6 levels ABOVE this frame, so the dark left pane
    -- + parchment right pane would cover our own two columns. (Loom Hub embed rule.)
    if host then
        if host.optionsPane then host.optionsPane:Hide() end
        if host.detailPane then host.detailPane:Hide() end
    end
    statusFS:SetText(""); RequestState(false); lastSig = nil; lastClassSig = nil; RebuildAll()
end
function f:LoomRestore()
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleAdvancementCA()
    if f:IsShown() then f:Hide() else f:Show() end
end
-- Hub row opener (the Advancement row calls this when the frame isn't built yet).
CoffingQuest_OpenAdvancement = CoffingQuest_ToggleAdvancementCA
SLASH_COFFADVCA1 = "/advca"
SlashCmdList["COFFADVCA"] = CoffingQuest_ToggleAdvancementCA

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Advancement|r (class view) loaded \226\128\148 /advca")
