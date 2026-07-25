--[[ CoffingQuest — Challenges & Trials panel (native)

     A CoffingQuest-styled front-end for the LoomChallenges server (mod-loom,
     opcodes 2800-2815). Data comes from the shim's C_Challenge/C_TrialCreator
     caches (!LoomShim/challenges.lua already parses + caches the
     SEND_CHALLENGES_LIST / SEND_CHALLENGE_COMPLETIONS / SEND_TRIALS_LIST
     pushes); we deliberately do NOT LoomNet.on() those three opcodes —
     LoomNet keeps a single handler per opcode and re-registering would
     clobber the shim's cache fill. Instead a passive CHAT_MSG_ADDON watcher
     (created after the shim, so it fires after the cache update) refreshes
     the visible panel whenever a list push arrives — the server re-pushes
     lists after every mutation, so that is the only refresh path needed.

     Result opcodes 2801/2811 have no shim handler (confirmed in
     LoomChallenges.cpp wire docs), so we own those for status toasts.

     Embeds in the Loom Hub via the shared LoomHub_GenericEmbed helper.
]]

if not LoomNet then return end                       -- needs the shim's transport
local CH, TC = C_Challenge, C_TrialCreator
if not (CH and TC and CH.GetNumChallenges and TC.GetNumTrials) then return end
local CS, SS = LoomNet.CS, LoomNet.SS

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }
local GOLD  = "|cff" .. (P.hexGold  or "ffc94a")
local FROST = "|cff" .. (P.hexFrost or "4cc2ff")
local MUTED = "|cff" .. (P.hexMuted or "7a7280")

-- Parchment-friendly ink (used on the detail pane when embedded) vs standalone-on-dark
-- hex colors above. The detail line + save form re-tint to dark ink / deep gold on embed
-- so they read on the parchment; restored to the standard hex colors on LoomRestore.
local INK_HEX  = "ff2a1c0c"   -- dark brown ink for parchment body text
local IGOLD_HEX = "ff7a4d0a"  -- deep gold for parchment headers
local INK   = { 0.16, 0.10, 0.04 }
local IGOLD = { 0.50, 0.30, 0.05 }

-- ── state ────────────────────────────────────────────────────────────────────
local CH_ROWS, TR_ROWS = 12, 8
local chPage, trPage = 1, 1
local selCh, selTr = nil, nil

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestChallengesFrame", UIParent)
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
icon:SetTexture("Interface\\Icons\\Achievement_BG_killingblow_berserker")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Challenges & Trials")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 14)
statusFS:SetWidth(520); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

local function Status(msg) statusFS:SetText(msg or "") end

-- ── tabs ─────────────────────────────────────────────────────────────────────
local chPanel = CreateFrame("Frame", nil, f)
chPanel:SetPoint("TOPLEFT", 0, -76); chPanel:SetPoint("BOTTOMRIGHT", 0, 34)
local trPanel = CreateFrame("Frame", nil, f)
trPanel:SetPoint("TOPLEFT", 0, -76); trPanel:SetPoint("BOTTOMRIGHT", 0, 34)
trPanel:Hide()

local tabCh = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
tabCh:SetSize(110, 22); tabCh:SetPoint("TOPLEFT", 16, -52)
tabCh:SetText("Challenges")
local tabTr = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
tabTr:SetSize(110, 22); tabTr:SetPoint("LEFT", tabCh, "RIGHT", 6, 0)
tabTr:SetText("Trials")

-- Detail-side widget groups (populated after the detail/save widgets are created).
-- When embedded, the Challenges tab shows chDetailGroup on the parchment and the Trials
-- tab shows trDetailGroup (the Save-a-Trial form). When standalone these are nil-guarded.
f.chDetailGroup = {}
f.trDetailGroup = {}
local curTab = "challenges"
local function showDetailGroup(grp, show)
    for _, w in ipairs(grp) do
        if show then w:Show() else w:Hide() end
    end
