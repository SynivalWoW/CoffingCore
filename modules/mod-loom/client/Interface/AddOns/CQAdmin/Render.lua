--[[ CQAdmin — Render.lua
     The ONE generic, data-driven renderer. Replaces all of AzerothAdmin's
     Section*.lua + FunctionInit.lua pixel-tuned builders.

     Public contracts:
       CQAdmin:BuildUI()              one-time: sidebar (CQ cats, divider, stock cats),
                                      title-bar search box, log strip + settings row.
       CQAdmin:MakeButton(cmd,parent) pooled skinned command button; tooltip shows the
                                      full syntax; OnClick routes to the param form
                                      (rows with params), the confirm popup (destructive)
                                      or straight to CQAdmin:Send.
       CQAdmin:RenderCategory(cat)    Morpheus group headers + auto-flow grid into the
                                      scroll child (computed col/row, NO hand-tuned
                                      offsets). All widgets are pooled and recycled.
       CQAdmin:ShowCategory(id)       sidebar tab switch + render the chosen category.
       CQAdmin:ApplySearch(text)      live command-search: renders a synthetic category
                                      of matches across ALL categories.
       CQAdmin.MakeSyntax(cmd)        "<required> [optional]" syntax string for a row.

     Frame anchors expected from Frame.xml (set in its OnLoad):
       CQAdmin.Frame, CQAdmin.TitleBar, CQAdmin.Sidebar, CQAdmin.Content (ScrollFrame),
       CQAdmin.ScrollChild, CQAdmin.LogStrip
]]

CQAdmin = CQAdmin or {}
local CQAdmin = CQAdmin

-- ── layout constants (computed grid; no per-button offsets) ───────────────────
local BTN_W, BTN_H   = 178, 24
local GUTTER         = 6
local CONTENT_PAD    = 12
local HEADER_H       = 22
local GROUP_GAP      = 10
local INFO_CARD_H    = 56

local SEC_COLOR = {
    GM     = { 0.83, 0.69, 0.32 },  -- gold
    ADMIN  = { 0.92, 0.45, 0.45 },  -- red-ish (higher bar)
    PLAYER = { 0.55, 0.78, 0.55 },  -- green (low bar / testing)
}

-- ── shared Morpheus font objects (one create, reused) ─────────────────────────
local function EnsureFonts()
    if CQAdmin._fontsBuilt then return end
    CQAdmin._fontsBuilt = true

    local title = CreateFont("CQAdminMorpheusTitle")
    title:SetFont(CQAdmin.MORPHEUS, 22, "OUTLINE")
    title:SetTextColor(CQAdmin:Color("gold"))
    CQAdmin.FontTitle = title

    local header = CreateFont("CQAdminMorpheusHeader")
    header:SetFont(CQAdmin.MORPHEUS, 15, "OUTLINE")
    header:SetTextColor(CQAdmin:Color("gold"))
    CQAdmin.FontHeader = header

    local tab = CreateFont("CQAdminMorpheusTab")
    tab:SetFont(CQAdmin.MORPHEUS, 13, "")
    CQAdmin.FontTab = tab
end
CQAdmin.EnsureFonts = EnsureFonts

-- ── syntax string for tooltips / the param form ("<X> [Y]") ───────────────────
function CQAdmin.MakeSyntax(cmd)
    if cmd.template then
        local s = cmd.template
        for i, p in ipairs(cmd.params or {}) do
            s = s:gsub("%$" .. i, "<" .. (p.name or ("arg" .. i)) .. ">")
        end
        return s
    end
    local s = cmd.command or ""
    for _, p in ipairs(cmd.params or {}) do
        if p.optional then
            s = s .. " [" .. (p.name or "?") .. "]"
        else
            s = s .. " <" .. (p.name or "?") .. ">"
        end
    end
    return s
end

-- ══════════════════════════════════════════════════════════════════════════════
--  WIDGET POOLS — frames are never GC'd in 3.3.5, so the renderer recycles every
--  button/card/header/rule instead of abandoning them (matters for the live
--  search re-rendering on each keystroke).
-- ══════════════════════════════════════════════════════════════════════════════
local pools = { button = {}, card = {}, header = {}, rule = {} }

local function Release(w)
    w:Hide()
    w:ClearAllPoints()
    if w._cqPool then
        table.insert(pools[w._cqPool], w)
    end
