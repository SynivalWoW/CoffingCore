--[[ CoffingQuest NPC Creator — NUCLEAR REBUILD 2026-07-05.

     Ground-zero rebuild. The previous version's dropdowns used the stock
     UIDropDownMenu, whose menu opens in the shared global DropDownList1/2 frames at
     DIALOG strata — which render BEHIND the Loom Hub when this panel is embedded, so
     the dropdowns looked dead and nothing was settable. This rebuild uses CUSTOM
     dropdowns that are CHILDREN of the panel (they inherit the panel's strata and a
     high frame level, so they always render above, embedded or standalone). No shared
     global menu frames anywhere.

     GM builds a mirror-image player-race NPC entirely in-game: name, race, gender,
     skin/face/hairStyle/hairColor/facialHair, scale, 11 armor + 3 weapon slots, plus
     level/faction/class/rank/flags. Backend = LoomNpcCreator.cpp over LoomNet opcodes
     2720-2729 (SMSG_MIRRORIMAGE_DATA on the server does the actual appearance render).

     Wire (numeric opcodes; LoomNet.send/on take numbers directly):
       CS 2720 LIST ""                                  -> SS 2720 rows "e,race,gen,base,scale\tname\n"
       CS 2721 GET  "<entry>"                            -> SS 2721 "<scalars10>|<equip14>|<behav13>|<name>"
       CS 2722 SAVE "<scalars9>|<equip14>|<behav13>|<name>" (entry 0 = create) -> SS 2722 "1,<entry>"|"0,<reason>"
       CS 2723 SPAWN "<entry>"    CS 2724 DELETE "<entry>"    CS 2726 PREVIEW "<entry>"
       CS 2725 EQUIP "<entry>,<slot>,<a|w>,<value>"     (per-slot live apply)
]]

if not LoomNet then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest NPC Creator|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on

-- numeric opcodes (raw, to avoid depending on LoomNet.CS/SS carrying every NPC name)
local CS_LIST, CS_GET, CS_SAVE, CS_SPAWN, CS_DELETE, CS_EQUIP, CS_PREVIEW = 2720, 2721, 2722, 2723, 2724, 2725, 2726
local SS_LIST, SS_DATA, SS_SAVE, SS_SPAWN, SS_DELETE, SS_EQUIP, SS_PREVIEW = 2720, 2721, 2722, 2723, 2724, 2725, 2726
local CS_PREVIEW_LIVE, SS_PREVIEW_LIVE = 2730, 2730   -- transient no-save LIVE appearance preview

local bband = (bit and bit.band) or function() return 0 end
local bbor  = (bit and bit.bor)  or function(a) return a end

-- ── data tables (server-validated ranges) ────────────────────────────────────
local RACES = {
    { value = 1,  text = "Human" }, { value = 2,  text = "Orc" }, { value = 3,  text = "Dwarf" },
    { value = 4,  text = "Night Elf" }, { value = 5,  text = "Undead" }, { value = 6,  text = "Tauren" },
    { value = 7,  text = "Gnome" }, { value = 8,  text = "Troll" }, { value = 10, text = "Blood Elf" },
    { value = 11, text = "Draenei" },
}
local GENDERS = { { value = 0, text = "Male" }, { value = 1, text = "Female" } }
local RACE_DISPLAY = {
    [1]={[0]=49,[1]=50},[2]={[0]=51,[1]=52},[3]={[0]=53,[1]=54},[4]={[0]=55,[1]=56},
    [5]={[0]=57,[1]=58},[6]={[0]=59,[1]=60},[7]={[0]=1563,[1]=1564},[8]={[0]=1478,[1]=1479},
    [10]={[0]=15476,[1]=15475},[11]={[0]=16125,[1]=16126},
}
local function BaseDisplayFor(race, gender)
    local g = RACE_DISPLAY[race]; if not g then return 49 end
    return g[gender] or g[0] or 49
end
-- appearance bytes (0..max) — sliders with a value label.
local APP_SLIDERS = {
    { key = "skin",       label = "Skin",        max = 19 },
    { key = "face",       label = "Face",        max = 19 },
    { key = "hairStyle",  label = "Hair Style",  max = 19 },
    { key = "hairColor",  label = "Hair Color",  max = 19 },
    { key = "facialHair", label = "Facial Hair", max = 11 },
}
-- equip slots, mirror-packet order. kind 'a'=armor(value=DISPLAY id), 'w'=weapon(value=ITEM entry).
local EQUIP_SLOTS = {
    { i = 1,  kind = "a", label = "Head" },      { i = 2,  kind = "a", label = "Shoulders" },
    { i = 3,  kind = "a", label = "Shirt" },     { i = 4,  kind = "a", label = "Chest" },
    { i = 5,  kind = "a", label = "Waist" },     { i = 6,  kind = "a", label = "Legs" },
    { i = 7,  kind = "a", label = "Feet" },      { i = 8,  kind = "a", label = "Wrists" },
    { i = 9,  kind = "a", label = "Hands" },     { i = 10, kind = "a", label = "Back" },
    { i = 11, kind = "a", label = "Tabard" },
    { i = 1,  kind = "w", label = "Main Hand" }, { i = 2,  kind = "w", label = "Off Hand" },
    { i = 3,  kind = "w", label = "Ranged" },
}
local UNIT_CLASSES = { { value=1,text="Warrior" }, { value=2,text="Paladin" }, { value=4,text="Rogue" }, { value=8,text="Mage" } }
local CREATURE_TYPES = {
    { value=0,text="None" },{ value=1,text="Beast" },{ value=2,text="Dragonkin" },{ value=3,text="Demon" },
    { value=4,text="Elemental" },{ value=5,text="Giant" },{ value=6,text="Undead" },{ value=7,text="Humanoid" },
    { value=8,text="Critter" },{ value=9,text="Mechanical" },{ value=10,text="Not specified" },{ value=11,text="Totem" },
    { value=12,text="Non-combat Pet" },{ value=13,text="Gas Cloud" },
}
local RANKS = { { value=0,text="Normal" },{ value=1,text="Elite" },{ value=2,text="Rare Elite" },{ value=3,text="Boss" },{ value=4,text="Rare" } }
local MOVEMENTS = { { value=0,text="Idle" },{ value=1,text="Random" },{ value=2,text="Waypoint" } }
local AI_NAMES = { { value="",text="None" },{ value="SmartAI",text="SmartAI" } }
local NPC_FLAGS = {
    { mask=0x00000001, label="Gossip" },      { mask=0x00000002, label="Quest Giver" },
    { mask=0x00000010, label="Trainer" },     { mask=0x00000080, label="Vendor" },
    { mask=0x00001000, label="Repair" },      { mask=0x00002000, label="Flight Master" },
    { mask=0x00004000, label="Spirit Healer" },{ mask=0x00010000, label="Innkeeper" },
    { mask=0x00020000, label="Banker" },      { mask=0x00200000, label="Auctioneer" },
    { mask=0x00400000, label="Stable Master" },
}

