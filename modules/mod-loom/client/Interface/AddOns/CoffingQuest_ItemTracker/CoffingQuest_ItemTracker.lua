--[[ CoffingQuest — Item Tracker (account-wide wishlist + on-loot alert)

     The Synastria "Item Tracker", rebuilt on LoomPanel against LoomItemTracker.cpp. Track item
     entries you're hunting; when one is looted you get a chat + sound alert (server-side). Add by
     pasting/shift-clicking an item link or typing an item id; remove per row.

     Wire (LoomComm.h CS 67-68 / SS 115):
       CS 67 STATE  ""                                       -> SS 115
       CS 68 SET    "add,<entry>" | "remove,<entry>" | "clear"
       SS 115 STATE "<e1>,<e2>,..."
     3.3.5-safe: no SetShown/C_Timer; FauxScrollFrame list.

     TWO-PANE JOURNAL CONTRACT (Loom Hub embed):
       LEFT optionsPane  (dark, ~38%) = ALL controls: the "Add item" label + EditBox + Add button,
         and the scrolling list of tracked rows (icon + quality name + "remove"; click a row to
         untrack). Renders BORDERLESS.
       RIGHT detailPane (parchment, ~62%) = DESCRIPTIVE info for the hovered/selected item: its
         tooltip name + icon, the "Click to stop tracking" help, and an explainer of the on-loot
         alert behaviour. FULL wrapped text, no truncation; scrolls if it overflows.
       Standalone /tracker keeps a single LoomPanel frame (controls + list in its content). ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Item Tracker|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

local CS_STATE, CS_SET, SS_STATE = 67, 68, 115
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

local tracked = {}      -- array of entries
local ROW_H, VISIBLE = 18, 15
local QUERY_PENDING = {}

-- Parchment-friendly ink (dark) vs standalone-on-dark (light). Detail text recolors on embed.
local INK = { 0.16, 0.10, 0.04 }      -- dark brown ink for the parchment
local INK_GOLD = { 0.50, 0.30, 0.05 } -- deep gold for headings on parchment
local INK_MUTE = { 0.40, 0.30, 0.16 } -- muted brown for help text on parchment
local LITE = { 0.85, 0.85, 0.85 }
local LITE_GOLD = { 1, 0.82, 0 }
local LITE_MUTE = { 0.55, 0.55, 0.55 }

local panel = LoomPanel.Create({ name = "LoomItemTrackerFrame", title = "Item Tracker", width = 460, height = 470 })
local content = panel:GetContent()

-- ── add row (edit box + Add) ──────────────────────────────────────────────────
local addLabel = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
addLabel:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -4)
addLabel:SetText(Color(P.hexFrost, "Add item (link or id):"))

local edit = CreateFrame("EditBox", "LoomItemTrackerAdd", content, "InputBoxTemplate")
edit:SetSize(220, 18); edit:SetPoint("TOPLEFT", addLabel, "BOTTOMLEFT", 6, -4); edit:SetAutoFocus(false)

local function ParseEntry(txt)
    if not txt then return nil end
    local id = txt:match("item:(%d+)")          -- from a shift-clicked link
    if not id then id = txt:match("^%s*(%d+)%s*$") end   -- a bare item id
    return id and tonumber(id) or nil
end
local function DoAdd()
    local e = ParseEntry(edit:GetText())
    if e then send(CS_SET, "add," .. e); edit:SetText("") else
        if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexMuted, "[Tracker] paste an item link or type an item id.")) end
    end
    edit:ClearFocus()
end
edit:SetScript("OnEnterPressed", DoAdd)
edit:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)

local addBtn = CreateFrame("Button", nil, content, "LoomPanelButtonTemplate")
addBtn:SetSize(70, 20); addBtn:SetPoint("LEFT", edit, "RIGHT", 8, 0); addBtn:SetText("Add")
addBtn:SetScript("OnClick", DoAdd)

-- ── list ──────────────────────────────────────────────────────────────────────
local scroll = CreateFrame("ScrollFrame", "LoomItemTrackerScroll", content, "FauxScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -50)
scroll:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -26, 2)

-- forward decls (the detail pane is built below; rows reference paintDetail)
local paintDetail
local selectedEntry = nil

local rows = {}
local function RowClick(self)
    if self.entry then send(CS_SET, "remove," .. self.entry) end
