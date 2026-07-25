--[[ CoffingQuest — Loot Database (live item -> drop-source search)

     The Synastria "Loot Database", rebuilt on LoomPanel. Type an item name; the server
     (LoomLootDB.cpp) searches item_template + creature_loot_template live and pushes back
     matching items with the creatures that drop them. No baked data file.

     Wire (LoomComm.h CS 66 / SS 114):
       CS 66 SEARCH   "<name fragment>"  (sent on Enter)
       SS 114 RESULTS "<entry>,<name>,<src1~pct1|src2~pct2|...>;..."  (up to 40 items)
         Each source carries its creature_loot_template drop chance to 1 decimal
         ("Kobold Miner~34.2" renders "Kobold Miner — 34.2%"); pct 0 = group-rolled/
         reference chance the direct row doesn't state, shown without a %. Plain
         "name" tokens (the pre-chance wire format) still parse.
     3.3.5-safe: no SetShown/C_Timer; FauxScrollFrame list.

     TWO-PANE JOURNAL CONTRACT (Loom Hub embed, 2026-06-24):
       LEFT optionsPane (dark, ~38%) = the search box + status prompt + the scrolling
         results list (item icon + quality-colored name + 'N sources'). Borderless.
       RIGHT detailPane (parchment, ~62%) = the LEFT-CLICKED item's drop-source readout
         ('Drops from:' — promoted out of the hover tooltip) shown FULL with no truncation
         in a scrolling, word-wrapped surface, plus the prompt/'Searching...' status echo.
       perks2.lua is the reference embed/restore implementation; this mirrors it. ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Loot Database|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

local CS_SEARCH, SS_RESULTS = 66, 114
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK      = { 0.16, 0.10, 0.04 }   -- dark brown ink for the parchment body
local INK_GOLD = { 0.50, 0.30, 0.05 }   -- deep gold for headers on parchment
local INK_MUTE = { 0.40, 0.32, 0.18 }   -- muted brown for "no source" / hints
local LITE      = { 0.90, 0.90, 0.90 }
local LITE_GOLD = { 0.30, 0.76, 1.0 }   -- frost header on dark
local LITE_MUTE = { 0.48, 0.45, 0.43 }

local results = {}      -- { {entry, name, sources={...}}, ... }
local ROW_H, VISIBLE = 18, 17
local QUERY_PENDING = {}

local panel = LoomPanel.Create({ name = "LoomLootDBFrame", title = "Loot Database", width = 500, height = 480, search = true })
local content = panel:GetContent()

local prompt = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
prompt:SetPoint("TOP", content, "TOP", 0, -2)
prompt:SetText(Color(P.hexMuted, "Type an item name below and press Enter."))

local scroll = CreateFrame("ScrollFrame", "LoomLootDBScroll", content, "FauxScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -18)
scroll:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -26, 2)

-- ── selection state (drives the right detail pane) ──────────────────────────────
local selectedIdx = nil

local rows = {}
local function RowEnter(self)
    if not self.idx then return end
    local rec = results[self.idx]
    if not rec then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if rec.link then GameTooltip:SetHyperlink(rec.link)
    else GameTooltip:SetText(rec.name or ("Item #" .. rec.entry), 1, 1, 1) end
    GameTooltip:AddLine(" ")
    if rec.sources and #rec.sources > 0 then
        GameTooltip:AddLine(Color(P.hexFrost, "Drops from:"))
        for _, s in ipairs(rec.sources) do GameTooltip:AddLine("  " .. s, 0.9, 0.9, 0.9, true) end
    else
        GameTooltip:AddLine(Color(P.hexMuted, "No creature drop source on record."))
    end
    GameTooltip:Show()
end
for i = 1, VISIBLE do
    local r = CreateFrame("Button", nil, content, "LoomPanelListRowTemplate")
    r:SetHeight(ROW_H)
    if i == 1 then r:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0); r:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, 0)
    else r:SetPoint("TOPLEFT", rows[i-1], "BOTTOMLEFT", 0, 0); r:SetPoint("TOPRIGHT", rows[i-1], "BOTTOMRIGHT", 0, 0) end
    r:SetScript("OnEnter", RowEnter)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- LEFT-click selects: the chosen item's drop sources are promoted to the right pane.
    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints(); r.sel:SetTexture(0.45, 0.7, 1.0, 0.18); r.sel:Hide()
    r:SetScript("OnClick", function(self)
        if self.idx then selectedIdx = self.idx; if panel.RefreshList then panel:RefreshList() end; panel._paintDetail() end
    end)
    rows[i] = r
