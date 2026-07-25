--[[ CoffingQuest — Mythic+ panel (native)

     CoffingQuest-styled front-end for the LoomMythicPlus server (mod-loom),
     opcodes 2510-2513. Consumes the !LoomShim data layer
     (mythicplus.lua: C_MythicPlus / C_Keystones) instead of re-parsing wire
     bodies — the shim already caches run state, keystone info and map data.

     IMPORTANT: LoomNet.on is single-handler per opcode (net.lua: handlers[id]
     = fn overwrites), so this addon registers NO handlers on 2510-2513 — that
     would clobber the shim's and break the objective tracker. It polls the
     shim cache on a 0.5s ticker instead.

     Bests are recorded client-side per character (SavedVariablesPerCharacter):
     the server keeps character_loom_mplus_best but exposes no opcode for it,
     so we derive records from observed runs — a keystone whose level rose
     after a run ended means that run was a timed clear.

     TWO-PANE JOURNAL CONTRACT (2026-06-24): when embedded in the Loom Hub the
     panel renders BORDERLESS and splits its content across the host's panes —
       LEFT  optionsPane (dark, ~38%)   = the player's CONTROLS/own data:
             the keystone card, the Activate Keystone button, and Your Bests.
       RIGHT detailPane  (parchment, ~62%) = DESCRIPTIVE info: the affix roster
             (name + full wrapped desc) and the Current Run status block.
     Standalone /mythicplus keeps the original 560x480 two-column dialog.
     LoomRestore reparents AND Hide()s every relocated widget so nothing
     lingers over the next hub view (perks2.lua is the reference pattern).
]]

if not (LoomNet and C_MythicPlus and C_Keystones) then return end
local CS  = LoomNet.CS
local MP  = C_MythicPlus
local KS  = C_Keystones

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }
local GOLD, FROST, FG, MUTED = "|cff" .. P.hexGold, "|cff" .. P.hexFrost, "|cff" .. P.hexFg, "|cff" .. P.hexMuted

-- Parchment-friendly inline colors for the RIGHT detail pane (dark ink on the
-- warm parchment); the dark-pane FG/MUTED greys are illegible there.
local INK      = "|cff2a1c0c"   -- dark brown ink
local INK_GOLD = "|cff7a4a08"   -- deep gold for headers/affix names on parchment
local INK_MUTE = "|cff6a5a44"   -- muted brown for inactive/secondary text

local KEYSTONE_ITEM = LoomMythicKeystoneItem or 700000

-- Affix roster mirrors mod_loom_mplus_world.sql (mod_loom_mplus_affixes);
-- the wire carries only the ids. Effects per LoomMythicPlus.cpp ApplyScaling.
local AFFIXES = {
    { id = 1, name = "Fortified",  desc = "Non-boss enemies have 20% more health and deal 30% more damage." },
    { id = 2, name = "Tyrannical", desc = "Bosses have 40% more health and deal 15% more damage." },
    { id = 3, name = "Bolstering", desc = "Each slain non-boss enemy bolsters the others: +10% health and damage per stack." },
    { id = 4, name = "Sanguine",   desc = "Slain enemies leave behind a defiled pool that aids their allies." },
    { id = 5, name = "Raging",     desc = "Non-boss enemies enrage at low health, dealing increased damage." },
    { id = 6, name = "Necrotic",   desc = "Enemy melee attacks fester, reducing healing received." },
}
local AFFIX_NAME = {}
for _, a in ipairs(AFFIXES) do AFFIX_NAME[a.id] = a.name end

local function DB()
    CoffingQuestMythicPlusDB = CoffingQuestMythicPlusDB or {}
    CoffingQuestMythicPlusDB.bests = CoffingQuestMythicPlusDB.bests or {}
    return CoffingQuestMythicPlusDB
end

local function DungeonName(id)
    if not id or id == 0 then return "Unknown Dungeon" end
    local ok, name = pcall(GetLFGDungeonInfo, id)   -- dungeonId = LFGDungeons.dbc id
    if ok and name then return name end
    return "Dungeon " .. id
end