end
local function RowEnter(self)
    if not self.entry then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.link then GameTooltip:SetHyperlink(self.link) else GameTooltip:SetText(self.itemName or ("#" .. self.entry), 1, 1, 1) end
    GameTooltip:AddLine(" "); GameTooltip:AddLine("Click to stop tracking.", 0.6, 0.8, 0.6)
    GameTooltip:Show()
    -- Mirror the hovered item into the detail pane (full info, no truncation).
    selectedEntry = self.entry
    if paintDetail then paintDetail(self.entry, self.itemName, self.link, self.quality, self.tex) end
end
for i = 1, VISIBLE do
    local r = CreateFrame("Button", nil, content, "LoomPanelListRowTemplate")
    r:SetHeight(ROW_H)
    if i == 1 then r:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0); r:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, 0)
    else r:SetPoint("TOPLEFT", rows[i-1], "BOTTOMLEFT", 0, 0); r:SetPoint("TOPRIGHT", rows[i-1], "BOTTOMRIGHT", 0, 0) end
    r:SetScript("OnClick", RowClick)
    r:SetScript("OnEnter", RowEnter)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = r
end
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
    local sb = _G[self:GetName() .. "ScrollBar"]
    if sb then sb:SetValue(sb:GetValue() - delta * ROW_H) end
end)

local function ResolveItem(entry)
    -- CRASH GATE (see client crash audit): a tracked custom id would string-deref in GetItemInfo and
    -- HARD-CRASH the 3.3.5 client. GetItemIcon is safe on any id; deref GetItemInfo only when it resolves.
    -- Custom/unknown ids -> "#entry" + generic icon (no crash).
    local tex = GetItemIcon and GetItemIcon(entry)
    local name, link, quality
    if tex then name, link, quality = GetItemInfo(entry) end
    return name, link, quality, tex or "Interface\\Icons\\INV_Misc_QuestionMark"
end
local function fill(row, i)
    local entry = tracked[i]
    if not entry then row:Hide(); return end
    local name, link, quality, tex = ResolveItem(entry)
    row.Icon:Show(); row.Icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
    row.Stripe:Show()
    local cr, cg, cb = GetItemQualityColor(quality or 1)
    row.Name:SetText(name or ("#" .. entry)); row.Name:SetTextColor(cr, cg, cb)
    row.Count:SetText(Color(P.hexMuted, "remove"))
    row.entry, row.link, row.itemName, row.quality, row.tex = entry, link, name, quality, tex
    row:Show()
end