end
local function SelectTab(which)
    curTab = (which == "trials") and "trials" or "challenges"
    if curTab == "trials" then
        chPanel:Hide(); trPanel:Show()
        tabCh:Enable(); tabTr:Disable()
    else
        trPanel:Hide(); chPanel:Show()
        tabTr:Enable(); tabCh:Disable()
    end
    -- mirror the tab on the detail pane (only relevant while embedded)
    if f.onParchment then
        showDetailGroup(f.chDetailGroup, curTab == "challenges")
        showDetailGroup(f.trDetailGroup, curTab == "trials")
    end
    Status("")
    f.Refresh()
end
tabCh:SetScript("OnClick", function() SelectTab("challenges") end)
tabTr:SetScript("OnClick", function() SelectTab("trials") end)
tabCh:Disable()   -- challenges tab starts selected

-- generic selectable list row (left + right fontstrings)
local function MakeRow(parent, width)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 18)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.35)
    local sel = b:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints(b); sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    sel:SetBlendMode("ADD"); sel:SetVertexColor(1, 0.82, 0); sel:SetAlpha(0); b.sel = sel
    local right = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    right:SetPoint("RIGHT", -4, 0); right:SetJustifyH("RIGHT"); b.right = right
    local left = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    left:SetPoint("LEFT", 4, 0); left:SetPoint("RIGHT", right, "LEFT", -6, 0)
    left:SetJustifyH("LEFT"); b.fs = left
    return b
end

-- ════ Tab 1: Challenges ════════════════════════════════════════════════════
local chRows = {}
for i = 1, CH_ROWS do
    local b = MakeRow(chPanel, 524)
    b:SetPoint("TOPLEFT", 18, -4 - (i - 1) * 18)
    b:SetScript("OnClick", function(self)
        if self.cid then selCh = self.cid; f.Refresh() end
    end)
    chRows[i] = b
end

local chPrev = CreateFrame("Button", nil, chPanel, "UIPanelButtonTemplate")
chPrev:SetSize(28, 18); chPrev:SetPoint("TOPLEFT", 18, -4 - CH_ROWS * 18 - 2)
chPrev:SetText("<")
chPrev:SetScript("OnClick", function() chPage = math.max(1, chPage - 1); f.Refresh() end)
local chNext = CreateFrame("Button", nil, chPanel, "UIPanelButtonTemplate")
chNext:SetSize(28, 18); chNext:SetPoint("LEFT", chPrev, "RIGHT", 4, 0)
chNext:SetText(">")
chNext:SetScript("OnClick", function() chPage = chPage + 1; f.Refresh() end)
local chPageFS = chPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
chPageFS:SetPoint("LEFT", chNext, "RIGHT", 6, 0)

local chDetailFS = chPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
chDetailFS:SetPoint("TOPLEFT", 18, -4 - CH_ROWS * 18 - 26)
chDetailFS:SetWidth(524); chDetailFS:SetJustifyH("LEFT"); chDetailFS:SetWordWrap(true)

-- Trials-tab read-only parchment line (created here so it can live on the detail pane).
-- The Save-a-Trial form is INTERACTIVE and stays on the LEFT options pane; only this
-- read-only descriptive line is shown on the parchment for the Trials tab.
local trDetailFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
trDetailFS:SetWidth(360); trDetailFS:SetJustifyH("LEFT"); trDetailFS:SetWordWrap(true)
trDetailFS:Hide()