-- ── edit state ────────────────────────────────────────────────────────────────
local function NewEdit()
    return {
        entry = 0, race = 1, gender = 0, skin = 0, face = 0, hairStyle = 0, hairColor = 0, facialHair = 0,
        scale = 1.0, armor = { 0,0,0,0,0,0,0,0,0,0,0 }, weapon = { 0,0,0 },
        minlevel = 80, maxlevel = 80, faction = 35, unitClass = 1, type = 7, rank = 0,
        healthMod = 1.0, manaMod = 1.0, npcflag = 0, gossipMenu = 0, movementType = 0, flagsExtra = 0,
        aiName = "", name = "New NPC",
    }
end
local edit = NewEdit()
local npcList = {}   -- entry -> { race, gender, base, scale, name }

-- ── custom dropdown (THE fix: panel-child list, no shared globals) ────────────
local openDropdown
local function CreateDropdown(parent, width)
    local dd = CreateFrame("Frame", nil, parent)
    dd:SetSize(width or 150, 22)
    dd:EnableMouse(true)
    dd:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                     edgeSize = 12, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
    dd:SetBackdropColor(0.08, 0.08, 0.11, 0.95)
    dd:SetBackdropBorderColor(0.42, 0.35, 0.52, 1)
    dd.text = dd:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    dd.text:SetPoint("LEFT", 7, 0); dd.text:SetPoint("RIGHT", -18, 0); dd.text:SetJustifyH("LEFT")
    local arrow = dd:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    arrow:SetPoint("RIGHT", -5, -1); arrow:SetText("v"); arrow:SetTextColor(0.8, 0.7, 0.9)

    dd.list = CreateFrame("Frame", nil, dd)
    dd.list:Hide()
    dd.list:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -1)
    dd.list:SetPoint("TOPRIGHT", dd, "BOTTOMRIGHT", 0, -1)
    dd.list:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                          edgeSize = 12, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
    dd.list:SetBackdropColor(0.05, 0.05, 0.07, 0.98)
    dd.list:SetBackdropBorderColor(0.5, 0.42, 0.6, 1)
    dd.rows = {}

    dd:SetScript("OnMouseDown", function(self)
        if self.list:IsShown() then
            self.list:Hide()
        else
            if openDropdown and openDropdown ~= self and openDropdown.list then openDropdown.list:Hide() end
            openDropdown = self
            -- re-assert strata + a high level RIGHT before showing (survives embedding)
            self.list:SetFrameStrata(self:GetFrameStrata())
            self.list:SetFrameLevel(self:GetFrameLevel() + 60)
            self.list:Show()
        end
    end)

    function dd:SetOptions(opts, onSelect)
        self._opts, self._onSelect = opts, onSelect
        for _, r in ipairs(self.rows) do r:Hide() end
        local y = -4
        for idx, opt in ipairs(opts) do
            local row = self.rows[idx]
            if not row then
                row = CreateFrame("Button", nil, self.list)
                row:SetHeight(17)
                row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.text:SetPoint("LEFT", 6, 0); row.text:SetJustifyH("LEFT")
                local hl = row:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetTexture("Interface\\Buttons\\WHITE8X8"); hl:SetVertexColor(0.6, 0.5, 0.8, 0.35)
                self.rows[idx] = row
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", self.list, "TOPLEFT", 4, y)
            row:SetPoint("TOPRIGHT", self.list, "TOPRIGHT", -4, y)
            row.text:SetText(opt.text)
            row:SetScript("OnClick", function()
                dd:SetValue(opt.value)
                dd.list:Hide()
                if dd._onSelect then dd._onSelect(opt.value) end
            end)
            row:Show()
            y = y - 17
        end
        self.list:SetHeight(math.max(20, -y + 4))
    end
    function dd:SetValue(value)
        self._value = value
        local txt = tostring(value)
        if self._opts then for _, o in ipairs(self._opts) do if o.value == value then txt = o.text; break end end end
        self.text:SetText(txt)
    end
    function dd:GetValue() return self._value end
    return dd
end

-- ── labeled helpers ───────────────────────────────────────────────────────────
local function Label(parent, text, anchor, x, y)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("TOPLEFT", anchor, "TOPLEFT", x, y)
    fs:SetText(text)
    return fs
end
local function EditNum(parent, width)
    local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    eb:SetSize(width or 70, 20); eb:SetAutoFocus(false)
    eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return eb
end

-- ── main frame ────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestNpcCreatorFrame", UIParent)
f:SetSize(720, 540); f:SetPoint("CENTER"); f:SetFrameStrata("HIGH"); f:SetToplevel(true)
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                edgeSize = 26, insets = { left = 8, right = 8, top = 8, bottom = 8 } })
f:SetBackdropColor(0.05, 0.055, 0.08, 0.97)
f:Hide()

f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
f.title:SetPoint("TOP", 0, -12); f.title:SetText("NPC Creator"); f.title:SetTextColor(1, 0.82, 0)
f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton"); f.close:SetPoint("TOPRIGHT", -6, -6)

f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
f.status:SetPoint("BOTTOMLEFT", 16, 12); f.status:SetPoint("BOTTOMRIGHT", -16, 12); f.status:SetJustifyH("LEFT")
local function SetStatus(txt, kind)
    if kind == "ok" then f.status:SetText("|cff55ff55" .. txt .. "|r")
    elseif kind == "err" then f.status:SetText("|cffff5555" .. txt .. "|r")
    else f.status:SetText("|cff9a92a0" .. txt .. "|r") end