end
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
    local sb = _G[self:GetName() .. "ScrollBar"]
    if sb then sb:SetValue(sb:GetValue() - delta * ROW_H) end
end)

-- ── RIGHT detail pane (parchment): the selected item's drop sources, FULL + scrolling ──
-- The 'Drops from:' source list used to live only in the hover tooltip. Here it is promoted
-- to a persistent right-side readout: a scrolling content child whose wrapping FontStrings
-- are width-anchored with SetWordWrap(true) so long creature names / long lists never clip.
local detail = CreateFrame("Frame", "LoomLootDBDetail", panel)
detail:SetPoint("TOPRIGHT", panel, "BOTTOMRIGHT", -8, 8)   -- parked off-frame standalone; re-anchored on embed
detail:SetSize(10, 10)
detail:Hide()

local DETAIL_PAD = 14
local dScroll = CreateFrame("ScrollFrame", "LoomLootDBDetailScroll", detail, "UIPanelScrollFrameTemplate")
dScroll:SetPoint("TOPLEFT", DETAIL_PAD, -DETAIL_PAD)
dScroll:SetPoint("BOTTOMRIGHT", -DETAIL_PAD - 22, DETAIL_PAD)
local dContent = CreateFrame("Frame", nil, dScroll)
dContent:SetSize(1, 1)
dScroll:SetScrollChild(dContent)

local function detailTextWidth()
    local w = dContent:GetWidth()
    if not w or w < 1 then w = dScroll:GetWidth() or 320 end
    return math.max(w, 1)
end

local dIcon = dContent:CreateTexture(nil, "ARTWORK")
dIcon:SetSize(28, 28); dIcon:SetPoint("TOPLEFT", 0, 0)
local dName = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dName:SetPoint("TOPLEFT", dIcon, "TOPRIGHT", 8, -2); dName:SetPoint("RIGHT", dContent, "RIGHT", 0, 0)
dName:SetJustifyH("LEFT"); dName:SetWordWrap(true)

local dSrcLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dSrcLbl:SetPoint("TOPLEFT", dIcon, "BOTTOMLEFT", 0, -14); dSrcLbl:SetJustifyH("LEFT")
dSrcLbl:SetText("Drops from:")

local dSrc = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dSrc:SetPoint("TOPLEFT", dSrcLbl, "BOTTOMLEFT", 0, -6); dSrc:SetJustifyH("LEFT"); dSrc:SetWordWrap(true)

-- quiet hint shown when nothing is selected
local dHint = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
dHint:SetPoint("CENTER", 0, 0); dHint:SetText("Left-click an item to view its drop sources.")

local function sizeDetailText()
    local w = detailTextWidth()
    dName:SetWidth(0)            -- name is L/R anchored; let it use the anchor span
    dSrc:SetWidth(w); dSrcLbl:SetWidth(w)
end

dScroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 1 then dContent:SetWidth(w) end
    sizeDetailText()
end)
if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end

-- detail text recolors for the surface it sits on (parchment ink vs dark-frame light)
local function tintDetail(onParchment)
    local body = onParchment and INK or LITE
    local gold = onParchment and INK_GOLD or LITE_GOLD
    local mute = onParchment and INK_MUTE or LITE_MUTE
    dName:SetTextColor(unpack(gold))
    dSrcLbl:SetTextColor(unpack(gold))
    dSrc:SetTextColor(unpack(body))
    dHint:SetTextColor(unpack(mute))