end

-- ── shared button handlers (read self._cmd; pooled buttons are re-bound) ──────
local function Btn_OnClick(self)
    local cmd = self._cmd
    if not cmd or not cmd.command or cmd.command == "" then return end

    -- client-only pseudo-commands (no chat dispatch)
    if cmd.command == "*screenshot" then
        Screenshot()
        return
    end

    if cmd.params and #cmd.params > 0 then
        CQAdmin:OpenParamForm(cmd)      -- per-command inline form (ParamForm.lua)
        return
    end
    if cmd.destructive then
        CQAdmin:ConfirmSend(cmd.label or cmd.command, cmd.command)
    else
        CQAdmin:Send(cmd.command)
    end
end

local function Btn_OnEnter(self)
    local cmd = self._cmd
    self._edge:Show()
    self._bg:SetVertexColor(1.25, 1.25, 1.25)
    if not cmd then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local tr, tg, tb = CQAdmin:Color("gold")
    GameTooltip:AddLine(cmd.label or cmd.command, tr, tg, tb)
    if cmd.command and cmd.command:sub(1, 1) == "." then
        GameTooltip:AddLine(CQAdmin.MakeSyntax(cmd), 0.45, 0.78, 0.92, true)
    end
    if cmd.desc then
        GameTooltip:AddLine(cmd.desc, 0.80, 0.80, 0.80, true)
    end
    if cmd.params and #cmd.params > 0 then
        GameTooltip:AddLine("Opens a parameter form.", 0.45, 0.78, 0.92)
    end
    if cmd.sec then
        GameTooltip:AddLine("Requires: " .. cmd.sec, 0.6, 0.6, 0.6)
    end
    if cmd.destructive then
        GameTooltip:AddLine("Destructive - asks to confirm.", 0.92, 0.40, 0.40)
    end
    GameTooltip:Show()
end

local function Btn_OnLeave(self)
    self._edge:Hide()
    self._bg:SetVertexColor(1, 1, 1)
    GameTooltip:Hide()
end

local function Btn_OnMouseDown(self) self._bg:SetVertexColor(0.7, 0.7, 0.7) end
local function Btn_OnMouseUp(self)   self._bg:SetVertexColor(1, 1, 1) end

local function CreateCommandButton(parent)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(BTN_W, BTN_H)
    btn._cqPool = "button"

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(btn)
    bg:SetTexture(CQAdmin:Color("frostDeep"))
    btn._bg = bg

    local edge = btn:CreateTexture(nil, "BORDER")
    edge:SetAllPoints(btn)
    edge:SetTexture("Interface\\Buttons\\WHITE8X8")
    edge:SetVertexColor(CQAdmin:Color("gold"))
    edge:Hide()
    btn._edge = edge

    local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", 6, 0)
    label:SetPoint("RIGHT", -16, 0)
    label:SetJustifyH("LEFT")
    btn._label = label

    -- ">>" marker for rows that open the param form
    local more = btn:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    more:SetPoint("RIGHT", -4, 0)
    more:SetText("|cff73c7ea>>|r")
    btn._more = more

    btn:SetScript("OnClick",     Btn_OnClick)
    btn:SetScript("OnEnter",     Btn_OnEnter)
    btn:SetScript("OnLeave",     Btn_OnLeave)
    btn:SetScript("OnMouseDown", Btn_OnMouseDown)
    btn:SetScript("OnMouseUp",   Btn_OnMouseUp)
    return btn
end

local function CreateInfoCard(parent)
    local card = CreateFrame("Frame", nil, parent)
    card:SetSize(BTN_W * 3 + GUTTER * 2, INFO_CARD_H)
    card._cqPool = "card"
    card._isCard = true
    card._wide = true

    local cbg = card:CreateTexture(nil, "BACKGROUND")
    cbg:SetAllPoints(card)
    cbg:SetTexture(CQAdmin:Color("bgPanel"))

    local title = card:CreateFontString(nil, "OVERLAY")
    title:SetFontObject(CQAdmin.FontHeader)
    title:SetPoint("TOPLEFT", 8, -6)
    title:SetPoint("RIGHT", -8, 0)
    title:SetJustifyH("LEFT")
    card._title = title

    local body = card:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    body:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
    body:SetPoint("RIGHT", -8, 0)
    body:SetJustifyH("LEFT")
    card._body = body
    return card
