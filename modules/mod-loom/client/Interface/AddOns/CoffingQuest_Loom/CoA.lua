--[[ CoffingQuest — Worldsoul Ascendance (CoA) talent grid client
     Self-contained: its own AAM0x9 transport (with chunk reassembly), parses the
     server catalog, and lets the player spend Ascendance Points across the Aspects.
     This build renders a BRANCHING TREE: a World-Soul spine fans into one vertical
     branch per Aspect, nodes connected by lit/dim lines (talent-tree style).

     Server (mod-loom LoomCoA) opcodes:
       CS 2500 request data | CS 2501 learn(spellId) | CS 2502 reset
       SS 2500 data         | SS 2501 result
     SS 2500 body: "<spendable>;<lifetime>~<catalog>~<learned>"
        catalog row: aspect,tier,spell,maxRank,cost,reqPoints;
        learned row: spell,rank;
]]

local PREFIX        = "AAM0x9"
local CS_DATA, CS_LEARN, CS_RESET = 2500, 2501, 2502
local SS_DATA, SS_RESULT          = 2500, 2501

-- Stock icons (present in every 3.3.5 client) shown when an Ascendance node's
-- spell id is a custom server-only spell the client Spell.dbc lacks, so nodes
-- render a real icon instead of "?". Indexed deterministically by spell id.
local STOCK_ICONS = {
    "Interface\\Icons\\Spell_Arcane_Arcane01","Interface\\Icons\\Spell_Fire_Fireball02",
    "Interface\\Icons\\Spell_Frost_FrostBolt02","Interface\\Icons\\Spell_Nature_Lightning",
    "Interface\\Icons\\Spell_Shadow_ShadowBolt","Interface\\Icons\\Spell_Holy_HolyBolt",
    "Interface\\Icons\\Spell_Nature_HealingTouch","Interface\\Icons\\Spell_Fire_Immolation",
    "Interface\\Icons\\Spell_Frost_FrostNova","Interface\\Icons\\Spell_Shadow_DeathCoil",
    "Interface\\Icons\\Spell_Holy_PowerWordShield","Interface\\Icons\\Spell_Nature_StarFall",
    "Interface\\Icons\\Ability_Warrior_Charge","Interface\\Icons\\Ability_Rogue_Eviscerate",
    "Interface\\Icons\\Ability_Druid_Maul","Interface\\Icons\\INV_Sword_27",
}

-- Aspect display order + colours (hub first, then the six spokes).
local ASPECT_ORDER = { "hub", "flame", "order", "life", "tempest", "stone", "void" }
local ASPECT_INFO  = {
    hub     = { label = "World-Soul",        r = 0.95, g = 0.90, b = 0.55 },
    flame   = { label = "Flame",             r = 1.00, g = 0.45, b = 0.20 },
    order   = { label = "Order",             r = 0.80, g = 0.78, b = 0.95 },
    life    = { label = "Life",              r = 0.45, g = 0.90, b = 0.45 },
    tempest = { label = "Tempest",           r = 0.45, g = 0.80, b = 1.00 },
    stone   = { label = "Stone",             r = 0.80, g = 0.65, b = 0.45 },
    void    = { label = "Void",              r = 0.65, g = 0.45, b = 0.85 },
}

-- ── state ────────────────────────────────────────────────────────────────────
local state = {
    spendable = 0, lifetime = 0,
    catalog   = {},   -- spellId -> {aspect,tier,maxRank,cost,reqPoints}
    learned   = {},   -- spellId -> rank
}
local chunkBufs = {}

-- ── transport ────────────────────────────────────────────────────────────────
local function Send(op, body)
    SendAddonMessage(PREFIX, op .. "\t" .. (body or ""), "WHISPER", UnitName("player"))
end

