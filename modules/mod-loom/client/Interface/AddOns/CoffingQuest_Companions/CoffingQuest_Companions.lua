--[[ CoffingQuest Companions — summonable friendly-ally roster (Option C)

     Talks to LoomCompanions.cpp over the 2920-2923 opcode band:
       CS.REQUEST_COMPANION_STATE  (2920) ""               -> SS 2920 catalog+selected+summoned
       CS.REQUEST_COMPANION_SELECT (2921) "<companionId>"  pick + persist active companion
       CS.REQUEST_COMPANION_SUMMON (2922) ""               summon the selected companion
       CS.REQUEST_COMPANION_DISMISS(2923) ""               despawn the active companion
       SS.SEND_COMPANION_STATE     (2920) "<selected>,<summoned0|1>|<id>:<creatureEntry>:<name>;..."
       SS.SEND_COMPANION_RESULT    (2921) "1,<msg>" | "0,<msg>"  status toast

     Renders standalone (own dialog) OR embedded BORDERLESS in the Loom Hub
     two-pane host: the companion roster list goes into host.optionsPane (left,
     dark) and the selected companion's detail + Summon/Dismiss controls go into
     host.detailPane (right, parchment). If the host has no panes yet (older Hub),
     it falls back to an internal left/right split that fills the host.
]]

if not LoomNet then return end
local CS, SS = LoomNet.CS, LoomNet.SS

local P = { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280", hexGood = "66dd66", hexBad = "ff8888" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

local FRAME_W, FRAME_H = 720, 520
local ROW_H, ROW_GAP = 24, 2
local LIST_ROWS = 16

-- Personal (player-created) companion ids live in a high namespace on the server
-- (PERSONAL_ID_BASE = 1000000); mirror that here so the UI can tell a created
-- companion (deletable) from a curated catalog one.
local PERSONAL_ID_BASE = 1000000
local function IsPersonalId(id) return id and id >= PERSONAL_ID_BASE end

-- Whitelisted creature DISPLAY ids a player may pick when creating a companion.
-- MUST match LoomCompanions.cpp AllowedDisplays(). The model preview cycles these.
local CREATE_DISPLAYS = {
    25384, 28489, 11709, 24620, 22776, 36511, 7547, 36607, 36871, 26199,
    300, 5347, 16925, 29217, 21241,
}

-- ════ State ═══════════════════════════════════════════════════════════════════
local companions = {}     -- ordered list: { id, entry, name }
local selectedId = nil    -- server-persisted active companion id
local summoned = false    -- is a companion currently out?
local listScroll = 0      -- top index in the roster (0-based)

-- ════ Root frame ══════════════════════════════════════════════════════════════
local f = CreateFrame("Frame", "CoffingQuestCompanionsFrame", UIParent)
f:SetSize(FRAME_W, FRAME_H)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
})
f:Hide()

-- Title + Close (registered as chrome so the Hub hides them when embedded)
local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", 20, -14)
title:SetText(Color(P.hexGold, "Companions"))
local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- ════ Two layout containers ════════════════════════════════════════════════════
-- listPane  = roster list (left).   detail = selected companion + controls (right).
-- They are parented to f by default (standalone); LoomEmbed reparents them into the
-- Hub's optionsPane/detailPane (or an internal split when those don't exist).
local listPane = CreateFrame("Frame", "CoffingQuestCompanionsList", f)
local detail   = CreateFrame("Frame", "CoffingQuestCompanionsDetail", f)

-- Standalone anchors (overridden on embed)
local function AnchorStandalone()
    listPane:ClearAllPoints()
    listPane:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -48)
    listPane:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 16)
    listPane:SetWidth(FRAME_W * 0.42)
    detail:ClearAllPoints()
    detail:SetPoint("TOPLEFT", listPane, "TOPRIGHT", 12, 0)
    detail:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 16)
end
AnchorStandalone()

-- ── Roster list rows ──────────────────────────────────────────────────────────
-- forward declarations (render fns are defined after the widgets they touch)
local RefreshList, RefreshDetail
local rows = {}
local function SelectCompanion(id)
    LoomNet.send(CS.REQUEST_COMPANION_SELECT, tostring(id))
    selectedId = id      -- optimistic; server state confirms on next SEND_COMPANION_STATE
    RefreshList()        -- forward-declared below
    RefreshDetail()
