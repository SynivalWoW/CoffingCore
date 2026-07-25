--[[ CoffingQuest — Loot Filter RULES (per-character rule engine)

     The Synastria "Lootfilter" RULE editor, rebuilt on LoomPanel against the CoffingQuest
     server (LoomLootRules.cpp). An ORDERED list of rules; the first rule that matches a
     candidate item decides whether the AUTO-LOOT path takes it (Loot) or leaves it on the
     corpse (Don't loot). No match = loot. Manual looting is never affected.

     A rule ANDs its conditions: zone (Everywhere / picked zone), quality band, item
     class (+ weapon/armor subclass), bind type, and a case-insensitive name substring.
     Simplified vs Synastria: no any/all condition toggle, no sell/destroy/bag actions
     (disposition lives in the sibling CoffingQuest_LootFilter panel), no export/import.

     Wire (LoomComm.h CS 73 / SS 120):
       CS 73 "list" | "save|<id>|<en>|<zone>|<act>|<qmin>|<qmax>|<class>|<sub>|<bind>|<label>|<substr>"
             | "delete|<id>" | "reorder|<id1>,<id2>,..."
         <zone> = "0" everywhere, digits = raw zone id, else a ZONE NAME the server
         resolves (the picker works in names — GetMapZones gives no ids on 3.3.5).
       SS 120 newline-joined lines:
         MSG|<1|0>|<text>
         BEG|<count>|<curZoneId>|<curZoneName>
         R|<id>|<en>|<zoneId>|<zoneName>|<act>|<qmin>|<qmax>|<class>|<sub>|<bind>|<label>|<substr>
         END
     3.3.5-safe: no SetShown/C_Timer; FauxScrollFrame lists; UIDropDownMenu dropdowns. ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Loot Filter Rules|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

local CS_RULES, SS_RULES = 73, 120
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- ── static condition tables ─────────────────────────────────────────────────────
local ACTIONS = { { id = 0, name = "Loot" }, { id = 1, name = "Don't loot" } }
local ACTION_COLOR = { [0] = "33ff99", [1] = "ff8080" }

local function QName(q) return _G["ITEM_QUALITY" .. q .. "_DESC"] or ("Quality " .. q) end
local function QColored(q)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    return c and (c.hex .. QName(q) .. "|r") or QName(q)
end
local QUALITIES = {}
for q = 0, 7 do QUALITIES[#QUALITIES + 1] = { id = q, name = QName(q) } end

local CLASSES = {
    { id = -1, name = "Any" },
    { id = 0,  name = "Consumable" },  { id = 1,  name = "Container" },
    { id = 2,  name = "Weapon" },      { id = 3,  name = "Gem" },
    { id = 4,  name = "Armor" },       { id = 5,  name = "Reagent" },
    { id = 6,  name = "Projectile" },  { id = 7,  name = "Trade Goods" },
    { id = 9,  name = "Recipe" },      { id = 11, name = "Quiver" },
    { id = 12, name = "Quest" },       { id = 13, name = "Key" },
    { id = 15, name = "Miscellaneous" },{ id = 16, name = "Glyph" },
}
local SUBCLASSES = {
    [2] = { { id = -1, name = "Any" },
        { id = 0, name = "One-Hand Axe" },  { id = 1, name = "Two-Hand Axe" },
        { id = 2, name = "Bow" },           { id = 3, name = "Gun" },
        { id = 4, name = "One-Hand Mace" }, { id = 5, name = "Two-Hand Mace" },
        { id = 6, name = "Polearm" },       { id = 7, name = "One-Hand Sword" },
        { id = 8, name = "Two-Hand Sword" },{ id = 10, name = "Staff" },
        { id = 13, name = "Fist Weapon" },  { id = 15, name = "Dagger" },
        { id = 16, name = "Thrown" },       { id = 18, name = "Crossbow" },
        { id = 19, name = "Wand" },         { id = 20, name = "Fishing Pole" } },
    [4] = { { id = -1, name = "Any" },
        { id = 0, name = "Miscellaneous" }, { id = 1, name = "Cloth" },
        { id = 2, name = "Leather" },       { id = 3, name = "Mail" },
        { id = 4, name = "Plate" },         { id = 6, name = "Shield" },
        { id = 7, name = "Libram" },        { id = 8, name = "Idol" },
        { id = 9, name = "Totem" },         { id = 10, name = "Sigil" } },
    [7] = { { id = -1, name = "Any" },
        { id = 1, name = "Parts" },         { id = 2, name = "Explosives" },
        { id = 3, name = "Devices" },       { id = 4, name = "Jewelcrafting" },
        { id = 5, name = "Cloth" },         { id = 6, name = "Leather" },
        { id = 7, name = "Metal & Stone" }, { id = 8, name = "Meat" },
        { id = 9, name = "Herb" },          { id = 10, name = "Elemental" },
        { id = 11, name = "Other" },        { id = 12, name = "Enchanting" } },
}
local ANY_ONLY = { { id = -1, name = "Any" } }

local BINDS = {
    { id = -1, name = "Any" },          { id = 0, name = "Non-binding" },
    { id = 1, name = "Bind on Pickup" },{ id = 2, name = "Bind on Equip" },
    { id = 3, name = "Bind on Use" },   { id = 4, name = "Quest Item" },
}

local function LookupName(list, id)
    for _, e in ipairs(list) do if e.id == id then return e.name end end
    return tostring(id)
end

-- ── state ───────────────────────────────────────────────────────────────────────
local rules = {}                 -- { {id,en,zoneId,zoneName,act,qmin,qmax,class,sub,bind,label,substr}, ... }
local selectedId = nil           -- rule_id of the selected list row (nil = new/unsaved)
local curZoneId, curZoneName = 0, ""
-- the edit form working copy. zoneSendName: when the picker chose a NAME (no id known)
local form = { id = 0, en = true, zoneId = 0, zoneName = "", zoneSendName = nil,
               act = 1, qmin = 0, qmax = 7, class = -1, sub = -1, bind = -1,
               label = "", substr = "" }

local function Strip(s, maxLen)  -- wire + display safety: no pipes/tabs/newlines/escapes
    s = tostring(s or "")
    s = s:gsub("[|\t\r\n]", "")
    return s:sub(1, maxLen or 64)
end

local function Split(s, sep)
    local t, pos = {}, 1
    while true do
        local i = string.find(s, sep, pos, true)
        if not i then t[#t + 1] = string.sub(s, pos); break end
        t[#t + 1] = string.sub(s, pos, i - 1)
        pos = i + 1
    end
    return t
end

-- ── panel ───────────────────────────────────────────────────────────────────────
local panel = LoomPanel.Create({ name = "LoomLootRulesFrame", title = "Loot Filter Rules", width = 660, height = 500 })
local content = panel:GetContent()

-- ── LEFT: the ordered rule list ─────────────────────────────────────────────────
local LIST_W, ROW_H, VISIBLE = 268, 30, 12

local lHdr = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
lHdr:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -2)
lHdr:SetText(Color(P.hexFrost, "RULES") .. Color(P.hexMuted, "  (top rule matches first)"))

local scroll = CreateFrame("ScrollFrame", "LoomLootRulesScroll", content, "FauxScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -18)
scroll:SetSize(LIST_W - 26, VISIBLE * ROW_H)

local SelectRule, SendSave  -- fwd decls

local listRows = {}
for i = 1, VISIBLE do
    local r = CreateFrame("Button", "LoomLootRulesRow" .. i, content)
    r:SetHeight(ROW_H)
    if i == 1 then
        r:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0); r:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, 0)
    else
        r:SetPoint("TOPLEFT", listRows[i - 1], "BOTTOMLEFT", 0, 0)
        r:SetPoint("TOPRIGHT", listRows[i - 1], "BOTTOMRIGHT", 0, 0)
    end
    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints(); r.sel:SetTexture(0.45, 0.7, 1.0, 0.18); r.sel:Hide()
    r.hl = r:CreateTexture(nil, "HIGHLIGHT")
    r.hl:SetAllPoints(); r.hl:SetTexture(1, 1, 1, 0.06)

    r.chk = CreateFrame("CheckButton", "LoomLootRulesRowChk" .. i, r, "UICheckButtonTemplate")
    r.chk:SetSize(20, 20); r.chk:SetPoint("LEFT", r, "LEFT", 0, 0)
    r.chk:SetScript("OnClick", function(self)
        local rec = rules[r.idx]
        if not rec then return end
        rec.en = self:GetChecked() and true or false
        SendSave(rec)                            -- persist the toggle immediately
    end)

    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetPoint("TOPLEFT", r, "TOPLEFT", 24, -3); r.name:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    r.name:SetJustifyH("LEFT")
    r.summary = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.summary:SetPoint("TOPLEFT", r, "TOPLEFT", 24, -16); r.summary:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    r.summary:SetJustifyH("LEFT")

    r:SetScript("OnClick", function(self) if self.idx and rules[self.idx] then SelectRule(rules[self.idx].id) end end)
    listRows[i] = r
end
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
    local sb = _G[self:GetName() .. "ScrollBar"]
    if sb then sb:SetValue(sb:GetValue() - delta * ROW_H) end
end)

local function RuleSummary(rec)
    local bits = {}
    if rec.qmin > 0 or rec.qmax < 7 then
        bits[#bits + 1] = (rec.qmin == rec.qmax) and QName(rec.qmin) or (QName(rec.qmin) .. "\226\128\147" .. QName(rec.qmax))
    end
    if rec.class >= 0 then
        local c = LookupName(CLASSES, rec.class)
        if rec.sub >= 0 and SUBCLASSES[rec.class] then c = LookupName(SUBCLASSES[rec.class], rec.sub) end
        bits[#bits + 1] = c
    end
    if rec.bind >= 0 then bits[#bits + 1] = LookupName(BINDS, rec.bind) end
    if rec.substr ~= "" then bits[#bits + 1] = "\"" .. rec.substr .. "\"" end
    bits[#bits + 1] = (rec.zoneId > 0) and (rec.zoneName ~= "" and rec.zoneName or ("Zone " .. rec.zoneId)) or "Everywhere"
    return table.concat(bits, " \194\183 ")
end

local function FillRow(row, i)
    local rec = rules[i]
    if not rec then row:Hide(); return end
    row.idx = i
    row.chk:SetChecked(rec.en)
    local label = rec.label ~= "" and rec.label or "Unnamed Rule"
    row.name:SetText(Color(ACTION_COLOR[rec.act] or "cccccc", rec.act == 1 and "Skip: " or "Loot: ") .. label)
    row.summary:SetText(RuleSummary(rec))
    if selectedId == rec.id then row.sel:Show() else row.sel:Hide() end
    row:Show()
end

local refreshList = panel:BindFauxScroll(scroll, listRows, ROW_H, function() return #rules end, FillRow)

-- list-order buttons
local function SmallButton(name, label, w)
    local b = CreateFrame("Button", name, content, "LoomPanelButtonTemplate")
    b:SetSize(w, 20); b:SetText(label)
    return b
end
local btnNew  = SmallButton("LoomLootRulesNew",  "New",    56)
local btnDel  = SmallButton("LoomLootRulesDel",  "Delete", 56)
local btnUp   = SmallButton("LoomLootRulesUp",   "Up",     46)
local btnDown = SmallButton("LoomLootRulesDown", "Down",   46)
btnNew:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -18 - VISIBLE * ROW_H - 6)
btnDel:SetPoint("LEFT", btnNew, "RIGHT", 4, 0)
btnUp:SetPoint("LEFT", btnDel, "RIGHT", 12, 0)
btnDown:SetPoint("LEFT", btnUp, "RIGHT", 4, 0)

-- ── RIGHT: the rule edit form ───────────────────────────────────────────────────
local FORM_X = LIST_W + 12
local fHdr = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
fHdr:SetPoint("TOPLEFT", content, "TOPLEFT", FORM_X, -2)
fHdr:SetText(Color(P.hexFrost, "RULE"))

local function FormLabel(text, x, y)
    local fs = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("TOPLEFT", content, "TOPLEFT", x, y)
    fs:SetText(text)
    return fs
end

-- Name
FormLabel("Name:", FORM_X, -24)
local nameBox = CreateFrame("EditBox", "LoomLootRulesName", content, "InputBoxTemplate")
nameBox:SetSize(200, 20); nameBox:SetPoint("TOPLEFT", content, "TOPLEFT", FORM_X + 110, -20)
nameBox:SetAutoFocus(false); nameBox:SetMaxLetters(48)
nameBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

-- dropdown factory (3.3.5 UIDropDownMenu; frame-first signatures)
local function MakeDropdown(name, x, y, width, itemsFn, getFn, setFn)
    local dd = CreateFrame("Frame", name, content, "UIDropDownMenuTemplate")
    dd:SetPoint("TOPLEFT", content, "TOPLEFT", x - 18, y)
    UIDropDownMenu_SetWidth(dd, width)
    UIDropDownMenu_Initialize(dd, function()
        for _, it in ipairs(itemsFn()) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = it.name
            info.value = it.id
            info.checked = (getFn() == it.id)
            info.func = function()
                setFn(it.id)
                UIDropDownMenu_SetText(dd, it.name)
            end
            UIDropDownMenu_AddButton(info)
        end
    end)
    dd.SetShownText = function(self, text) UIDropDownMenu_SetText(self, text) end
    return dd
end

local ddSub -- fwd (class dropdown refreshes it)

FormLabel("Action:", FORM_X, -52)
local ddAct = MakeDropdown("LoomLootRulesDDAct", FORM_X + 100, -46, 130,
    function() return ACTIONS end,
    function() return form.act end,
    function(v) form.act = v end)

FormLabel("Min quality:", FORM_X, -82)
local ddQMin = MakeDropdown("LoomLootRulesDDQMin", FORM_X + 100, -76, 130,
    function() return QUALITIES end,
    function() return form.qmin end,
    function(v) form.qmin = v; if form.qmax < v then form.qmax = v end end)

FormLabel("Max quality:", FORM_X, -112)
local ddQMax = MakeDropdown("LoomLootRulesDDQMax", FORM_X + 100, -106, 130,
    function() return QUALITIES end,
    function() return form.qmax end,
    function(v) form.qmax = v; if form.qmin > v then form.qmin = v end end)

local function SubItems() return SUBCLASSES[form.class] or ANY_ONLY end

FormLabel("Item type:", FORM_X, -142)
local ddClass = MakeDropdown("LoomLootRulesDDClass", FORM_X + 100, -136, 130,
    function() return CLASSES end,
    function() return form.class end,
    function(v)
        form.class = v; form.sub = -1
        if ddSub then ddSub:SetShownText("Any") end
    end)

FormLabel("Subtype:", FORM_X, -172)
ddSub = MakeDropdown("LoomLootRulesDDSub", FORM_X + 100, -166, 130,
    SubItems,
    function() return form.sub end,
    function(v) form.sub = v end)

FormLabel("Binds:", FORM_X, -202)
local ddBind = MakeDropdown("LoomLootRulesDDBind", FORM_X + 100, -196, 130,
    function() return BINDS end,
    function() return form.bind end,
    function(v) form.bind = v end)

FormLabel("Name contains:", FORM_X, -232)
local subBox = CreateFrame("EditBox", "LoomLootRulesSubstr", content, "InputBoxTemplate")
subBox:SetSize(200, 20); subBox:SetPoint("TOPLEFT", content, "TOPLEFT", FORM_X + 110, -228)
subBox:SetAutoFocus(false); subBox:SetMaxLetters(64)
subBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
subBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

FormLabel("Zone:", FORM_X, -262)
local zoneValue = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
zoneValue:SetPoint("TOPLEFT", content, "TOPLEFT", FORM_X + 110, -262)
zoneValue:SetPoint("RIGHT", content, "RIGHT", -8, 0); zoneValue:SetJustifyH("LEFT")
local btnZone = SmallButton("LoomLootRulesZoneBtn", "Select Zone...", 110)
btnZone:ClearAllPoints()
btnZone:SetPoint("TOPLEFT", content, "TOPLEFT", FORM_X + 106, -278)

local btnSave = SmallButton("LoomLootRulesSave", "Save Rule", 110)
btnSave:ClearAllPoints()
btnSave:SetPoint("TOPLEFT", content, "TOPLEFT", FORM_X, -320)

local status = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
status:SetPoint("TOPLEFT", content, "TOPLEFT", FORM_X, -348)
status:SetPoint("RIGHT", content, "RIGHT", -8, 0)
status:SetJustifyH("LEFT"); status:SetWordWrap(true)
status:SetText(Color(P.hexMuted, "Rules run top-down; the first match decides. No match = loot. Only AUTO-loot consults the rules \226\128\148 manual looting always works."))

-- ── form <-> state ──────────────────────────────────────────────────────────────
local function ZoneDisplay()
    if form.zoneSendName then return form.zoneSendName end
    if form.zoneId and form.zoneId > 0 then
        return (form.zoneName ~= "" and form.zoneName) or ("Zone " .. form.zoneId)
    end
    return "Everywhere"
end

local function RefreshForm()
    nameBox:SetText(form.label or "")
    subBox:SetText(form.substr or "")
    ddAct:SetShownText(LookupName(ACTIONS, form.act))
    ddQMin:SetShownText(QName(form.qmin))
    ddQMax:SetShownText(QName(form.qmax))
    ddClass:SetShownText(LookupName(CLASSES, form.class))
    ddSub:SetShownText(LookupName(SubItems(), form.sub))
    ddBind:SetShownText(LookupName(BINDS, form.bind))
    zoneValue:SetText(ZoneDisplay())
    fHdr:SetText(Color(P.hexFrost, form.id == 0 and "NEW RULE" or ("RULE #" .. form.id)))
end

function SelectRule(id)
    selectedId = id
    for _, rec in ipairs(rules) do
        if rec.id == id then
            form = { id = rec.id, en = rec.en, zoneId = rec.zoneId, zoneName = rec.zoneName,
                     zoneSendName = nil, act = rec.act, qmin = rec.qmin, qmax = rec.qmax,
                     class = rec.class, sub = rec.sub, bind = rec.bind,
                     label = rec.label, substr = rec.substr }
            break
        end
    end
    refreshList()
    RefreshForm()
end

local function NewRule()
    selectedId = nil
    form = { id = 0, en = true, zoneId = 0, zoneName = "", zoneSendName = nil,
             act = 1, qmin = 0, qmax = 7, class = -1, sub = -1, bind = -1,
             label = "", substr = "" }
    refreshList()
    RefreshForm()
end

-- zone wire field: name when the picker chose by name, else the known id
local function ZoneField(rec)
    if rec.zoneSendName then return Strip(rec.zoneSendName) end
    return tostring(rec.zoneId or 0)
end

function SendSave(rec)
    send(CS_RULES, table.concat({
        "save", tostring(rec.id or 0), rec.en and "1" or "0", ZoneField(rec),
        tostring(rec.act or 0), tostring(rec.qmin or 0), tostring(rec.qmax or 7),
        tostring(rec.class or -1), tostring(rec.sub or -1), tostring(rec.bind or -1),
        Strip(rec.label, 48), Strip(rec.substr, 64),
    }, "|"))
end

btnSave:SetScript("OnClick", function()
    form.label  = Strip(nameBox:GetText())
    form.substr = Strip(subBox:GetText())
    SendSave(form)
end)

btnNew:SetScript("OnClick", NewRule)

btnDel:SetScript("OnClick", function()
    if selectedId then send(CS_RULES, "delete|" .. selectedId) end
end)

local function MoveSelected(dir)
    if not selectedId then return end
    local idx
    for i, rec in ipairs(rules) do if rec.id == selectedId then idx = i; break end end
    if not idx then return end
    local swap = idx + dir
    if swap < 1 or swap > #rules then return end
    local order = {}
    for i, rec in ipairs(rules) do order[i] = rec.id end
    order[idx], order[swap] = order[swap], order[idx]
    send(CS_RULES, "reorder|" .. table.concat(order, ","))
end
btnUp:SetScript("OnClick", function() MoveSelected(-1) end)
btnDown:SetScript("OnClick", function() MoveSelected(1) end)

-- ── zone picker ─────────────────────────────────────────────────────────────────
local picker = CreateFrame("Frame", "LoomLootRulesZonePicker", panel)
picker:SetFrameStrata("DIALOG")
picker:SetPoint("CENTER", panel, "CENTER", 0, 0)
picker:SetSize(300, 380)
picker:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 8, right = 8, top = 8, bottom = 8 },
})
picker:EnableMouse(true)
picker:Hide()

local pTitle = picker:CreateFontString(nil, "OVERLAY", "GameFontNormal")
pTitle:SetPoint("TOP", picker, "TOP", 0, -14); pTitle:SetText("Select Zone")

local pFilter = CreateFrame("EditBox", "LoomLootRulesZoneFilter", picker, "InputBoxTemplate")
pFilter:SetSize(240, 20); pFilter:SetPoint("TOP", picker, "TOP", 4, -32)
pFilter:SetAutoFocus(false)
pFilter:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

local zoneList = {}        -- filtered display list: { {id=?, name=display, send=name-or-id} }
local Z_ROW_H, Z_VISIBLE = 18, 15

local pScroll = CreateFrame("ScrollFrame", "LoomLootRulesZoneScroll", picker, "FauxScrollFrameTemplate")
pScroll:SetPoint("TOPLEFT", picker, "TOPLEFT", 16, -58)
pScroll:SetSize(240, Z_VISIBLE * Z_ROW_H)

local pRows = {}
for i = 1, Z_VISIBLE do
    local r = CreateFrame("Button", "LoomLootRulesZoneRow" .. i, picker)
    r:SetHeight(Z_ROW_H)
    if i == 1 then
        r:SetPoint("TOPLEFT", pScroll, "TOPLEFT", 0, 0); r:SetPoint("TOPRIGHT", pScroll, "TOPRIGHT", 0, 0)
    else
        r:SetPoint("TOPLEFT", pRows[i - 1], "BOTTOMLEFT", 0, 0)
        r:SetPoint("TOPRIGHT", pRows[i - 1], "BOTTOMRIGHT", 0, 0)
    end
    r.hl = r:CreateTexture(nil, "HIGHLIGHT")
    r.hl:SetAllPoints(); r.hl:SetTexture(1, 1, 1, 0.08)
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", r, "LEFT", 2, 0); r.text:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    r.text:SetJustifyH("LEFT")
    r:SetScript("OnClick", function(self)
        local z = zoneList[self.idx]
        if not z then return end
        if z.id ~= nil then
            form.zoneId = z.id; form.zoneName = z.zone or ""; form.zoneSendName = nil
        else
            form.zoneId = 0; form.zoneName = ""; form.zoneSendName = z.send
        end
        picker:Hide()
        RefreshForm()
    end)
    pRows[i] = r
end

local function FillZoneRow(row, i)
    local z = zoneList[i]
    if not z then row:Hide(); return end
    row.idx = i
    row.text:SetText(z.name)
    row:Show()
end
local refreshZones = panel:BindFauxScroll(pScroll, pRows, Z_ROW_H, function() return #zoneList end, FillZoneRow)

local function BuildZoneList()
    local filter = (pFilter:GetText() or ""):lower()
    zoneList = {}
    local function add(e)
        if filter == "" or e.name:lower():find(filter, 1, true) then zoneList[#zoneList + 1] = e end
    end
    add({ id = 0, name = Color("cccccc", "\226\128\148 Everywhere \226\128\148"), zone = "" })
    if curZoneId > 0 and curZoneName ~= "" then
        add({ id = curZoneId, name = Color(P.hexFrost, "Current: " .. curZoneName), zone = curZoneName })
    end
    -- GetMapContinents/GetMapZones: names only on 3.3.5 (no ids) — the server resolves
    -- a picked NAME to its AreaTable zone id at save time.
    local seen, names = {}, {}
    for c = 1, select("#", GetMapContinents()) do
        local zs = { GetMapZones(c) }
        for _, z in ipairs(zs) do
            if type(z) == "string" and z ~= "" and not seen[z] then seen[z] = true; names[#names + 1] = z end
        end
    end
    table.sort(names)
    for _, z in ipairs(names) do add({ id = nil, name = z, send = z }) end
    refreshZones()
end

pFilter:SetScript("OnTextChanged", function() if picker:IsShown() then BuildZoneList() end end)

local pCancel = CreateFrame("Button", "LoomLootRulesZoneCancel", picker, "LoomPanelButtonTemplate")
pCancel:SetSize(90, 20); pCancel:SetPoint("BOTTOM", picker, "BOTTOM", 0, 14)
pCancel:SetText("Cancel")
pCancel:SetScript("OnClick", function() picker:Hide() end)

btnZone:SetScript("OnClick", function()
    pFilter:SetText("")
    BuildZoneList()
    picker:Show()
end)

-- ── server pushes (SS 120: MSG / BEG / R / END lines) ──────────────────────────
on(SS_RULES, function(body)
    local newRules = {}
    for line in string.gmatch(body or "", "[^\n]+") do
        local t = Split(line, "|")
        if t[1] == "MSG" then
            local ok, msg = t[2] == "1", t[3] or ""
            if msg ~= "" and DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage((ok and Color("33ff99", "[Loot Rules] ") or Color("ff8080", "[Loot Rules] ")) .. msg)
            end
        elseif t[1] == "BEG" then
            curZoneId, curZoneName = tonumber(t[3]) or 0, t[4] or ""
        elseif t[1] == "R" then
            newRules[#newRules + 1] = {
                id    = tonumber(t[2]) or 0,
                en    = t[3] == "1",
                zoneId = tonumber(t[4]) or 0,
                zoneName = t[5] or "",
                act   = tonumber(t[6]) or 0,
                qmin  = tonumber(t[7]) or 0,
                qmax  = tonumber(t[8]) or 7,
                class = tonumber(t[9]) or -1,
                sub   = tonumber(t[10]) or -1,
                bind  = tonumber(t[11]) or -1,
                label = t[12] or "",
                substr = t[13] or "",
            }
        elseif t[1] == "END" then
            rules = newRules
            -- keep the selection if it survived; else fall back to a fresh form
            local still = false
            for _, rec in ipairs(rules) do if rec.id == selectedId then still = true; break end end
            if still then SelectRule(selectedId)
            else selectedId = nil; refreshList(); NewRule() end
        end
    end
end)

panel:HookScript("OnShow", function() send(CS_RULES, "list") end)
panel:HookScript("OnHide", function() picker:Hide() end)

-- ── openers ────────────────────────────────────────────────────────────────────
function CoffingQuest_ToggleLootFilters() if panel:IsShown() then panel:Hide() else panel:Show() end end
function CoffingQuest_OpenLootFilters() if not panel:IsShown() then panel:Show() end end

SLASH_COFFLOOTRULES1 = "/lootrules"
SlashCmdList["COFFLOOTRULES"] = CoffingQuest_ToggleLootFilters

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Loot Filter Rules") .. " loaded \226\128\148 /lootrules")
