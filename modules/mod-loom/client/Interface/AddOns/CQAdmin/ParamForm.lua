--[[ CQAdmin — ParamForm.lua
     The per-command inline parameter form (design task B). Any command row with a
     params table opens this form instead of dispatching: one widget per param
     (text / number editbox or dropdown), a LIVE assembled-command preview, and
     Execute / Cancel. Paramless rows never come here (they stay one-click).

     Assembly rules (shared with the tooltip syntax in Render.lua):
       - default:   command .. " " .. values joined by spaces, stopping at the
                    first empty OPTIONAL param (positional args).
       - template:  "$1".."$9" placeholders substituted with the values, e.g.
                    '.send items $1 "$2" "$3" $4' (for quoted / infixed args).
       - required params must be non-empty (defaults prefill their widgets).
       - number params are validated (numeric + min/max); invalid input turns
         the preview red and disables Execute.

     Dropdowns reuse the UIDropDownMenu strata fix from CoffingQuest_NPCCreator
     (DropDownList1/2 open at DIALOG strata and can render BEHIND a HIGH+toplevel
     host window, looking like they "won't open" - shove them to TOOLTIP).

     3.3.5-safe: plain CreateFrame widgets, UIDropDownMenuTemplate, no C_Timer.
]]

CQAdmin = CQAdmin or {}
local CQAdmin = CQAdmin

local FORM_W       = 470
local ROW_H        = 30
local HINT_H       = 13
local WIDGET_W     = 260
local LABEL_W      = 140

-- ── dropdown strata fix (pattern from CoffingQuest_NPCCreator.lua ~216-254) ────
-- The shared DropDownList1/2 frames open at DIALOG/FULLSCREEN_DIALOG strata and
-- can render BEHIND our HIGH+toplevel window. Install ONE global hook that shoves
-- them to TOOLTIP whenever any dropdown toggles open.
local function InstallDropdownStrataFix()
    if CQAdmin._ddStrataHooked then return end
    CQAdmin._ddStrataHooked = true
    hooksecurefunc("UIDropDownMenu_ToggleDropDown", function(level, ddList)
        for i = 1, 2 do
            local list = _G["DropDownList" .. i]
            if list then
                list:SetFrameStrata("TOOLTIP")
                list:SetToplevel(true)
                if list.Raise then list:Raise() end
            end
        end
    end)
end

-- ── option normalization: entries may be plain values or {text=,value=} ────────
local function OptText(opt)
    if type(opt) == "table" then return tostring(opt.text or opt.value or "?") end
    return tostring(opt)
end
local function OptValue(opt)
    if type(opt) == "table" then return opt.value end
    return opt
end

-- ══════════════════════════════════════════════════════════════════════════════
--  command-string assembly + validation
--  values[i] is the RAW string from widget i ("" = empty).
--  returns: sendString or nil, errorMessage
-- ══════════════════════════════════════════════════════════════════════════════
local function ResolveValue(p, raw)
    raw = strtrim(raw or "")
    if raw == "" and p.default ~= nil then
        raw = tostring(p.default)
    end
    if raw == "" then
        if p.optional then return "" end            -- allowed-empty
        return nil, "'" .. (p.name or "?") .. "' is required"
    end
    if p.type == "number" then
        local n = tonumber(raw)
        if not n then
            return nil, "'" .. (p.name or "?") .. "' must be a number"
        end
        if p.min and n < p.min then
            return nil, "'" .. (p.name or "?") .. "' must be at least " .. p.min
        end
        if p.max and n > p.max then
            return nil, "'" .. (p.name or "?") .. "' must be at most " .. p.max
        end
    end
    return raw
end

function CQAdmin.BuildCommandString(cmd, values)
    local params = cmd.params or {}

    if cmd.template then
        -- template mode: every referenced $n must resolve non-empty
        local resolved = {}
        for i, p in ipairs(params) do
            local v, err = ResolveValue(p, values[i])
            if not v then return nil, err end
            if v == "" then
                return nil, "'" .. (p.name or "?") .. "' is required"
            end
            resolved[i] = v
        end
        local s = cmd.template
        for i = 1, #resolved do
            -- literal '%' in a user value must not act as a gsub capture ref
            local safe = resolved[i]:gsub("%%", "%%%%")
            s = s:gsub("%$" .. i, safe)
        end
        return s
    end

    -- append mode: values in order, stop at the first empty optional
    local parts = { cmd.command }
    for i, p in ipairs(params) do
        local v, err = ResolveValue(p, values[i])
        if not v then return nil, err end
        if v == "" then break end                   -- optional left empty: stop
        table.insert(parts, v)
    end
    return table.concat(parts, " ")