end

for i = 1, LIST_ROWS do
    local r = CreateFrame("Button", nil, listPane)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", listPane, "TOPLEFT", 4, -(4 + (i - 1) * (ROW_H + ROW_GAP)))
    r:SetPoint("RIGHT", listPane, "RIGHT", -4, 0)

    local sel = r:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints(r)
    sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    sel:SetBlendMode("ADD"); sel:SetAlpha(0); r.sel = sel

    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(r)
    hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.30)

    local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("LEFT", r, "LEFT", 8, 0)
    fs:SetPoint("RIGHT", r, "RIGHT", -8, 0)
    fs:SetJustifyH("LEFT"); fs:SetWordWrap(false)
    r.label = fs

    r:SetScript("OnClick", function(self)
        if self.compId then SelectCompanion(self.compId) end
    end)
    rows[i] = r
end

-- Mouse-wheel scrolling on the list
listPane:EnableMouseWheel(true)
listPane:SetScript("OnMouseWheel", function(_, delta)
    local maxTop = math.max(0, #companions - LIST_ROWS)
    listScroll = math.min(maxTop, math.max(0, listScroll - delta))
    RefreshList()
end)

-- ── Detail pane content ─────────────────────────────────────────────────────────
local dTitle = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dTitle:SetPoint("TOP", detail, "TOP", 0, -10)
dTitle:SetText(Color(P.hexGold, "No companion selected"))

local dModelBG = CreateFrame("Frame", nil, detail)
dModelBG:SetPoint("TOP", dTitle, "BOTTOM", 0, -6)
dModelBG:SetSize(180, 158)
dModelBG:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
dModelBG:SetBackdropColor(0.05, 0.05, 0.08, 0.9)

-- DressUpModel (not PlayerModel): on 3.3.5 the !LoomShim DressUpModel metatable
-- gives us the proven SetDisplayInfo->SetCreature render path, and SetCreature on a
-- real creature ENTRY reliably renders the roster's guardian models. (PlayerModel
-- creature previews are flaky on 3.3.5 — see RefreshDetail/RefreshCreateModel.)
local dModel = CreateFrame("DressUpModel", "CoffingQuestCompanionsModel", dModelBG)
dModel:SetPoint("TOPLEFT", 4, -4)
dModel:SetPoint("BOTTOMRIGHT", -4, 4)
dModel:SetFacing(0.5)

-- Status + toast text wrap to the FULL parchment width (anchored L/R into the
-- detail pane minus margins) so nothing is ever clipped or truncated.
local dStatus = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
dStatus:SetPoint("TOP", dModelBG, "BOTTOM", 0, -8)
dStatus:SetPoint("LEFT", detail, "LEFT", 12, 0)
dStatus:SetPoint("RIGHT", detail, "RIGHT", -12, 0)
dStatus:SetJustifyH("CENTER"); dStatus:SetWordWrap(true)

local summonBtn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
summonBtn:SetSize(130, 24)
summonBtn:SetPoint("TOP", dStatus, "BOTTOM", 0, -10)
summonBtn:SetText("Summon")
summonBtn:SetScript("OnClick", function()
    if summoned then
        LoomNet.send(CS.REQUEST_COMPANION_DISMISS, "")
    else
        if not selectedId then
            dStatus:SetText(Color(P.hexBad, "Pick a companion first."))
            return
        end
        LoomNet.send(CS.REQUEST_COMPANION_SUMMON, "")
    end
end)