local refresh
do local update = panel:BindFauxScroll(scroll, rows, ROW_H, function() return #tracked end, fill); refresh = update end

local clearBtn = panel:AddActionButton("Clear All", function() send(CS_SET, "clear") end, 90)

-- ── RIGHT detail pane (parchment): hovered/selected item info + alert explainer ──
-- FULL text, NO truncation: every multi-line FontString uses SetWordWrap(true)/JustifyH("LEFT")
-- and is width-anchored to the scroll content. A UIPanelScrollFrame lets long content scroll.
-- Built as standalone-parented children; relocated into detailPane on embed, hidden on restore.
local detail = CreateFrame("Frame", "LoomItemTrackerDetail", panel)
detail:Hide()   -- only shown while embedded in the hub

local DETAIL_PAD = 16
local dScroll = CreateFrame("ScrollFrame", "LoomItemTrackerDetailScroll", detail, "UIPanelScrollFrameTemplate")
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

local dIcon = dContent:CreateTexture(nil, "ARTWORK")
dIcon:SetSize(40, 40); dIcon:SetPoint("TOPLEFT", 0, 0)
dIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")

local dName = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dName:SetPoint("TOPLEFT", dIcon, "TOPRIGHT", 8, -2)
dName:SetPoint("RIGHT", dContent, "RIGHT", 0, 0)
dName:SetJustifyH("LEFT"); dName:SetWordWrap(true)

local dHelp = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dHelp:SetPoint("TOPLEFT", dIcon, "BOTTOMLEFT", 0, -10); dHelp:SetJustifyH("LEFT"); dHelp:SetWordWrap(true)

-- section: how the on-loot alert works
local dAboutLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dAboutLbl:SetPoint("TOPLEFT", dHelp, "BOTTOMLEFT", 0, -16); dAboutLbl:SetText("On-Loot Alert"); dAboutLbl:SetJustifyH("LEFT")
local dAbout = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dAbout:SetPoint("TOPLEFT", dAboutLbl, "BOTTOMLEFT", 0, -4); dAbout:SetJustifyH("LEFT"); dAbout:SetWordWrap(true)
dAbout:SetText("Tracking is account-wide. When any character on your account loots an item you're "
    .. "tracking, the server sends you a chat message and plays an alert sound \226\128\148 so you never "
    .. "miss a wishlisted drop, even while you're busy fighting or in another zone.")

-- section: how to add / remove
local dUsageLbl = dContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dUsageLbl:SetPoint("TOPLEFT", dAbout, "BOTTOMLEFT", 0, -16); dUsageLbl:SetText("Adding & Removing"); dUsageLbl:SetJustifyH("LEFT")
local dUsage = dContent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dUsage:SetPoint("TOPLEFT", dUsageLbl, "BOTTOMLEFT", 0, -4); dUsage:SetJustifyH("LEFT"); dUsage:SetWordWrap(true)
dUsage:SetText("Add an item by shift-clicking its link into the box on the left (or by typing its "
    .. "numeric item id) and pressing Add. To stop tracking, click its row in the list. Use Clear All "
    .. "to wipe the whole wishlist.")

-- a quiet hint shown when nothing is hovered yet
local dHint = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
dHint:SetPoint("CENTER", 0, 0); dHint:SetText("Hover a tracked item to view its details.")

local function sizeDetailText()
    local w = detailTextWidth()
    dHelp:SetWidth(w); dAbout:SetWidth(w); dUsage:SetWidth(w)
    dAboutLbl:SetWidth(w); dUsageLbl:SetWidth(w)
    -- dName wraps to the space right of the icon
    dName:SetWidth(math.max(w - 48, 1))
end

dScroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 1 then dContent:SetWidth(w) end
    sizeDetailText()
end)
if dScroll:GetWidth() and dScroll:GetWidth() > 1 then dContent:SetWidth(dScroll:GetWidth()) end

-- recolor the detail text for the surface it sits on (parchment ink vs dark)
local function tintDetail(onParchment)
    local ink   = onParchment and INK or LITE
    local gold  = onParchment and INK_GOLD or LITE_GOLD
    local mute  = onParchment and INK_MUTE or LITE_MUTE
    dName:SetTextColor(unpack(gold))
    dHelp:SetTextColor(unpack(mute))
    dAboutLbl:SetTextColor(unpack(gold)); dUsageLbl:SetTextColor(unpack(gold))
    dAbout:SetTextColor(unpack(ink)); dUsage:SetTextColor(unpack(ink))
    dHint:SetTextColor(onParchment and 0.4 or 1, onParchment and 0.28 or 0.82, onParchment and 0.1 or 0)
end
tintDetail(false)

-- grow the scroll child to fit the laid-out text so the scrollbar reaches the bottom
local function fitDetailHeight()
    local top = dContent:GetTop()
    local bottom = dUsage:GetBottom()
    local h
    if top and bottom then h = (top - bottom) + 8 else h = 1 end
    dContent:SetHeight(math.max(h, 1))
end
dContent:SetScript("OnUpdate", function(self)
    if self._fitPending then self._fitPending = nil; fitDetailHeight() end
end)

-- paint the hovered/selected item into the detail pane (full info, no truncation)
paintDetail = function(entry, name, link, quality, tex)
    if not entry then
        dHint:Show()
        dIcon:Hide(); dName:SetText(""); dHelp:SetText("")
        dAboutLbl:Hide(); dAbout:Hide(); dUsageLbl:Hide(); dUsage:Hide()
        dContent:SetHeight(1)
        return
    end
    dHint:Hide()
    dIcon:Show(); dIcon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
    dAboutLbl:Show(); dAbout:Show(); dUsageLbl:Show(); dUsage:Show()
    sizeDetailText()
    dName:SetText(name or ("#" .. entry))
    local cr, cg, cb = GetItemQualityColor(quality or 1)
    if cr then dName:SetTextColor(cr, cg, cb) end   -- quality colour overrides the heading tint
    dHelp:SetText("Currently tracked. Click its row in the list on the left to stop tracking it.")
    dContent._fitPending = true