local startBtn = CreateFrame("Button", nil, chPanel, "UIPanelButtonTemplate")
startBtn:SetSize(100, 22); startBtn:SetPoint("TOPLEFT", 18, -4 - CH_ROWS * 18 - 62)
startBtn:SetText("Start")
startBtn:SetScript("OnClick", function()
    if not selCh then Status("|cffff8080Select a challenge to start.|r"); return end
    CH.StartChallenge(selCh)                            -- CS 2801
    Status(MUTED .. "Starting challenge..." .. "|r")
end)
local stopBtn = CreateFrame("Button", nil, chPanel, "UIPanelButtonTemplate")
stopBtn:SetSize(100, 22); stopBtn:SetPoint("LEFT", startBtn, "RIGHT", 6, 0)
stopBtn:SetText("Stop")
stopBtn:SetScript("OnClick", function()
    if not selCh then Status("|cffff8080Select a challenge to stop.|r"); return end
    CH.StopChallenge(selCh)                             -- CS 2802
    Status(MUTED .. "Stopping challenge..." .. "|r")
end)
local chRefreshBtn = CreateFrame("Button", nil, chPanel, "UIPanelButtonTemplate")
chRefreshBtn:SetSize(100, 22); chRefreshBtn:SetPoint("LEFT", stopBtn, "RIGHT", 6, 0)
chRefreshBtn:SetText("Refresh")
chRefreshBtn:SetScript("OnClick", function()
    LoomNet.send(CS.REQUEST_CHALLENGES_QUERY, "")       -- CS 2800
    CH.QueryChallengeCompletions()                      -- CS 2803
end)

-- ════ Tab 2: Trials ════════════════════════════════════════════════════════
local trRows = {}
for i = 1, TR_ROWS do
    local b = MakeRow(trPanel, 524)
    b:SetPoint("TOPLEFT", 18, -4 - (i - 1) * 18)
    b:SetScript("OnClick", function(self)
        if self.tid then selTr = self.tid; f.Refresh() end
    end)
    trRows[i] = b
end

local trPrev = CreateFrame("Button", nil, trPanel, "UIPanelButtonTemplate")
trPrev:SetSize(28, 18); trPrev:SetPoint("TOPLEFT", 18, -4 - TR_ROWS * 18 - 2)
trPrev:SetText("<")
trPrev:SetScript("OnClick", function() trPage = math.max(1, trPage - 1); f.Refresh() end)
local trNext = CreateFrame("Button", nil, trPanel, "UIPanelButtonTemplate")
trNext:SetSize(28, 18); trNext:SetPoint("LEFT", trPrev, "RIGHT", 4, 0)
trNext:SetText(">")
trNext:SetScript("OnClick", function() trPage = trPage + 1; f.Refresh() end)
local trPageFS = trPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
trPageFS:SetPoint("LEFT", trNext, "RIGHT", 6, 0)

local actBtn = CreateFrame("Button", nil, trPanel, "UIPanelButtonTemplate")
actBtn:SetSize(94, 22); actBtn:SetPoint("TOPLEFT", 18, -4 - TR_ROWS * 18 - 26)
actBtn:SetText("Activate")
actBtn:SetScript("OnClick", function()
    if not selTr then Status("|cffff8080Select a trial to activate.|r"); return end
    TC.ActivateTrial(selTr)                             -- CS 2811
    Status(MUTED .. "Activating trial..." .. "|r")
end)
local deactBtn = CreateFrame("Button", nil, trPanel, "UIPanelButtonTemplate")
deactBtn:SetSize(94, 22); deactBtn:SetPoint("LEFT", actBtn, "RIGHT", 6, 0)
deactBtn:SetText("Deactivate")
deactBtn:SetScript("OnClick", function()
    TC.DeactivateTrial(selTr or 0)                      -- CS 2812
    Status(MUTED .. "Deactivating trial..." .. "|r")
end)
local rateBtn = CreateFrame("Button", nil, trPanel, "UIPanelButtonTemplate")
rateBtn:SetSize(94, 22); rateBtn:SetPoint("LEFT", deactBtn, "RIGHT", 6, 0)
rateBtn:SetText("Rate +1")
rateBtn:SetScript("OnClick", function()
    if not selTr then Status("|cffff8080Select a trial to rate.|r"); return end
    TC.RateTrial(selTr)                                 -- CS 2815
    Status(MUTED .. "Rating trial..." .. "|r")
end)
local delBtn = CreateFrame("Button", nil, trPanel, "UIPanelButtonTemplate")
delBtn:SetSize(94, 22); delBtn:SetPoint("LEFT", rateBtn, "RIGHT", 6, 0)
delBtn:SetText("Delete")
delBtn:SetScript("OnClick", function()
    if not selTr then Status("|cffff8080Select a trial to delete.|r"); return end
    local t = TC.GetTrialInfo(selTr)
    if not (t and t.owned) then Status("|cffff8080You can only delete your own trials.|r"); return end
    TC.DeleteTrial(selTr)                               -- CS 2814
    Status(MUTED .. "Deleting trial..." .. "|r")
end)