end

-- ══════════════════════════════════════════════════════════════════════════════
--  the form frame (built once, rebuilt per command from widget pools)
-- ══════════════════════════════════════════════════════════════════════════════
local form            -- the singleton frame
local editPool  = {}  -- released EditBox rows
local ddPool    = {}  -- released dropdown rows (named frames, reused)
local labelPool = {}  -- released row-label FontStrings
local hintPool  = {}  -- released hint FontStrings
local ddCount   = 0   -- total named dropdowns ever created

local function BuildForm()
    if form then return form end
    InstallDropdownStrataFix()

    form = CreateFrame("Frame", "CQAdminParamForm", CQAdmin.Frame or UIParent)
    form:SetWidth(FORM_W)
    form:SetPoint("CENTER", CQAdmin.Frame or UIParent, "CENTER", 70, 0)
    form:SetFrameStrata("DIALOG")
    form:SetToplevel(true)
    form:EnableMouse(true)          -- swallow clicks under the form
    form:Hide()

    local bg = form:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(form)
    bg:SetTexture(0.05, 0.06, 0.09, 0.97)
    local edge = form:CreateTexture(nil, "BORDER")
    edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1)
    edge:SetTexture(CQAdmin:Color("gold")); edge:SetAlpha(0.55)
    local inner = form:CreateTexture(nil, "BORDER")
    inner:SetAllPoints(form)
    inner:SetTexture(0.05, 0.06, 0.09, 1)

    -- title (Morpheus if built; ParamForm loads after Render so the font object
    -- exists once BuildUI ran - fall back gracefully before that)
    local title = form:CreateFontString(nil, "OVERLAY")
    if CQAdmin.FontHeader then
        title:SetFontObject(CQAdmin.FontHeader)
    else
        title:SetFontObject(GameFontNormalLarge)
        title:SetTextColor(CQAdmin:Color("gold"))
    end
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetPoint("RIGHT", -12, 0)
    title:SetJustifyH("LEFT")
    form._title = title

    -- syntax line (frost)
    local syntax = form:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    syntax:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
    syntax:SetPoint("RIGHT", -12, 0)
    syntax:SetJustifyH("LEFT")
    syntax:SetTextColor(0.45, 0.78, 0.92)
    form._syntax = syntax

    -- desc (dim, clipped)
    local desc = form:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    desc:SetPoint("TOPLEFT", syntax, "BOTTOMLEFT", 0, -3)
    desc:SetPoint("RIGHT", -12, 0)
    desc:SetJustifyH("LEFT")
    desc:SetJustifyV("TOP")
    desc:SetHeight(24)
    form._desc = desc

    -- preview label + live preview text
    local pvLabel = form:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pvLabel:SetPoint("BOTTOMLEFT", 12, 40)
    pvLabel:SetText("|cffd4af37Will send:|r")
    form._pvLabel = pvLabel

    local preview = form:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    preview:SetPoint("LEFT", pvLabel, "RIGHT", 6, 0)
    preview:SetPoint("RIGHT", form, "RIGHT", -12, 0)
    preview:SetJustifyH("LEFT")
    form._preview = preview

    -- Execute / Cancel
    local function SkinFormButton(b, r, g, bl)
        local fbg = b:CreateTexture(nil, "BACKGROUND")
        fbg:SetAllPoints(b)
        fbg:SetTexture(r, g, bl, 0.9)
        b._bg = fbg
        b:SetScript("OnEnter", function(x) x._bg:SetVertexColor(1.25, 1.25, 1.25) end)
        b:SetScript("OnLeave", function(x) x._bg:SetVertexColor(1, 1, 1) end)
    end

    local exec = CreateFrame("Button", nil, form)
    exec:SetSize(90, 22)
    exec:SetPoint("BOTTOMRIGHT", -110, 10)
    SkinFormButton(exec, 0.35, 0.28, 0.10)
    local execLbl = exec:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    execLbl:SetPoint("CENTER")
    execLbl:SetText("Execute")
    exec._label = execLbl
    exec:SetScript("OnClick", function() form:Execute() end)
    form._exec = exec

    local cancel = CreateFrame("Button", nil, form)
    cancel:SetSize(90, 22)
    cancel:SetPoint("BOTTOMRIGHT", -12, 10)
    SkinFormButton(cancel, 0.12, 0.20, 0.28)
    local cancelLbl = cancel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    cancelLbl:SetPoint("CENTER")
    cancelLbl:SetText("Cancel")
    cancel:SetScript("OnClick", function() CQAdmin:CloseParamForm() end)

    form._rows = {}

    -- live preview + validation
    function form:UpdatePreview()
        local cmd = self._cmd
        if not cmd then return end
        local values = {}
        for i, row in ipairs(self._rows) do
            values[i] = row.GetValue()
        end
        local s, err = CQAdmin.BuildCommandString(cmd, values)
        if s then
            self._valid, self._send = true, s
            self._preview:SetText(s)
            self._preview:SetTextColor(0.45, 0.78, 0.92)
            self._exec._label:SetTextColor(1, 0.82, 0)
        else
            self._valid, self._send = false, nil
            self._preview:SetText(err or "invalid input")
            self._preview:SetTextColor(0.92, 0.40, 0.40)
            self._exec._label:SetTextColor(0.5, 0.5, 0.5)
        end
    end

    function form:Execute()
        if not self._valid or not self._send then return end
        local cmd = self._cmd
        local send = self._send
        CQAdmin:CloseParamForm()
        if cmd and cmd.destructive then
            CQAdmin:ConfirmSend(cmd.label or cmd.command, send)
        else
            CQAdmin:Send(send)
        end
    end

    return form