local Dispatch  -- fwd
local function OnAddonMessage(prefix, msg)
    if prefix ~= PREFIX or not msg then return end
    local op, rest = msg:match("^(%d+)\t(.*)$")
    if not op then return end
    op = tonumber(op)
    local mid, idx, tot, slice = rest:match("^@([^\t]+)\t(%d+)/(%d+)\t(.*)$")
    if mid then
        idx, tot = tonumber(idx), tonumber(tot)
        local key = op .. "#" .. mid
        local buf = chunkBufs[key]
        if not buf then buf = { tot = tot, parts = {}, n = 0 }; chunkBufs[key] = buf end
        if not buf.parts[idx] then buf.parts[idx] = slice; buf.n = buf.n + 1 end
        if buf.n >= buf.tot then
            local full = table.concat(buf.parts)
            chunkBufs[key] = nil
            Dispatch(op, full)
        end
    else
        Dispatch(op, rest)
    end
end

-- ── parse server data ─────────────────────────────────────────────────────────
local UpdateUI  -- fwd
local function ParseData(body)
    local header, catStr, lrnStr = body:match("^(.-)~(.-)~(.*)$")
    if not header then return end
    local sp, life = header:match("^(%d+);(%d+)$")
    state.spendable = tonumber(sp) or 0
    state.lifetime  = tonumber(life) or 0
    state.catalog = {}
    for row in catStr:gmatch("([^;]+)") do
        local a, t, s, mr, c, rp = row:match("^([^,]+),(%d+),(%d+),(%d+),(%d+),(%d+)$")
        if s then
            state.catalog[tonumber(s)] = {
                aspect = a, tier = tonumber(t), maxRank = tonumber(mr),
                cost = tonumber(c), reqPoints = tonumber(rp),
            }
        end
    end
    state.learned = {}
    for row in lrnStr:gmatch("([^;]+)") do
        local s, r = row:match("^(%d+),(%d+)$")
        if s then state.learned[tonumber(s)] = tonumber(r) end
    end
    UpdateUI()
end

Dispatch = function(op, body)
    if op == SS_DATA then
        ParseData(body)
    elseif op == SS_RESULT then
        local ok, why = body:match("^(%d);(.*)$")
        if ok == "0" then
            local msgs = { maxed = "Node already maxed.", locked = "Aspect requirement not met.",
                           points = "Not enough Ascendance Points." }
            UIErrorsFrame:AddMessage("|cffff5555CoA: " .. (msgs[why] or why) .. "|r", 1, 0.3, 0.3, 1, 3)
        end
        Send(CS_DATA, "")  -- refresh after any learn/reset
    end
end

-- points spent in an aspect = sum of learned ranks of that aspect's nodes
local function PointsInAspect(aspect)
    local pts = 0
    for sid, rank in pairs(state.learned) do
        local n = state.catalog[sid]
        if n and n.aspect == aspect then pts = pts + rank end
    end
    return pts
end

-- ── UI (branching tree) ──────────────────────────────────────────────────────
local frame, scroll, canvas, spine
local headers = {}        -- ci -> column header fontstring
local nodePool, linePool = {}, {}
local COL_W, ROW_H, NODE, HEADER_H = 94, 58, 40, 34

local function AcquireNode(i)
    if nodePool[i] then return nodePool[i] end
    local b = CreateFrame("Button", nil, canvas)
    b:SetSize(NODE, NODE)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints(); b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.glow = b:CreateTexture(nil, "OVERLAY")
    b.glow:SetPoint("TOPLEFT", -3, 3); b.glow:SetPoint("BOTTOMRIGHT", 3, -3)
    b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    b.glow:SetBlendMode("ADD")
    b.frameTex = b:CreateTexture(nil, "BORDER")
    b.frameTex:SetPoint("TOPLEFT", -1, 1); b.frameTex:SetPoint("BOTTOMRIGHT", 1, -1)
    b.frameTex:SetTexture(0, 0, 0, 1)  -- thin black backing
    b.rank = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.rank:SetPoint("BOTTOMRIGHT", 3, -2)
    nodePool[i] = b
    return b
end

