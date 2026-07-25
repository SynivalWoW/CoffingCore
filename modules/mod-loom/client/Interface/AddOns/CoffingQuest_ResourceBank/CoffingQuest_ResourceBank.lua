--[[ CoffingQuest — Resource Bank (account-wide fungible item VAULT)

     The Synastria "Resource Bank", ported onto CoffingQuest. A slot-free, account-wide
     vault of any stackable/non-bound item, shown as ONE flat searchable list with two
     sections — "Recently Looted" (gained this session) + "All Materials" — built on the
     shared LoomPanel chrome (!LoomShim/LoomPanel). Server backend = LoomResourceBank.cpp.

     Wire (mirrors LoomComm.h CS 60-63 / SS 110-111, verified vs LoomResourceBank.cpp):
       CS 60 STATE     ""                                  open + request snapshot
       CS 61 DEPOSIT   "all" | "class,<itemClass>" | "item,<entry>,<amt>"
       CS 62 WITHDRAW  "stack,<entry>" | "item,<entry>,<amt>" | "all,<entry>"
       CS 63 OPEN_AH   ""                                  remote neutral AH
       SS 110 STATE    "<entry>,<class>,<subclass>,<count>;..."   whole vault (pushed after every mutation)
       SS 111 RESULT   "1,<msg>" | "0,<msg>"               status toast

     "Recently Looted" = a CLIENT-SIDE baseline diff (gained = max(0, count - baseline)),
     baseline snapshot taken on the first SS 110 of the session; the Reset button re-snaps.
     3.3.5 rules: no SetShown/C_Timer; event + OnUpdate driven; FauxScrollFrame list.

     TWO-PANE JOURNAL CONTRACT (definitive Loom Hub format 2026-06-24):
       LEFT optionsPane (dark) = EVERY interactive widget: the search box, the searchable
         vault item LIST (items act on click — left=withdraw stack, shift=amount, right=all,
         ctrl=deposit — and every click SELECTS the row for the detail pane), and the three
         action buttons (Auction House / Deposit All / Reset) pinned at the bottom.
       RIGHT detailPane (parchment) = READ-ONLY ONLY: the summary (types & total) and the
         SELECTED item's details (icon, name, stored count, and the click-action help —
         full wrapped text, no clip). NOTHING interactive sits on the parchment.
       Standalone /resourcebank keeps the single LoomPanel frame (list + summary + buttons). ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Resource Bank|r requires !LoomShim (LoomNet + LoomPanel).")
    end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

-- opcodes (raw numbers; the shim routes by number). Lockstep with LoomComm.h CS 60-63 / SS 110-111.
local CS_STATE, CS_DEPOSIT, CS_WITHDRAW, CS_OPEN_AH = 60, 61, 62, 63
local SS_STATE, SS_RESULT = 110, 111

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK      = { 0.16, 0.10, 0.04 }     -- dark brown ink for the parchment
local INK_GOLD = { 0.50, 0.30, 0.05 }     -- deep gold for headings on parchment
local LITE      = { 0.91, 0.89, 0.93 }    -- light fg on the dark standalone frame
local LITE_GOLD = { 1, 0.82, 0 }

LoomResourceBankDB = LoomResourceBankDB or {}    -- reserved for future settings

-- ── state ────────────────────────────────────────────────────────────────────
local bank        = {}      -- bank[entry] = { entry, class, sub, count }
local vrows       = {}      -- visual rows: {kind="header",name,n} | {kind="item",entry,count,gained,name,tex,quality}
local baseline    = nil     -- session snapshot {entry=count}; set on first SS 110, reset by the Reset button
local searchText  = ""
local selectedEntry = nil   -- entry of the row last clicked (drives the detail pane)
local ROW_H, VISIBLE = 18, 16

local function FormatNum(n)
    n = n or 0
    if n >= 1000 then
        local s = tostring(n)
        local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
        return (out:gsub("^,", ""))
    end
    return tostring(n)
end

local function ResolveItem(entry)
    -- CRASH GATE: GetItemInfo string-derefs the item's name/desc fields and HARD-CRASHES the 3.3.5
    -- client on a server-only custom id (e.g. 9xxxxx mats) the client item DB lacks. GetItemIcon is
    -- icon-only (safe on ANY id); only deref GetItemInfo when the icon resolves (== client knows the
    -- item). Unknown/custom ids render as "#entry" with a generic icon — no crash.
    local tex = GetItemIcon and GetItemIcon(entry)
    local name, link, quality
    if tex then name, link, quality = GetItemInfo(entry) end
    return name, quality, tex or "Interface\\Icons\\INV_Misc_QuestionMark", link
end

-- ── panel (shared LoomPanel chrome) ───────────────────────────────────────────
local panel = LoomPanel.Create({
    name   = "LoomResourceBankFrame",   -- global name the Hub nav row resolves
    title  = "Resource Bank",
    width  = 470,
    height = 480,
    search = true,
})
local content = panel:GetContent()

-- summary (top of content; relocates into the detail pane on embed)
local summary = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
summary:SetPoint("TOPRIGHT", content, "TOPRIGHT", -24, 0)
summary:SetJustifyH("RIGHT")

-- ── scroll list ───────────────────────────────────────────────────────────────
local scroll = CreateFrame("ScrollFrame", "LoomResourceBankScroll", content, "FauxScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -18)
scroll:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -26, 2)

local rows = {}
local refresh   -- forward decl (BindFauxScroll's update fn)

local function RowClick(self, button)
    if not self.entry then return end
    selectedEntry = self.entry                              -- every click selects (drives detail pane)
    if button == "RightButton" then
        send(CS_WITHDRAW, "all," .. self.entry)            -- withdraw entire stored count
    elseif IsControlKeyDown() then
        send(CS_DEPOSIT, "item," .. self.entry .. ",0")    -- deposit all of this item from bags
    elseif IsShiftKeyDown() then
        local e = self.entry
        StaticPopupDialogs["COFFINGQUEST_VAULT_SPLIT"] = StaticPopupDialogs["COFFINGQUEST_VAULT_SPLIT"] or {
            text = "Withdraw how many?\n(stored: %d)",
            button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel",
            hasEditBox = true, maxLetters = 10,
            OnShow = function(s) s.editBox:SetText(""); s.editBox:SetFocus() end,
            OnAccept = function(s)
                local amt = tonumber(s.editBox:GetText())
                if amt and amt > 0 and s.data then send(CS_WITHDRAW, "item," .. s.data .. "," .. math.floor(amt)) end
            end,
            EditBoxOnEnterPressed = function(box)
                local pr = box:GetParent(); local amt = tonumber(box:GetText())
                if amt and amt > 0 and pr.data then send(CS_WITHDRAW, "item," .. pr.data .. "," .. math.floor(amt)) end
                pr:Hide()
            end,
            EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
            timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
        }
        local dlg = StaticPopup_Show("COFFINGQUEST_VAULT_SPLIT", self.count or 0)
        if dlg then dlg.data = e end
    else
        send(CS_WITHDRAW, "stack," .. self.entry)           -- withdraw one max stack
    end
    if refresh then refresh() end                           -- repaint selection highlight + detail
end

local function RowEnter(self)
    if not self.entry then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.link then GameTooltip:SetHyperlink(self.link)
    else GameTooltip:SetText(self.itemName or ("Item #" .. self.entry), 1, 1, 1) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Stored: " .. Color("ffffff", FormatNum(self.count or 0)), 0.6, 0.8, 1)
    GameTooltip:AddLine("Left-click: withdraw one stack", 0.6, 0.8, 0.6, true)
    GameTooltip:AddLine("Shift-click: withdraw an amount", 0.6, 0.8, 0.6, true)
    GameTooltip:AddLine("Right-click: withdraw all", 0.6, 0.8, 0.6, true)
    GameTooltip:AddLine("Ctrl-click: deposit this from bags", 0.8, 0.8, 0.6, true)
    GameTooltip:Show()
end

for i = 1, VISIBLE do
    local r = CreateFrame("Button", nil, content, "LoomPanelListRowTemplate")
    r:SetHeight(ROW_H)
    if i == 1 then
        r:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
        r:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, 0)
    else
        r:SetPoint("TOPLEFT", rows[i - 1], "BOTTOMLEFT", 0, 0)
        r:SetPoint("TOPRIGHT", rows[i - 1], "BOTTOMRIGHT", 0, 0)
    end
    -- a thin selection tint (matches perks2's selected-row treatment)
    r.SelTex = r:CreateTexture(nil, "BACKGROUND")
    r.SelTex:SetAllPoints()
    r.SelTex:SetTexture(0.45, 0.7, 1.0, 0.18)
    r.SelTex:Hide()
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:SetScript("OnClick", RowClick)
    r:SetScript("OnEnter", RowEnter)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = r
end

scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
    -- nudge the auto-created scrollbar; its OnValueChanged drives the ScrollFrame's
    -- OnVerticalScroll (bound by LoomPanel:BindFauxScroll) which repaints the rows.
    local sb = _G[self:GetName() .. "ScrollBar"]
    if sb then sb:SetValue(sb:GetValue() - delta * ROW_H) end
end)

-- ── build the two-section visual-row list from `bank` + filter ─────────────────
local function RebuildRows()
    vrows = {}
    local recent, all, types = {}, {}, 0
    for entry, rec in pairs(bank) do
        types = types + 1
        local name, quality, tex, link = ResolveItem(entry)
        local match = (searchText == "")
            or (name and name:lower():find(searchText, 1, true))
            or tostring(entry):find(searchText, 1, true)
        if match then
            local base = (baseline and baseline[entry]) or 0
            local gained = rec.count - base
            if gained < 0 then gained = 0 end
            local item = { kind = "item", entry = entry, count = rec.count, gained = gained,
                           name = name, tex = tex, quality = quality or 1, link = link }
            table.insert(all, item)
            if gained > 0 then table.insert(recent, item) end
        end
    end
    local matched = #all
    table.sort(all, function(a, b)
        local an, bn = a.name or ("zzz" .. a.entry), b.name or ("zzz" .. b.entry)
        if an == bn then return a.entry < b.entry end
        return an:lower() < bn:lower()
    end)
    table.sort(recent, function(a, b) return a.gained > b.gained end)

    if #recent > 0 then
        table.insert(vrows, { kind = "header", name = "Recently Looted", n = #recent })
        for _, it in ipairs(recent) do table.insert(vrows, it) end
    end
    table.insert(vrows, { kind = "header", name = "All Materials", n = #all })
    for _, it in ipairs(all) do table.insert(vrows, it) end
    return types, matched
end

local function fill(row, i)
    local vr = vrows[i]
    if not vr then row:Hide(); return end
    if vr.kind == "header" then
        row.Icon:Hide()
        row.Stripe:Hide()
        row.SelTex:Hide()
        row.Name:SetText(Color(P.hexFrost, vr.name) .. Color(P.hexMuted, "  (" .. (vr.n or 0) .. ")"))
        row.Count:SetText("")
        row.entry = nil
    else
        row.Icon:Show()
        row.Icon:SetTexture(vr.tex or "Interface\\Icons\\INV_Misc_QuestionMark")
        row.Stripe:Show()
        local cr, cg, cb = GetItemQualityColor(vr.quality or 1)
        row.Name:SetText(vr.name or ("#" .. vr.entry))
        row.Name:SetTextColor(cr, cg, cb)
        local ct = Color(P.hexGold, FormatNum(vr.count))
        if (vr.gained or 0) > 0 then ct = ct .. " " .. Color("33ff99", "+" .. FormatNum(vr.gained)) end
        row.Count:SetText(ct)
        row.entry, row.count = vr.entry, vr.count
        row.itemName = vr.name
        row.link = vr.link
        if selectedEntry and vr.entry == selectedEntry then row.SelTex:Show() else row.SelTex:Hide() end
    end
    row:Show()
end

-- ── detail pane (parchment): summary header + action buttons + selected item ──
-- Built lazily so the standalone frame stays a single column; on embed these widgets
-- relocate into LoomHubContent.detailPane and recolor for the parchment. FULL text,
-- word-wrapped, no truncation; a scroll lets long help overflow cleanly.
local detail            -- container frame (parented to detailPane on embed)
local dScroll, dContent
local dSummary, dIcon, dName, dStored, dHelpLbl, dHelp, dHint
local DETAIL_PAD = 14

local function detailTextWidth()
    local w = dContent and dContent:GetWidth()
    if not w or w < 1 then w = (dScroll and dScroll:GetWidth()) or 360 end
    return math.max(w - (dIcon and 44 or 0), 1)
end

local function sizeDetailText()
    if not dContent then return end
    local full = dContent:GetWidth()
    if not full or full < 1 then full = 360 end
    dSummary:SetWidth(full)
    dHelpLbl:SetWidth(full)
    dHelp:SetWidth(full)
    -- name/stored sit to the right of the icon
    local right = math.max(full - 44, 1)
    dName:SetWidth(right)
    dStored:SetWidth(right)
end

local function buildDetail()
    if detail then return end
    detail = CreateFrame("Frame", "LoomResourceBankDetail", panel)

    dScroll = CreateFrame("ScrollFrame", "LoomResourceBankDetailScroll", detail, "UIPanelScrollFrameTemplate")
    dScroll:SetPoint("TOPLEFT", DETAIL_PAD, -DETAIL_PAD)
    dScroll:SetPoint("BOTTOMRIGHT", -DETAIL_PAD - 22, DETAIL_PAD)   -- room for scrollbar; read-only, no button row
    dContent = CreateFrame("Frame", nil, dScroll)
    dContent:SetSize(1, 1)
    dScroll:SetScrollChild(dContent)

    -- summary header (types & total)
    dSummary = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    dSummary:SetPoint("TOPLEFT", 0, 0); dSummary:SetJustifyH("LEFT"); dSummary:SetWordWrap(true)

    -- selected item: icon + name + stored count
    dIcon = dContent:CreateTexture(nil, "ARTWORK")
    dIcon:SetSize(36, 36)
    dIcon:SetPoint("TOPLEFT", dSummary, "BOTTOMLEFT", 0, -16)
    dIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")

    dName = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    dName:SetPoint("TOPLEFT", dIcon, "TOPRIGHT", 8, -2); dName:SetJustifyH("LEFT"); dName:SetWordWrap(true)

    dStored = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    dStored:SetPoint("TOPLEFT", dName, "BOTTOMLEFT", 0, -4); dStored:SetJustifyH("LEFT"); dStored:SetWordWrap(true)

    dHelpLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dHelpLbl:SetPoint("TOPLEFT", dIcon, "BOTTOMLEFT", 0, -16); dHelpLbl:SetText("Actions"); dHelpLbl:SetJustifyH("LEFT")

    dHelp = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    dHelp:SetPoint("TOPLEFT", dHelpLbl, "BOTTOMLEFT", 0, -4); dHelp:SetJustifyH("LEFT"); dHelp:SetWordWrap(true)

    -- "select an item" hint (shown when nothing picked)
    dHint = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    dHint:SetPoint("TOPLEFT", dIcon, "TOPLEFT", 0, 0); dHint:SetJustifyH("LEFT"); dHint:SetWordWrap(true)
    dHint:SetText("Click an item on the left to view its details.")

    dScroll:SetScript("OnSizeChanged", function(self, w)
        if w and w > 1 then dContent:SetWidth(w) end
        sizeDetailText()
    end)
    if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end
end

-- recolor every detail FontString for the surface it sits on (parchment vs dark)
local function tintDetail(onParchment)
    if not detail then return end
    local n, g = (onParchment and INK or LITE), (onParchment and INK_GOLD or LITE_GOLD)
    dSummary:SetTextColor(unpack(g))
    dHelpLbl:SetTextColor(unpack(g))
    dHelp:SetTextColor(unpack(n))
    dStored:SetTextColor(unpack(n))
    dHint:SetTextColor(onParchment and 0.4 or 0.85, onParchment and 0.28 or 0.83, onParchment and 0.1 or 0.9)
    -- dName keeps the item-quality color set in paintDetail()
end

-- grow the scroll child so the bar can reach the bottom of long help text
local function fitDetailHeight()
    if not dContent then return end
    local top = dContent:GetTop()
    local last = dHint:IsShown() and dHint:GetBottom() or (dHelp:GetBottom() or dHint:GetBottom())
    local h = (top and last) and (top - last + 8) or 1
    dContent:SetHeight(math.max(h, 1))
end

local function paintDetail()
    if not detail then return end
    -- summary always shown (types & total)
    local types, total = 0, 0
    for _, rec in pairs(bank) do types = types + 1; total = total + (rec.count or 0) end
    dSummary:SetText(("Vault: %s   %s"):format(
        Color(P.hexGold, types .. " types"), Color(P.hexFrost, FormatNum(total) .. " total")))

    local rec = selectedEntry and bank[selectedEntry]
    if not rec then
        dHint:Show()
        dIcon:Hide(); dName:SetText(""); dStored:SetText("")
        dHelpLbl:Hide(); dHelp:SetText(""); dHelp:Hide()
    else
        dHint:Hide()
        local name, quality, tex = ResolveItem(selectedEntry)
        dIcon:Show(); dIcon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
        dName:SetText(name or ("Item #" .. selectedEntry))
        local cr, cg, cb = GetItemQualityColor(quality or 1)
        dName:SetTextColor(cr, cg, cb)
        dStored:SetText("Stored: " .. Color(P.hexGold, FormatNum(rec.count or 0)))
        dHelpLbl:Show()
        dHelp:Show()
        dHelp:SetText(
            "Left-click: withdraw one stack.\n" ..
            "Shift-click: withdraw a chosen amount.\n" ..
            "Right-click: withdraw all stored.\n" ..
            "Ctrl-click: deposit all of this item from your bags.")
    end
    sizeDetailText()
    dContent._fitPending = true
end

-- ── bind the list; refresh() = repaint everything ────────────────────────────
do
    local update = panel:BindFauxScroll(scroll, rows, ROW_H, function() return #vrows end, fill)
    refresh = function()
        local types, matched = RebuildRows()
        local total = 0
        for _, rec in pairs(bank) do total = total + (rec.count or 0) end
        summary:SetText(Color(P.hexGold, types .. " types") .. "   " .. Color(P.hexFrost, FormatNum(total) .. " total"))
        update()
        paintDetail()
    end
end

-- ── search ───────────────────────────────────────────────────────────────────
if panel.Search then
    panel.Search:HookScript("OnTextChanged", function(self)
        searchText = (self:GetText() or ""):lower()
        refresh()
    end)
end

-- ── action buttons (LoomPanel ButtonRow; relocate into the detail pane on embed) ──
local btnAH      = panel:AddActionButton("Auction House", function() send(CS_OPEN_AH, "") end, 110)
local btnDeposit = panel:AddActionButton("Deposit All", function() send(CS_DEPOSIT, "all") end, 100)
local btnReset   = panel:AddActionButton("Reset", function()
    baseline = {}
    for entry, rec in pairs(bank) do baseline[entry] = rec.count end
    refresh()
end, 70)

-- ── server pushes ─────────────────────────────────────────────────────────────
on(SS_STATE, function(body)
    bank = {}
    for chunk in string.gmatch(body or "", "([^;]+)") do
        local e, cls, s, c = chunk:match("^(%d+),(%d+),(%d+),(%d+)$")
        if e then
            bank[tonumber(e)] = { entry = tonumber(e), class = tonumber(cls), sub = tonumber(s), count = tonumber(c) }
        end
    end
    if not baseline then   -- first snapshot of the session = the "looted since login" baseline
        baseline = {}
        for entry, rec in pairs(bank) do baseline[entry] = rec.count end
    end
    if selectedEntry and not bank[selectedEntry] then selectedEntry = nil end   -- item fully withdrawn
    refresh()
end)

on(SS_RESULT, function(body)
    local ok, msg = (body or ""):match("^(%d+),(.*)$")
    if msg and msg ~= "" and DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage((ok == "1" and Color("33ff99", "[Vault] ") or Color("ff8080", "[Vault] ")) .. msg)
    end
    -- a fresh SS 110 always follows a mutation, so the list repaints itself.
end)

-- repaint when a deferred GetItemInfo resolves; run the deferred detail-height fit
panel:RegisterEvent("GET_ITEM_INFO_RECEIVED")
panel:HookScript("OnEvent", function(_, e)
    if e == "GET_ITEM_INFO_RECEIVED" and panel:IsShown() then refresh() end
end)
panel:HookScript("OnUpdate", function()
    if dContent and dContent._fitPending then dContent._fitPending = nil; fitDetailHeight() end
end)

panel:HookScript("OnShow", function()
    if panel.Search then panel.Search:SetText("") end
    searchText = ""
    send(CS_STATE, "")
    refresh()
end)

-- ── Loom Hub embedding (two-pane: list LEFT, summary+buttons+detail RIGHT) ─────
-- The COMPLETE set of widgets relocated into the hub panes on embed. LoomRestore MUST
-- reparent AND Hide() every one, or they linger over the next hub view: the panel Content
-- (summary + scroll + rows), the Search box, the detail container, and all three action
-- buttons (which live in panel.ButtonRow standalone).
local _saved = nil
local function relocatedWidgets()
    return { content, panel.Search, detail, btnAH, btnDeposit, btnReset }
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
            w:SetParent((s and s.parent) or panel)
            w:ClearAllPoints()
            if s and s.points and s.points[1] then
                for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
            end
            w:Hide()
        end
    end
end

local function layoutPanes(opt, det)
    buildDetail()
    snapshot()

    -- LEFT options pane (dark) = EVERY interactive widget: search box at the top, the three
    -- action buttons pinned to the bottom-left, and the searchable vault list filling the
    -- space between them. NOTHING interactive goes on the parchment.
    if panel.Search then
        panel.Search:SetParent(opt); panel.Search:ClearAllPoints()
        panel.Search:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, -8)
        panel.Search:SetWidth(math.max((opt:GetWidth() or 200) - 20, 60))
        panel.Search:Show()
    end

    -- action buttons live at the bottom-left of the LEFT options pane.
    btnReset:SetParent(opt); btnReset:ClearAllPoints()
    btnReset:SetPoint("BOTTOMLEFT", opt, "BOTTOMLEFT", 10, 10)
    btnReset:Show()
    btnDeposit:SetParent(opt); btnDeposit:ClearAllPoints()
    btnDeposit:SetPoint("LEFT", btnReset, "RIGHT", 6, 0)
    btnDeposit:Show()
    btnAH:SetParent(opt); btnAH:ClearAllPoints()
    btnAH:SetPoint("LEFT", btnDeposit, "RIGHT", 6, 0)
    btnAH:Show()

    -- the vault list fills between the search box and the action-button row.
    content:SetParent(opt); content:ClearAllPoints()
    content:SetPoint("TOPLEFT", opt, "TOPLEFT", 6, -34)
    content:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -6, 38)
    content:Show()
    -- the per-content summary is redundant on the LEFT now (it lives on the parchment);
    -- keep it hidden in embed so the list starts at the top.
    summary:Hide()

    -- RIGHT detail pane (parchment) = READ-ONLY ONLY: the detail container (summary +
    -- selected-item icon/name/stored + click-action help text) fills it borderless. No
    -- buttons, dropdowns, edit boxes, or any interactive widget sit on the parchment.
    detail:SetParent(det); detail:ClearAllPoints()
    detail:SetPoint("TOPLEFT", det, "TOPLEFT", 8, -8)
    detail:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -8, 8)
    detail:Show()

    tintDetail(true)
    sizeDetailText()
end

function panel:LoomEmbed(host)
    LoomHub_GenericEmbed(self, host, { title = self.TitleText, close = self.CloseButton, extra = { self.TitleBg } })
    local cont = _G.LoomHubContent
    local opt = cont and cont.optionsPane
    local det = cont and cont.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    send(CS_STATE, "")
    refresh()
end
function panel:LoomRestore()
    if self._embedded then
        restoreSaved()
        summary:Show()
        if panel.Search then panel.Search:Show() end
        content:Show()
        tintDetail(false)
        self._embedded = false
    end
    LoomHub_GenericRestore(self)
end

-- ── public opener / toggle (names the Hub nav + slash resolve) ────────────────
function CoffingQuest_ToggleResourceBank()
    if panel:IsShown() then panel:Hide() else panel:Show() end
end
function CoffingQuest_OpenResourceBank()
    if not panel:IsShown() then panel:Show() end
end

SLASH_COFFRESOURCEBANK1 = "/resourcebank"
SLASH_COFFRESOURCEBANK2 = "/vault"
SlashCmdList["COFFRESOURCEBANK"] = CoffingQuest_ToggleResourceBank

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Resource Bank") .. " loaded \226\128\148 /resourcebank")
