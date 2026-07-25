--[[ CoffingQuest — Build Library panel (native)

     A CoffingQuest-styled front-end for the LoomBuildLibrary server (mod-loom,
     opcodes 2900-2905), consuming the shim's C_BuildCreator data layer
     (!LoomShim/buildcreator.lua) instead of re-parsing wire bodies:
     browse shared builds, inspect their entry list, bookmark / rate / delete,
     activate a build onto your advancement (staged batch -> 2106), and publish
     your current advancement known-set as a new build (2902).

     Embeds in the Loom Hub via the shared LoomHub_GenericEmbed helper.
]]

if not (LoomNet and C_BuildCreator) then return end   -- needs the shim
local CS, SS = LoomNet.CS, LoomNet.SS
local BC = C_BuildCreator
local P  = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }

local LIST_ROWS, DETAIL_ROWS = 13, 11
local listPage, detailPage = 1, 1
local selBuild        = nil    -- selected build id
local pendingActivate = nil    -- build id to activate once its detail arrives
local lastAction      = nil    -- label for the next SEND_BUILD_RESULT toast

-- Parchment-friendly ink (dark) vs standalone-on-dark (light): the RIGHT detail pane is
-- parchment when embedded, so its descriptive FontStrings recolor to dark ink / deep gold.
local INK       = { 0.16, 0.10, 0.04 }   -- dark brown ink on parchment
local INK_GOLD  = { 0.50, 0.30, 0.05 }   -- deep gold on parchment
local INK_MUTED = { 0.42, 0.34, 0.22 }   -- muted brown on parchment
local LITE      = { 0.91, 0.89, 0.93 }   -- light text on the dark standalone frame
local LITE_GOLD = { 0.79, 0.58, 0.29 }   -- gold (hexGold) on dark
local LITE_MUTED= { 0.48, 0.45, 0.50 }   -- muted on dark

-- ── class helpers (3.3.5 ids) ────────────────────────────────────────────────
local CLASS_TOKEN = { [1] = "WARRIOR", [2] = "PALADIN", [3] = "HUNTER", [4] = "ROGUE",
                      [5] = "PRIEST", [6] = "DEATHKNIGHT", [7] = "SHAMAN", [8] = "MAGE",
                      [9] = "WARLOCK", [11] = "DRUID" }
local TOKEN_CLASS = {}
for id, tok in pairs(CLASS_TOKEN) do TOKEN_CLASS[tok] = id end

local function ClassColor(classId)
    local tok = CLASS_TOKEN[classId or 0]
    local c = tok and RAID_CLASS_COLORS and RAID_CLASS_COLORS[tok]
    if c then return c.r, c.g, c.b end
    return 1, 1, 1
end

local function ClassText(classId)
    local tok = CLASS_TOKEN[classId or 0]
    if not tok then return "|cffc94affAny class|r" end
    local name = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[tok]) or tok
    local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[tok]
    if c then
        return string.format("|cff%02x%02x%02x%s|r", c.r * 255, c.g * 255, c.b * 255, name)
    end
    return name
end

local function EntryName(entryId)
    local e = LoomAdv and LoomAdv.GetEntry and LoomAdv.GetEntry(entryId)
    if e and e.Name and e.Name ~= "" then return e.Name end
    return "Entry " .. tostring(entryId)
end

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestBuildsFrame", UIParent)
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
icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Build Library")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 14)
statusFS:SetWidth(520); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

local function Status(msg) statusFS:SetText(msg or "") end

local function ColumnHeader(text, x)
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetPoint("TOPLEFT", x, -56)
    h:SetText(text)
    return h
end
local libHeader   = ColumnHeader("|cffc94affLibrary|r", 18)
local buildHeader = ColumnHeader("|cff4cc2ffBuild|r", 286)

-- generic selectable row button
local function MakeRow(width)
    local b = CreateFrame("Button", nil, f)
    b:SetSize(width, 18)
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