local function FmtTime(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- ── bests recording ──────────────────────────────────────────────────────────
local function BestEntry(dungeon)
    local db = DB()
    db.bests[dungeon] = db.bests[dungeon] or { timed = 0, attempted = 0 }
    return db.bests[dungeon]
end

local function RecordAttempt(dungeon, level)
    local b = BestEntry(dungeon)
    if level > (b.attempted or 0) then b.attempted = level end
end

local function RecordTimed(dungeon, level)
    local b = BestEntry(dungeon)
    if level > (b.timed or 0) then b.timed = level end
end

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestMythicPlusFrame", UIParent)
f:SetSize(560, 480)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()
local STD = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
if f.SetBackdrop then f:SetBackdrop(STD) end

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(36, 36); icon:SetPoint("TOPLEFT", 16, -14)
icon:SetTexture("Interface\\Icons\\INV_Misc_Key_03")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Mythic+")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 14)
statusFS:SetWidth(520); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

-- Headers are tracked so the embed can reparent/re-anchor them onto the panes
-- (and the restore can hide them). Each remembers its standalone label color so
-- it can flip between gold-on-dark and ink-on-parchment.
local function Header(text, x, y)
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetPoint("TOPLEFT", x, y)
    h:SetText(text)
    return h
end

-- ── LEFT column (options pane): keystone card ────────────────────────────────
local ksHeader = Header(GOLD .. "Your Keystone|r", 16, -56)

local ksNameFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
ksNameFS:SetPoint("TOPLEFT", 16, -74); ksNameFS:SetWidth(256); ksNameFS:SetJustifyH("LEFT"); ksNameFS:SetWordWrap(true)

local ksLevelFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
ksLevelFS:SetPoint("TOPLEFT", 16, -92); ksLevelFS:SetWidth(256); ksLevelFS:SetJustifyH("LEFT"); ksLevelFS:SetWordWrap(true)

local ksBestFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
ksBestFS:SetPoint("TOPLEFT", 16, -108); ksBestFS:SetWidth(256); ksBestFS:SetJustifyH("LEFT"); ksBestFS:SetWordWrap(true)

local ksTokenFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
ksTokenFS:SetPoint("TOPLEFT", 16, -124); ksTokenFS:SetWidth(256); ksTokenFS:SetJustifyH("LEFT"); ksTokenFS:SetWordWrap(true)

-- Activate Keystone button (a player control → LEFT pane).
local activateBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
activateBtn:SetSize(150, 22); activateBtn:SetPoint("TOPLEFT", 16, -150)
activateBtn:SetText("Activate Keystone")
activateBtn:SetScript("OnClick", function()
    statusFS:SetText(FROST .. "Activating keystone\226\128\166|r")
    MP.ActivateKeystone()   -- sends REQUEST_MPLUS_ACTIVATE; failures arrive as chat messages
end)

-- ── LEFT column (options pane): bests ────────────────────────────────────────
local bestsHeader = Header(GOLD .. "Your Bests|r", 16, -184)

local BEST_ROWS = 10
local bestRows = {}
for i = 1, BEST_ROWS do
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", 16, -202 - (i - 1) * 17)
    fs:SetWidth(256); fs:SetJustifyH("LEFT"); fs:SetWordWrap(true)
    bestRows[i] = fs
end

-- ── RIGHT column (detail pane): Current Run status block ─────────────────────
local runHeader = Header(FROST .. "Current Run|r", 288, -56)

local runTitleFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
runTitleFS:SetPoint("TOPLEFT", 288, -74); runTitleFS:SetWidth(256); runTitleFS:SetJustifyH("LEFT"); runTitleFS:SetWordWrap(true)

local runBodyFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
runBodyFS:SetPoint("TOPLEFT", 288, -92); runBodyFS:SetWidth(256)
runBodyFS:SetJustifyH("LEFT"); runBodyFS:SetJustifyV("TOP"); runBodyFS:SetWordWrap(true)
runBodyFS:SetSpacing(2)

-- ── RIGHT column (detail pane): affix roster ─────────────────────────────────
local affixHeader = Header(FROST .. "Affixes|r", 288, -150)

local affixRows = {}
for i, a in ipairs(AFFIXES) do
    local y = -168 - (i - 1) * 40
    local nameFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameFS:SetPoint("TOPLEFT", 288, y); nameFS:SetWidth(256); nameFS:SetJustifyH("LEFT"); nameFS:SetWordWrap(true)
    local descFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    descFS:SetPoint("TOPLEFT", 288, y - 12); descFS:SetWidth(256); descFS:SetJustifyH("LEFT")
    descFS:SetWordWrap(true)
    affixRows[i] = { id = a.id, name = nameFS, desc = descFS, label = a.name, text = a.desc }
end

-- ── detail-pane scroll (created lazily on first embed) ────────────────────────
-- The Current Run block + 6 affixes can overrun the parchment's height, so the
-- right pane gets a vertical scroll whose child hosts every relocated detail
-- widget. In standalone the widgets stay anchored to f at x=288 (no scroll).
local detailScroll, detailChild = nil, nil
local function ensureDetailScroll(det)
    if detailScroll then return end
    detailScroll = CreateFrame("ScrollFrame", "CoffingQuestMythicPlusDetailScroll", det, "UIPanelScrollFrameTemplate")
    detailChild = CreateFrame("Frame", "CoffingQuestMythicPlusDetailChild", detailScroll)
    detailChild:SetSize(1, 1)
    detailScroll:SetScrollChild(detailChild)
    detailScroll:SetScript("OnSizeChanged", function(self, w)
        if w and w > 1 then detailChild:SetWidth(w) end
    end)
end

-- ── run tracking (poll the shim cache; record bests on run end) ──────────────
local watchedRun = nil   -- { dungeon, level } while the shim reports an active run
local settle = nil       -- { dungeon, level, at } awaiting a fresh keystone push

local function Poll()
    if MP.IsKeystoneActive() then
        local info = MP.GetActiveKeystoneInfo()
        if info and (info.dungeonID or 0) > 0 then
            watchedRun = { dungeon = info.dungeonID, level = info.keystoneLevel or 0 }
            RecordAttempt(watchedRun.dungeon, watchedRun.level)
        end
    elseif watchedRun then
        -- run just ended (completed or abandoned): re-pull the keystone row;
        -- a level INCREASE proves a timed clear at the old level.
        settle = { dungeon = watchedRun.dungeon, level = watchedRun.level, at = GetTime() }
        watchedRun = nil
        LoomNet.send(CS.REQUEST_KEYSTONE_INFO, tostring(KEYSTONE_ITEM))
    end
    if settle and GetTime() - settle.at > 1.5 then
        local ki = MP.GetKeystoneInfo(KEYSTONE_ITEM)
        if ki and (ki.keystoneLevel or 0) > settle.level then
            RecordTimed(settle.dungeon, settle.level)
        end
        settle = nil
    end
end

-- ── refresh ──────────────────────────────────────────────────────────────────
-- onParchment flips the detail-side color codes (affixes + run block) so they
-- read as dark ink on the parchment when embedded.
local function RefreshKeystoneCard()
    local ki = MP.GetKeystoneInfo(KEYSTONE_ITEM)   -- shim fires the request on cache miss
    local dungeon = ki and ki.dungeonID or 0
    local level   = ki and ki.keystoneLevel or 0
    if dungeon > 0 and level > 0 then
        ksNameFS:SetText(GOLD .. DungeonName(dungeon) .. "|r")
        local encs = MP.GetMapEncounters(dungeon)  -- shim mapdata cache (requests on miss)
        local bossTxt = (encs and #encs > 0) and ("  " .. MUTED .. #encs .. " bosses|r") or ""
        ksLevelFS:SetText("Keystone level: " .. FROST .. "+" .. level .. "|r" .. bossTxt)
        local b = DB().bests[dungeon]
        if b and ((b.timed or 0) > 0 or (b.attempted or 0) > 0) then
            local parts = {}
            if (b.timed or 0) > 0 then table.insert(parts, GOLD .. "+" .. b.timed .. " timed|r") end
            if (b.attempted or 0) > 0 then table.insert(parts, FROST .. "+" .. b.attempted .. " attempted|r") end
            ksBestFS:SetText("Your best here: " .. table.concat(parts, "  "))
        else
            ksBestFS:SetText(MUTED .. "No recorded runs in this dungeon yet.|r")
        end
    else
        ksNameFS:SetText(MUTED .. "No keystone assigned.|r")
        ksLevelFS:SetText(MUTED .. "A keystone is granted automatically at max level.|r")
        ksBestFS:SetText("")
    end
    if KS.GetKeystoneInInventoryItemID() then
        ksTokenFS:SetText("Keystone token is in your bags.")
    else
        ksTokenFS:SetText("Keystone token not found in your bags.")
    end
end

local function RefreshRunBlock(onParchment)
    local muteC = onParchment and INK_MUTE or MUTED
    local goldC = onParchment and INK_GOLD or GOLD
    local fgC   = onParchment and INK or FG
    if MP.IsKeystoneActive() then
        local info  = MP.GetActiveKeystoneInfo() or {}
        local left, limit = MP.GetActiveKeystoneTime()
        local trash = MP.GetActiveKeystoneTrash()
        local encs  = MP.GetActiveKeystoneEncounters()
        local champ = MP.GetActiveKeystoneChampions()

        runTitleFS:SetText(goldC .. DungeonName(info.dungeonID) .. "|r  " ..
                           FROST .. "+" .. (info.keystoneLevel or 0) .. "|r")
        local lines = {}
        local timeColor = fgC
        if (left or 0) <= 0 then timeColor = "|cffff4444"
        elseif limit and limit > 0 and left / limit <= 0.2 then timeColor = "|cffff9933" end
        table.insert(lines, fgC .. "Time:|r " .. timeColor .. FmtTime(left) .. "|r " .. fgC .. "/ " .. FmtTime(limit) .. "|r" ..
                            ((left or 0) <= 0 and "  |cffff4444Depleted|r" or ""))
        if trash and (trash.trashRequired or 0) > 0 then
            local pct = math.min(100, math.floor((trash.trashDead or 0) / trash.trashRequired * 100 + 0.5))
            table.insert(lines, fgC .. "Enemy forces:|r " .. FROST .. pct .. "%|r  " .. fgC .. "(" ..
                                (trash.trashDead or 0) .. "/" .. trash.trashRequired .. ")|r")
        end
        if encs then
            table.insert(lines, fgC .. "Bosses:|r " .. FROST .. (encs.encountersCompleted or 0) .. "/" ..
                                (encs.encountersRequired or 0) .. "|r")
        end
        if champ and (champ.championsRequired or 0) > 0 then
            table.insert(lines, fgC .. "Champions:|r " .. FROST .. (champ.championsDead or 0) .. "/" ..
                                champ.championsRequired .. "|r")
        end
        local names = {}
        for _, id in ipairs(info.activeAffixes or {}) do
            table.insert(names, AFFIX_NAME[id] or ("Affix " .. id))
        end
        if #names > 0 then
            table.insert(lines, fgC .. "Affixes:|r " .. goldC .. table.concat(names, ", ") .. "|r")
        end
        runBodyFS:SetText(table.concat(lines, "\n"))
        activateBtn:Hide()
    else
        runTitleFS:SetText(muteC .. "No active run.|r")
        runBodyFS:SetText(fgC .. "Socket your keystone at the Font of Power inside its dungeon, then activate it to start the timed run.|r")
        activateBtn:Show()
    end
end

local function RefreshAffixes(onParchment)
    local muteC = onParchment and INK_MUTE or MUTED
    local goldC = onParchment and INK_GOLD or GOLD
    local fgC   = onParchment and INK or FG
    local activeSet = {}
    if MP.IsKeystoneActive() then
        local info = MP.GetActiveKeystoneInfo()
        for _, id in ipairs(info and info.activeAffixes or {}) do activeSet[id] = true end
    end
    for _, row in ipairs(affixRows) do
        if activeSet[row.id] then
            row.name:SetText(goldC .. row.label .. "|r  |cff33aa55active|r")
            row.desc:SetText(fgC .. row.text .. "|r")
        else
            row.name:SetText(fgC .. row.label .. "|r")
            row.desc:SetText(muteC .. row.text .. "|r")
        end
    end
end

local function RefreshBests()
    local arr = {}
    for dungeon, b in pairs(DB().bests) do
        table.insert(arr, { d = dungeon, timed = b.timed or 0, att = b.attempted or 0 })
    end
    table.sort(arr, function(a, b)
        if a.timed ~= b.timed then return a.timed > b.timed end
        if a.att ~= b.att then return a.att > b.att end
        return DungeonName(a.d) < DungeonName(b.d)
    end)
    if #arr == 0 then
        bestRows[1]:SetText(MUTED .. "No keystone runs recorded yet on this character.|r")
        for i = 2, BEST_ROWS do bestRows[i]:SetText("") end
        return
    end
    for i = 1, BEST_ROWS do
        local e = arr[i]
        if e then
            local timedTxt = e.timed > 0 and (GOLD .. "+" .. e.timed .. " timed|r") or (MUTED .. "untimed|r")
            bestRows[i]:SetText(FG .. DungeonName(e.d) .. "|r  " .. timedTxt ..
                                "  " .. FROST .. "+" .. e.att .. " att.|r")
        else
            bestRows[i]:SetText("")
        end
    end
end

function f.Refresh()
    RefreshKeystoneCard()
    RefreshRunBlock(f._embedded)
    RefreshAffixes(f._embedded)
    RefreshBests()
end

-- ── ticker: 0.5s poll (always on, so bests record even with the panel closed);
--    UI refresh + 5s state re-request only while shown ─────────────────────────
local ticker = CreateFrame("Frame")
local acc, reqAcc = 0, 0
ticker:SetScript("OnUpdate", function(_, elapsed)
    acc = acc + elapsed
    if acc < 0.5 then return end
    acc = 0
    Poll()
    if f:IsShown() then
        reqAcc = reqAcc + 0.5
        if reqAcc >= 5 then
            reqAcc = 0
            LoomNet.send(CS.REQUEST_MPLUS_STATE, "")
        end
        f.Refresh()
    end
end)

local function RequestState()
    LoomNet.send(CS.REQUEST_MPLUS_STATE, "")
    LoomNet.send(CS.REQUEST_KEYSTONE_INFO, tostring(KEYSTONE_ITEM))  -- forced fresh pull
end

f:SetScript("OnShow", function()
    statusFS:SetText("")
    reqAcc = 0
    RequestState()
    f.Refresh()
end)

-- ── Loom Hub embedding (TWO-PANE) ────────────────────────────────────────────
-- The COMPLETE set of widgets relocated into the host panes on embed. LoomRestore
-- MUST reparent AND Hide() every one (perks2.lua lesson: leftover widgets bleed
-- through the next hub view). Keep this list exhaustive.
local function leftWidgets()
    local t = { ksHeader, ksNameFS, ksLevelFS, ksBestFS, ksTokenFS, activateBtn, bestsHeader }
    for _, r in ipairs(bestRows) do t[#t + 1] = r end
    return t
end
local function rightWidgets()
    local t = { runHeader, runTitleFS, runBodyFS, affixHeader }
    for _, r in ipairs(affixRows) do t[#t + 1] = r.name; t[#t + 1] = r.desc end
    return t
end

local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = {}
    local function rec(w)
        local pts = {}
        for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
        _saved[w] = { parent = w:GetParent(), points = pts }
    end
    for _, w in ipairs(leftWidgets()) do rec(w) end
    for _, w in ipairs(rightWidgets()) do rec(w) end
end
local function restoreSaved()
    if not _saved then return end
    local function back(list)
        for _, w in ipairs(list) do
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
    end
    back(leftWidgets())
    back(rightWidgets())
    if detailScroll then detailScroll:Hide() end
end

f._embedded = false

-- Re-anchor the two existing columns onto the host panes (LEFT = options/dark,
-- RIGHT = detail/parchment scroll child). Widths follow the panes so the wrapped
-- text never overflows; the detail scroll lets the run block + 6 affixes scroll.
local function layoutPanes(opt, det)
    snapshot()
    ensureDetailScroll(det)
    detailScroll:ClearAllPoints()
    detailScroll:SetPoint("TOPLEFT", det, "TOPLEFT", 10, -10)
    detailScroll:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -26, 10)
    detailScroll:Show()
    local detW = (detailScroll:GetWidth() or 0)
    if detW < 1 then detW = 320 end
    detailChild:SetWidth(detW)

    -- LEFT pane (dark): keystone card → Activate → bests, all width-anchored.
    local LW = (opt:GetWidth() or 0) - 24
    if LW < 1 then LW = 200 end

    ksHeader:SetParent(opt); ksHeader:ClearAllPoints()
    ksHeader:SetPoint("TOPLEFT", opt, "TOPLEFT", 12, -10)

    ksNameFS:SetParent(opt); ksNameFS:ClearAllPoints()
    ksNameFS:SetPoint("TOPLEFT", ksHeader, "BOTTOMLEFT", 0, -4); ksNameFS:SetWidth(LW)
    ksLevelFS:SetParent(opt); ksLevelFS:ClearAllPoints()
    ksLevelFS:SetPoint("TOPLEFT", ksNameFS, "BOTTOMLEFT", 0, -2); ksLevelFS:SetWidth(LW)
    ksBestFS:SetParent(opt); ksBestFS:ClearAllPoints()
    ksBestFS:SetPoint("TOPLEFT", ksLevelFS, "BOTTOMLEFT", 0, -2); ksBestFS:SetWidth(LW)
    ksTokenFS:SetParent(opt); ksTokenFS:ClearAllPoints()
    ksTokenFS:SetPoint("TOPLEFT", ksBestFS, "BOTTOMLEFT", 0, -2); ksTokenFS:SetWidth(LW)

    activateBtn:SetParent(opt); activateBtn:ClearAllPoints()
    activateBtn:SetPoint("TOPLEFT", ksTokenFS, "BOTTOMLEFT", 0, -8)

    bestsHeader:SetParent(opt); bestsHeader:ClearAllPoints()
    bestsHeader:SetPoint("TOPLEFT", activateBtn, "BOTTOMLEFT", 0, -10)
    for i, r in ipairs(bestRows) do
        r:SetParent(opt); r:ClearAllPoints(); r:SetWidth(LW)
        if i == 1 then
            r:SetPoint("TOPLEFT", bestsHeader, "BOTTOMLEFT", 0, -4)
        else
            r:SetPoint("TOPLEFT", bestRows[i - 1], "BOTTOMLEFT", 0, -1)
        end
    end

    -- RIGHT pane (parchment scroll child): Current Run block, then affix roster.
    local RW = detW - 4
    runHeader:SetParent(detailChild); runHeader:ClearAllPoints()
    runHeader:SetPoint("TOPLEFT", detailChild, "TOPLEFT", 0, 0)
    runTitleFS:SetParent(detailChild); runTitleFS:ClearAllPoints()
    runTitleFS:SetPoint("TOPLEFT", runHeader, "BOTTOMLEFT", 0, -4); runTitleFS:SetWidth(RW)
    runBodyFS:SetParent(detailChild); runBodyFS:ClearAllPoints()
    runBodyFS:SetPoint("TOPLEFT", runTitleFS, "BOTTOMLEFT", 0, -4); runBodyFS:SetWidth(RW)

    affixHeader:SetParent(detailChild); affixHeader:ClearAllPoints()
    affixHeader:SetPoint("TOPLEFT", runBodyFS, "BOTTOMLEFT", 0, -16)
    local prev = affixHeader
    for _, r in ipairs(affixRows) do
        r.name:SetParent(detailChild); r.name:ClearAllPoints()
        r.name:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, prev == affixHeader and -4 or -10); r.name:SetWidth(RW)
        r.desc:SetParent(detailChild); r.desc:ClearAllPoints()
        r.desc:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.desc:SetWidth(RW)
        prev = r.desc
    end

    -- Recolor header labels for their pane (gold-on-dark left, ink on parchment).
    ksHeader:SetText(GOLD .. "Your Keystone|r")
    bestsHeader:SetText(GOLD .. "Your Bests|r")
    runHeader:SetText(INK_GOLD .. "Current Run|r")
    affixHeader:SetText(INK_GOLD .. "Affixes|r")
end

function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close, extra = { icon, statusFS } }) end
    if self.SetBackdrop then self:SetBackdrop(nil) end
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    statusFS:SetText(""); RequestState(); self.Refresh()
end
function f:LoomRestore()
    if self._embedded then
        restoreSaved()
        -- restore standalone header colors
        ksHeader:SetText(GOLD .. "Your Keystone|r")
        bestsHeader:SetText(GOLD .. "Your Bests|r")
        runHeader:SetText(FROST .. "Current Run|r")
        affixHeader:SetText(FROST .. "Affixes|r")
        self._embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    if self.SetBackdrop then self:SetBackdrop(STD) end
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleMythicPlus()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFMYTHICPLUS1 = "/mythicplus"
SLASH_COFFMYTHICPLUS2 = "/mplus"
SlashCmdList["COFFMYTHICPLUS"] = CoffingQuest_ToggleMythicPlus

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Mythic+|r loaded \226\128\148 /mythicplus")