local function AcquireLine(i)
    if linePool[i] then return linePool[i] end
    -- BORDER layer on the canvas: always behind the node Buttons (child frames
    -- render above their parent's textures), so connectors sit under the icons.
    local t = canvas:CreateTexture(nil, "BORDER")
    t:SetTexture("Interface\\Buttons\\WHITE8X8")
    linePool[i] = t
    return t
end

local function BuildFrame()
    frame = CreateFrame("Frame", "CoffingQuestCoAFrame", UIParent)
    frame:SetSize(7 * COL_W + 56, 560)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetMovable(true); frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        CoffingQuestCoADB = CoffingQuestCoADB or {}
        CoffingQuestCoADB.pos = { p, rp, x, y }
    end)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -16)
    title:SetText("|cff66ccffWorldsoul Ascendance|r")

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -8, -8)

    -- ════ Worldsoul view tabs (match the Rune Embers tree) ════
    local wsLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    wsLabel:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 10, 5)
    wsLabel:SetText("|cff66ccffWorldsoul|r")
    local function MakeTab(label, xoff, onClick, active)
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(118, 22)
        b:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", xoff, 3)
        b:SetText(label)
        if active then b:Disable() else b:SetScript("OnClick", onClick) end
        return b
    end
    local runeTab = MakeTab("Rune Embers", 130, function()
        if CoffingQuest_ShowRuneEmbers then CoffingQuest_ShowRuneEmbers()
        else UIErrorsFrame:AddMessage("|cffff5555Rune Embers tree not loaded (ProjectEbonhold).|r", 1, 0.3, 0.3, 1, 3) end
    end)
    local ascTab = MakeTab("Ascendance", 252, nil, true)  -- current view (this grid)
    local tal = MakeTab("Talents (Soon)", 374, nil, true)
    -- The Loom Hub provides this navigation in its sidebar; hidden while embedded.
    frame.loomTitle = title
    frame.loomClose = close
    frame.loomTabs  = { wsLabel, runeTab, ascTab, tal }
    tal:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("4th/5th talent trees - coming to the Worldsoul UI soon.", 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    tal:SetScript("OnLeave", function() GameTooltip:Hide() end)

    frame.points = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.points:SetPoint("TOP", title, "BOTTOM", 0, -5)

    local reset = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    reset:SetSize(120, 22); reset:SetPoint("BOTTOM", 0, 16)
    reset:SetText("Reset All")
    reset:SetScript("OnClick", function()
        StaticPopupDialogs["COFFCOA_RESET"] = {
            text = "Refund every CoA node? (Ascendance Points are returned to your pool.)",
            button1 = YES, button2 = NO, timeout = 0, whileDead = 1, hideOnEscape = 1,
            OnAccept = function() Send(CS_RESET, "") end,
        }
        StaticPopup_Show("COFFCOA_RESET")
    end)

    -- scroll viewport holding the wide/tall tree canvas
    scroll = CreateFrame("ScrollFrame", "CoffingQuestCoAScroll", frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 16, -52)
    scroll:SetPoint("BOTTOMRIGHT", -34, 46)
    canvas = CreateFrame("Frame", nil, scroll)
    canvas:SetSize(7 * COL_W, 10)
    scroll:SetScrollChild(canvas)

    -- World-Soul spine (decorative horizontal bar the branches hang from)
    spine = canvas:CreateTexture(nil, "ARTWORK")
    spine:SetTexture("Interface\\Buttons\\WHITE8X8")
    spine:SetVertexColor(0.95, 0.90, 0.55, 0.85)
    spine:SetHeight(3)
    spine:SetPoint("TOPLEFT", canvas, "TOPLEFT", COL_W * 0.5, -(HEADER_H - 8))
    spine:SetPoint("TOPRIGHT", canvas, "TOPLEFT", 7 * COL_W - COL_W * 0.5, -(HEADER_H - 8))

    -- one header per column (fixed positions)
    for ci, aspect in ipairs(ASPECT_ORDER) do
        local h = canvas:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        h:SetPoint("TOP", canvas, "TOPLEFT", (ci - 0.5) * COL_W, -4)
        h:SetWidth(COL_W)
        headers[ci] = h
    end

    if CoffingQuestCoADB and CoffingQuestCoADB.pos then
        local p = CoffingQuestCoADB.pos
        frame:ClearAllPoints(); frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    end
    -- Loom Hub embedding (shared helper lives in LoomHub; available at runtime).
    function frame:LoomEmbed(host)
        if LoomHub_GenericEmbed then
            LoomHub_GenericEmbed(self, host, { title = self.loomTitle, close = self.loomClose, extra = self.loomTabs })
        end
        if Send then Send(CS_DATA, "") end   -- refresh catalog when shown in the hub
    end
    function frame:LoomRestore()
        if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    end

    table.insert(UISpecialFrames, "CoffingQuestCoAFrame")
    frame:Hide()
end

local function NodeTooltip(self, sid, aspect)
    local n = state.catalog[sid]; if not n then return end
    local info = ASPECT_INFO[aspect]
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    -- Header + bonus description. When the client Spell.dbc carries this custom
    -- spell, show its real tooltip (name + description); otherwise synthesize one.
    local sname = GetSpellInfo(sid)
    if sname then
        GameTooltip:SetHyperlink("spell:" .. sid)
    else
        GameTooltip:SetText((info and info.label or "Ascendance") .. " Aspect",
            info and info.r or 1, info and info.g or 1, info and info.b or 1)
        GameTooltip:AddLine("A World-Soul Ascendance node. Its bonus grows stronger as you invest Ascendance Points into this aspect.", 0.9, 0.9, 0.9, true)
    end
    GameTooltip:AddLine(" ")
    local rank = state.learned[sid] or 0
    GameTooltip:AddLine(string.format("Rank %d / %d", rank, n.maxRank), 0.1, 1.0, 0.1)
    GameTooltip:AddLine(string.format("Cost: %d Ascendance Points / rank", n.cost), 0.6, 0.8, 1)
    if n.reqPoints > 0 then
        GameTooltip:AddLine(string.format("Requires %d points in %s", n.reqPoints,
            info and info.label or aspect), 1, 0.7, 0.4)
    end
    GameTooltip:Show()
end

UpdateUI = function()
    if not frame then return end
    frame.points:SetText(string.format(
        "Ascendance Points: |cff66ccff%d|r spendable  (|cffaaaaaa%d lifetime|r)",
        state.spendable, state.lifetime))

    -- group catalog by aspect, ordered by tier then spellId
    local byAspect = {}
    for sid, n in pairs(state.catalog) do
        byAspect[n.aspect] = byAspect[n.aspect] or {}
        table.insert(byAspect[n.aspect], sid)
    end
    for _, list in pairs(byAspect) do
        table.sort(list, function(a, b)
            local na, nb = state.catalog[a], state.catalog[b]
            if na.tier ~= nb.tier then return na.tier < nb.tier end
            return a < b
        end)
    end

    local ni, li, maxRows = 0, 0, 0
    for ci, aspect in ipairs(ASPECT_ORDER) do
        local info = ASPECT_INFO[aspect] or { label = aspect, r = 1, g = 1, b = 1 }
        local list = byAspect[aspect]
        local spent = PointsInAspect(aspect)
        local colX = (ci - 1) * COL_W + (COL_W - NODE) / 2

        local h = headers[ci]
        if h then
            h:SetText(string.format("%s\n|cffaaaaaa%d pts|r", info.label, spent))
            h:SetTextColor(info.r, info.g, info.b)
        end

        if list and #list > 0 then
            local prevB, prevSid
            for k, sid in ipairs(list) do
                local n = state.catalog[sid]
                local rank = state.learned[sid] or 0
                local rowY = -(HEADER_H + (k - 1) * ROW_H)

                ni = ni + 1
                local b = AcquireNode(ni)
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", canvas, "TOPLEFT", colX, rowY)

                local sname, _, sicon = GetSpellInfo(sid)
                b.icon:SetTexture(sicon or STOCK_ICONS[((tonumber(sid) or 0) % #STOCK_ICONS) + 1])
                b.rank:SetText(string.format("|cffffd100%d|r/%d", rank, n.maxRank))

                local maxed   = rank >= n.maxRank
                local req_ok  = spent >= n.reqPoints
                local afford  = state.spendable >= n.cost
                if maxed then
                    b.glow:SetVertexColor(1.0, 0.82, 0.0); b.glow:Show(); b.icon:SetDesaturated(false)
                elseif req_ok and afford then
                    b.glow:SetVertexColor(0.2, 1.0, 0.2); b.glow:Show(); b.icon:SetDesaturated(false)
                elseif req_ok then
                    b.glow:Hide(); b.icon:SetDesaturated(false)
                else
                    b.glow:Hide(); b.icon:SetDesaturated(true)
                end

                b:SetScript("OnClick", function() Send(CS_LEARN, tostring(sid)) end)
                b:SetScript("OnEnter", function(self) NodeTooltip(self, sid, aspect) end)
                b:SetScript("OnLeave", function() GameTooltip:Hide() end)
                b:Show()
                if k > maxRows then maxRows = k end

                -- connector line up to the previous node (or the spine for the first)
                li = li + 1
                local ln = AcquireLine(li)
                ln:ClearAllPoints()
                ln:SetWidth(3)
                if prevB then
                    local prevMaxed = (state.learned[prevSid] or 0) >= state.catalog[prevSid].maxRank
                    if prevMaxed then ln:SetVertexColor(info.r, info.g, info.b, 0.9)
                    else ln:SetVertexColor(0.4, 0.4, 0.4, 0.7) end
                    ln:SetPoint("TOP", prevB, "BOTTOM", 0, 1)
                    ln:SetPoint("BOTTOM", b, "TOP", 0, -1)
                else
                    -- stub from the World-Soul spine down into this branch
                    ln:SetVertexColor(0.95, 0.90, 0.55, 0.7)
                    ln:SetPoint("TOP", canvas, "TOPLEFT", (ci - 0.5) * COL_W, -(HEADER_H - 8))
                    ln:SetPoint("BOTTOM", b, "TOP", 0, -1)
                end
                ln:Show()

                prevB, prevSid = b, sid
            end
        end
    end

    for j = ni + 1, #nodePool do nodePool[j]:Hide() end
    for j = li + 1, #linePool do linePool[j]:Hide() end
    canvas:SetSize(7 * COL_W, HEADER_H + math.max(maxRows, 1) * ROW_H + 16)
end

local function Toggle()
    if not frame then BuildFrame() end
    if frame:IsShown() then frame:Hide()
    else frame:Show(); Send(CS_DATA, "") end
end

-- Show the Ascendance grid (the Worldsoul hub's Aspects view); hide the tree.
function CoffingQuest_ShowCoA()
    if not frame then BuildFrame() end
    if skillTreeFrame then skillTreeFrame:Hide() end
    frame:Show(); Send(CS_DATA, "")
end

-- ── bootstrap ────────────────────────────────────────────────────────────────
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("CHAT_MSG_ADDON")
boot:SetScript("OnEvent", function(_, event, a1, a2)
    if event == "PLAYER_LOGIN" then
        if RegisterAddonMessagePrefix then RegisterAddonMessagePrefix(PREFIX) end
        CoffingQuestCoADB = CoffingQuestCoADB or {}
    elseif event == "CHAT_MSG_ADDON" then
        OnAddonMessage(a1, a2)
    end
end)

SLASH_COFFCOA1 = "/coa"
SLASH_COFFCOA2 = "/conquest"
SlashCmdList["COFFCOA"] = Toggle

-- expose for a micro-button / other UI to open it
CoffingQuest_ToggleCoA = Toggle