-- ── Library column (build list) ──────────────────────────────────────────────
local listRows = {}
for i = 1, LIST_ROWS do
    local b = MakeRow(252)
    b:SetPoint("TOPLEFT", 16, -74 - (i - 1) * 18)

    -- bookmark star (raid star icon; dim when not bookmarked)
    local star = CreateFrame("Button", nil, b)
    star:SetSize(14, 14); star:SetPoint("LEFT", 2, 0)
    star.tex = star:CreateTexture(nil, "ARTWORK")
    star.tex:SetAllPoints(star)
    star.tex:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    star:SetScript("OnClick", function(self)
        local row = self:GetParent()
        if not row.buildId then return end
        local bld = BC.GetBuild(row.buildId)
        lastAction = "Bookmark"
        BC.BookmarkBuild(row.buildId, not (bld and bld.bookmarked))
        Status("|cff" .. P.hexFrost .. "Toggling bookmark...|r")
    end)
    b.star = star

    b.fs:ClearAllPoints()
    b.fs:SetPoint("LEFT", 20, 0); b.fs:SetPoint("RIGHT", -34, 0)

    b.rating = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.rating:SetPoint("RIGHT", -4, 0); b.rating:SetJustifyH("RIGHT")

    b:SetScript("OnClick", function(self)
        if not self.buildId then return end
        selBuild = self.buildId; detailPage = 1
        if not (BC.GetBuildDetail and BC.GetBuildDetail(selBuild)) then
            BC.QueryBuild(selBuild)   -- 2901; detail push refreshes the pane
        end
        f.Refresh()
    end)
    listRows[i] = b
end

local listPrev = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
listPrev:SetSize(28, 18); listPrev:SetPoint("TOPLEFT", 16, -74 - LIST_ROWS * 18 - 4)
listPrev:SetText("<")
listPrev:SetScript("OnClick", function() listPage = math.max(1, listPage - 1); f.Refresh() end)
local listNext = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
listNext:SetSize(28, 18); listNext:SetPoint("LEFT", listPrev, "RIGHT", 4, 0)
listNext:SetText(">")
listNext:SetScript("OnClick", function() listPage = listPage + 1; f.Refresh() end)
local listPageFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
listPageFS:SetPoint("LEFT", listNext, "RIGHT", 6, 0)

-- Save Current row (publish your live advancement known-set)
local saveLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
saveLabel:SetPoint("TOPLEFT", 18, -74 - LIST_ROWS * 18 - 32)
saveLabel:SetText("|cffffc94aPublish current build:|r")

local nameBox = CreateFrame("EditBox", "CoffingQuestBuildsNameBox", f, "InputBoxTemplate")
nameBox:SetSize(150, 20)
nameBox:SetPoint("TOPLEFT", 24, -74 - LIST_ROWS * 18 - 46)
nameBox:SetAutoFocus(false); nameBox:SetMaxLetters(32)
nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