-- save / update form
local saveHdr = trPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
saveHdr:SetPoint("TOPLEFT", 18, -4 - TR_ROWS * 18 - 58)
saveHdr:SetText(GOLD .. "Save a Trial|r " .. MUTED .. "(same name updates it)|r")

local nameLbl = trPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nameLbl:SetPoint("TOPLEFT", 18, -4 - TR_ROWS * 18 - 82)
nameLbl:SetText("Name:")
local nameEB = CreateFrame("EditBox", nil, trPanel, "InputBoxTemplate")
nameEB:SetSize(220, 20)
nameEB:SetPoint("LEFT", nameLbl, "RIGHT", 12, 0)
nameEB:SetAutoFocus(false); nameEB:SetMaxLetters(64)
nameEB:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

local bodyBox = CreateFrame("Frame", nil, trPanel)
bodyBox:SetSize(524, 64)
bodyBox:SetPoint("TOPLEFT", 18, -4 - TR_ROWS * 18 - 104)
if bodyBox.SetBackdrop then
    bodyBox:SetBackdrop({
        bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    bodyBox:SetBackdropColor(0, 0, 0, 0.5)
end
local bodySF = CreateFrame("ScrollFrame", "CoffingQuestChallengesBodyScrollFrame", bodyBox, "UIPanelScrollFrameTemplate")  -- CQ: stock UIPanelScrollFrameTemplate OnLoad does getglobal(name.."ScrollBar"); a nil name -> "attempt to concatenate a nil value" (UIPanelTemplates.lua:255)
bodySF:SetPoint("TOPLEFT", 6, -6); bodySF:SetPoint("BOTTOMRIGHT", -28, 6)
local bodyEB = CreateFrame("EditBox", nil, bodySF)
bodyEB:SetMultiLine(true)
bodyEB:SetWidth(484); bodyEB:SetHeight(50)
bodyEB:SetAutoFocus(false)
bodyEB:SetFontObject(GameFontHighlightSmall)
bodyEB:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
bodySF:SetScrollChild(bodyEB)
bodyBox:EnableMouse(true)
bodyBox:SetScript("OnMouseDown", function() bodyEB:SetFocus() end)

local saveBtn = CreateFrame("Button", nil, trPanel, "UIPanelButtonTemplate")
saveBtn:SetSize(100, 22)
saveBtn:SetPoint("TOPLEFT", 18, -4 - TR_ROWS * 18 - 174)
saveBtn:SetText("Save Trial")
saveBtn:SetScript("OnClick", function()
    local name = (nameEB:GetText() or ""):gsub("\t", " ")
    if name == "" then Status("|cffff8080Enter a trial name.|r"); return end
    TC.SaveTrial(name, bodyEB:GetText() or "")          -- CS 2813 "<name>\t<body>"
    Status(MUTED .. "Saving trial..." .. "|r")
end)

-- Register the detail-pane widget groups (READ-ONLY parchment content only):
-- chDetailFS = Challenges-tab parchment line; trDetailFS = Trials-tab parchment line.
-- The Save-a-Trial form is INTERACTIVE and is NOT in these groups — it lives on the
-- LEFT options pane (parented to trPanel). Only these two read-only FontStrings are
-- reparented into LoomHubContent.detailPane on embed and re-tinted to ink.
f.chDetailGroup = { chDetailFS }
f.trDetailGroup = { trDetailFS }

-- ── refresh ──────────────────────────────────────────────────────────────────
function f.Refresh()
    -- challenges (read everything; the shim's group filter belongs to other UIs)
    CH.SetChallengeFilter(nil)
    local total = CH.GetNumChallenges()
    local maxPage = math.max(1, math.ceil(math.max(total, 1) / CH_ROWS))
    if chPage > maxPage then chPage = maxPage end
    chPageFS:SetText(chPage .. "/" .. maxPage)
    for i = 1, CH_ROWS do
        local b = chRows[i]
        local c = CH.GetChallengeAtIndex((chPage - 1) * CH_ROWS + i)
        if c then
            local grp = (c.groupId and c.groupId > 0) and (MUTED .. "  [Group " .. c.groupId .. "]|r") or ""
            local marker = c.active and (FROST .. "* ACTIVE|r  ") or ""
            b.fs:SetText(marker .. (c.name or ("Challenge " .. c.id)) .. grp)
            local count = CH.GetChallengeCompletion(c.id)
            b.right:SetText(count > 0 and (GOLD .. count .. "x done|r") or (MUTED .. "never|r"))
            b.cid = c.id
            b.sel:SetAlpha(c.id == selCh and 0.5 or 0)
            b:Show()
        else
            b:Hide(); b.cid = nil
        end
    end
    -- Detail-line colors track the surface: parchment ink/deep-gold when embedded,
    -- the standalone hex palette otherwise.
    local cGold = f.onParchment and ("|c" .. IGOLD_HEX) or GOLD
    local cBody = f.onParchment and ("|c" .. INK_HEX)  or FROST
    local cMute = f.onParchment and ("|c" .. INK_HEX)  or MUTED
    local sc = selCh and CH.GetChallengeInfo(selCh)
    if sc then
        local count, best = CH.GetChallengeCompletion(sc.id)
        chDetailFS:SetText(cGold .. sc.name .. "|r  -  "
            .. (sc.active and (cBody .. "active|r") or (cMute .. "inactive|r"))
            .. (sc.groupId > 0 and ("  -  exclusive group " .. sc.groupId) or "")
            .. "  -  completed " .. count .. "x"
            .. (best > 0 and ("  (best level " .. best .. ")") or ""))
    else
        chDetailFS:SetText(cMute .. "Select a challenge for details. One challenge per group may be active.|r")
    end

    -- trials
    local ttotal = TC.GetNumTrials()
    local tmaxPage = math.max(1, math.ceil(math.max(ttotal, 1) / TR_ROWS))
    if trPage > tmaxPage then trPage = tmaxPage end
    trPageFS:SetText(trPage .. "/" .. tmaxPage)
    for i = 1, TR_ROWS do
        local b = trRows[i]
        local t = TC.GetTrialAtIndex((trPage - 1) * TR_ROWS + i)
        if t then
            local marker = t.active and (FROST .. "* ACTIVE|r  ") or ""
            local mine = t.owned and (GOLD .. "  (yours)|r") or ""
            b.fs:SetText(marker .. (t.name or ("Trial " .. t.id)) .. mine)
            local r = t.rating or 0
            local rc = r > 0 and FROST or (r < 0 and "|cffff8080" or MUTED)
            b.right:SetText(rc .. "rating " .. r .. "|r")
            b.tid = t.id
            b.sel:SetAlpha(t.id == selTr and 0.5 or 0)
            b:Show()
        else
            b:Hide(); b.tid = nil
        end
    end

    -- Trials-tab parchment line: read-only description of the selected trial (or help text).
    local st = selTr and TC.GetTrialInfo(selTr)
    if st then
        trDetailFS:SetText(cGold .. (st.name or ("Trial " .. st.id)) .. "|r  -  "
            .. (st.active and (cBody .. "active|r") or (cMute .. "inactive|r"))
            .. (st.owned and ("  -  " .. cBody .. "yours|r") or "")
            .. "  -  rating " .. (st.rating or 0)
            .. ((st.body and st.body ~= "") and ("\n\n" .. cBody .. st.body .. "|r") or ""))
    else
        trDetailFS:SetText(cMute .. "Select a trial for details, or use the form on the left to save a new trial. Reusing an existing name updates it.|r")
    end

    -- When embedded the body editor lives in the narrow LEFT pane; keep its inner
    -- EditBox width tracking the (now laid-out) bodyBox so long text wraps correctly.
    if f.onParchment then
        local bw = bodyBox:GetWidth()
        if bw and bw > 40 then bodyEB:SetWidth(bw - 40) end
    end
end

-- ── server traffic ───────────────────────────────────────────────────────────
-- Result toasts (no shim handler exists for these two opcodes — safe to own).
local function Toast(label, body)
    local ok, reason = (body or ""):match("^(%d+),?(.*)$")
    if ok == "1" then
        Status("|cff33ff99" .. label .. " succeeded.|r")
    else
        Status("|cffff8080" .. label .. " failed" .. ((reason and reason ~= "") and (": " .. reason) or ".") .. "|r")
    end
end
LoomNet.on(SS.SEND_CHALLENGE_RESULT, function(b) Toast("Challenge action", b) end)   -- SS 2801
LoomNet.on(SS.SEND_TRIAL_RESULT,     function(b) Toast("Trial action", b) end)       -- SS 2811

-- Passive list-push watcher: the shim's net.lua frame was created first (it is
-- an OptionalDep, "!"-named, loads before us), so its CHAT_MSG_ADDON handler —
-- which fills the C_Challenge/C_TrialCreator caches — runs before ours. We only
-- need to repaint after a list push lands (server re-pushes after every mutation).
local watch = CreateFrame("Frame")
watch:RegisterEvent("CHAT_MSG_ADDON")
watch:SetScript("OnEvent", function(_, _, prefix, payload)
    if prefix ~= "AAM0x9" or not payload then return end
    local op = tonumber(payload:match("^(%d+)"))
    if op == SS.SEND_CHALLENGES_LIST or op == SS.SEND_CHALLENGE_COMPLETIONS
        or op == SS.SEND_TRIALS_LIST then
        if f:IsShown() then f.Refresh() end
    end
end)

local function RequestState()
    LoomNet.send(CS.REQUEST_CHALLENGES_QUERY, "")        -- 2800
    LoomNet.send(CS.REQUEST_CHALLENGE_COMPLETIONS, "")   -- 2803
    LoomNet.send(CS.REQUEST_TRIALS_QUERY, "")            -- 2810
end

f:SetScript("OnShow", function() Status(""); RequestState(); f.Refresh() end)

-- ── Loom Hub embedding (two-pane) ────────────────────────────────────────────
-- DEFINITIVE TWO-PANE CONTRACT: the panel renders BORDERLESS inside the host.
--   LEFT  optionsPane (dark) = EVERY interactive element — the tab buttons, the paged
--                              row lists + pagers, ALL action buttons (Start/Stop/Refresh,
--                              Activate/Deactivate/Rate/Delete), AND the entire interactive
--                              "Save a Trial" form (header label + name editbox + body
--                              editor + Save button). chPanel / trPanel host these.
--   RIGHT detailPane  (parchment) = READ-ONLY text ONLY — the selected challenge's detail
--                              line (chDetailFS) and the selected trial's detail line
--                              (trDetailFS). Full wrapped ink text, scroll if it overflows.
--                              NO interactive widget (button/editbox/dropdown) ever sits here.
--   statusFS stays a bottom toast.
-- The Save-a-Trial form stays a child of trPanel (LEFT) on embed — it is NOT reparented to
-- the parchment. Only chDetailFS + trDetailFS move to the detailPane.
-- The COMPLETE set of widgets relocated on embed; LoomRestore MUST reparent AND Hide()
-- every one of them so nothing lingers over the next hub view.
local function relocatedWidgets()
    return {
        tabCh, tabTr, chPanel, trPanel, statusFS,   -- LEFT (controls/list/form via panels) + toast
        chDetailFS, trDetailFS,                      -- RIGHT (read-only detail lines only)
    }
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
    _saved._chDetailW = chDetailFS:GetWidth()
    _saved._bodyW     = bodyBox:GetWidth()
    _saved._statusW   = statusFS:GetWidth()
    -- bodyBox is re-anchored on embed (it rides trPanel onto the LEFT pane and its right
    -- edge is refit there); snapshot its standalone anchors so they return intact.
    _saved._bodyPts = {}
    for i = 1, bodyBox:GetNumPoints() do _saved._bodyPts[i] = { bodyBox:GetPoint(i) } end
    -- snapshot the list-row anchors so the standalone fixed-width layout returns intact
    _saved._rows = {}
    local function recRows(t, n)
        for i = 1, n do
            local b = t[i]
            local pts = {}
            for k = 1, b:GetNumPoints() do pts[k] = { b:GetPoint(k) } end
            _saved._rows[b] = pts
        end
    end
    recRows(chRows, CH_ROWS)
    recRows(trRows, TR_ROWS)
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
    -- restore the list-row anchors (fixed-width standalone layout)
    if _saved._rows then
        for b, pts in pairs(_saved._rows) do
            b:ClearAllPoints()
            for _, p in ipairs(pts) do b:SetPoint(unpack(p)) end
        end
    end
    -- restore the body editor box's standalone anchors (re-anchored on embed)
    bodyBox:ClearAllPoints()
    if _saved._bodyPts and #_saved._bodyPts > 0 then
        for _, p in ipairs(_saved._bodyPts) do bodyBox:SetPoint(unpack(p)) end
    else
        bodyBox:SetPoint("TOPLEFT", trPanel, "TOPLEFT", 18, -4 - TR_ROWS * 18 - 104)
    end
    -- restore standalone widths
    chDetailFS:SetWidth(_saved._chDetailW or 524)
    trDetailFS:SetWidth(360)
    bodyBox:SetWidth(_saved._bodyW or 524)
    bodyBox:SetHeight(64)
    bodyEB:SetWidth(484)
    statusFS:SetWidth(_saved._statusW or 520)
    -- standalone colors / surface
    f.onParchment = false
    chDetailFS:SetTextColor(1, 1, 1)
    saveHdr:SetText(GOLD .. "Save a Trial|r " .. MUTED .. "(same name updates it)|r")
    nameLbl:SetTextColor(1, 1, 1)
    -- In standalone the Challenges detail line is a child of chPanel, so its visibility
    -- cascades from the tab. Re-Show() it (the relocate loop above hid it). The interactive
    -- Save-a-Trial form likewise rides trPanel and cascades — it was never in the relocate
    -- list, so it stays shown with its tab.
    for _, w in ipairs(f.chDetailGroup) do w:Show() end
    -- trDetailFS is parchment-only read-only content (a child of f with no standalone
    -- anchors); keep it hidden when not embedded so it never floats over the frame.
    trDetailFS:Hide()
    -- tab buttons + the status toast live on f again
    tabCh:Show(); tabTr:Show(); statusFS:Show()
    -- restore the active tab panel's visibility (the relocate loop hid both panels)
    if curTab == "trials" then chPanel:Hide(); trPanel:Show()
    else trPanel:Hide(); chPanel:Show() end
end

f._embedded = false

-- Lay the controls/list into optionsPane (LEFT) and the detail/save into detailPane (RIGHT).
local function layoutPanes(opt, det)
    snapshot()
    f.onParchment = true

    -- ── LEFT: tab buttons across the top of the options pane ──────────────────
    tabCh:SetParent(opt); tabCh:ClearAllPoints()
    tabCh:SetSize(110, 22)
    tabCh:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, -8)
    tabTr:SetParent(opt); tabTr:ClearAllPoints()
    tabTr:SetPoint("LEFT", tabCh, "RIGHT", 6, 0)

    -- ── LEFT: the two stacked list+control panels fill below the tabs ─────────
    -- statusFS reserves a strip at the bottom of the options pane (the toast).
    chPanel:SetParent(opt); chPanel:ClearAllPoints()
    chPanel:SetPoint("TOPLEFT", opt, "TOPLEFT", 0, -38)
    chPanel:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", 0, 22)
    trPanel:SetParent(opt); trPanel:ClearAllPoints()
    trPanel:SetPoint("TOPLEFT", opt, "TOPLEFT", 0, -38)
    trPanel:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", 0, 22)

    -- the row buttons were sized 524 wide for the standalone frame; in the narrow
    -- options pane they anchor TOPLEFT only, so re-anchor their right edge to the pane.
    local function fitRows(t, n)
        for i = 1, n do
            local b = t[i]
            local par = b:GetParent()
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", par, "TOPLEFT", 12, -4 - (i - 1) * 18)
            b:SetPoint("RIGHT", par, "RIGHT", -10, 0)
        end
    end
    fitRows(chRows, CH_ROWS)
    fitRows(trRows, TR_ROWS)

    -- ── LEFT: status toast pinned to the bottom of the options pane ───────────
    statusFS:SetParent(opt); statusFS:ClearAllPoints()
    statusFS:SetPoint("BOTTOMLEFT", opt, "BOTTOMLEFT", 8, 6)
    statusFS:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -8, 6)
    statusFS:SetWidth(0)   -- width follows the L/R anchors
    statusFS:SetJustifyH("CENTER")

    -- ── LEFT: re-fit the interactive "Save a Trial" form into the narrow trPanel ─
    -- The form widgets stay children of trPanel (they ride it onto the LEFT options
    -- pane). They keep their standalone dark-surface colors — they are NOT on the
    -- parchment. Only their right edges/width are refit to the narrower pane.
    saveHdr:SetText(GOLD .. "Save a Trial|r " .. MUTED .. "(same name updates it)|r")
    nameLbl:SetTextColor(1, 1, 1)
    bodyBox:ClearAllPoints()
    bodyBox:SetPoint("TOPLEFT", trPanel, "TOPLEFT", 18, -4 - TR_ROWS * 18 - 104)
    bodyBox:SetPoint("RIGHT", trPanel, "RIGHT", -10, 0)
    bodyBox:SetHeight(64)
    -- bodyEB width follows the box (recomputed once the pane has a real width)
    local bw = (bodyBox:GetWidth() or 360)
    if bw > 40 then bodyEB:SetWidth(bw - 40) end

    -- ── RIGHT: read-only detail lines only (full wrapped ink text) ────────────
    -- chDetailFS (Challenges tab) and trDetailFS (Trials tab) are the ONLY widgets on
    -- the parchment; both are non-interactive FontStrings, re-tinted via f.onParchment.
    chDetailFS:SetParent(det); chDetailFS:ClearAllPoints()
    chDetailFS:SetPoint("TOPLEFT", det, "TOPLEFT", 14, -14)
    chDetailFS:SetPoint("RIGHT", det, "RIGHT", -14, 0)
    chDetailFS:SetWidth(0)
    chDetailFS:SetJustifyH("LEFT"); chDetailFS:SetWordWrap(true)

    trDetailFS:SetParent(det); trDetailFS:ClearAllPoints()
    trDetailFS:SetPoint("TOPLEFT", det, "TOPLEFT", 14, -14)
    trDetailFS:SetPoint("RIGHT", det, "RIGHT", -14, 0)
    trDetailFS:SetWidth(0)
    trDetailFS:SetJustifyH("LEFT"); trDetailFS:SetWordWrap(true)

    -- detail lines re-tint in Refresh via f.onParchment; show the active tab's group
    showDetailGroup(f.chDetailGroup, curTab == "challenges")
    showDetailGroup(f.trDetailGroup, curTab == "trials")
end

function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close, extra = { icon } }) end
    self:SetBackdrop(nil)
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
        SelectTab(curTab)   -- sync panel + detail-group visibility to the active tab
    end
    Status(""); RequestState(); f.Refresh()
end
function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        self._embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    -- standalone backdrop is reinstated by GenericRestore (saved on first embed)
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleChallenges()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFCHALLENGES1 = "/challenges"
SLASH_COFFCHALLENGES2 = "/trials"
SlashCmdList["COFFCHALLENGES"] = CoffingQuest_ToggleChallenges

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Challenges|r loaded \226\128\148 /challenges")