end

-- ══ LEFT RAIL: saved-NPC list ════════════════════════════════════════════════
local rail = CreateFrame("Frame", nil, f)
rail:SetPoint("TOPLEFT", 14, -40); rail:SetSize(200, 456)
local railBg = rail:CreateTexture(nil, "BACKGROUND"); railBg:SetAllPoints(); railBg:SetTexture("Interface\\Buttons\\WHITE8X8"); railBg:SetVertexColor(0.03, 0.035, 0.05, 0.8)

local newBtn = CreateFrame("Button", nil, rail, "UIPanelButtonTemplate")
newBtn:SetSize(92, 22); newBtn:SetPoint("TOPLEFT", 6, -6); newBtn:SetText("New")
local delBtn = CreateFrame("Button", nil, rail, "UIPanelButtonTemplate")
delBtn:SetSize(92, 22); delBtn:SetPoint("TOPRIGHT", -6, -6); delBtn:SetText("Delete")

local RAIL_ROWS = 16
local railRows = {}
for i = 1, RAIL_ROWS do
    local b = CreateFrame("Button", nil, rail)
    b:SetSize(188, 22); b:SetPoint("TOPLEFT", 6, -34 - (i - 1) * 23)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("LEFT", 4, 0); b.text:SetPoint("RIGHT", -4, 0); b.text:SetJustifyH("LEFT")
    local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetTexture("Interface\\Buttons\\WHITE8X8"); hl:SetVertexColor(0.5, 0.4, 0.7, 0.3)
    b.sel = b:CreateTexture(nil, "BACKGROUND"); b.sel:SetAllPoints(); b.sel:SetTexture("Interface\\Buttons\\WHITE8X8"); b.sel:SetVertexColor(0.4, 0.3, 0.6, 0.5); b.sel:Hide()
    b:Hide()
    railRows[i] = b
end
local railOffset = 0

-- ══ RIGHT: tab strip + panels ════════════════════════════════════════════════
local TABS = { "Appearance", "Equipment", "Behavior" }
local tabButtons, panels = {}, {}
local activeTab = 1
local function ShowTab(n)
    activeTab = n
    for i, p in ipairs(panels) do if i == n then p:Show() else p:Hide() end end
    for i, b in ipairs(tabButtons) do
        if i == n then b:LockHighlight() else b:UnlockHighlight() end
    end
end
for i, name in ipairs(TABS) do
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(110, 22); b:SetPoint("TOPLEFT", rail, "TOPRIGHT", 10 + (i - 1) * 114, 0); b:SetText(name)
    b:SetScript("OnClick", function() ShowTab(i) end)
    tabButtons[i] = b
    local p = CreateFrame("Frame", nil, f)
    p:SetPoint("TOPLEFT", rail, "TOPRIGHT", 10, -30); p:SetSize(478, 426)
    p:Hide()
    panels[i] = p
end

-- ── APPEARANCE panel ──────────────────────────────────────────────────────────
local pA = panels[1]