local function SaveCurrent()
    local name = (nameBox:GetText() or ""):gsub("[,;|\t\n]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then Status("|cffff8080Name your build first.|r"); return end
    local knownSet = LoomAdv and LoomAdv.Known and LoomAdv.Known()
    if not knownSet or not next(knownSet) then
        Status("|cffff8080No advancement entries known to publish.|r"); return
    end
    local parts = {}
    for entryId, k in pairs(knownSet) do
        parts[#parts + 1] = entryId .. ":" .. (k.rank or 1)
    end
    table.sort(parts)
    local _, tok = UnitClass("player")
    local classId = TOKEN_CLASS[tok or ""] or 0
    local spec = (C_CharacterAdvancement and C_CharacterAdvancement.GetActiveChrSpec
                  and C_CharacterAdvancement.GetActiveChrSpec()) or 0
    lastAction = "Publish"
    LoomNet.send(CS.REQUEST_BUILD_SAVE,
        name .. "\t" .. classId .. "\t" .. spec .. "\t" .. table.concat(parts, ";"))
    Status("|cff" .. P.hexFrost .. "Publishing \"" .. name .. "\" (" .. #parts .. " entries)...|r")
    nameBox:ClearFocus()
end
nameBox:SetScript("OnEnterPressed", SaveCurrent)

local saveBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
saveBtn:SetSize(88, 20); saveBtn:SetPoint("LEFT", nameBox, "RIGHT", 8, 0)
saveBtn:SetText("Save Current")
saveBtn:SetScript("OnClick", SaveCurrent)

-- ── Build column (detail pane) ───────────────────────────────────────────────
local nameFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
nameFS:SetPoint("TOPLEFT", 286, -76); nameFS:SetWidth(258); nameFS:SetJustifyH("LEFT")
nameFS:SetWordWrap(true)

local metaFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
metaFS:SetPoint("TOPLEFT", 286, -92); metaFS:SetWidth(258); metaFS:SetJustifyH("LEFT")
metaFS:SetWordWrap(true)

local detailRows = {}
for i = 1, DETAIL_ROWS do
    local b = MakeRow(258)
    b:SetPoint("TOPLEFT", 286, -112 - (i - 1) * 18)
    b:EnableMouse(false)                       -- non-interactive on the parchment
    b:SetHighlightTexture(nil)                 -- kill the hover highlight (read-only display row)
    local _hl = b:GetHighlightTexture(); if _hl then _hl:SetTexture(nil); _hl:Hide() end
    b.fs:SetWordWrap(false)   -- one entry per line; wrap is for the wide info strings
    detailRows[i] = b
end

local detPrev = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
detPrev:SetSize(28, 18); detPrev:SetPoint("TOPLEFT", 286, -112 - DETAIL_ROWS * 18 - 4)
detPrev:SetText("<")
detPrev:SetScript("OnClick", function() detailPage = math.max(1, detailPage - 1); f.Refresh() end)
local detNext = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
detNext:SetSize(28, 18); detNext:SetPoint("LEFT", detPrev, "RIGHT", 4, 0)
detNext:SetText(">")
detNext:SetScript("OnClick", function() detailPage = detailPage + 1; f.Refresh() end)
local detPageFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
detPageFS:SetPoint("LEFT", detNext, "RIGHT", 6, 0)

-- action row
local activateBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
activateBtn:SetSize(86, 20); activateBtn:SetPoint("TOPLEFT", 286, -112 - DETAIL_ROWS * 18 - 30)
activateBtn:SetText("Activate")
activateBtn:SetScript("OnClick", function()
    if not selBuild then Status("|cffff8080Select a build first.|r"); return end
    if BC.GetBuildDetail and BC.GetBuildDetail(selBuild) then
        BC.ActivateBuild(selBuild)   -- stages into C_CharacterAdvancement -> ApplyPendingBuild (2106)
        Status("|cff33ff99Build staged and applied to your advancement.|r")
    else
        pendingActivate = selBuild
        BC.QueryBuild(selBuild)
        Status("|cff" .. P.hexFrost .. "Fetching build, activating when it arrives...|r")
    end
end)

local rateBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
rateBtn:SetSize(80, 20); rateBtn:SetPoint("LEFT", activateBtn, "RIGHT", 4, 0)
rateBtn:SetText("Rate +1")
rateBtn:SetScript("OnClick", function()
    if not selBuild then Status("|cffff8080Select a build first.|r"); return end
    lastAction = "Rate"
    BC.RateBuild(selBuild)
    Status("|cff" .. P.hexFrost .. "Submitting rating...|r")
end)

local deleteBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
deleteBtn:SetSize(80, 20); deleteBtn:SetPoint("LEFT", rateBtn, "RIGHT", 4, 0)
deleteBtn:SetText("Delete")
deleteBtn:SetScript("OnClick", function()
    if not selBuild then Status("|cffff8080Select a build first.|r"); return end
    local bld = BC.GetBuild(selBuild)
    if not (bld and bld.owned) then Status("|cffff8080You can only delete your own builds.|r"); return end
    lastAction = "Delete"
    BC.DeleteBuild(selBuild)
    selBuild = nil
    Status("|cff" .. P.hexFrost .. "Deleting build...|r")
end)

-- ── refresh ──────────────────────────────────────────────────────────────────
function f.Refresh()
    -- drop a selection that no longer exists (deleted / list refreshed)
    if selBuild and not BC.GetBuild(selBuild) then selBuild = nil end

    -- list page
    local total = BC.GetNumBuilds()
    local maxPage = math.max(1, math.ceil(math.max(total, 1) / LIST_ROWS))
    if listPage > maxPage then listPage = maxPage end
    listPageFS:SetText(listPage .. "/" .. maxPage .. "  (" .. total .. " builds)")
    for i = 1, LIST_ROWS do
        local b = listRows[i]
        local bld = BC.GetBuildAtIndex((listPage - 1) * LIST_ROWS + i)
        if bld then
            b.buildId = bld.id
            local text = bld.name or ("Build " .. bld.id)
            if bld.owned then text = text .. "  |cffffc94a(yours)|r" end
            b.fs:SetText(text)
            b.fs:SetTextColor(ClassColor(bld.class))
            local r = bld.rating or 0
            b.rating:SetText((r >= 0 and "+" or "") .. r)
            b.rating:SetTextColor(r > 0 and 0.2 or 0.7, r > 0 and 1 or 0.7, r > 0 and 0.6 or 0.7)
            if b.star.tex.SetDesaturated then b.star.tex:SetDesaturated(not bld.bookmarked) end
            b.star.tex:SetAlpha(bld.bookmarked and 1 or 0.35)
            b.sel:SetAlpha(bld.id == selBuild and 0.5 or 0)
            b:Show()
        else
            b:Hide(); b.buildId = nil
        end
    end

    -- detail pane.  When embedded, this pane is PARCHMENT, so the descriptive strings
    -- use dark-ink / deep-gold / muted-brown hex; standalone keeps the light-on-dark hex.
    local onP = f._embedded
    local hxGold  = onP and "7f4d0d" or P.hexGold      -- name + "yours"
    local hxAccent= onP and "3a5a86" or "4cc2ff"       -- "bookmarked"
    local hxMuted = onP and "6b5a3e" or "7a7280"       -- separators / fetching / rank / hint
    local bld = selBuild and BC.GetBuild(selBuild)
    local d = bld and BC.GetBuildDetail and BC.GetBuildDetail(selBuild)
    if bld then
        nameFS:SetText("|cff" .. hxGold .. (bld.name or ("Build " .. bld.id)) .. "|r")
        local tags = {}
        tags[#tags + 1] = ClassText(bld.class)
        if (bld.spec or 0) > 0 then tags[#tags + 1] = "Spec " .. bld.spec end
        local r = bld.rating or 0
        tags[#tags + 1] = "Rating " .. (r >= 0 and "+" or "") .. r
        if bld.owned then tags[#tags + 1] = "|cff" .. hxGold .. "yours|r" end
        if bld.bookmarked then tags[#tags + 1] = "|cff" .. hxAccent .. "bookmarked|r" end
        tags[#tags + 1] = d and (#d .. " entries") or ("|cff" .. hxMuted .. "fetching...|r")
        metaFS:SetText(table.concat(tags, "  |cff" .. hxMuted .. "-|r  "))
        metaFS:SetTextColor(unpack(onP and INK or LITE))
    else
        nameFS:SetText("|cff" .. hxMuted .. "Select a build|r")
        metaFS:SetText("Pick a build on the left to see its abilities.")
        metaFS:SetTextColor(unpack(onP and INK_MUTED or LITE_MUTED))
    end

    local dtotal = d and #d or 0
    local dmax = math.max(1, math.ceil(math.max(dtotal, 1) / DETAIL_ROWS))
    if detailPage > dmax then detailPage = dmax end
    detPageFS:SetText(detailPage .. "/" .. dmax)
    for i = 1, DETAIL_ROWS do
        local b = detailRows[i]
        local line = d and d[(detailPage - 1) * DETAIL_ROWS + i]
        if line then
            local txt = EntryName(line.entry)
            if (line.rank or 1) > 1 then txt = txt .. "  |cff" .. hxMuted .. "Rank " .. line.rank .. "|r" end
            b.fs:SetText(txt)
            b.fs:SetTextColor(unpack(onP and INK or LITE))
            b:Show()
        else
            b:Hide()
        end
    end

    -- delete only enabled for own builds
    if bld and bld.owned then deleteBtn:Enable() else deleteBtn:Disable() end
    if bld then activateBtn:Enable(); rateBtn:Enable() else activateBtn:Disable(); rateBtn:Disable() end
end

-- ── server-push notifications (via the shim's listener hook) ─────────────────
if BC.RegisterListener then
    BC.RegisterListener(function(what, body)
        if what == "result" then
            local ok, extra = (body or ""):match("^([01]),?(.*)$")
            local label = lastAction or "Action"
            lastAction = nil
            if ok == "1" then
                Status("|cff33ff99" .. label .. " succeeded.|r")
            elseif ok == "0" then
                Status("|cffff8080" .. label .. " failed" .. (extra ~= "" and (": " .. extra) or ".") .. "|r")
            end
        elseif what == "detail" and pendingActivate and BC.GetBuildDetail
               and BC.GetBuildDetail(pendingActivate) then
            local id = pendingActivate
            pendingActivate = nil
            BC.ActivateBuild(id)
            Status("|cff33ff99Build staged and applied to your advancement.|r")
        end
        if f:IsShown() then f.Refresh() end
    end)
else
    -- older shim without the listener hook: light poll while visible
    local t = 0
    f:SetScript("OnUpdate", function(_, elapsed)
        t = t + elapsed
        if t > 1 then t = 0; f.Refresh() end
    end)
end

local function RequestState()
    BC.QueryAllBuilds()   -- 2900; list push refreshes via the listener
end

f:SetScript("OnShow", function() Status(""); RequestState(); f.Refresh() end)

-- ── Loom Hub embedding (standard two-pane) ───────────────────────────────────
-- DEFINITIVE FORMAT: every INTERACTIVE widget lives on the LEFT optionsPane (dark); the
-- RIGHT detailPane (parchment) holds ONLY read-only content.
-- LEFT optionsPane (dark) = the Library AND all controls: list header, the paged build
-- list (rows with bookmark star + name + rating), the list pager, the "Publish current
-- build" name box, the Save Current button, the detail-page pager, and the
-- Activate / Rate +1 / Delete action buttons.
-- RIGHT detailPane (parchment) = read-only selected Build only: the Build header label,
-- name/meta, and the paged entry list (mouse-disabled).  Descriptive text recolors to
-- dark ink on parchment (handled in f.Refresh via f._embedded).  statusFS rides on f
-- (which GenericEmbed reparents into the host) so the toast stays visible at the bottom.

f._embedded = false

-- The COMPLETE set of widgets this panel relocates into the hub panes on embed.
-- LoomRestore MUST reparent AND Hide() every one, or it lingers over the next hub view.
local function relocatedWidgets()
    local t = {
        libHeader, listPrev, listNext, listPageFS, saveLabel, nameBox, saveBtn,    -- LEFT
        detPrev, detNext, detPageFS, activateBtn, rateBtn, deleteBtn,              -- LEFT (controls)
        buildHeader, nameFS, metaFS,                                               -- RIGHT (read-only)
    }
    for _, b in ipairs(listRows) do t[#t + 1] = b end
    for _, b in ipairs(detailRows) do t[#t + 1] = b end
    return t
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
local function restoreSaved()
    if not _saved then return end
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
end

-- Re-anchor the two existing columns onto the dark options pane (left) and the parchment
-- detail pane (right).  Borderless: the panes paint their own backgrounds.
local function layoutPanes(opt, det)
    snapshot()

    -- LEFT: Library list ------------------------------------------------------------
    libHeader:SetParent(opt); libHeader:ClearAllPoints()
    libHeader:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, -8)

    for i, b in ipairs(listRows) do
        b:SetParent(opt); b:ClearAllPoints()
        b:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -28 - (i - 1) * 18)
        b:SetPoint("RIGHT", opt, "RIGHT", -10, 0)
    end

    listPrev:SetParent(opt); listPrev:ClearAllPoints()
    listPrev:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -28 - LIST_ROWS * 18 - 4)
    listNext:SetParent(opt); listNext:ClearAllPoints()
    listNext:SetPoint("LEFT", listPrev, "RIGHT", 4, 0)
    listPageFS:SetParent(opt); listPageFS:ClearAllPoints()
    listPageFS:SetPoint("LEFT", listNext, "RIGHT", 6, 0)

    saveLabel:SetParent(opt); saveLabel:ClearAllPoints()
    saveLabel:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, -28 - LIST_ROWS * 18 - 30)
    nameBox:SetParent(opt); nameBox:ClearAllPoints()
    nameBox:SetPoint("TOPLEFT", saveLabel, "BOTTOMLEFT", 6, -6)
    nameBox:SetWidth(150)
    saveBtn:SetParent(opt); saveBtn:ClearAllPoints()
    saveBtn:SetPoint("LEFT", nameBox, "RIGHT", 8, 0)

    -- LEFT: selected-build controls (detail pager + actions) -----------------------
    -- All interactive; they live on the dark options pane, never the parchment.
    detPrev:SetParent(opt); detPrev:ClearAllPoints()
    detPrev:SetPoint("TOPLEFT", nameBox, "BOTTOMLEFT", -6, -16)
    detNext:SetParent(opt); detNext:ClearAllPoints()
    detNext:SetPoint("LEFT", detPrev, "RIGHT", 4, 0)
    detPageFS:SetParent(opt); detPageFS:ClearAllPoints()
    detPageFS:SetPoint("LEFT", detNext, "RIGHT", 6, 0)
    local dc = GameFontDisableSmall and GameFontDisableSmall:GetTextColor()
    if dc then detPageFS:SetTextColor(GameFontDisableSmall:GetTextColor())
    else detPageFS:SetTextColor(0.5, 0.5, 0.5) end

    activateBtn:SetParent(opt); activateBtn:ClearAllPoints()
    activateBtn:SetPoint("TOPLEFT", detPrev, "BOTTOMLEFT", 0, -8)
    rateBtn:SetParent(opt); rateBtn:ClearAllPoints()
    rateBtn:SetPoint("LEFT", activateBtn, "RIGHT", 4, 0)
    deleteBtn:SetParent(opt); deleteBtn:ClearAllPoints()
    deleteBtn:SetPoint("LEFT", rateBtn, "RIGHT", 4, 0)

    -- RIGHT: selected Build (parchment) — READ-ONLY ONLY ---------------------------
    buildHeader:SetParent(det); buildHeader:ClearAllPoints()
    buildHeader:SetPoint("TOPLEFT", det, "TOPLEFT", 12, -8)

    nameFS:SetParent(det); nameFS:ClearAllPoints()
    nameFS:SetPoint("TOPLEFT", det, "TOPLEFT", 12, -28)
    nameFS:SetPoint("RIGHT", det, "RIGHT", -12, 0)
    metaFS:SetParent(det); metaFS:ClearAllPoints()
    metaFS:SetPoint("TOPLEFT", nameFS, "BOTTOMLEFT", 0, -4)
    metaFS:SetPoint("RIGHT", det, "RIGHT", -12, 0)

    for i, b in ipairs(detailRows) do
        b:SetParent(det); b:ClearAllPoints()
        b:SetPoint("TOPLEFT", metaFS, "BOTTOMLEFT", 0, -8 - (i - 1) * 18)
        b:SetPoint("RIGHT", det, "RIGHT", -12, 0)
    end

    -- make every relocated widget visible inside the panes
    for _, w in ipairs(relocatedWidgets()) do w:Show() end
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
    Status(""); RequestState(); f.Refresh()
end
function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
        -- restore the standalone dim color for the detail pager (GameFontDisableSmall)
        local dc = GameFontDisableSmall and GameFontDisableSmall:GetTextColor()
        if dc then detPageFS:SetTextColor(GameFontDisableSmall:GetTextColor())
        else detPageFS:SetTextColor(0.5, 0.5, 0.5) end
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    if self.SetBackdrop then
        self:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 11, right = 12, top = 12, bottom = 11 },
        })
    end
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleBuilds()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFBUILDS1 = "/builds"
SlashCmdList["COFFBUILDS"] = CoffingQuest_ToggleBuilds

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Builds|r loaded \226\128\148 /builds")