end

function CQAdmin:MakeButton(cmd, parent)
    EnsureFonts()

    -- command=="" -> disabled info card (the Torment placeholder).
    if not cmd.command or cmd.command == "" then
        local card = table.remove(pools.card) or CreateInfoCard(parent)
        card:SetParent(parent)
        card._title:SetText(cmd.label or "Info")
        card._body:SetText(cmd.desc or "")
        card:Show()
        return card
    end

    local btn = table.remove(pools.button) or CreateCommandButton(parent)
    btn:SetParent(parent)
    btn._cmd = cmd
    btn._label:SetText(cmd.label or cmd.command)

    -- sec colour cue on the label
    local sc = cmd.sec and SEC_COLOR[cmd.sec]
    if sc then
        btn._label:SetTextColor(sc[1], sc[2], sc[3])
    else
        btn._label:SetTextColor(self:Color("textDim"))
    end

    if cmd.params and #cmd.params > 0 then
        btn._more:Show()
    else
        btn._more:Hide()
    end

    btn._bg:SetVertexColor(1, 1, 1)
    btn._edge:Hide()
    btn:Show()
    return btn
end

-- ── category renderer: Morpheus headers + auto-flow grid ──────────────────────
-- Lays groups top-to-bottom into the scroll child; commands auto-wrap into N
-- columns. Positions are computed (col,row) - no hand-tuned offsets. All widgets
-- come from / return to the pools.
function CQAdmin:RenderCategory(cat)
    EnsureFonts()
    local parent = self.ScrollChild
    if not parent or not cat then return end

    -- recycle previously-rendered widgets
    self._rendered = self._rendered or {}
    for _, w in ipairs(self._rendered) do
        Release(w)
    end
    wipe(self._rendered)

    local width = parent:GetWidth()
    if not width or width < 50 then width = 576 end  -- Content inner width fallback
    local cols = math.max(1, math.floor((width - CONTENT_PAD * 2 + GUTTER) / (BTN_W + GUTTER)))

    -- live-data tabs (server / tickets / accounts) reserve top space for the
    -- read-only panel ServerInfo.lua overlays there.
    local LIVE = { server = true, ticket = true, accounts = true }
    local y = -CONTENT_PAD
    if LIVE[cat.id] then y = y - 132 end

    for _, grp in ipairs(cat.groups) do
        -- group header (Morpheus, gold)
        local h = table.remove(pools.header)
        if not h then
            h = parent:CreateFontString(nil, "OVERLAY")
            h:SetFontObject(self.FontHeader)
            h._cqPool = "header"
        end
        h:SetPoint("TOPLEFT", CONTENT_PAD, y)
        h:SetText(grp.group)
        h:Show()
        table.insert(self._rendered, h)

        -- thin gold underline under the header
        local rule = table.remove(pools.rule)
        if not rule then
            rule = parent:CreateTexture(nil, "ARTWORK")
            rule:SetTexture(self:Color("gold"))
            rule:SetHeight(1)
            rule:SetAlpha(0.4)
            rule._cqPool = "rule"
        end
        rule:SetPoint("TOPLEFT", CONTENT_PAD, y - HEADER_H + 4)
        rule:SetPoint("RIGHT", parent, "RIGHT", -CONTENT_PAD, 0)
        rule:Show()
        table.insert(self._rendered, rule)

        y = y - HEADER_H

        -- flow the group's commands into the grid
        local col = 0
        for _, cmd in ipairs(grp.commands) do
            local w = self:MakeButton(cmd, parent)
            table.insert(self._rendered, w)

            if w._wide then
                -- info card spans the row; place at col 0 and advance a full row.
                if col ~= 0 then
                    y = y - (BTN_H + GUTTER)
                    col = 0
                end
                w:ClearAllPoints()
                w:SetPoint("TOPLEFT", CONTENT_PAD, y)
                w:SetWidth(width - CONTENT_PAD * 2)
                y = y - (INFO_CARD_H + GUTTER)
            else
                local x = CONTENT_PAD + col * (BTN_W + GUTTER)
                w:ClearAllPoints()
                w:SetPoint("TOPLEFT", x, y)
                col = col + 1
                if col >= cols then
                    col = 0
                    y = y - (BTN_H + GUTTER)
                end
            end
        end
        if col ~= 0 then
            y = y - (BTN_H + GUTTER)  -- close the partial last row
        end
        y = y - GROUP_GAP
    end

    local totalH = -y + CONTENT_PAD
    parent:SetHeight(math.max(totalH, 10))
    return totalH