end
tintDetail(false)

-- grow the scroll child so the bar reaches the bottom of a long source list
local function fitDetailHeight()
    local top = dContent:GetTop()
    local bottom = dSrc:GetBottom()
    local h = (top and bottom) and ((top - bottom) + 8) or 1
    dContent:SetHeight(math.max(h, 1))
end
dContent:SetScript("OnUpdate", function(self)
    if self._fitPending then self._fitPending = nil; fitDetailHeight() end
end)

local function ResolveItem(entry)
    -- CRASH GATE (see client crash audit): the live server search returns custom 9xxxxx ids the client
    -- item DB lacks; a blind GetItemInfo string-derefs and HARD-CRASHES on paint. GetItemIcon is safe on
    -- any id; deref GetItemInfo only when it resolves. Custom ids -> the server-sent name (rec.name) /
    -- "#entry" via fill() + a generic icon (no crash).
    local tex = GetItemIcon and GetItemIcon(entry)
    local name, link, quality
    if tex then name, link, quality = GetItemInfo(entry) end
    return name, link, quality, tex or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- Paint the right detail pane from the currently selected result.
function panel._paintDetail()
    local rec = selectedIdx and results[selectedIdx]
    if not rec then
        dHint:Show()
        dIcon:Hide(); dName:SetText(""); dSrcLbl:Hide(); dSrc:SetText("")
        dContent:SetHeight(1)
        return
    end
    dHint:Hide(); dSrcLbl:Show()
    sizeDetailText()
    local name, link, quality, tex = ResolveItem(rec.entry)
    rec.link = link
    dIcon:Show(); dIcon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
    dName:SetText(name or rec.name or ("Item #" .. rec.entry))
    local cr, cg, cb = GetItemQualityColor(quality or rec.q or 1)
    dName:SetTextColor(cr, cg, cb)   -- always quality-color the item name (both surfaces)
    if rec.sources and #rec.sources > 0 then
        dSrcLbl:SetText(("Drops from:  (%d)"):format(#rec.sources))
        dSrc:SetText("• " .. table.concat(rec.sources, "\n• "))
    else
        dSrcLbl:SetText("Drops from:")
        dSrc:SetText("No creature drop source on record.")
    end
    dContent._fitPending = true
end

local function fill(row, i)
    local rec = results[i]
    if not rec then row:Hide(); return end
    local name, link, quality, tex = ResolveItem(rec.entry)
    rec.link = link
    row.Icon:Show(); row.Icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
    row.Stripe:Show()
    local cr, cg, cb = GetItemQualityColor(quality or rec.q or 1)
    row.Name:SetText(name or rec.name or ("#" .. rec.entry))
    row.Name:SetTextColor(cr, cg, cb)
    local n = rec.sources and #rec.sources or 0
    row.Count:SetText(n > 0 and Color(P.hexFrost, n .. (n == 1 and " source" or " sources")) or Color(P.hexMuted, "—"))
    row.idx = i
    if selectedIdx == i then row.sel:Show() else row.sel:Hide() end
    row:Show()
end

local refresh
do
    local update = panel:BindFauxScroll(scroll, rows, ROW_H, function() return #results end, fill)
    refresh = update
    -- expose a list-only repaint (used by row OnClick to update selection highlight)
    function panel:RefreshList() update() end
end

-- search on Enter
if panel.Search then
    panel.Search:HookScript("OnEnterPressed", function(self)
        local q = (self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if #q >= 2 then prompt:SetText(Color(P.hexMuted, "Searching \"" .. q .. "\"...")); send(CS_SEARCH, q) end
        self:ClearFocus()
    end)
end

-- "name~34.2" -> "name — 34.2%" display string; pct 0/absent -> just the name.
local function SourceDisplay(tok)
    local name, pct = tok:match("^(.-)~([%d%.]+)$")
    if not name then return tok end
    name = name:gsub("%s+$", "")
    local n = tonumber(pct)
    if not n or n <= 0 then return name end
    return name .. " \226\128\148 " .. pct .. "%"
end

on(SS_RESULTS, function(body)
    results = {}
    selectedIdx = nil
    for chunk in string.gmatch(body or "", "([^;]+)") do
        local entry, name, src = chunk:match("^(%d+),([^,]*),(.*)$")
        if entry then
            local sources = {}
            if src and src ~= "" then for s in string.gmatch(src, "([^|]+)") do sources[#sources + 1] = SourceDisplay(s) end end
            results[#results + 1] = { entry = tonumber(entry), name = name, sources = sources }
        end
    end
    prompt:SetText(#results > 0 and Color(P.hexMuted, #results .. " item(s) found.") or Color(P.hexMuted, "No items found."))
    refresh()
    panel._paintDetail()
end)

panel:RegisterEvent("GET_ITEM_INFO_RECEIVED")
panel:HookScript("OnEvent", function(_, e)
    if e == "GET_ITEM_INFO_RECEIVED" and panel:IsShown() then refresh(); panel._paintDetail() end
end)

-- ════ Loom Hub two-pane embedding ═════════════════════════════════════════════════
-- The COMPLETE set of widgets relocated into optionsPane / detailPane on embed. LoomRestore
-- MUST reparent AND Hide() every one so nothing lingers over the next hub view (perks2.lua
-- is the reference). LEFT  = Search + content(prompt/scroll/rows live inside it).
--                     RIGHT = detail (its scroll/text live inside it).
local _saved = nil
local function relocatedWidgets()
    return { panel.Search, content, detail }
end
local function snapshot()
    if _saved then return end
    _saved = {}
    for _, w in ipairs(relocatedWidgets()) do
        if w then
            local pts = {}
            for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
            _saved[w] = { parent = w:GetParent(), points = pts }
        end
    end
end
local function restoreSaved()
    if not _saved then return end
    for _, w in ipairs(relocatedWidgets()) do
        if w then
            local s = _saved[w]
            w:SetParent(s and s.parent or panel)
            w:ClearAllPoints()
            if s and s.points and s.points[1] then
                for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
            end
            w:Hide()
        end
    end
    tintDetail(false)
end

local function layoutPanes(opt, det)
    snapshot()
    -- LEFT options pane: search box pinned to the bottom, the content list filling above it.
    if panel.Search then
        panel.Search:SetParent(opt); panel.Search:ClearAllPoints()
        panel.Search:SetPoint("BOTTOMLEFT", opt, "BOTTOMLEFT", 8, 8)
        panel.Search:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -8, 8)
        panel.Search:Show()
    end
    content:SetParent(opt); content:ClearAllPoints()
    content:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -8)
    content:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -8, 32)   -- leave room for the search box
    content:Show()

    -- RIGHT detail pane (parchment): the source readout fills it, borderless + ink text.
    detail:SetParent(det); detail:ClearAllPoints()
    detail:SetPoint("TOPLEFT", det, "TOPLEFT", 6, -6)
    detail:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -6, 6)
    detail:Show()
    tintDetail(true)
    sizeDetailText()
end

panel._embedded = false

function panel:LoomEmbed(host)
    LoomHub_GenericEmbed(self, host, { title = self.TitleText, close = self.CloseButton, extra = { self.TitleBg } })
    self:SetBackdrop(nil)
    local hub = _G.LoomHubContent
    local opt = hub and hub.optionsPane
    local det = hub and hub.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    refresh()
    self._paintDetail()
end
function panel:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    LoomHub_GenericRestore(self)
end

function CoffingQuest_ToggleLootDB() if panel:IsShown() then panel:Hide() else panel:Show() end end
function CoffingQuest_OpenLootDB() if not panel:IsShown() then panel:Show() end end

SLASH_COFFLOOTDB1 = "/lootdb"
SlashCmdList["COFFLOOTDB"] = CoffingQuest_ToggleLootDB

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Loot Database") .. " loaded \226\128\148 /lootdb")
