--[[ CoffingQuest — Loot Filter (account-wide Auto-Loot + filter)

     The Synastria "Lootfilter", rebuilt on LoomPanel against the CoffingQuest server
     (LoomLootFilter.cpp). Behavior toggles on the left, per-category disposition on the
     right (each category cycles KEEP -> DESTROY -> SELL -> BANK), Apply submits the whole
     filter (full-submission, like the perks panel).

     Wire (LoomComm.h CS 64-65 / SS 112-113):
       CS 64 STATE  ""           request current filter -> SS 112
       CS 65 SET    "<payload>"  save + apply (full state)
       SS 112 STATE "<payload>"  current filter
       SS 113 RESULT "1|0,<msg>"
     payload = "en,lootEnemies,herb,mining,skin,chests,autoRB,showDestroyed,dontDestroy;a1..a13"
     3.3.5-safe: no SetShown/C_Timer.

     TWO-PANE JOURNAL CONTRACT (status panel, 2026-06-24):
       LEFT optionsPane (dark, ~38%) = ALL controls: the BEHAVIOR toggles, the per-category
         disposition cycle buttons, and Apply/Reset.
       RIGHT detailPane (parchment, ~62%) = DESCRIPTIVE info: a live readout of what
         auto-loot is currently doing (active toggles) plus, for the last-clicked category,
         what its current disposition (Keep/Destroy/Sell/Bank) means. Full wrapped text,
         no truncation, scrolls if it overflows.
     On embed every relocated widget is reparented into the panes and rendered borderless;
     LoomRestore reparents AND Hide()s each one so nothing lingers over the next hub view
     (mirrors the perks2 reference implementation). ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Loot Filter|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

local CS_STATE, CS_SET, SS_STATE, SS_RESULT = 64, 65, 112, 113
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK      = { 0.16, 0.10, 0.04 }  -- dark brown ink for the parchment body
local INK_GOLD = { 0.50, 0.30, 0.05 }  -- deep gold for headers on parchment
local LITE      = { 0.86, 0.86, 0.86 }
local LITE_GOLD = { 1, 0.82, 0 }

-- toggle order MUST match the server payload (LoomLootFilter.cpp Serialize/Parse)
local TOGGLES = {
    { key = "enabled",       label = "Enabled" },
    { key = "lootEnemies",   label = "Loot Enemies" },
    { key = "herb",          label = "Herbalism" },
    { key = "mining",        label = "Mining" },
    { key = "skinning",      label = "Skinning" },
    { key = "chests",        label = "Chests" },
    { key = "autoRB",        label = "Auto Resource Bank" },
    { key = "showDestroyed", label = "Show Destroyed Messages" },
    { key = "dontDestroy",   label = "Don't Destroy Items" },
}
-- category order MUST match server Category enum 1..13
local CATEGORIES = {
    "Quest Items", "Profession Items", "Attunable Items", "Bounty", "Armor Tokens",
    "Recipe & Mount", "Lockboxes", "Forged BoE", "Mythic BoE", "Keys", "Legendary",
    "Sell Junk", "Hunter Loot",
}
-- Categories still inert server-side (shown with a "not yet wired" note). [3] Attunable is now WIRED
-- (2026-07-17, LoomLootFilter.cpp: gate-attunable + not-yet-attuned-by-this-character), so it's removed.
local CQ_SPECIFIC = { [4] = true, [5] = true, [8] = true, [9] = true, [13] = true }
local ACTIONS = { [0] = "Keep", [1] = "Destroy", [2] = "Sell", [3] = "Bank" }
local ACTION_COLOR = { [0] = "cccccc", [1] = "ff6060", [2] = "ffd24a", [3] = "4cc2ff" }
local ACTION_DESC = {
    [0] = "Looted normally into your bags and kept. Nothing is sold, banked, or destroyed.",
    [1] = "Destroyed on pickup so it never clutters your bags. (Honors \"Don't Destroy Items\" — when that toggle is on, nothing is actually destroyed.)",
    [2] = "Automatically sold to a vendor the next time you visit one, turning the loot straight into coin.",
    [3] = "Routed into your Resource Bank automatically so it stays out of your bags but is never lost.",
}
local TOGGLE_DESC = {
    enabled       = "Master switch for the whole auto-loot filter.",
    lootEnemies   = "Auto-loots slain enemies.",
    herb          = "Auto-gathers Herbalism nodes.",
    mining        = "Auto-mines Mining nodes.",
    skinning      = "Auto-skins skinnable corpses.",
    chests        = "Auto-opens and loots chests.",
    autoRB        = "Sends banked categories to the Resource Bank.",
    showDestroyed = "Prints a chat line whenever an item is destroyed.",
    dontDestroy   = "Safety override: never destroy items, regardless of disposition.",
}

local state = { toggles = {}, action = {} }
for _, t in ipairs(TOGGLES) do state.toggles[t.key] = (t.key ~= "dontDestroy") end
for i = 1, #CATEGORIES do state.action[i] = 0 end
state.action[12] = 2   -- Sell Junk -> Sell (default)
state.action[2]  = 3   -- Profession -> Bank (default)

local panel = LoomPanel.Create({ name = "LoomLootFilterFrame", title = "Loot Filter", width = 540, height = 470 })
local content = panel:GetContent()

-- selected category for the right-pane detail (nil = show the auto-loot overview only)
local selectedCat = nil

-- ── left: behavior toggles ────────────────────────────────────────────────────
local toggleBtns = {}
local tHdr = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
tHdr:SetPoint("TOPLEFT", content, "TOPLEFT", 6, -4)
tHdr:SetText(Color(P.hexFrost, "BEHAVIOR"))
for i, t in ipairs(TOGGLES) do
    local cb = CreateFrame("CheckButton", "LoomLootFilterTgl" .. i, content, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", content, "TOPLEFT", 8, -20 - (i - 1) * 24)
    local fs = _G[cb:GetName() .. "Text"] or cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetText(t.label); fs:ClearAllPoints(); fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cb:SetScript("OnClick", function(self)
        state.toggles[t.key] = self:GetChecked() and true or false
        panel:RefreshDetail()
    end)
    toggleBtns[i] = cb
end

-- ── right: per-category disposition (cycle button) ────────────────────────────
local catBtns = {}
local cHdr = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
cHdr:SetPoint("TOPLEFT", content, "TOPLEFT", 250, -4)
cHdr:SetText(Color(P.hexFrost, "CATEGORY DISPOSITION"))
local function RefreshCatBtn(i)
    local b = catBtns[i]
    local a = state.action[i] or 0
    local lbl = CATEGORIES[i] .. ":  " .. Color(ACTION_COLOR[a], ACTIONS[a])
    if CQ_SPECIFIC[i] then lbl = lbl .. Color(P.hexMuted, "  (soon)") end
    b:SetText(lbl)
end
for i = 1, #CATEGORIES do
    local b = CreateFrame("Button", "LoomLootFilterCat" .. i, content, "LoomPanelButtonTemplate")
    b:SetSize(270, 22)
    b:SetPoint("TOPLEFT", content, "TOPLEFT", 250, -20 - (i - 1) * 24)
    if b.Text then b.Text:ClearAllPoints(); b.Text:SetPoint("LEFT", b, "LEFT", 8, 0) end
    -- The inherited $parentHL highlight has no anchors in the template, so it stretched the
    -- full 270px and no longer framed the left-anchored text. Pin it to the button.
    local hl = b:GetHighlightTexture()
    if hl then hl:ClearAllPoints(); hl:SetAllPoints(b) end
    b:SetScript("OnClick", function()
        state.action[i] = ((state.action[i] or 0) + 1) % 4
        selectedCat = i
        RefreshCatBtn(i)
        panel:RefreshDetail()
    end)
    catBtns[i] = b
end

local function RefreshUI()
    for i, t in ipairs(TOGGLES) do toggleBtns[i]:SetChecked(state.toggles[t.key] and true or false) end
    for i = 1, #CATEGORIES do RefreshCatBtn(i) end
    panel:RefreshDetail()
end

local function BuildPayload()
    local t = {}
    for _, tg in ipairs(TOGGLES) do t[#t + 1] = state.toggles[tg.key] and "1" or "0" end
    local a = {}
    for i = 1, #CATEGORIES do a[#a + 1] = tostring(state.action[i] or 0) end
    return table.concat(t, ",") .. ";" .. table.concat(a, ",")
end

local applyBtn = panel:AddActionButton("Apply", function() send(CS_SET, BuildPayload()) end, 90)
local resetBtn = panel:AddActionButton("Reset", function()
    for _, t in ipairs(TOGGLES) do state.toggles[t.key] = (t.key ~= "dontDestroy") end
    for i = 1, #CATEGORIES do state.action[i] = 0 end
    state.action[12] = 2; state.action[2] = 3
    RefreshUI()
end, 70)

-- ── RIGHT detail pane (parchment): live auto-loot info + selected disposition ──
-- FULL TEXT, NO TRUNCATION: the readout strings are full sentences. They live in a
-- SCROLLING content child so a long active-toggle list or disposition note never clips,
-- and each wrapping FontString is width-anchored with SetWordWrap(true) so the text
-- flows onto as many lines as it needs (no MaxLines cut, no manual ellipsis).
local detail = CreateFrame("Frame", nil, content)
detail:SetPoint("TOPLEFT", content, "TOPRIGHT", -260, -4)   -- standalone parking; re-anchored on embed
detail:SetSize(250, 440)
detail:Hide()   -- only shown while embedded in the hub (standalone keeps the legacy 2-column layout)

local DETAIL_PAD = 14
local dScroll = CreateFrame("ScrollFrame", "LoomLootFilterDetailScroll", detail, "UIPanelScrollFrameTemplate")
dScroll:SetPoint("TOPLEFT", DETAIL_PAD, -DETAIL_PAD)
dScroll:SetPoint("BOTTOMRIGHT", -DETAIL_PAD - 22, DETAIL_PAD)
local dContent = CreateFrame("Frame", nil, dScroll)
dContent:SetSize(1, 1)
dScroll:SetScrollChild(dContent)

local function detailTextWidth()
    local w = dContent:GetWidth()
    if not w or w < 1 then w = dScroll:GetWidth() or 360 end
    return math.max(w, 1)
end

local dTitle = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dTitle:SetPoint("TOPLEFT", 0, 0); dTitle:SetJustifyH("LEFT"); dTitle:SetWordWrap(true)

local dStatusLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dStatusLbl:SetPoint("TOPLEFT", dTitle, "BOTTOMLEFT", 0, -12); dStatusLbl:SetText("Auto-Loot Status"); dStatusLbl:SetJustifyH("LEFT")
local dStatus = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dStatus:SetPoint("TOPLEFT", dStatusLbl, "BOTTOMLEFT", 0, -4); dStatus:SetJustifyH("LEFT"); dStatus:SetWordWrap(true)

local dSourcesLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dSourcesLbl:SetPoint("TOPLEFT", dStatus, "BOTTOMLEFT", 0, -12); dSourcesLbl:SetText("Active Sources"); dSourcesLbl:SetJustifyH("LEFT")
local dSources = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dSources:SetPoint("TOPLEFT", dSourcesLbl, "BOTTOMLEFT", 0, -4); dSources:SetJustifyH("LEFT"); dSources:SetWordWrap(true)

local dDispLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dDispLbl:SetPoint("TOPLEFT", dSources, "BOTTOMLEFT", 0, -12); dDispLbl:SetText("Category Disposition"); dDispLbl:SetJustifyH("LEFT")
local dDisp = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dDisp:SetPoint("TOPLEFT", dDispLbl, "BOTTOMLEFT", 0, -4); dDisp:SetJustifyH("LEFT"); dDisp:SetWordWrap(true)

local dLegendLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dLegendLbl:SetPoint("TOPLEFT", dDisp, "BOTTOMLEFT", 0, -12); dLegendLbl:SetText("Disposition Key"); dLegendLbl:SetJustifyH("LEFT")
local dLegend = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dLegend:SetPoint("TOPLEFT", dLegendLbl, "BOTTOMLEFT", 0, -4); dLegend:SetJustifyH("LEFT"); dLegend:SetWordWrap(true)

local dHint = dContent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
dHint:SetPoint("TOPLEFT", dLegend, "BOTTOMLEFT", 0, -12); dHint:SetJustifyH("LEFT"); dHint:SetWordWrap(true)
dHint:SetText("Click a category on the left to cycle its disposition; the choice is detailed here. Press Apply to save.")

local function sizeDetailText()
    local w = detailTextWidth()
    for _, fs in ipairs({ dTitle, dStatusLbl, dStatus, dSourcesLbl, dSources,
                          dDispLbl, dDisp, dLegendLbl, dLegend, dHint }) do
        fs:SetWidth(w)
    end
end

dScroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 1 then dContent:SetWidth(w) end
    sizeDetailText()
end)
if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end

-- recolor the detail text for the surface it sits on (parchment ink vs dark light)
local function tintDetail(onParchment)
    local n, g = (onParchment and INK or LITE), (onParchment and INK_GOLD or LITE_GOLD)
    dTitle:SetTextColor(unpack(g))
    dStatusLbl:SetTextColor(unpack(g)); dSourcesLbl:SetTextColor(unpack(g))
    dDispLbl:SetTextColor(unpack(g)); dLegendLbl:SetTextColor(unpack(g))
    dStatus:SetTextColor(unpack(n)); dSources:SetTextColor(unpack(n))
    dDisp:SetTextColor(unpack(n)); dLegend:SetTextColor(unpack(n))
    dHint:SetTextColor(onParchment and 0.4 or 0.6, onParchment and 0.28 or 0.6, onParchment and 0.1 or 0.6)
end
tintDetail(false)

local function fitDetailHeight()
    local bottom = dHint:GetBottom()
    local top = dContent:GetTop()
    local h = (top and bottom) and ((top - bottom) + 8) or 1
    dContent:SetHeight(math.max(h, 1))
end
dContent:SetScript("OnUpdate", function(self)
    if self._fitPending then self._fitPending = nil; fitDetailHeight() end
end)

-- compose the live readouts from the current state
local SOURCE_KEYS = { "lootEnemies", "herb", "mining", "skinning", "chests" }
function panel:RefreshDetail()
    sizeDetailText()
    dTitle:SetText("Auto-Loot")

    if state.toggles.enabled then
        dStatus:SetText("Auto-loot is ENABLED. As you loot, items are sorted by the category dispositions on the left and handled automatically.")
    else
        dStatus:SetText("Auto-loot is DISABLED. Looting works normally and no automatic sorting, selling, banking, or destroying happens. Tick \"Enabled\" to turn it on.")
    end

    -- active loot sources
    local src = {}
    for _, k in ipairs(SOURCE_KEYS) do
        if state.toggles[k] then
            for _, t in ipairs(TOGGLES) do if t.key == k then src[#src + 1] = t.label end end
        end
    end
    local extras = {}
    if state.toggles.autoRB then extras[#extras + 1] = "Banked categories route to the Resource Bank." end
    if state.toggles.dontDestroy then extras[#extras + 1] = "\"Don't Destroy\" is on, so nothing will ever be destroyed." end
    if state.toggles.showDestroyed then extras[#extras + 1] = "Destroyed items are announced in chat." end
    local srcText
    if #src > 0 then srcText = "Looting from: " .. table.concat(src, ", ") .. "."
    else srcText = "No loot sources are active. Pick at least one (Loot Enemies, Herbalism, Mining, Skinning, Chests)." end
    if #extras > 0 then srcText = srcText .. "\n\n" .. table.concat(extras, "\n") end
    dSources:SetText(srcText)

    -- selected category disposition
    if selectedCat then
        local a = state.action[selectedCat] or 0
        local note = ("|cff%s%s|r is set to |cff%s%s|r.\n\n%s"):format(
            "ffd24a", CATEGORIES[selectedCat], ACTION_COLOR[a], ACTIONS[a], ACTION_DESC[a])
        if CQ_SPECIFIC[selectedCat] then
            note = note .. "\n\n(This category is not yet wired on the server \226\128\148 your choice is saved but currently inert.)"
        end
        dDisp:SetText(note)
    else
        dDisp:SetText("Click a category button on the left to choose what happens to that loot type. Its meaning shows here.")
    end

    -- static disposition key
    dLegend:SetText(("|cff%sKeep|r \226\128\148 %s\n|cff%sDestroy|r \226\128\148 %s\n|cff%sSell|r \226\128\148 %s\n|cff%sBank|r \226\128\148 %s"):format(
        ACTION_COLOR[0], ACTION_DESC[0],
        ACTION_COLOR[1], ACTION_DESC[1],
        ACTION_COLOR[2], ACTION_DESC[2],
        ACTION_COLOR[3], ACTION_DESC[3]))

    dContent._fitPending = true
end

-- ── server pushes ─────────────────────────────────────────────────────────────
on(SS_STATE, function(body)
    local semi = (body or ""):find(";")
    local tog = semi and body:sub(1, semi - 1) or (body or "")
    local act = semi and body:sub(semi + 1) or ""
    local ti = 0
    for v in tog:gmatch("([^,]+)") do
        ti = ti + 1
        local tg = TOGGLES[ti]
        if tg then state.toggles[tg.key] = (v == "1") end
    end
    local ai = 0
    for v in act:gmatch("([^,]+)") do
        ai = ai + 1
        if ai <= #CATEGORIES then state.action[ai] = tonumber(v) or 0 end
    end
    RefreshUI()
end)

on(SS_RESULT, function(body)
    local ok, msg = (body or ""):match("^(%d+),(.*)$")
    if msg and msg ~= "" and DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage((ok == "1" and Color("33ff99", "[Loot Filter] ") or Color("ff8080", "[Loot Filter] ")) .. msg)
    end
end)

panel:HookScript("OnShow", function() send(CS_STATE, ""); RefreshUI() end)

-- ── Hub embedding (two-pane) + openers ────────────────────────────────────────
-- The COMPLETE set of widgets relocated into the hub's optionsPane/detailPane on embed.
-- LoomRestore MUST reparent AND Hide() every one of them, or they linger over the next
-- hub view. Keep this list exhaustive: both column headers, every toggle checkbox, every
-- category cycle button, the Apply/Reset action buttons, and the detail container.
local function relocatedWidgets()
    local t = { tHdr, cHdr, detail, applyBtn, resetBtn }
    for _, cb in ipairs(toggleBtns) do t[#t + 1] = cb end
    for _, b in ipairs(catBtns) do t[#t + 1] = b end
    return t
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
    for _, w in ipairs(relocatedWidgets()) do
        local s = _saved[w]
        w:SetParent((s and s.parent) or content)
        w:ClearAllPoints()
        if s and s.points and s.points[1] then
            for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
        end
        w:Hide()   -- explicit: nothing lingers over the next hub view
    end
    -- restore standalone visibility (detail stays hidden in standalone; controls re-show)
    for _, w in ipairs(relocatedWidgets()) do
        local s = _saved[w]
        if s and s.shown and w ~= detail then w:Show() end
    end
    tintDetail(false)
end

panel._embedded = false

-- Lay the LEFT options column out so it fits the narrow (~38%) dark pane with no overflow:
-- BEHAVIOR header + toggle checkboxes on top, then the CATEGORY DISPOSITION header + cycle
-- buttons, with Apply/Reset pinned at the very bottom. The RIGHT parchment hosts only the
-- borderless detail/info container.
local function layoutPanes(opt, det)
    snapshot()

    -- BEHAVIOR header + toggles
    tHdr:SetParent(opt); tHdr:ClearAllPoints()
    tHdr:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -6)
    for i, cb in ipairs(toggleBtns) do
        cb:SetParent(opt); cb:ClearAllPoints()
        cb:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -22 - (i - 1) * 22)
        cb:Show()
    end
    local togBlockH = 22 + #TOGGLES * 22 + 8

    -- CATEGORY DISPOSITION header + cycle buttons
    cHdr:SetParent(opt); cHdr:ClearAllPoints()
    cHdr:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -togBlockH)
    for i, b in ipairs(catBtns) do
        b:SetParent(opt); b:ClearAllPoints()
        b:SetSize(1, 20)   -- width comes from L/R anchors so it tracks the pane
        b:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -(togBlockH + 16) - (i - 1) * 21)
        b:SetPoint("RIGHT", opt, "RIGHT", -8, 0)
        if b.Text then b.Text:ClearAllPoints(); b.Text:SetPoint("LEFT", b, "LEFT", 8, 0) end
        b:Show()
    end

    -- Apply / Reset pinned bottom-right of the options pane
    applyBtn:SetParent(opt); applyBtn:ClearAllPoints()
    applyBtn:SetSize(86, 22)
    applyBtn:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -8, 8)
    applyBtn:Show()
    resetBtn:SetParent(opt); resetBtn:ClearAllPoints()
    resetBtn:SetSize(70, 22)
    resetBtn:SetPoint("RIGHT", applyBtn, "LEFT", -6, 0)
    resetBtn:Show()

    -- DETAIL pane (right/parchment): the info container fills it, borderless + ink text.
    detail:SetParent(det); detail:ClearAllPoints()
    detail:SetPoint("TOPLEFT", det, "TOPLEFT", 8, -8)
    detail:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -8, 8)
    detail:Show()
    tintDetail(true)
    sizeDetailText()
end

function panel:LoomEmbed(host)
    LoomHub_GenericEmbed(self, host, { title = self.TitleText, close = self.CloseButton, extra = { self.TitleBg } })
    local hub = _G.LoomHubContent
    local opt = hub and hub.optionsPane
    local det = hub and hub.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    send(CS_STATE, ""); RefreshUI()
end
function panel:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    LoomHub_GenericRestore(self)
end

function CoffingQuest_ToggleLootFilter() if panel:IsShown() then panel:Hide() else panel:Show() end end
function CoffingQuest_OpenLootFilter() if not panel:IsShown() then panel:Show() end end

SLASH_COFFLOOTFILTER1 = "/lootfilter"
SLASH_COFFLOOTFILTER2 = "/loot"
SlashCmdList["COFFLOOTFILTER"] = CoffingQuest_ToggleLootFilter

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Loot Filter") .. " loaded \226\128\148 /lootfilter")