end

-- ── net + events ────────────────────────────────────────────────────────────────
on(SS_STATE, function(body)
    tracked = {}
    for e in string.gmatch(body or "", "(%d+)") do tracked[#tracked + 1] = tonumber(e) end
    table.sort(tracked)
    refresh()
end)

panel:RegisterEvent("GET_ITEM_INFO_RECEIVED")
panel:HookScript("OnEvent", function(_, e) if e == "GET_ITEM_INFO_RECEIVED" and panel:IsShown() then refresh() end end)
panel:HookScript("OnShow", function() send(CS_STATE, "") end)

-- ── two-pane embed: controls/list -> optionsPane, detail -> detailPane ────────────
-- Save standalone parents/anchors/backdrops so LoomRestore can put everything back AND
-- explicitly Hide() every relocated widget (no lingering over the next hub view).
local _saved = nil
local relocatedToOptions = { addLabel, edit, addBtn, scroll, clearBtn }   -- + rows below
local function relocatedWidgets()
    local t = {}
    for _, w in ipairs(relocatedToOptions) do t[#t + 1] = w end
    for _, r in ipairs(rows) do t[#t + 1] = r end
    t[#t + 1] = detail
    return t
end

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
            w:SetParent(s.parent or content)
            w:ClearAllPoints()
            for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
        else
            w:SetParent(content)
        end
        -- detail is the embed-only parchment container -> keep hidden standalone.
        -- Every other relocated widget belongs to the standalone panel content and
        -- must be re-shown (it was visible before embed) so /tracker works after a
        -- hub round-trip; restore its home parent/anchors first, then re-Show.
        if w == detail then w:Hide() else w:Show() end
    end
    tintDetail(false)
end

panel._embedded = false

-- Lay the controls + list into the narrow (~38%) dark options pane (borderless), and the
-- item detail into the parchment (~62%) detail pane.
local function layoutPanes(opt, det)
    snapshot()

    -- LEFT: add label, edit + Add button, then the list filling the rest.
    addLabel:SetParent(opt); addLabel:ClearAllPoints()
    addLabel:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, -10)

    edit:SetParent(opt); edit:ClearAllPoints()
    edit:SetPoint("TOPLEFT", addLabel, "BOTTOMLEFT", 6, -6)
    edit:SetWidth(opt:GetWidth() - 110)

    addBtn:SetParent(opt); addBtn:ClearAllPoints()
    addBtn:SetPoint("LEFT", edit, "RIGHT", 8, 0)

    -- Clear All action button docks at the bottom-left of the options pane (LEFT).
    -- It rode in the panel's ButtonRow (BOTTOMRIGHT of the whole embed = over the
    -- parchment); pull it onto the dark pane so NOTHING interactive sits on parchment.
    clearBtn:SetParent(opt); clearBtn:ClearAllPoints()
    clearBtn:SetPoint("BOTTOMLEFT", opt, "BOTTOMLEFT", 10, 10)
    clearBtn:Show()

    scroll:SetParent(opt); scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", edit, "BOTTOMLEFT", -6, -10)
    scroll:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -26, 40)   -- leave room for Clear All
    for _, r in ipairs(rows) do r:SetParent(opt) end   -- rows are anchored to the scroll, just reparent

    -- RIGHT: detail container fills the parchment, borderless + ink text.
    detail:SetParent(det); detail:ClearAllPoints()
    detail:SetPoint("TOPLEFT", det, "TOPLEFT", 8, -8)
    detail:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -8, 8)
    detail:Show()
    tintDetail(true)
    sizeDetailText()
    paintDetail(nil)   -- start with the hover hint
end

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
    send(CS_STATE, "")
    refresh()
end

function panel:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    LoomHub_GenericRestore(self)
end

function CoffingQuest_ToggleItemTracker() if panel:IsShown() then panel:Hide() else panel:Show() end end
function CoffingQuest_OpenItemTracker() if not panel:IsShown() then panel:Show() end end

SLASH_COFFITEMTRACKER1 = "/tracker"
SLASH_COFFITEMTRACKER2 = "/itemtracker"
SlashCmdList["COFFITEMTRACKER"] = CoffingQuest_ToggleItemTracker

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Item Tracker") .. " loaded \226\128\148 /tracker")
