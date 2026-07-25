--[[ CoffingQuest — Aspects of Ascendance (CoA) classless grid client
     Self-contained: its own AAM0x9 transport (with chunk reassembly), parses the
     server catalog, and lets the player spend Ascendance Points across the Aspects.

     This build renders an ORGANIC BRANCHING TREE matching the Loom Hub's
     Advancement grid aesthetic: a central World-Soul ROOT node sits at the centre
     and the six Aspects (flame/order/life/tempest/stone/void) branch off the root
     in six different directions. Within each Aspect the nodes are CHAINED by tier
     (tier N as a child of tier N-1) and laid out organically along the branch — the
     per-node direction is perturbed deterministically so each branch sways and
     sprawls like Ascension's talent tree rather than running as a rigid spoke.

     The catalog carries only aspect+tier (NO parent links), so the topology is
     DERIVED client-side: root -> aspect tier1 -> aspect tier2 -> ... per Aspect.
     Connectors are thick rotated WHITE8x8 lines (3.3.5 has no CreateLine and no
     static SetRotation, so we drive a one-shot Rotation animation held with
     SetEndDelay — the same technique skillTree.lua / Branch.lua / the old radial
     build use). Per-aspect branch colours; round nodes with rank pips and a stock
     custom-spell-icon fallback when the client Spell.dbc lacks the server spell.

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

-- Aspect display order + colours (root/hub first, then the six branches).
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

-- ── UI (organic branching tree) ──────────────────────────────────────────────
-- A central World-Soul ROOT anchors the canvas; the six Aspects branch out from
-- it in six base directions (60deg apart). Each Aspect's nodes are chained by
-- tier outward along its branch, with a deterministic per-node sway so the branch
-- meanders organically. Node (aspect,tier,ordinal) -> canvas offset (dx,dy) from
-- the centre is computed client-side; y grows DOWN in WoW UI coords so we anchor
-- with -(CY+dy) and feed -dy to atan2 when aiming connector lines.
local frame, scroll, canvas, rootGlow
local FitCanvas           -- fwd (scale-to-fit; assigned after UpdateUI)
local headers = {}        -- aspect -> branch-tip label fontstring
local nodePool, linePool = {}, {}
local PIP_MAX = 5         -- rank pips drawn under a node (clamped); +N overflow text past this
local NODE = 38

-- branch geometry (tune visually in-game; see header notes)
local SEG_LEN    = 60      -- nominal pixels between consecutive tier nodes
local SWAY_DEG   = 26      -- max per-step angular sway off the branch base heading
local HUB_RADIUS = 30      -- radius the (non-root) hub catalog nodes cluster on
local SPAN_TIERS = 8       -- design max tiers per branch (canvas-sizing budget)
local FORK_FAN_DEG = 22    -- angular spread between same-tier sibling (fork) nodes
local FIT_PAD    = 28      -- px margin kept around the tree when scaling-to-fit
local MIN_SCALE  = 0.12    -- 2026-07-04: lowered 0.30->0.12 so auto-fit can shrink far enough
                           -- to show the WHOLE tree even in a small (embedded) viewport
                           -- (at 0.30 large trees were clamped and cut nodes off the edges).
local MAX_SCALE  = 1.00    -- never enlarge past native (avoid blur / huge orbs)
local userZoom   = 1.0     -- manual zoom multiplier on top of the fit scale (mouse wheel)
local REACH      = SEG_LEN * SPAN_TIERS + 120   -- furthest a branch tip can sit
local DIAG       = 2 * REACH                    -- square canvas side
local CX, CY     = DIAG / 2, DIAG / 2           -- canvas-local centre (y measured down)

-- The six branches, in clockwise order, mapped to base headings (degrees, CCW
-- from +x). Six evenly-spaced directions so the aspects fan out around the root.
local BRANCH_INDEX = { flame = 0, order = 1, life = 2, tempest = 3, stone = 4, void = 5 }
-- Hub catalog node fan-out angles (the root's own nodes ring the centre).
local HUB_ANGLES   = { 90, 210, 330, 30, 150, 270 }

local function math_rad(d) return d * math.pi / 180 end

-- Deterministic pseudo-random sway in [-1,1] from a node's spellId + tier, so the
-- same node always lands in the same organic spot (no per-rebuild jitter).
local function NodeSway(sid, tier)
    local h = ((tonumber(sid) or 0) * 2654435761 + tier * 40503) % 100000
    return (h / 50000) - 1.0
end

-- BranchOffset(aspect, tier, ordinalInHub, sid, sibIdx, sibCount): canvas-centre
-- offset (dx,dy) for a node. Hub nodes ring the centre at HUB_RADIUS; aspect nodes
-- walk outward from the root along the branch base heading, each tier swaying by a
-- deterministic amount so the branch curves rather than running dead straight.
-- When a tier has MULTIPLE nodes (a fork — e.g. flame tier 2 has two), sibIdx /
-- sibCount fan them apart by a fixed angle so they don't stack on the same spot.
local function BranchOffset(aspect, tier, ordinalInHub, sid, sibIdx, sibCount)
    if aspect == "hub" then
        local ang = math_rad(HUB_ANGLES[((ordinalInHub - 1) % #HUB_ANGLES) + 1])
        local r   = (ordinalInHub > 0) and HUB_RADIUS or 0
        return math.cos(ang) * r, -math.sin(ang) * r
    end
    local base = (BRANCH_INDEX[aspect] or 0) * 60
    -- Walk outward tier-by-tier accumulating the radius; the heading sways off the
    -- branch base by a deterministic amount that alternates sign by tier parity, so
    -- the branch zig-zags / curves organically instead of running as a rigid spoke.
    local heading = base
    local r       = HUB_RADIUS + 18    -- launch just outside the root cluster
    for t = 1, tier do
        local sway = NodeSway(sid, t) * SWAY_DEG
        if (t % 2) == 0 then sway = -sway end
        heading = base + sway
        r = r + SEG_LEN * (0.85 + 0.30 * math.abs(NodeSway(sid, t + 7)))
    end
    -- Fork fan: spread same-tier siblings symmetrically around the branch heading so
    -- two-node tiers (forks) don't collapse onto one point.
    if sibCount and sibCount > 1 then
        local span = FORK_FAN_DEG * (sibCount - 1)
        heading = heading - span / 2 + FORK_FAN_DEG * ((sibIdx or 1) - 1)
    end
    local a = math_rad(heading)
    return math.cos(a) * r, -math.sin(a) * r
end

local function AcquireNode(i)
    if nodePool[i] then return nodePool[i] end
    local b = CreateFrame("Button", nil, canvas)
    b:SetSize(NODE, NODE)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    -- round node: circular mask so the icon reads as a talent-tree orb
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.ring = b:CreateTexture(nil, "OVERLAY")
    b.ring:SetPoint("TOPLEFT", -4, 4); b.ring:SetPoint("BOTTOMRIGHT", 4, -4)
    b.ring:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    b.ring:SetBlendMode("ADD")
    b.frameTex = b:CreateTexture(nil, "BORDER")
    b.frameTex:SetPoint("TOPLEFT", -1, 1); b.frameTex:SetPoint("BOTTOMRIGHT", 1, -1)
    b.frameTex:SetTexture(0, 0, 0, 1)  -- thin black backing
    -- rank pips: a small row of dots under the node (lit = ranks spent). Talent-tree
    -- style readout; overflow ranks past PIP_MAX collapse into a "+N" string.
    b.pips = {}
    for p = 1, PIP_MAX do
        local pip = b:CreateTexture(nil, "OVERLAY")
        pip:SetTexture("Interface\\Buttons\\WHITE8X8")
        pip:SetSize(4, 4)
        pip:SetPoint("TOPLEFT", b, "BOTTOMLEFT", (p - 1) * 7 + 2, -2)
        pip:Hide()
        b.pips[p] = pip
    end
    b.rank = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.rank:SetPoint("TOPRIGHT", b, "BOTTOMRIGHT", 2, -1)
    nodePool[i] = b
    return b
end

-- Update a node's rank pips: lit pips for spent ranks, dim for remaining (up to
-- PIP_MAX visible). If maxRank exceeds PIP_MAX, hide the pips and show "rank/max"
-- text instead so big nodes stay readable.
local function SetPips(b, rank, maxRank, info)
    if maxRank > PIP_MAX then
        for p = 1, PIP_MAX do b.pips[p]:Hide() end
        b.rank:SetText(string.format("|cffffd100%d|r/%d", rank, maxRank))
        b.rank:Show()
        return
    end
    b.rank:Hide()
    for p = 1, PIP_MAX do
        local pip = b.pips[p]
        if p <= maxRank then
            if p <= rank then pip:SetVertexColor(info.r, info.g, info.b, 1)
            else pip:SetVertexColor(0.3, 0.3, 0.3, 0.8) end
            pip:Show()
        else
            pip:Hide()
        end
    end
end

-- A connector "line": a WHITE8x8 texture plus a Rotation animation. 3.3.5 Textures
-- have NO static SetRotation (that's a 4.x API), so the only way to slant a segment
-- is to drive a one-shot Rotation animation and hold the final angle with
-- SetEndDelay. (Same technique skillTree.lua / Branch.lua use.)
local function AcquireLine(i)
    if linePool[i] then return linePool[i] end
    -- BORDER layer on the canvas: always behind the node Buttons (child frames
    -- render above their parent's textures), so connectors sit under the icons.
    local t = canvas:CreateTexture(nil, "BORDER")
    t:SetTexture("Interface\\Buttons\\WHITE8X8")
    local ag  = t:CreateAnimationGroup()
    local rot = ag:CreateAnimation("Rotation")
    rot:SetOrder(1)
    rot:SetOrigin("CENTER", 0, 0)
    rot:SetDuration(0.0001)        -- snap to the angle (no animated draw-in)
    rot:SetEndDelay(999999)        -- hold the rotated state indefinitely
    ag:SetLooping("NONE")
    local entry = { tex = t, ag = ag, rot = rot }
    linePool[i] = entry
    return entry
end

-- DrawLine(entry, x1,y1, x2,y2, thick): aim a connector along the segment.
-- (x1,y1)/(x2,y2) are canvas-local offsets from the centre; y points DOWN in the
-- offset space, so we negate it when anchoring (TOPLEFT y grows downward) and when
-- computing the screen angle (atan2 over -dy).
local function DrawLine(entry, x1, y1, x2, y2, thick)
    local tex, ag, rot = entry.tex, entry.ag, entry.rot
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then ag:Stop(); tex:Hide(); return end
    ag:Stop()                       -- revert to the un-rotated base before re-aiming
    tex:SetSize(len, thick or 4)
    tex:ClearAllPoints()
    local mx = CX + (x1 + x2) / 2
    local my = -(CY + (y1 + y2) / 2)
    tex:SetPoint("CENTER", canvas, "TOPLEFT", mx, my)
    tex:Show()
    rot:SetDegrees(math.deg(math.atan2(-dy, dx)))
    ag:Play()
end

local function BuildFrame()
    frame = CreateFrame("Frame", "CoffingQuestCoAFrame", UIParent)
    frame:SetSize(math.min(DIAG, 720) + 40, math.min(DIAG, 600) + 80)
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
    title:SetText("|cff66ccffAspects of Ascendance|r")

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -8, -8)

    -- The CoA classless grid is now a single self-contained view (the retired
    -- "Worldsoul / Rune Embers / Talents (Soon)" tab strip is gone). The Loom Hub
    -- supplies navigation in its sidebar when embedded.
    frame.loomTitle = title
    frame.loomClose = close
    frame.loomTabs  = nil

    frame.points = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.points:SetPoint("TOP", title, "BOTTOM", 0, -5)

    local reset = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    reset:SetSize(120, 22); reset:SetPoint("BOTTOM", 0, 16)
    reset:SetText("Reset All")
    frame.reset = reset
    reset:SetScript("OnClick", function()
        StaticPopupDialogs["COFFCOA_RESET"] = {
            text = "Refund every CoA node? (Ascendance Points are returned to your pool.)",
            button1 = YES, button2 = NO, timeout = 0, whileDead = 1, hideOnEscape = 1,
            OnAccept = function() Send(CS_RESET, "") end,
        }
        StaticPopup_Show("COFFCOA_RESET")
    end)

    -- scroll viewport holding the (square) tree canvas; the branching diagram is a
    -- fixed-size square centred in the viewport — the scroll lets it pan if a small
    -- host clips it, but at default sizes the whole tree is visible at once.
    scroll = CreateFrame("ScrollFrame", "CoffingQuestCoAScroll", frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 16, -52)
    scroll:SetPoint("BOTTOMRIGHT", -34, 46)
    frame.scroll = scroll
    canvas = CreateFrame("Frame", nil, scroll)
    canvas:SetSize(DIAG, DIAG)
    scroll:SetScrollChild(canvas)
    -- Re-fit when the viewport changes size (hub resize / embed re-anchor) using the
    -- last computed bounding box, so the tree always re-zooms to fill the new space.
    scroll:SetScript("OnSizeChanged", function()
        local bb = frame and frame._coaBBox
        if bb and FitCanvas then FitCanvas(bb[1], bb[2], bb[3], bb[4]) end
    end)

    -- Mouse-wheel zoom (2026-07-04): scroll up = zoom in, down = zoom out. userZoom is a
    -- multiplier on the auto-fit scale; the range lets the player zoom well OUT (0.35x of
    -- the fit, so the whole tree is comfortably on screen) or in to ~2.5x to inspect a
    -- branch. Re-fits with the last bbox so the tree stays centred at the new zoom.
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta)
        local step = (delta > 0) and 1.15 or (1 / 1.15)
        userZoom = userZoom * step
        if userZoom < 0.35 then userZoom = 0.35 elseif userZoom > 2.5 then userZoom = 2.5 end
        local bb = frame and frame._coaBBox
        if bb and FitCanvas then FitCanvas(bb[1], bb[2], bb[3], bb[4]) end
    end)

    -- World-Soul ROOT ornament: a soft glow marking the centre the branches grow
    -- from. (The hub's own catalog nodes ring this ornament.)
    rootGlow = canvas:CreateTexture(nil, "ARTWORK")
    rootGlow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    rootGlow:SetBlendMode("ADD")
    rootGlow:SetVertexColor(0.95, 0.90, 0.55, 0.85)
    rootGlow:SetSize(108, 108)
    rootGlow:SetPoint("CENTER", canvas, "TOPLEFT", CX, -CY)

    -- one label per branch; UpdateUI() places each at its branch's OUTERMOST node
    -- (dynamic, so it tracks the real tree and is framed by scale-to-fit). Created
    -- hidden so nothing flashes at a stale spot before the first data refresh.
    for aspect in pairs(BRANCH_INDEX) do
        local h = canvas:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        h:SetWidth(96)
        h:Hide()
        headers[aspect] = h
    end

    -- RIGHT-pane (parchment) read-only node detail. Lives on the Hub detailPane only
    -- when embedded; it holds the hovered/selected node's name + FULL-WRAP description
    -- + rank/cost/requirement (read-only — NO interactive widget on the parchment).
    -- The interactive node web + Reset stay on the LEFT optionsPane. Created parented
    -- to `frame` so it exists standalone too (hidden until embedded).
    local detailHeader = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    detailHeader:SetJustifyH("LEFT"); detailHeader:SetJustifyV("TOP")
    detailHeader:SetWordWrap(true)
    detailHeader:Hide()
    frame.detailHeader = detailHeader

    local detailBody = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    detailBody:SetJustifyH("LEFT"); detailBody:SetJustifyV("TOP")
    detailBody:SetWordWrap(true)        -- wrap full; never truncate to "..."
    detailBody:SetText("|cffaaaaaaHover a node on the left to read its bonus, rank, cost, and aspect requirement here.|r")
    detailBody:Hide()
    frame.detailBody = detailBody

    if CoffingQuestCoADB and CoffingQuestCoADB.pos then
        local p = CoffingQuestCoADB.pos
        frame:ClearAllPoints(); frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    end
    -- Loom Hub embedding (shared helper lives in LoomHub; available at runtime).
    -- DEFINITIVE TWO-PANE FORMAT: the LEFT (dark) optionsPane holds EVERY interactive
    -- element — the branching node web (each node is a clickable rank-up Button) on its
    -- scroll/pan canvas, the points readout (top), and the 'Reset All' button (bottom).
    -- The RIGHT (parchment) detailPane is READ-ONLY — it shows the hovered/selected
    -- node's name + FULL-WRAP description + rank/cost/requirement. NOTHING interactive
    -- (button/scroll/editbox) is parented onto the parchment. UpdateUI() scales the
    -- canvas so the whole root + 6 branches fit the LEFT pane with no nodes off the edge.
    function frame:LoomEmbed(host)
        if LoomHub_GenericEmbed then
            LoomHub_GenericEmbed(self, host, { title = self.loomTitle, close = self.loomClose, extra = self.loomTabs })
        end
        local opt = host and host.optionsPane
        local det = host and host.detailPane
        self._loomFullHost = host
        if opt and det then
            opt:Show(); det:Show()
            -- ── LEFT optionsPane: ALL interactive widgets + the read-only points line ──
            -- Points readout pinned to the top of the controls pane.
            self.points:SetParent(opt)
            self.points:ClearAllPoints()
            self.points:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -8)
            self.points:SetPoint("TOPRIGHT", opt, "TOPRIGHT", -8, -8)
            self.points:SetJustifyH("LEFT"); self.points:SetWordWrap(false)
            -- Reset All button pinned to the bottom-centre of the controls pane.
            self.reset:SetParent(opt)
            self.reset:ClearAllPoints()
            self.reset:SetPoint("BOTTOM", opt, "BOTTOM", 0, 10)
            -- The interactive tree canvas viewport fills the pane between points + Reset.
            self.scroll:SetParent(opt)
            self.scroll:ClearAllPoints()
            self.scroll:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -28)
            self.scroll:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -24, 38)

            -- ── RIGHT detailPane: the player's CLASS TALENT TREES (Worldsoul skill tree) ──
            -- Reshape 2026-07-17 (perks LEFT / class trees RIGHT). The right pane now hosts
            -- the class's custom talent tree(s) via the skill-tree renderer instead of a
            -- read-only node blurb; node hover still drives the GameTooltip, so the blurb
            -- fontstrings are simply hidden here. Dual-class second-class trees land in Phase B
            -- (needs the combo->classmask protocol); base class renders now.
            self.detailHeader:SetParent(self); self.detailHeader:ClearAllPoints(); self.detailHeader:Hide()
            self.detailBody:SetParent(self);   self.detailBody:ClearAllPoints();   self.detailBody:Hide()
            if CoffingQuest_EmbedTalentsInto then CoffingQuest_EmbedTalentsInto(det) end
        end
        if Send then Send(CS_DATA, "") end   -- refresh catalog when shown in the hub
        if UpdateUI then UpdateUI() end       -- re-fit to the new viewport size
    end
    function frame:LoomRestore()
        if self._loomFullHost then
            -- Un-embed the class talent tree from the right pane first (reshape 2026-07-17).
            if CoffingQuest_RestoreEmbeddedTalents then CoffingQuest_RestoreEmbeddedTalents() end
            -- revert to the standalone (single-frame) anchors before un-embedding, and
            -- Hide()/re-parent every relocated widget so nothing lingers on the panes.
            self.points:SetParent(self)
            self.points:ClearAllPoints()
            self.points:SetPoint("TOP", self.loomTitle, "BOTTOM", 0, -5)
            self.points:SetJustifyH("CENTER")
            self.reset:SetParent(self)
            self.reset:ClearAllPoints()
            self.reset:SetPoint("BOTTOM", 0, 16)
            self.scroll:SetParent(self)
            self.scroll:ClearAllPoints()
            self.scroll:SetPoint("TOPLEFT", 16, -52)
            self.scroll:SetPoint("BOTTOMRIGHT", -34, 46)
            -- read-only parchment detail belongs only to the embedded view
            self.detailHeader:SetParent(self); self.detailHeader:ClearAllPoints(); self.detailHeader:Hide()
            self.detailBody:SetParent(self); self.detailBody:ClearAllPoints(); self.detailBody:Hide()
            self._loomFullHost = nil
        end
        if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
    end

    table.insert(UISpecialFrames, "CoffingQuestCoAFrame")
    frame:Hide()
end

-- Populate the RIGHT-pane (parchment) read-only detail for a node: name + full-wrap
-- description + rank/cost/requirement. Mirrors the tooltip content but as persistent
-- read-only text on the parchment (no truncation, wraps to the pane width). No-op when
-- not embedded (the detail fontstrings are hidden in the standalone full-frame view).
local function SetDetail(sid, aspect)
    if not (frame and frame.detailHeader and frame._loomFullHost) then return end
    local n = state.catalog[sid]; if not n then return end
    local info = ASPECT_INFO[aspect] or { label = aspect, r = 1, g = 1, b = 1 }
    local sname, _, _ = GetSpellInfo(sid)
    local title = sname or ((info.label or "Ascendance") .. " Aspect")
    frame.detailHeader:SetTextColor(info.r, info.g, info.b)
    frame.detailHeader:SetText(title)

    local desc
    if sname and GetSpellDescription then desc = GetSpellDescription(sid) end
    if not desc or desc == "" then
        desc = "A World-Soul Ascendance node. Its bonus grows stronger as you invest Ascendance Points into this aspect."
    end
    local rank = state.learned[sid] or 0
    local lines = {}
    lines[#lines + 1] = "|cffffffff" .. desc .. "|r"
    lines[#lines + 1] = " "
    lines[#lines + 1] = string.format("|cff19ff19Rank %d / %d|r", rank, n.maxRank)
    lines[#lines + 1] = string.format("|cff99ccffCost: %d Ascendance Points / rank|r", n.cost)
    if n.reqPoints > 0 then
        lines[#lines + 1] = string.format("|cffffb366Requires %d points in %s|r",
            n.reqPoints, info.label or aspect)
    end
    frame.detailBody:SetText(table.concat(lines, "\n"))
end

local function NodeTooltip(self, sid, aspect)
    local n = state.catalog[sid]; if not n then return end
    local info = ASPECT_INFO[aspect]
    SetDetail(sid, aspect)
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

    local ni, li = 0, 0
    -- Running bounding box of everything placed (in canvas-centre offset space, y
    -- DOWN). Seed it with the root ornament's footprint so the fit always frames the
    -- World-Soul centre even before any branch is placed.
    local minX, minY, maxX, maxY = -54, -54, 54, 54
    local function Extend(cx, cy, half)
        if cx - half < minX then minX = cx - half end
        if cx + half > maxX then maxX = cx + half end
        if cy - half < minY then minY = cy - half end
        if cy + half > maxY then maxY = cy + half end
    end

    for ci, aspect in ipairs(ASPECT_ORDER) do
        local info = ASPECT_INFO[aspect] or { label = aspect, r = 1, g = 1, b = 1 }
        local list = byAspect[aspect]
        local spent = PointsInAspect(aspect)
        local isHub = (aspect == "hub")

        if list and #list > 0 then
            -- Per-tier grouping for THIS branch: tier -> ordered list of sids. Lets us
            -- (a) fan same-tier forks apart and (b) connect each node to its true
            -- parent rung (the FIRST node of tier-1) instead of chaining in flat
            -- sort order (which mis-links forks and the rung after a fork).
            local byTier, firstOfTier = {}, {}
            for _, sid in ipairs(list) do
                local t = state.catalog[sid].tier
                byTier[t] = byTier[t] or {}
                table.insert(byTier[t], sid)
            end
            -- positions of every placed node in this branch, keyed by sid
            local pos = {}
            local maxTier, tipSid = 0, nil

            for k, sid in ipairs(list) do
                local n = state.catalog[sid]
                local rank = state.learned[sid] or 0
                local sibs = byTier[n.tier]
                local sibIdx = 1
                for i, s in ipairs(sibs) do if s == sid then sibIdx = i break end end
                if not firstOfTier[n.tier] then firstOfTier[n.tier] = sid end

                -- organic branch position: root cluster (hub) or tier-walk outward,
                -- with same-tier forks fanned apart so they don't overlap.
                local dx, dy = BranchOffset(aspect, n.tier, isHub and k or 0, sid, sibIdx, #sibs)
                pos[sid] = { dx, dy }
                if n.tier > maxTier then maxTier = n.tier; tipSid = sid end

                ni = ni + 1
                local b = AcquireNode(ni)
                b:ClearAllPoints()
                -- node anchored by its CENTRE at the canvas centre + branch offset
                b:SetPoint("CENTER", canvas, "TOPLEFT", CX + dx, -(CY + dy))
                Extend(dx, dy, NODE / 2 + 6)   -- +6 for the glow ring overhang

                local sname, _, sicon = GetSpellInfo(sid)
                b.icon:SetTexture(sicon or STOCK_ICONS[((tonumber(sid) or 0) % #STOCK_ICONS) + 1])
                SetPips(b, rank, n.maxRank, info)

                local maxed   = rank >= n.maxRank
                local req_ok  = spent >= n.reqPoints
                local afford  = state.spendable >= n.cost
                if maxed then
                    b.ring:SetVertexColor(1.0, 0.82, 0.0); b.ring:Show(); b.icon:SetDesaturated(false)
                elseif req_ok and afford then
                    b.ring:SetVertexColor(0.2, 1.0, 0.2); b.ring:Show(); b.icon:SetDesaturated(false)
                elseif req_ok then
                    b.ring:SetVertexColor(info.r, info.g, info.b); b.ring:Show(); b.icon:SetDesaturated(false)
                else
                    b.ring:Hide(); b.icon:SetDesaturated(true)
                end

                b:SetScript("OnClick", function() Send(CS_LEARN, tostring(sid)) end)
                b:SetScript("OnEnter", function(self) NodeTooltip(self, sid, aspect) end)
                b:SetScript("OnLeave", function() GameTooltip:Hide() end)
                b:Show()

                -- connector to the PARENT rung: the first node of tier-1 (or the
                -- World-Soul root for tier 1). Drawn after positions are known.
                if not isHub then
                    li = li + 1
                    local ln = AcquireLine(li)
                    local parentSid = (n.tier > 1) and firstOfTier[n.tier - 1] or nil
                    if parentSid and pos[parentSid] then
                        local p = pos[parentSid]
                        local pMaxed = (state.learned[parentSid] or 0) >= state.catalog[parentSid].maxRank
                        if pMaxed then ln.tex:SetVertexColor(info.r, info.g, info.b, 0.95)
                        else ln.tex:SetVertexColor(0.45, 0.45, 0.45, 0.7) end
                        DrawLine(ln, p[1], p[2], dx, dy, 4)
                    else
                        ln.tex:SetVertexColor(0.95, 0.90, 0.55, 0.7)
                        DrawLine(ln, 0, 0, dx, dy, 4)   -- root centre -> tier-1 node
                    end
                end
            end

            -- branch-tip label sits just past the OUTERMOST node of the branch (the
            -- root has no outer tip, so it is skipped). Positioned dynamically so it
            -- tracks the real tree and is included in the fit bbox.
            local h = headers[aspect]
            if h and tipSid and pos[tipSid] then
                local tx, ty = pos[tipSid][1], pos[tipSid][2]
                local m = math.sqrt(tx * tx + ty * ty)
                if m < 1 then m = 1 end
                local lx, ly = tx + (tx / m) * 30, ty + (ty / m) * 30
                h:SetText(string.format("%s\n|cffaaaaaa%d pts|r", info.label, spent))
                h:SetTextColor(info.r, info.g, info.b)
                h:ClearAllPoints()
                h:SetPoint("CENTER", canvas, "TOPLEFT", CX + lx, -(CY + ly))
                h:Show()
                Extend(lx, ly, 50)   -- ~label half-extent so text isn't clipped
            elseif h then
                h:Hide()
            end
        else
            local h = headers[aspect]; if h then h:Hide() end
        end
    end

    for j = ni + 1, #nodePool do nodePool[j]:Hide() end
    for j = li + 1, #linePool do linePool[j].ag:Stop(); linePool[j].tex:Hide() end

    -- ── scale-to-fit ─────────────────────────────────────────────────────────
    -- Keep the canvas a fixed DIAG square (nodes are anchored from its centre), then
    -- SCALE the whole canvas so the occupied bounding box fits the scroll viewport
    -- with a margin. Because every node/line/label is a child of `canvas`, one
    -- SetScale uniformly shrinks the entire tree — the cheapest "zoom to fit".
    canvas:SetSize(DIAG, DIAG)
    frame._coaBBox = { minX, minY, maxX, maxY }
    FitCanvas(minX, minY, maxX, maxY)
end

-- FitCanvas: size the scroll child to the tree, scale it to the viewport, and pan
-- so the tree is centred. Called at the end of every UpdateUI (and on viewport
-- resize). bbox is in canvas-centre offset space (y DOWN).
FitCanvas = function(minX, minY, maxX, maxY)
    if not (scroll and canvas) then return end
    local treeW = (maxX - minX) + FIT_PAD * 2
    local treeH = (maxY - minY) + FIT_PAD * 2
    if treeW < 1 or treeH < 1 then return end
    local vpW = scroll:GetWidth() or 0
    local vpH = scroll:GetHeight() or 0
    if vpW < 1 or vpH < 1 then return end   -- viewport not laid out yet
    -- Base fit-to-viewport scale, then the manual zoom multiplier on top. userZoom < 1
    -- lets the player zoom OUT past the auto-fit to guarantee every node is on screen;
    -- userZoom > 1 zooms in (the scroll then pans, centred on the tree).
    local fit = math.min(vpW / treeW, vpH / treeH)
    local s = fit * userZoom
    if s > MAX_SCALE then s = MAX_SCALE end
    if s < MIN_SCALE then s = MIN_SCALE end
    canvas:SetScale(s)
    -- Pan so the tree's bbox centre lands in the middle of the viewport. A scaled
    -- ScrollFrame child reports its range and takes scroll offsets in EFFECTIVE
    -- (scaled) pixels: effective child size = DIAG*s, range = DIAG*s - vp. The bbox
    -- centre sits boxC*s effective px from the child's top-left, and we want it at
    -- vp/2, so scroll = boxC*s - vp/2 (clamped into the valid range).
    local boxCX = CX + (minX + maxX) / 2     -- bbox centre, canvas-local (x right)
    local boxCY = CY + (minY + maxY) / 2     -- bbox centre, canvas-local (y down)
    local targetX = boxCX * s - vpW / 2
    local targetY = boxCY * s - vpH / 2
    local maxScrollX = math.max(0, DIAG * s - vpW)
    local maxScrollY = math.max(0, DIAG * s - vpH)
    if targetX < 0 then targetX = 0 elseif targetX > maxScrollX then targetX = maxScrollX end
    if targetY < 0 then targetY = 0 elseif targetY > maxScrollY then targetY = maxScrollY end
    scroll:SetHorizontalScroll(targetX)
    scroll:SetVerticalScroll(targetY)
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