end

-- ── row widgets (pooled) ──────────────────────────────────────────────────────
local function AcquireLabel()
    local l = table.remove(labelPool)
    if not l then
        l = form:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        l:SetWidth(LABEL_W)
        l:SetJustifyH("RIGHT")
    end
    l:Show()
    return l
end

local function AcquireHint()
    local h = table.remove(hintPool)
    if not h then
        h = form:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        h:SetJustifyH("LEFT")
    end
    h:Show()
    return h
end

local function AcquireEditBox()
    local eb = table.remove(editPool)
    if not eb then
        eb = CreateFrame("EditBox", nil, form)
        eb:SetAutoFocus(false)
        eb:SetSize(WIDGET_W, 20)
        eb:SetFontObject("ChatFontNormal")
        eb:SetMaxLetters(200)
        eb:SetTextInsets(4, 4, 0, 0)
        local bg = eb:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(eb)
        bg:SetTexture(0, 0, 0, 0.55)
        local pe = eb:CreateTexture(nil, "BORDER")
        pe:SetPoint("TOPLEFT", -1, 1); pe:SetPoint("BOTTOMRIGHT", 1, -1)
        pe:SetTexture(CQAdmin:Color("frost")); pe:SetAlpha(0.35)
        eb:SetScript("OnEscapePressed", function() CQAdmin:CloseParamForm() end)
        eb:SetScript("OnEnterPressed", function() form:Execute() end)
        eb:SetScript("OnTextChanged", function() if form and form:IsShown() then form:UpdatePreview() end end)
        eb:SetScript("OnTabPressed", function(box)
            -- hop to the next editbox row
            local found
            for _, row in ipairs(form._rows) do
                if found and row.editbox then row.editbox:SetFocus() return end
                if row.editbox == box then found = true end
            end
            for _, row in ipairs(form._rows) do   -- wrap around
                if row.editbox then row.editbox:SetFocus() return end
            end
        end)
    end
    eb:Show()
    return eb
end

local function AcquireDropdown()
    local dd = table.remove(ddPool)
    if not dd then
        ddCount = ddCount + 1
        dd = CreateFrame("Frame", "CQAdminParamDD" .. ddCount, form, "UIDropDownMenuTemplate")
    end
    dd:Show()
    return dd
end