-- Live appearance preview (opcode 2730): when enabled, every appearance change sends the
-- current edit (NO save) so the server renders a transient in-world preview creature that
-- updates instantly. Off by default (spawns nothing until the user enables it).
local livePreview = false
local function SendLivePreview()
    if not livePreview then return end
    local ap = table.concat({ edit.race, edit.gender, edit.skin, edit.face,
        edit.hairStyle, edit.hairColor, edit.facialHair, math.floor((edit.scale or 1) * 100 + 0.5) }, ",")
    local eq = {}
    for i = 1, 11 do eq[#eq + 1] = edit.armor[i] or 0 end
    for i = 1, 3  do eq[#eq + 1] = edit.weapon[i] or 0 end
    send(CS_PREVIEW_LIVE, ap .. "|" .. table.concat(eq, ","))
end

Label(pA, "Name", pA, 4, -4)
local nameBox = CreateFrame("EditBox", nil, pA, "InputBoxTemplate")
nameBox:SetSize(240, 20); nameBox:SetPoint("TOPLEFT", 8, -20); nameBox:SetAutoFocus(false); nameBox:SetMaxLetters(80)
nameBox:SetScript("OnEnterPressed", function(self) edit.name = self:GetText() or ""; self:ClearFocus() end)
nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

Label(pA, "Race", pA, 4, -48)
local raceDD = CreateDropdown(pA, 130); raceDD:SetPoint("TOPLEFT", 8, -64)
Label(pA, "Gender", pA, 160, -48)
local genderDD = CreateDropdown(pA, 100); genderDD:SetPoint("TOPLEFT", 164, -64)

-- live model preview (base race/gender; appearance bytes can't render live on 3.3.5)
local model = CreateFrame("DressUpModel", nil, pA)
model:SetPoint("TOPRIGHT", -4, -4); model:SetSize(180, 300)
local function RefreshModel()
    if model.SetDisplayInfo then pcall(model.SetDisplayInfo, model, BaseDisplayFor(edit.race, edit.gender)) end
    SendLivePreview()   -- no-op unless the Live Preview toggle is on
end

-- valid option count for an appearance attribute at the current race/gender (baked ranges);
-- key "skin"->"skins" etc. Falls back to 1 if the race/gender isn't in the table.
local function AppCount(key)
    local rr = LoomNpcAppearanceRanges and LoomNpcAppearanceRanges[edit.race]
    local rg = rr and rr[edit.gender]
    local n = rg and rg[key .. "s"]
    return (n and n > 0) and n or 1
end
local RefreshAppearanceRows   -- forward decl (defined with the cyclers below)
raceDD:SetOptions(RACES, function(v) edit.race = v; if RefreshAppearanceRows then RefreshAppearanceRows() end; RefreshModel() end)
genderDD:SetOptions(GENDERS, function(v) edit.gender = v; if RefreshAppearanceRows then RefreshAppearanceRows() end; RefreshModel() end)

-- appearance CYCLERS (char-creation style): [<] Label  n/N [>], bounded by the baked
-- per-race/gender valid counts. Wraps 0..count-1; re-clamps when race or gender changes.
local appRows = {}
local ay = -100
for _, s in ipairs(APP_SLIDERS) do
    local rowY = ay
    Label(pA, s.label, pA, 8, rowY)
    local left = CreateFrame("Button", nil, pA, "UIPanelButtonTemplate"); left:SetSize(26, 20); left:SetPoint("TOPLEFT", 8, rowY - 16); left:SetText("<")
    local val = pA:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); val:SetPoint("LEFT", left, "RIGHT", 6, 0); val:SetWidth(64); val:SetJustifyH("CENTER")
    local right = CreateFrame("Button", nil, pA, "UIPanelButtonTemplate"); right:SetSize(26, 20); right:SetPoint("LEFT", val, "RIGHT", 6, 0); right:SetText(">")
    local function show()
        local n = AppCount(s.key); local v = edit[s.key] or 0
        if v >= n then v = 0 elseif v < 0 then v = n - 1 end
        edit[s.key] = v; val:SetText(("%d / %d"):format(v + 1, n))
    end
    left:SetScript("OnClick", function() local n = AppCount(s.key); edit[s.key] = ((edit[s.key] or 0) - 1) % n; show(); RefreshModel() end)
    right:SetScript("OnClick", function() local n = AppCount(s.key); edit[s.key] = ((edit[s.key] or 0) + 1) % n; show(); RefreshModel() end)
    appRows[s.key] = show
    ay = ay - 40
end
function RefreshAppearanceRows()   -- assigns to the forward-declared local above
    for _, s in ipairs(APP_SLIDERS) do if appRows[s.key] then appRows[s.key]() end end
end

-- scale slider
Label(pA, "Scale", pA, 8, ay)
local scaleSlider = CreateFrame("Slider", "CQNpcScaleSlider", pA, "OptionsSliderTemplate")
scaleSlider:SetPoint("TOPLEFT", 8, ay - 16); scaleSlider:SetWidth(180); scaleSlider:SetMinMaxValues(0.5, 3.0); scaleSlider:SetValueStep(0.1)
local scaleVal = pA:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); scaleVal:SetPoint("LEFT", scaleSlider, "RIGHT", 8, 0)
scaleSlider:SetScript("OnValueChanged", function(self, v) v = math.floor(v * 10 + 0.5) / 10; edit.scale = v; scaleVal:SetText(string.format("%.1f", v)); SendLivePreview() end)

-- Live Preview toggle: when on, appearance changes spawn/update a transient preview NPC
-- in the world (server opcode 2730, no save). When off, tears any preview down.
local liveCB = CreateFrame("CheckButton", nil, pA, "UICheckButtonTemplate")
liveCB:SetSize(24, 24); liveCB:SetPoint("TOPRIGHT", pA, "TOPRIGHT", -150, -312)
local liveLbl = pA:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
liveLbl:SetPoint("LEFT", liveCB, "RIGHT", 2, 0); liveLbl:SetText("Live Preview")
liveCB:SetScript("OnClick", function(self)
    livePreview = self:GetChecked() and true or false
    if livePreview then SendLivePreview() else send(CS_PREVIEW_LIVE, "stop") end
end)
-- despawn any live-preview creature when the editor closes
f:HookScript("OnHide", function() if livePreview then send(CS_PREVIEW_LIVE, "stop") end end)

-- ── EQUIPMENT panel — VISUAL PICKER (reuses the wardrobe appearance catalog) ───
local pEq = panels[2]

-- EQUIP_SLOTS index (1..14) -> wardrobe category id(s) (the wardrobe's InvTypeToCategory).
-- Armor slot -> value is a DISPLAY id (== the wardrobe appId); weapon slot -> value is an
-- ITEM entry (the appId's representative item entry).
local SLOT_CATS = { {1},{3},{4},{5},{6},{7},{8},{9},{10},{16},{19}, {21,13,17},{22,14,23,13,17},{15} }
local slotBtns = {}   -- forward decl (picker closures reference it)
local function WardrobeReady() return (C_AppearanceCollection ~= nil) and (LoomWardrobeItemsAPI ~= nil) end
local function IconForSlot(s)
    local v = (s.kind == "a") and edit.armor[s.i] or edit.weapon[s.i]
    if not v or v == 0 then return nil end
    if s.kind == "a" and LoomWardrobeItemsAPI and LoomWardrobeItemsAPI.FindIcon then
        local ic = LoomWardrobeItemsAPI.FindIcon(v); if ic then return ic end
    end
    local ok, tex = pcall(GetItemIcon, v); if ok and tex then return tex end
    return nil
end

Label(pEq, "Click a slot to pick its look.", pEq, 4, -2)

-- shared picker popup — a CHILD of pEq (inherits panel strata + a re-asserted high frame
-- level; never a shared global frame, per the file-header strata lesson).
local PK_COLS, PK_ROWS = 6, 3
local PK_PER = PK_COLS * PK_ROWS
local picker = CreateFrame("Frame", nil, pEq)
picker:SetPoint("TOPLEFT", 0, 0); picker:SetPoint("BOTTOMRIGHT", 0, 0); picker:EnableMouse(true); picker:Hide()
picker:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
picker:SetBackdropColor(0.04, 0.045, 0.06, 0.99); picker:SetBackdropBorderColor(0.5, 0.42, 0.6, 1)
picker._page, picker._ids, picker._slot, picker._search = 1, {}, nil, ""

picker.title = picker:CreateFontString(nil, "OVERLAY", "GameFontNormal"); picker.title:SetPoint("TOPLEFT", 12, -9); picker.title:SetTextColor(1, 0.82, 0)
local pkClose = CreateFrame("Button", nil, picker, "UIPanelCloseButton"); pkClose:SetPoint("TOPRIGHT", 2, 2); pkClose:SetScript("OnClick", function() picker:Hide() end)
local pkSearch = CreateFrame("EditBox", nil, picker, "InputBoxTemplate"); pkSearch:SetSize(150, 20); pkSearch:SetPoint("TOPLEFT", 16, -32); pkSearch:SetAutoFocus(false)
local pkSearchLbl = picker:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); pkSearchLbl:SetPoint("BOTTOMLEFT", pkSearch, "TOPLEFT", 0, 1); pkSearchLbl:SetText("Search")
local pkManual = CreateFrame("EditBox", nil, picker, "InputBoxTemplate"); pkManual:SetSize(80, 20); pkManual:SetPoint("TOPRIGHT", -60, -32); pkManual:SetAutoFocus(false)
local pkManualLbl = picker:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); pkManualLbl:SetPoint("RIGHT", pkManual, "LEFT", -4, 0); pkManualLbl:SetText("or type ID:")

local pkCells = {}
for idx = 1, PK_PER do
    local col = (idx - 1) % PK_COLS; local row = math.floor((idx - 1) / PK_COLS)
    local c = CreateFrame("Button", nil, picker); c:SetSize(64, 64); c:SetPoint("TOPLEFT", 18 + col * 72, -60 - row * 72)
    c.border = c:CreateTexture(nil, "BACKGROUND"); c.border:SetPoint("TOPLEFT", -1, 1); c.border:SetPoint("BOTTOMRIGHT", 1, -1); c.border:SetTexture("Interface\\Buttons\\WHITE8X8"); c.border:SetVertexColor(0.3, 0.3, 0.35)
    c.icon = c:CreateTexture(nil, "ARTWORK"); c.icon:SetPoint("TOPLEFT", 2, -2); c.icon:SetPoint("BOTTOMRIGHT", -2, 2); c.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    local hl = c:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(c.icon); hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square"); hl:SetBlendMode("ADD")
    c:SetScript("OnEnter", function(self) if self._name then GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetText(self._name, 1, 1, 1); GameTooltip:Show() end end)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
    pkCells[idx] = c
end
local pkPrev = CreateFrame("Button", nil, picker, "UIPanelButtonTemplate"); pkPrev:SetSize(28, 22); pkPrev:SetPoint("BOTTOMLEFT", 18, 10); pkPrev:SetText("<")
local pkNext = CreateFrame("Button", nil, picker, "UIPanelButtonTemplate"); pkNext:SetSize(28, 22); pkNext:SetPoint("BOTTOMRIGHT", -18, 10); pkNext:SetText(">")
local pkPageFS = picker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); pkPageFS:SetPoint("BOTTOM", 0, 14)
local pkClearBtn = CreateFrame("Button", nil, picker, "UIPanelButtonTemplate"); pkClearBtn:SetSize(70, 20); pkClearBtn:SetPoint("BOTTOM", 0, 40); pkClearBtn:SetText("Clear slot")