-- Delete button (only enabled for a player-created companion that's selected)
local deleteBtn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
deleteBtn:SetSize(130, 22)
deleteBtn:SetPoint("TOP", summonBtn, "BOTTOM", 0, -6)
deleteBtn:SetText("Delete")
deleteBtn:Hide()
deleteBtn:SetScript("OnClick", function()
    if selectedId and IsPersonalId(selectedId) then
        LoomNet.send(CS.REQUEST_COMPANION_DELETE, tostring(selectedId))
    end
end)

-- toast line for SEND_COMPANION_RESULT
local toast = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
toast:SetPoint("TOP", deleteBtn, "BOTTOM", 0, -8)
toast:SetPoint("LEFT", detail, "LEFT", 12, 0)
toast:SetPoint("RIGHT", detail, "RIGHT", -12, 0)
toast:SetJustifyH("CENTER"); toast:SetWordWrap(true)

-- ════ Create-a-Companion panel ═══════════════════════════════════════════════════
-- A compact creator at the bottom of the detail pane: cycle through whitelisted
-- models with a live preview, name it, and Create. Any player can use this.
local createWrap = CreateFrame("Frame", nil, detail)
createWrap:SetPoint("TOP", toast, "BOTTOM", 0, -8)
createWrap:SetPoint("LEFT", detail, "LEFT", 12, 0)
createWrap:SetPoint("RIGHT", detail, "RIGHT", -12, 0)
createWrap:SetHeight(132)

local cHeader = createWrap:CreateFontString(nil, "OVERLAY", "GameFontNormal")
cHeader:SetPoint("TOP", createWrap, "TOP", 0, 0)
cHeader:SetText(Color(P.hexGold, "Create Your Own Companion"))

-- model preview + left/right cycler
local createDisplayIdx = 1
local cModelBG = CreateFrame("Frame", nil, createWrap)
cModelBG:SetPoint("TOP", cHeader, "BOTTOM", 0, -4)
cModelBG:SetSize(110, 78)
cModelBG:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
cModelBG:SetBackdropColor(0.05, 0.05, 0.08, 0.9)

-- DressUpModel, NOT PlayerModel. The whitelist values are creature DISPLAY ids
-- (== LoomCompanions.cpp AllowedDisplays). On WotLK 3.3.5 PlayerModel:SetDisplayInfo
-- with a *creature* display id frequently renders nothing, so we use a DressUpModel:
-- the !LoomShim DressUpModel metatable maps SetDisplayInfo(displayId) onto the native
-- SetCreature path (the same proven route CoffingQuest_NPCCreator uses to live-preview
-- arbitrary creature displays). We ClearModel() first every cycle so a stale model
-- never sticks and a Hub-embed reparent (which blanks the model) is always re-driven.
local cModel = CreateFrame("DressUpModel", "CoffingQuestCompanionsCreateModel", cModelBG)
cModel:SetPoint("TOPLEFT", 4, -4)
cModel:SetPoint("BOTTOMRIGHT", -4, 4)
cModel:SetFacing(0.5)

local function RefreshCreateModel()
    local disp = CREATE_DISPLAYS[createDisplayIdx]
    if not disp then return end
    pcall(function()
        cModel:ClearModel()
        -- Prefer SetDisplayInfo (shim-routed to SetCreature on 3.3.5); fall back to a
        -- direct SetCreature so the preview is never blank even without the shim.
        if cModel.SetDisplayInfo then
            cModel:SetDisplayInfo(disp)
        elseif cModel.SetCreature then
            cModel:SetCreature(disp)
        end
        if cModel.SetPosition then cModel:SetPosition(0, 0, 0) end
        cModel:SetFacing(0.5)
    end)
end

local cPrev = CreateFrame("Button", nil, createWrap, "UIPanelButtonTemplate")
cPrev:SetSize(24, 22); cPrev:SetText("<")
cPrev:SetPoint("RIGHT", cModelBG, "LEFT", -4, 0)
cPrev:SetScript("OnClick", function()
    createDisplayIdx = createDisplayIdx - 1
    if createDisplayIdx < 1 then createDisplayIdx = #CREATE_DISPLAYS end
    RefreshCreateModel()
end)
local cNext = CreateFrame("Button", nil, createWrap, "UIPanelButtonTemplate")
cNext:SetSize(24, 22); cNext:SetText(">")
cNext:SetPoint("LEFT", cModelBG, "RIGHT", 4, 0)
cNext:SetScript("OnClick", function()
    createDisplayIdx = createDisplayIdx + 1
    if createDisplayIdx > #CREATE_DISPLAYS then createDisplayIdx = 1 end
    RefreshCreateModel()
end)

-- name entry
local cName = CreateFrame("EditBox", "CoffingQuestCompanionsCreateName", createWrap, "InputBoxTemplate")
cName:SetSize(170, 20)
cName:SetPoint("TOP", cModelBG, "BOTTOM", 0, -6)
cName:SetAutoFocus(false)
cName:SetMaxLetters(40)
cName:SetText("My Companion")
cName:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
cName:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

local cCreate = CreateFrame("Button", nil, createWrap, "UIPanelButtonTemplate")
cCreate:SetSize(150, 24)
cCreate:SetPoint("TOP", cName, "BOTTOM", 0, -6)
cCreate:SetText("Create Companion")
cCreate:SetScript("OnClick", function()
    local disp = CREATE_DISPLAYS[createDisplayIdx]
    local nm = cName:GetText() or ""
    if nm == "" then nm = "My Companion" end
    LoomNet.send(CS.REQUEST_COMPANION_CREATE, tostring(disp) .. "|" .. nm)
end)

-- ════ Render ═══════════════════════════════════════════════════════════════════
function RefreshList()   -- assigns the forward-declared local
    for i = 1, LIST_ROWS do
        local r = rows[i]
        local c = companions[listScroll + i]
        if c then
            r.compId = c.id
            r.label:SetText(c.name and c.name ~= "" and c.name or ("Companion #" .. tostring(c.id)))
            r.sel:SetAlpha(c.id == selectedId and 0.45 or 0)
            r:Show()
        else
            r.compId = nil
            r:Hide()
        end
    end
end

local function FindSelected()
    for _, c in ipairs(companions) do
        if c.id == selectedId then return c end
    end
    return nil
end

function RefreshDetail()
    local c = FindSelected()
    if not c then
        dTitle:SetText(Color(P.hexMuted, "No companion selected"))
        pcall(function() dModel:ClearModel() end)
        dStatus:SetText(Color(P.hexMuted, "Select a companion from the list."))
        summonBtn:SetText("Summon"); summonBtn:Disable()
        if deleteBtn then deleteBtn:Hide() end
        return
    end
    dTitle:SetText(Color(P.hexGold, c.name and c.name ~= "" and c.name or ("Companion #" .. tostring(c.id))))
    -- Roster entries carry a real creature ENTRY, so SetCreature(entry) is the correct
    -- and reliable render on 3.3.5. ClearModel() first so a reparent/stale model never
    -- lingers; re-frame after.
    pcall(function()
        dModel:ClearModel()
        if c.entry and c.entry > 0 and dModel.SetCreature then
            dModel:SetCreature(c.entry)
            if dModel.SetPosition then dModel:SetPosition(0, 0, 0) end
            dModel:SetFacing(0.5)
        end
    end)
    summonBtn:Enable()
    if summoned then
        summonBtn:SetText("Dismiss")
        dStatus:SetText(Color(P.hexGood, "Summoned — following you."))
    else
        summonBtn:SetText("Summon")
        dStatus:SetText(Color(P.hexFrost, "Ready to summon."))
    end
    -- Delete only your OWN created companions.
    if deleteBtn then
        if IsPersonalId(c.id) then deleteBtn:Show() else deleteBtn:Hide() end
    end
end

-- ════ Opcode handlers ══════════════════════════════════════════════════════════
-- SEND_COMPANION_STATE: "<selected>,<summoned0|1>|<id>:<creatureEntry>:<name>;..."
LoomNet.on(SS.SEND_COMPANION_STATE, function(body)
    companions = {}
    local head, roster = body:match("^([^|]*)|?(.*)$")
    if head then
        local sel, sum = head:match("^(%-?%d+),(%d)")
        if sel then selectedId = tonumber(sel) end
        if sum then summoned = (sum == "1") end
    end
    if roster and roster ~= "" then
        for chunk in string.gmatch(roster, "([^;]+)") do
            local id, entry, name = chunk:match("^(%d+):(%d+):(.*)$")
            if id then
                table.insert(companions, {
                    id = tonumber(id),
                    entry = tonumber(entry) or 0,
                    name = name or "",
                })
            end
        end
    end
    -- clamp selection/scroll to the new roster
    if selectedId == 0 then selectedId = nil end
    local maxTop = math.max(0, #companions - LIST_ROWS)
    if listScroll > maxTop then listScroll = maxTop end
    RefreshList()
    RefreshDetail()
end)

-- SEND_COMPANION_RESULT: "1,<msg>" | "0,<msg>"
LoomNet.on(SS.SEND_COMPANION_RESULT, function(body)
    local ok, msg = body:match("^(%d),(.*)$")
    if ok then
        toast:SetText(Color(ok == "1" and P.hexGood or P.hexBad, msg or ""))
    end
    -- re-pull authoritative state (summoned flag may have flipped)
    LoomNet.send(CS.REQUEST_COMPANION_STATE, "")
end)

-- ════ Data request on show ══════════════════════════════════════════════════════
local function RequestState()
    toast:SetText("")
    LoomNet.send(CS.REQUEST_COMPANION_STATE, "")
end
f:SetScript("OnShow", RequestState)

-- ════ Loom Hub two-pane embedding ════════════════════════════════════════════════
-- Borderless render: anchor the roster list into the Hub's LEFT options pane and the
-- detail/summon controls into the RIGHT detail pane. Falls back to an internal split
-- of the host when the panes aren't present (older Hub build).
local embedded = false

function f:LoomEmbed(host)
    embedded = true
    -- Strip our own dialog chrome (the Hub draws the frame).
    if self.SetBackdrop then self:SetBackdrop(nil) end
    title:Hide(); close:Hide()
    self:SetMovable(false)
    self:SetParent(host)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    self:SetFrameStrata(host:GetFrameStrata())

    local left  = host.optionsPane
    local right = host.detailPane
    if left and right then
        -- Two-pane host: render borderless into the named regions.
        listPane:ClearAllPoints()
        listPane:SetParent(left)
        listPane:SetPoint("TOPLEFT", left, "TOPLEFT", 6, -6)
        listPane:SetPoint("BOTTOMRIGHT", left, "BOTTOMRIGHT", -6, 6)
        detail:ClearAllPoints()
        detail:SetParent(right)
        detail:SetPoint("TOPLEFT", right, "TOPLEFT", 6, -6)
        detail:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT", -6, 6)
    else
        -- No panes yet: internal borderless split filling the host.
        listPane:ClearAllPoints()
        listPane:SetParent(self)
        listPane:SetPoint("TOPLEFT", self, "TOPLEFT", 8, -8)
        listPane:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 8, 8)
        listPane:SetWidth(math.max(180, (self:GetWidth() or FRAME_W) * 0.38))
        detail:ClearAllPoints()
        detail:SetParent(self)
        detail:SetPoint("TOPLEFT", listPane, "TOPRIGHT", 12, 0)
        detail:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -8, 8)
    end
    listPane:Show(); detail:Show()
    self:Show()
    RequestState()
    -- Reparenting blanks model frames on 3.3.5 (same gotcha NPCCreator documents):
    -- re-drive the create preview. RequestState's reply re-drives the detail model.
    RefreshCreateModel()
end

function f:LoomRestore()
    embedded = false
    title:Show(); close:Show()
    self:SetParent(UIParent)
    self:ClearAllPoints()
    self:SetPoint("CENTER")
    self:SetWidth(FRAME_W); self:SetHeight(FRAME_H)
    self:SetFrameStrata("HIGH")
    self:SetMovable(true)
    self:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    -- re-parent panes back onto the standalone frame
    listPane:SetParent(self); detail:SetParent(self)
    AnchorStandalone()
    listPane:Show(); detail:Show()
    -- reparent blanked the model frames; re-drive both previews
    RefreshDetail()
    RefreshCreateModel()
    self:Hide()
end

-- ════ Public toggle + slash ══════════════════════════════════════════════════════
function CoffingQuest_ToggleCompanions()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFCOMPANIONS1 = "/companions"
SLASH_COFFCOMPANIONS2 = "/coffcompanions"
SlashCmdList["COFFCOMPANIONS"] = CoffingQuest_ToggleCompanions

-- initial paint (empty until first state reply)
RefreshList()
RefreshDetail()
RefreshCreateModel()   -- seed the create-companion model preview

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Companions") .. " loaded \226\128\148 /companions")