local function ReleaseRows()
    if not form then return end
    for _, row in ipairs(form._rows) do
        row.label:Hide(); row.label:ClearAllPoints()
        table.insert(labelPool, row.label)
        if row.hint then
            row.hint:Hide(); row.hint:ClearAllPoints()
            table.insert(hintPool, row.hint)
        end
        if row.editbox then
            row.editbox:Hide(); row.editbox:ClearAllPoints()
            row.editbox:SetText("")
            table.insert(editPool, row.editbox)
        end
        if row.dropdown then
            row.dropdown:Hide(); row.dropdown:ClearAllPoints()
            table.insert(ddPool, row.dropdown)
        end
    end
    wipe(form._rows)
end

-- ══════════════════════════════════════════════════════════════════════════════
--  open / close
-- ══════════════════════════════════════════════════════════════════════════════
function CQAdmin:OpenParamForm(cmd)
    if not cmd or not cmd.params or #cmd.params == 0 then return end
    BuildForm()
    ReleaseRows()
    if CloseDropDownMenus then CloseDropDownMenus() end

    form._cmd = cmd
    form._title:SetText(cmd.label or cmd.command)
    form._syntax:SetText(CQAdmin.MakeSyntax(cmd))
    form._desc:SetText(cmd.desc or "")

    -- build one row per param
    local y = -64                                     -- below title/syntax/desc
    for i, p in ipairs(cmd.params) do
        local row = {}

        local label = AcquireLabel()
        label:SetPoint("TOPLEFT", form, "TOPLEFT", 8, y - 4)
        if p.optional then
            label:SetText((p.name or "?") .. " |cff7a8794(optional)|r")
        else
            label:SetText(p.name or "?")
        end
        row.label = label

        if p.type == "dropdown" then
            local dd = AcquireDropdown()
            dd:SetPoint("TOPLEFT", form, "TOPLEFT", LABEL_W - 4, y + 4)
            UIDropDownMenu_SetWidth(dd, WIDGET_W - 40)

            -- pick the initial selection (default value, else first option)
            local selected
            for _, opt in ipairs(p.options or {}) do
                if p.default ~= nil and OptValue(opt) == p.default then
                    selected = opt
                    break
                end
            end
            if not selected then selected = (p.options or {})[1] end
            row._value = selected and tostring(OptValue(selected)) or ""

            UIDropDownMenu_Initialize(dd, function()
                for _, opt in ipairs(p.options or {}) do
                    local info = UIDropDownMenu_CreateInfo()
                    info.text = OptText(opt)
                    info.value = OptValue(opt)
                    info.checked = (tostring(OptValue(opt)) == row._value) and 1 or nil
                    info.func = function()
                        row._value = tostring(OptValue(opt))
                        UIDropDownMenu_SetText(dd, OptText(opt))
                        form:UpdatePreview()
                    end
                    UIDropDownMenu_AddButton(info)
                end
            end)
            UIDropDownMenu_SetText(dd, selected and OptText(selected) or "")

            row.dropdown = dd
            row.GetValue = function() return row._value or "" end
        else
            local eb = AcquireEditBox()
            eb:SetPoint("TOPLEFT", form, "TOPLEFT", LABEL_W + 8, y - 2)
            eb:SetText(p.default ~= nil and tostring(p.default) or "")
            row.editbox = eb
            row.GetValue = function() return eb:GetText() or "" end
        end

        table.insert(form._rows, row)
        y = y - ROW_H

        if p.hint then
            local hint = AcquireHint()
            hint:SetPoint("TOPLEFT", form, "TOPLEFT", LABEL_W + 8, y + 6)
            hint:SetPoint("RIGHT", form, "RIGHT", -12, 0)
            hint:SetText(p.hint)
            row.hint = hint
            y = y - HINT_H
        end
    end

    -- size the form: header block + rows + preview/buttons block
    form:SetHeight(-y + 78)
    form:Show()
    form:UpdatePreview()

    -- focus the first editbox for fast entry
    for _, row in ipairs(form._rows) do
        if row.editbox then
            row.editbox:SetFocus()
            row.editbox:HighlightText()
            break
        end
    end
end

function CQAdmin:CloseParamForm()
    if form and form:IsShown() then
        if CloseDropDownMenus then CloseDropDownMenus() end
        form:Hide()
    end
end