end

-- ── sidebar tab switch + render ───────────────────────────────────────────────
function CQAdmin:ShowCategory(id)
    local cat = self.categoryById and self.categoryById[id]
    if not cat then return end
    self.currentCategory = id
    self._searchActive = false

    -- switching tabs clears an active search (guarded so the box's OnTextChanged
    -- doesn't immediately re-render the search view)
    if self.SearchBox and self.SearchBox:GetText() ~= "" then
        self._suppressSearch = true
        self.SearchBox:SetText("")
        self._suppressSearch = false
    end

    -- update sidebar selection visuals
    if self.sidebarButtons then
        for sid, sbtn in pairs(self.sidebarButtons) do
            if sid == id then
                sbtn._sel:Show()
                sbtn._label:SetTextColor(self:Color("gold"))
            else
                sbtn._sel:Hide()
                sbtn._label:SetTextColor(self:Color("textDim"))
            end
        end
    end

    -- title shows version + current category
    if self.TitleText then
        self.TitleText:SetText("CQAdmin |cff7a8794v" .. (self.VERSION or "?") .. "  -|r  " .. cat.label)
    end

    if self.CloseParamForm then self:CloseParamForm() end
    self:RenderCategory(cat)

    -- scroll back to top on switch
    if self.Content and self.Content.SetVerticalScroll then
        self.Content:SetVerticalScroll(0)
    end

    -- let ServerInfo refresh any live panel bound to this tab
    if self.OnCategoryShown then self:OnCategoryShown(id) end
end

-- ── live command search (title-bar editbox) ───────────────────────────────────
-- Renders a synthetic category of every command whose label/verb matches, grouped
-- as "Category > Group". Clearing the box restores the current category.
function CQAdmin:ApplySearch(text)
    if self._suppressSearch then return end
    text = (text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")

    if text == "" or #text < 2 then
        if self._searchActive then
            self._searchActive = false
            self:ShowCategory(self.currentCategory or self.defaultCategory)
        end
        return
    end

    self._searchActive = true
    local groups = {}
    local total = 0
    for _, cat in ipairs(self.categories) do
        for _, grp in ipairs(cat.groups) do
            local hits
            for _, cmd in ipairs(grp.commands) do
                if cmd.command and cmd.command ~= "" then
                    local hay = ((cmd.label or "") .. " " .. cmd.command):lower()
                    if hay:find(text, 1, true) then
                        hits = hits or {}
                        table.insert(hits, cmd)
                        total = total + 1
                    end
                end
            end
            if hits then
                table.insert(groups, { group = cat.label .. "  >  " .. grp.group, commands = hits })
            end
        end
    end
    if #groups == 0 then
        groups = { { group = "No commands match '" .. text .. "'", commands = {} } }
    end

    if self.TitleText then
        self.TitleText:SetText("CQAdmin |cff7a8794v" .. (self.VERSION or "?") .. "  -|r  Search (" .. total .. ")")
    end
    if self.sidebarButtons then
        for _, sbtn in pairs(self.sidebarButtons) do
            sbtn._sel:Hide()
            sbtn._label:SetTextColor(self:Color("textDim"))
        end
    end

    if self.CloseParamForm then self:CloseParamForm() end
    self:RenderCategory({ id = "search", label = "Search", groups = groups })
    if self.Content and self.Content.SetVerticalScroll then
        self.Content:SetVerticalScroll(0)
    end
end

-- ── one-time UI assembly ──────────────────────────────────────────────────────
function CQAdmin:BuildUI()
    if self._uiBuilt then return end
    if not self.Frame or not self.Sidebar or not self.ScrollChild then return end
    self._uiBuilt = true
    EnsureFonts()

    -- Title text (Morpheus, gold) on the title bar.
    if self.TitleText then
        self.TitleText:SetFontObject(self.FontTitle)
        self.TitleText:SetText("CQAdmin |cff7a8794v" .. (self.VERSION or "?") .. "|r")
    end

    -- ── live command-search box in the title bar (replaces the v1 shared
    --    parameter box: params now have their own per-command form) ────────────
    if self.TitleBar and not self.SearchBox then
        local lbl = self.TitleBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("RIGHT", self.TitleBar, "RIGHT", -230, 0)
        lbl:SetText("|cffd4af37Search:|r")
        self.SearchLabel = lbl

        local box = CreateFrame("EditBox", "CQAdminSearchBox", self.TitleBar)
        box:SetAutoFocus(false)
        box:SetSize(190, 20)
        box:SetPoint("LEFT", lbl, "RIGHT", 6, 0)
        box:SetFontObject("ChatFontNormal")
        box:SetMaxLetters(60)
        box:SetTextInsets(4, 4, 0, 0)
        local pbg = box:CreateTexture(nil, "BACKGROUND")
        pbg:SetAllPoints(box)
        pbg:SetTexture(0, 0, 0, 0.55)
        local pe = box:CreateTexture(nil, "BORDER")
        pe:SetPoint("TOPLEFT", -1, 1); pe:SetPoint("BOTTOMRIGHT", 1, -1)
        pe:SetTexture(self:Color("frost")); pe:SetAlpha(0.35)
        box:SetScript("OnEscapePressed", function(eb)
            eb:SetText("")            -- clears + restores the current category
            eb:ClearFocus()
        end)
        box:SetScript("OnEnterPressed", box.ClearFocus)
        box:SetScript("OnTextChanged", function(eb)
            CQAdmin:ApplySearch(eb:GetText())
        end)
        self.SearchBox = box
    end

    -- ── sidebar category list: CQ categories, divider, stock categories ───────
    self.sidebarButtons = {}
    local prev, dividerDone
    for _, cat in ipairs(self.categories) do
        -- divider before the first stock category
        if cat.stock and not dividerDone then
            dividerDone = true
            local d = CreateFrame("Frame", nil, self.Sidebar)
            d:SetSize(self.Sidebar:GetWidth() - 8, 14)
            if prev then
                d:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -2)
            else
                d:SetPoint("TOPLEFT", self.Sidebar, "TOPLEFT", 4, -6)
            end
            local line = d:CreateTexture(nil, "ARTWORK")
            line:SetHeight(1)
            line:SetPoint("LEFT", 4, 0)
            line:SetPoint("RIGHT", -4, 0)
            line:SetTexture(self:Color("gold"))
            line:SetAlpha(0.35)
            local dl = d:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            dl:SetPoint("CENTER", 0, 0)
            dl:SetText("  stock  ")
            prev = d
        end

        local sbtn = CreateFrame("Button", nil, self.Sidebar)
        sbtn:SetSize(self.Sidebar:GetWidth() - 8, 24)
        if prev then
            sbtn:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -2)
        else
            sbtn:SetPoint("TOPLEFT", self.Sidebar, "TOPLEFT", 4, -6)
        end
        prev = sbtn

        local bg = sbtn:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(sbtn)
        bg:SetTexture(self:Color("bgPanel"))
        bg:SetAlpha(0.4)

        -- selected = gold left bar
        local sel = sbtn:CreateTexture(nil, "ARTWORK")
        sel:SetWidth(3)
        sel:SetPoint("TOPLEFT", sbtn, "TOPLEFT", 0, 0)
        sel:SetPoint("BOTTOMLEFT", sbtn, "BOTTOMLEFT", 0, 0)
        sel:SetTexture(self:Color("gold"))
        sel:Hide()
        sbtn._sel = sel

        local lab = sbtn:CreateFontString(nil, "OVERLAY")
        lab:SetFontObject(self.FontTab)
        lab:SetPoint("LEFT", 10, 0)
        lab:SetPoint("RIGHT", -2, 0)
        lab:SetJustifyH("LEFT")
        lab:SetText(cat.label)
        lab:SetTextColor(self:Color("textDim"))
        sbtn._label = lab

        sbtn:SetScript("OnEnter", function() bg:SetAlpha(0.75) end)
        sbtn:SetScript("OnLeave", function() bg:SetAlpha(0.4) end)
        sbtn:SetScript("OnClick", function() CQAdmin:ShowCategory(cat.id) end)

        self.sidebarButtons[cat.id] = sbtn
    end

    -- ── bottom log strip: tail line + settings row + toggle for the full log ──
    if self.LogStrip and not self.LogFrame then
        local toggle = CreateFrame("Button", nil, self.LogStrip)
        toggle:SetSize(60, 20)
        toggle:SetPoint("RIGHT", self.LogStrip, "RIGHT", -6, 0)
        local tbg = toggle:CreateTexture(nil, "BACKGROUND"); tbg:SetAllPoints(toggle)
        tbg:SetTexture(self:Color("frostDeep"))
        local tl = toggle:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        tl:SetPoint("CENTER"); tl:SetText("Log")
        toggle:SetScript("OnClick", function() CQAdmin:ToggleLog() end)

        -- settings row: suppress-echo checkbox (persisted; see CQAdmin.lua §D)
        local cb = CreateFrame("CheckButton", "CQAdminEchoCheck", self.LogStrip, "UICheckButtonTemplate")
        cb:SetSize(20, 20)
        cb:SetPoint("RIGHT", toggle, "LEFT", -66, 0)
        local cbl = _G["CQAdminEchoCheckText"]
        if cbl then
            cbl:SetText("Mute echo")
            cbl:SetFontObject("GameFontDisableSmall")
        end
        cb:SetChecked(self.db and self.db.ui and self.db.ui.suppressEcho and 1 or nil)
        cb:SetScript("OnClick", function(btn)
            if CQAdmin.db and CQAdmin.db.ui then
                CQAdmin.db.ui.suppressEcho = btn:GetChecked() and true or false
            end
        end)
        cb:SetScript("OnEnter", function(btn)
            GameTooltip:SetOwner(btn, "ANCHOR_TOPRIGHT")
            GameTooltip:AddLine("Mute return echo", 0.83, 0.69, 0.32)
            GameTooltip:AddLine("While CQAdmin is capturing a command's server response (~3s), hide those system messages from the chat frame. They still land in this log.", 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        self.EchoCheck = cb

        local tail = self.LogStrip:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        tail:SetPoint("LEFT", self.LogStrip, "LEFT", 10, 0)
        tail:SetPoint("RIGHT", cb, "LEFT", -12, 0)
        tail:SetJustifyH("LEFT")
        tail:SetText("CQAdmin ready.")
        self.LogStripText = tail

        -- the full audit panel (hidden until toggled; open-state persists)
        local panel = CreateFrame("Frame", nil, self.Frame)
        panel:SetPoint("BOTTOMLEFT", self.LogStrip, "TOPLEFT", 0, 2)
        panel:SetPoint("RIGHT", self.LogStrip, "RIGHT", 0, 0)
        panel:SetHeight(140)
        local pbg = panel:CreateTexture(nil, "BACKGROUND"); pbg:SetAllPoints(panel)
        pbg:SetTexture(0, 0, 0, 0.85)
        local smf = CreateFrame("ScrollingMessageFrame", nil, panel)
        smf:SetPoint("TOPLEFT", 8, -6)
        smf:SetPoint("BOTTOMRIGHT", -8, 6)
        smf:SetFontObject("ChatFontNormal")
        smf:SetJustifyH("LEFT")
        smf:SetFading(false)
        smf:SetMaxLines(200)
        smf:EnableMouseWheel(true)
        smf:SetScript("OnMouseWheel", function(sm, delta)
            if delta > 0 then sm:ScrollUp() else sm:ScrollDown() end
        end)
        panel:Hide()
        self.LogPanel = panel
        self.LogFrame = smf

        -- replay persisted log
        if self.db and self.db.log then
            for _, line in ipairs(self.db.log) do smf:AddMessage(line) end
        end

        -- restore persisted open-state
        if self.db and self.db.ui and self.db.ui.logOpen then
            panel:Show()
        end
    end

    -- default category (CQ-Admins) is opened by ShowMainWindow on first open.
    self:ShowCategory(self.defaultCategory or "cqadmins")
end

function CQAdmin:ToggleLog()
    if not self.LogPanel then return end
    local show = not self.LogPanel:IsShown()
    if show then self.LogPanel:Show() else self.LogPanel:Hide() end
    if self.db and self.db.ui then
        self.db.ui.logOpen = show      -- persists across sessions
    end
end