local function PickerFilteredIDs()
    local s = EQUIP_SLOTS[picker._slot]; if not (s and C_AppearanceCollection) then return {} end
    local needle = (picker._search ~= "") and picker._search or nil
    local seen, out = {}, {}
    for _, cat in ipairs(SLOT_CATS[picker._slot] or {}) do
        local ids = C_AppearanceCollection.GetCategoryAppearanceIDs and C_AppearanceCollection.GetCategoryAppearanceIDs(cat)
        if ids then for _, appId in ipairs(ids) do
            if not seen[appId] then
                seen[appId] = true
                local ok = true
                if needle then
                    local _, _, _, nm = C_AppearanceCollection.GetAppearanceGridInfo(cat, appId)
                    ok = nm and nm:lower():find(needle, 1, true) and true or false
                end
                if ok then out[#out + 1] = { cat = cat, appId = appId } end
            end
        end end
    end
    return out
end
local function PickerRedraw()
    local s = EQUIP_SLOTS[picker._slot]; if not s then return end
    local n = #picker._ids
    local maxPage = math.max(1, math.ceil(n / PK_PER))
    if picker._page > maxPage then picker._page = maxPage end
    if picker._page < 1 then picker._page = 1 end
    pkPageFS:SetText(("Page %d / %d   (%d looks)"):format(picker._page, maxPage, n))
    local base = (picker._page - 1) * PK_PER
    for idx = 1, PK_PER do
        local cell = pkCells[idx]; local rec = picker._ids[base + idx]
        if rec then
            local entry, quality, collected, nm = C_AppearanceCollection.GetAppearanceGridInfo(rec.cat, rec.appId)
            local ic = LoomWardrobeItemsAPI and LoomWardrobeItemsAPI.FindIcon and LoomWardrobeItemsAPI.FindIcon(rec.appId)
            if not ic and entry then local ok, t = pcall(GetItemIcon, entry); if ok and t then ic = t end end
            cell.icon:SetTexture(ic or "Interface\\Icons\\INV_Misc_QuestionMark"); cell.icon:Show(); cell.border:Show()
            cell._name = nm or (LoomWardrobeItemsAPI and LoomWardrobeItemsAPI.FindName and entry and LoomWardrobeItemsAPI.FindName(entry)) or ("#" .. rec.appId)
            cell:SetScript("OnClick", function()
                local value = (s.kind == "a") and rec.appId or (entry or 0)
                if s.kind == "a" then edit.armor[s.i] = value else edit.weapon[s.i] = value end
                if slotBtns[picker._slot] then slotBtns[picker._slot]:SetIconTex(ic) end
                if edit.entry and edit.entry > 0 then send(CS_EQUIP, table.concat({ edit.entry, s.i - 1, s.kind, value }, ",")) end
                picker:Hide()
            end)
            cell:Show()
        else
            cell.icon:Hide(); cell.border:Hide(); cell._name = nil; cell:SetScript("OnClick", nil); cell:Hide()
        end
    end
end
local function ApplyManual(v)
    local s = EQUIP_SLOTS[picker._slot]; if not s then return end
    v = tonumber(v) or 0
    if s.kind == "a" then edit.armor[s.i] = v else edit.weapon[s.i] = v end
    if slotBtns[picker._slot] then slotBtns[picker._slot]:SetIconTex(IconForSlot(s)) end
    if edit.entry and edit.entry > 0 then send(CS_EQUIP, table.concat({ edit.entry, s.i - 1, s.kind, v }, ",")) end
    picker:Hide()
end
pkPrev:SetScript("OnClick", function() picker._page = picker._page - 1; PickerRedraw() end)
pkNext:SetScript("OnClick", function() picker._page = picker._page + 1; PickerRedraw() end)
pkSearch:SetScript("OnTextChanged", function(self) picker._search = (self:GetText() or ""):lower(); picker._page = 1; picker._ids = PickerFilteredIDs(); PickerRedraw() end)
pkSearch:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
pkManual:SetScript("OnEnterPressed", function(self) ApplyManual(self:GetText()); self:SetText(""); self:ClearFocus() end)
pkManual:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
pkClearBtn:SetScript("OnClick", function() ApplyManual(0) end)

local function OpenPicker(slotK)
    local s = EQUIP_SLOTS[slotK]; if not s then return end
    if not WardrobeReady() then SetStatus("Wardrobe data not loaded — use 'type ID'.", "err") end
    if C_AppearanceCollection and C_AppearanceCollection.StartBackgroundPrefetch then pcall(C_AppearanceCollection.StartBackgroundPrefetch) end
    picker._slot = slotK; picker._page = 1; picker._search = ""; pkSearch:SetText("")
    picker.title:SetText("Pick: " .. s.label)
    picker._ids = PickerFilteredIDs()
    picker:SetFrameStrata(pEq:GetFrameStrata()); picker:SetFrameLevel(pEq:GetFrameLevel() + 80)
    picker:Show(); PickerRedraw()
end

-- the 14 slot buttons (icon + label); click opens the picker
for k, s in ipairs(EQUIP_SLOTS) do
    local col = (k - 1) % 2; local row = math.floor((k - 1) / 2)
    local x = 8 + col * 236; local yy = -22 - row * 28
    local b = CreateFrame("Button", nil, pEq); b:SetSize(224, 26); b:SetPoint("TOPLEFT", x, yy)
    b.iconBg = b:CreateTexture(nil, "BACKGROUND"); b.iconBg:SetSize(24, 24); b.iconBg:SetPoint("LEFT", 1, 0); b.iconBg:SetTexture("Interface\\Buttons\\WHITE8X8"); b.iconBg:SetVertexColor(0.14, 0.14, 0.17)
    b.iconF = b:CreateTexture(nil, "ARTWORK"); b.iconF:SetSize(22, 22); b.iconF:SetPoint("LEFT", 2, 0); b.iconF:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.lbl = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.lbl:SetPoint("LEFT", 30, 0); b.lbl:SetPoint("RIGHT", -4, 0); b.lbl:SetJustifyH("LEFT")
    b.lbl:SetText((s.kind == "w" and "|cffffcc66" or "") .. s.label .. (s.kind == "w" and "|r" or ""))
    local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetTexture("Interface\\Buttons\\WHITE8X8"); hl:SetVertexColor(0.5, 0.4, 0.7, 0.25)
    function b:SetIconTex(tex) self.iconF:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark") end
    b:SetScript("OnClick", function() OpenPicker(k) end)
    slotBtns[k] = b
end

-- ── BEHAVIOR panel ────────────────────────────────────────────────────────────
local pB = panels[3]
Label(pB, "Level  min / max", pB, 4, -4)
local minLvl = EditNum(pB, 50); minLvl:SetPoint("TOPLEFT", 110, -2)
local maxLvl = EditNum(pB, 50); maxLvl:SetPoint("TOPLEFT", 166, -2)
minLvl:SetScript("OnEnterPressed", function(self) edit.minlevel = tonumber(self:GetText()) or 1; self:ClearFocus() end)
maxLvl:SetScript("OnEnterPressed", function(self) edit.maxlevel = tonumber(self:GetText()) or 1; self:ClearFocus() end)

Label(pB, "Faction", pB, 4, -34)
local factionBox = EditNum(pB, 70); factionBox:SetPoint("TOPLEFT", 110, -32)
factionBox:SetScript("OnEnterPressed", function(self) edit.faction = tonumber(self:GetText()) or 35; self:ClearFocus() end)

Label(pB, "Class", pB, 4, -64)
local classDD = CreateDropdown(pB, 120); classDD:SetPoint("TOPLEFT", 110, -60)
classDD:SetOptions(UNIT_CLASSES, function(v) edit.unitClass = v end)
Label(pB, "Type", pB, 250, -64)
local typeDD = CreateDropdown(pB, 130); typeDD:SetPoint("TOPLEFT", 300, -60)
typeDD:SetOptions(CREATURE_TYPES, function(v) edit.type = v end)

Label(pB, "Rank", pB, 4, -94)
local rankDD = CreateDropdown(pB, 120); rankDD:SetPoint("TOPLEFT", 110, -90)
rankDD:SetOptions(RANKS, function(v) edit.rank = v end)
Label(pB, "Movement", pB, 250, -94)
local moveDD = CreateDropdown(pB, 130); moveDD:SetPoint("TOPLEFT", 300, -90)
moveDD:SetOptions(MOVEMENTS, function(v) edit.movementType = v end)

Label(pB, "AI", pB, 4, -124)
local aiDD = CreateDropdown(pB, 120); aiDD:SetPoint("TOPLEFT", 110, -120)
aiDD:SetOptions(AI_NAMES, function(v) edit.aiName = v end)
Label(pB, "Gossip Menu", pB, 250, -124)
local gossipBox = EditNum(pB, 80); gossipBox:SetPoint("TOPLEFT", 340, -122)
gossipBox:SetScript("OnEnterPressed", function(self) edit.gossipMenu = tonumber(self:GetText()) or 0; self:ClearFocus() end)

-- npcflag checkboxes
Label(pB, "NPC Flags", pB, 4, -156)
local flagChecks = {}
for k, fl in ipairs(NPC_FLAGS) do
    local col = ((k - 1) % 2)
    local row = math.floor((k - 1) / 2)
    local cb = CreateFrame("CheckButton", nil, pB, "UICheckButtonTemplate")
    cb:SetSize(22, 22); cb:SetPoint("TOPLEFT", 8 + col * 236, -172 - row * 24)
    local lbl = pB:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("LEFT", cb, "RIGHT", 2, 0); lbl:SetText(fl.label)
    cb._mask = fl.mask
    cb:SetScript("OnClick", function(self)
        if self:GetChecked() then edit.npcflag = bbor(edit.npcflag, fl.mask)
        else edit.npcflag = edit.npcflag - bband(edit.npcflag, fl.mask) end
    end)
    flagChecks[k] = cb
end

-- ══ bottom action buttons ════════════════════════════════════════════════════
local saveBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
saveBtn:SetSize(120, 24); saveBtn:SetPoint("BOTTOMRIGHT", -16, 30); saveBtn:SetText("Save")
local spawnBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
spawnBtn:SetSize(120, 24); spawnBtn:SetPoint("RIGHT", saveBtn, "LEFT", -8, 0); spawnBtn:SetText("Spawn")
local previewBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
previewBtn:SetSize(120, 24); previewBtn:SetPoint("RIGHT", spawnBtn, "LEFT", -8, 0); previewBtn:SetText("Preview")

-- ── push the edit table into the widgets ──────────────────────────────────────
local function LoadEditIntoUI()
    nameBox:SetText(edit.name or "")
    raceDD:SetValue(edit.race); genderDD:SetValue(edit.gender)
    RefreshAppearanceRows()
    scaleSlider:SetValue(edit.scale or 1.0); scaleVal:SetText(string.format("%.1f", edit.scale or 1.0))
    for k, s in ipairs(EQUIP_SLOTS) do
        slotBtns[k]:SetIconTex(IconForSlot(s))
    end
    minLvl:SetText(tostring(edit.minlevel)); maxLvl:SetText(tostring(edit.maxlevel))
    factionBox:SetText(tostring(edit.faction)); gossipBox:SetText(tostring(edit.gossipMenu))
    classDD:SetValue(edit.unitClass); typeDD:SetValue(edit.type); rankDD:SetValue(edit.rank)
    moveDD:SetValue(edit.movementType); aiDD:SetValue(edit.aiName)
    for _, cb in ipairs(flagChecks) do cb:SetChecked(bband(edit.npcflag, cb._mask) ~= 0) end
    RefreshModel()
    f.title:SetText(edit.entry > 0 and ("NPC Creator  \226\128\148  #" .. edit.entry) or "NPC Creator  \226\128\148  New")
end

-- ── wire: build the SAVE body ─────────────────────────────────────────────────
local function BuildSaveBody()
    edit.name = nameBox:GetText() or edit.name
    local scalars = table.concat({ edit.entry, edit.race, edit.gender, edit.skin, edit.face,
        edit.hairStyle, edit.hairColor, edit.facialHair, math.floor(edit.scale * 100 + 0.5) }, ",")
    local eq = {}
    for i = 1, 11 do eq[#eq + 1] = edit.armor[i] or 0 end
    for i = 1, 3 do eq[#eq + 1] = edit.weapon[i] or 0 end
    local equip = table.concat(eq, ",")
    local behav = table.concat({ edit.minlevel, edit.maxlevel, edit.faction, edit.unitClass, edit.type, edit.rank,
        math.floor(edit.healthMod * 100 + 0.5), math.floor(edit.manaMod * 100 + 0.5),
        edit.npcflag, edit.gossipMenu, edit.movementType, edit.flagsExtra, edit.aiName }, ",")
    return scalars .. "|" .. equip .. "|" .. behav .. "|" .. edit.name
end

local pendingPreview = false
saveBtn:SetScript("OnClick", function() SetStatus("Saving..."); send(CS_SAVE, BuildSaveBody()) end)
spawnBtn:SetScript("OnClick", function()
    if edit.entry <= 0 then SetStatus("Save first, then spawn.", "err"); return end
    send(CS_SPAWN, tostring(edit.entry))
end)
-- Preview = Save (persist the CURRENT appearance + equipment) then auto-Preview, so what spawns
-- in the world reflects exactly what's in the editor (the server only renders a saved entry).
previewBtn:SetScript("OnClick", function()
    SetStatus("Saving + previewing...")
    pendingPreview = true
    send(CS_SAVE, BuildSaveBody())
end)
newBtn:SetScript("OnClick", function() edit = NewEdit(); LoadEditIntoUI(); SetStatus("New NPC — fill in and Save.") end)
delBtn:SetScript("OnClick", function()
    if edit.entry <= 0 then SetStatus("Nothing saved to delete.", "err"); return end
    send(CS_DELETE, tostring(edit.entry))
end)

-- ── rail list rendering ───────────────────────────────────────────────────────
local function RefreshRail()
    local sorted = {}
    for entry, n in pairs(npcList) do sorted[#sorted + 1] = { entry = entry, name = n.name } end
    table.sort(sorted, function(a, b) return a.entry < b.entry end)
    for i = 1, RAIL_ROWS do
        local row = railRows[i]
        local rec = sorted[i + railOffset]
        if rec then
            row.text:SetText("|cff9a92a0#" .. rec.entry .. "|r  " .. (rec.name or ""))
            if rec.entry == edit.entry then row.sel:Show() else row.sel:Hide() end
            row:SetScript("OnClick", function() send(CS_GET, tostring(rec.entry)) end)
            row:Show()
        else
            row:Hide()
        end
    end
end

-- ── wire: replies ─────────────────────────────────────────────────────────────
on(SS_LIST, function(body)
    npcList = {}
    for line in string.gmatch(body or "", "[^\n]+") do
        local meta, name = string.match(line, "^([^\t]*)\t(.*)$")
        if meta then
            local e, race, gender, base, scale = string.match(meta, "^(%d+),(%d+),(%d+),(%d+),(%d+)$")
            if e then npcList[tonumber(e)] = { race = tonumber(race), gender = tonumber(gender), base = tonumber(base), scale = tonumber(scale), name = name } end
        end
    end
    RefreshRail()
end)

on(SS_DATA, function(body)
    -- "<scalars10>|<equip14>|<behav13>|<name>"
    local p1 = string.find(body, "|", 1, true)
    local p2 = p1 and string.find(body, "|", p1 + 1, true)
    local p3 = p2 and string.find(body, "|", p2 + 1, true)
    if not (p1 and p2 and p3) then return end
    local scalars = string.sub(body, 1, p1 - 1)
    local equip   = string.sub(body, p1 + 1, p2 - 1)
    local behav   = string.sub(body, p2 + 1, p3 - 1)
    local name    = string.sub(body, p3 + 1)
    local s = {}; for tok in string.gmatch(scalars .. ",", "([^,]*),") do s[#s + 1] = tok end
    local e = {}; for tok in string.gmatch(equip .. ",", "([^,]*),") do e[#e + 1] = tok end
    local bh = {}; for tok in string.gmatch(behav .. ",", "([^,]*),") do bh[#bh + 1] = tok end
    local ed = NewEdit()
    ed.entry = tonumber(s[1]) or 0; ed.race = tonumber(s[2]) or 1; ed.gender = tonumber(s[3]) or 0
    ed.skin = tonumber(s[4]) or 0; ed.face = tonumber(s[5]) or 0; ed.hairStyle = tonumber(s[6]) or 0
    ed.hairColor = tonumber(s[7]) or 0; ed.facialHair = tonumber(s[8]) or 0
    -- s[9] = baseDisplay (server-derived, ignored on edit); s[10] = scale*100
    ed.scale = (tonumber(s[10]) or 100) / 100
    for i = 1, 11 do ed.armor[i] = tonumber(e[i]) or 0 end
    for i = 1, 3 do ed.weapon[i] = tonumber(e[11 + i]) or 0 end
    if bh[1] and bh[1] ~= "" then
        ed.minlevel = tonumber(bh[1]) or 80; ed.maxlevel = tonumber(bh[2]) or 80; ed.faction = tonumber(bh[3]) or 35
        ed.unitClass = tonumber(bh[4]) or 1; ed.type = tonumber(bh[5]) or 7; ed.rank = tonumber(bh[6]) or 0
        ed.healthMod = (tonumber(bh[7]) or 100) / 100; ed.manaMod = (tonumber(bh[8]) or 100) / 100
        ed.npcflag = tonumber(bh[9]) or 0; ed.gossipMenu = tonumber(bh[10]) or 0
        ed.movementType = tonumber(bh[11]) or 0; ed.flagsExtra = tonumber(bh[12]) or 0; ed.aiName = bh[13] or ""
    end
    ed.name = name or ""
    edit = ed
    LoadEditIntoUI(); RefreshRail()
    SetStatus("Loaded #" .. ed.entry .. " — " .. (ed.name or ""))
end)

on(SS_SAVE, function(body)
    local ok, rest = string.match(body or "", "^([01]),(.*)$")
    if ok == "1" then
        edit.entry = tonumber(rest) or edit.entry
        f.title:SetText("NPC Creator  \226\128\148  #" .. edit.entry)
        SetStatus("Saved #" .. edit.entry, "ok")
        send(CS_LIST, "")
        if pendingPreview then pendingPreview = false; send(CS_PREVIEW, tostring(edit.entry)) end
    else
        pendingPreview = false
        SetStatus("Save failed: " .. (rest or "?"), "err")
    end
end)
on(SS_SPAWN, function(body)
    local ok, rest = string.match(body or "", "^([01]),(.*)$")
    if ok == "1" then SetStatus("Spawned at your position.", "ok") else SetStatus("Spawn failed: " .. (rest or "?"), "err") end
end)
on(SS_PREVIEW, function(body)
    local ok, rest = string.match(body or "", "^([01]),(.*)$")
    if ok == "1" then SetStatus("Preview spawned.", "ok") else SetStatus("Preview failed: " .. (rest or "?"), "err") end
end)
on(SS_DELETE, function(body)
    local ok, rest = string.match(body or "", "^([01]),(.*)$")
    if ok == "1" then
        SetStatus("Deleted #" .. (rest or "?"), "ok")
        edit = NewEdit(); LoadEditIntoUI(); send(CS_LIST, "")
    else SetStatus("Delete failed: " .. (rest or "?"), "err") end
end)
on(SS_EQUIP, function(body)
    local ok = string.match(body or "", "^([01]),")
    if ok == "1" then SetStatus("Equipment updated.", "ok") else SetStatus("Equip failed.", "err") end
end)

-- ── open / embed ──────────────────────────────────────────────────────────────
local function OnFirstShow()
    if f._inited then return end
    f._inited = true
    ShowTab(1); LoadEditIntoUI()
end
local function RequestList() send(CS_LIST, "") end

function CoffingQuest_ToggleNpcCreator()
    if f:IsShown() then f:Hide() else
        OnFirstShow(); f:Show(); RequestList()
    end
end

-- Loom Hub embed: fill the host, raise above the panes; custom dropdown lists (panel
-- children) inherit this strata + a high frame level, so they stay clickable.
function f:LoomEmbed(host)
    if not host then return end
    OnFirstShow()
    self._loomHost = host
    if not self._loomSaved then
        self._loomSaved = { parent = self:GetParent(), strata = self:GetFrameStrata(),
            w = self:GetWidth(), h = self:GetHeight(), points = {} }
        for i = 1, self:GetNumPoints() do self._loomSaved.points[i] = { self:GetPoint(i) } end
    end
    -- This panel is self-contained (its own rail + tabs), so it does NOT use the
    -- host's two split panes. Hide them — the Hub's ApplyClickThrough always raises
    -- those panes 6 levels above us, so if left shown they'd cover the whole panel.
    if host.optionsPane then host.optionsPane:Hide() end
    if host.detailPane then host.detailPane:Hide() end
    self:SetParent(host); self:ClearAllPoints()
    self:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0); self:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    self:SetMovable(false); if self.SetToplevel then self:SetToplevel(false) end
    self:SetFrameStrata(host:GetFrameStrata())
    self:SetFrameLevel((host:GetFrameLevel() or 0) + 10)
    self.close:Hide()
    self:Show(); RequestList()
end
function f:LoomRestore()
    self.close:Show()
    if self._loomHost then
        if self._loomHost.optionsPane then self._loomHost.optionsPane:Show() end
        if self._loomHost.detailPane then self._loomHost.detailPane:Show() end
    end
    local s = self._loomSaved
    self:SetParent((s and s.parent) or UIParent); self:ClearAllPoints()
    if s and s.points and s.points[1] then for _, p in ipairs(s.points) do self:SetPoint(unpack(p)) end else self:SetPoint("CENTER") end
    if s then self:SetWidth(s.w); self:SetHeight(s.h); self:SetFrameStrata(s.strata or "HIGH"); self:SetMovable(true); if self.SetToplevel then self:SetToplevel(true) end end
    self:Hide()
end

SLASH_COFFNPC1 = "/npccreator"
SLASH_COFFNPC2 = "/npc"
SlashCmdList["COFFNPC"] = CoffingQuest_ToggleNpcCreator

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest NPC Creator|r rebuilt \226\128\148 /npccreator")
