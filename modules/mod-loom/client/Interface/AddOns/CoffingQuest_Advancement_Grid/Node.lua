-- CoffingQuest_Advancement_Grid :: Node.lua  (Stage 1+2+3+4)
-- A pooled node Button widget. SetEntry(entry) skins it from an advancement entry.
--
-- Lifted from skillTree.lua node patterns:
--   * icon sub-texture lazily created once, TexCoord crop (0.07..0.93) (2759-2767)
--   * custom-server-id icon fallback via getSpellIconSafe (163-208)
--   * borderFrame inset -4/+4 with UI-Tooltip-Border, tinted per STATE (2724-2773)
--   * state->visual desaturate/alpha/border-color (applyNodeVisual 2015-2058)
--
-- CLASSLESS PORT: class-background / class-round atlases are DROPPED. The empty
-- node background uses the stock "Interface\\Buttons\\UI-EmptySlot" (CQAdvAtlas
-- has no emptyslot sheet). The node ring is the QUALITY border atlas
-- (quickslot-border-<quality> from ItemBorders) chosen by entry.Quality, applied
-- to a solid IconBorder layer plus an additive Overlay (lit for non-white).
--
-- STAGE 3 — live data binding (read):
--   SetEntry now drives REAL visual state from the shim cache:
--     * known-glow texture shown when CA.IsKnownID(id)
--     * desaturate + dim when NOT learnable (not CA.CanLearnID(id) and rank 0)
--     * locked overlay texture when CA.IsLockedID(id)
--     * rank pips = CA.GetTalentRankByID(id)/entry.MaxRank
--   RefreshState(btn) re-reads the same state WITHOUT re-anchoring (used by the
--   grid's 0.4s poll to reflect known/rank changes cheaply — no full relayout).
--
-- STAGE 4 — learn / unlearn actions (mirrors the working list panel):
--   OnClick : left/normal = LoomAdv.Learn(id) iff CA.CanLearnID(id);
--             shift-click  = CA.UnlearnID(id)  iff CA.CanUnlearnID(id);
--             ctrl-click   = loop Learn toward max rank (optional convenience).
--             Failure surfaces the reason via the grid's status callback.
--   OnEnter : GameTooltip — spell tooltip from entry.Spells[1] (SetHyperlink) with
--             a name fallback, plus rank + AE/TE cost + click hint lines.
--   The grid relies on the existing 0.4s shim-cache poll to reflect the server's
--   reply (we do NOT register SS 2102 here — single handler per opcode; the
--   working panel/shim own it). See the note in Grid.lua.
--
-- 3.3.5 safe: no SetAtlas (only CQAdv_SetAtlas), no mixins/Enum, no CreateLine.

CQAdvNode = CQAdvNode or {}
local N = CQAdvNode

local CA = C_CharacterAdvancement
local P  = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }

local ITEM_AE, ITEM_TE = 1278048, 1278049

-- colors (from skillTree.lua:4-12)
local COLOR_GRAY   = { 0.45, 0.45, 0.45 }
local COLOR_GREEN  = { 0.10, 1.00, 0.10 }
local COLOR_ORANGE = { 1.00, 0.70, 0.20 }
local COLOR_GOLD   = { 1.00, 0.82, 0.00 }

local NODE_SIZE = 28

-- Quality index -> quickslot-border-* atlas (from the design / AtlasInfo quality
-- map). 0 grey, 1 white (no ring overlay — stock-looking), 2 green, 3 blue,
-- 4 purple, 5 orange, 6/7 artifact, 8/9 heirloom. Unknown qualities fall back to
-- the grey ring so the node still reads as a node.
local QUALITY_BORDER_ATLAS = {
    [0] = "quickslot-border-grey",
    [1] = "quickslot-border-white",
    [2] = "quickslot-border-green",
    [3] = "quickslot-border-blue",
    [4] = "quickslot-border-purple",
    [5] = "quickslot-border-orange",
    [6] = "quickslot-border-artifact",
    [7] = "quickslot-border-artifact",
    [8] = "quickslot-border-heirloom",
    [9] = "quickslot-border-heirloom",
}
local function QualityBorderAtlas(q)
    return QUALITY_BORDER_ATLAS[q or 0] or "quickslot-border-grey"
end

-- Optional status sink: the grid sets N.SetStatusSink(fn) so failed learn/unlearn
-- attempts can surface their reason text in the window's status strip (mirroring
-- the working panel's statusFS behavior).
local statusSink = nil
function N.SetStatusSink(fn) statusSink = fn end
local function say(msg) if statusSink then statusSink(msg) end end

-- ── custom-spell-id icon fallback (skillTree.lua:167-208, ported) ─────────────
local STOCK_NODE_ICONS = {
    "Interface\\Icons\\Spell_Arcane_Arcane01",
    "Interface\\Icons\\Spell_Arcane_Blink",
    "Interface\\Icons\\Spell_Arcane_ArcaneTorrent",
    "Interface\\Icons\\Spell_Fire_Fireball02",
    "Interface\\Icons\\Spell_Fire_Immolation",
    "Interface\\Icons\\Spell_Fire_Flameshock",
    "Interface\\Icons\\Spell_Frost_FrostBolt02",
    "Interface\\Icons\\Spell_Frost_FrostNova",
    "Interface\\Icons\\Spell_Frost_FrostArmor02",
    "Interface\\Icons\\Spell_Nature_Lightning",
    "Interface\\Icons\\Spell_Nature_HealingTouch",
    "Interface\\Icons\\Spell_Nature_StarFall",
    "Interface\\Icons\\Spell_Nature_WispSplode",
    "Interface\\Icons\\Spell_Shadow_ShadowBolt",
    "Interface\\Icons\\Spell_Shadow_DeathCoil",
    "Interface\\Icons\\Spell_Shadow_ShadowWordPain",
    "Interface\\Icons\\Spell_Holy_HolyBolt",
    "Interface\\Icons\\Spell_Holy_PowerWordShield",
    "Interface\\Icons\\Spell_Holy_FlashHeal",
    "Interface\\Icons\\Ability_Warrior_Charge",
    "Interface\\Icons\\Ability_Warrior_Cleave",
    "Interface\\Icons\\Ability_Warrior_BattleShout",
    "Interface\\Icons\\Ability_Rogue_Eviscerate",
    "Interface\\Icons\\Ability_Rogue_SinisterStrike",
    "Interface\\Icons\\Ability_Backstab",
    "Interface\\Icons\\Ability_Hunter_AimedShot",
    "Interface\\Icons\\Ability_Marksmanship",
    "Interface\\Icons\\Ability_Druid_Maul",
    "Interface\\Icons\\Ability_Druid_Catform",
    "Interface\\Icons\\INV_Sword_27",
    "Interface\\Icons\\INV_Axe_09",
    "Interface\\Icons\\INV_Misc_Gem_Diamond_01",
}
local function stockFallbackIcon(seed)
    local n = #STOCK_NODE_ICONS
    return STOCK_NODE_ICONS[((tonumber(seed) or 0) % n) + 1]
end
local function getSpellIconSafe(spellID)
    if not spellID then return stockFallbackIcon(0) end
    local ok, _, _, iconTex = pcall(GetSpellInfo, spellID)
    if ok and iconTex then return iconTex end
    return stockFallbackIcon(spellID)
end

-- ── per-entry state read (cache only; pcall-guarded) ──────────────────────────
-- Returns known, rank, locked, learnable, maxRank for a node's entry.
local function ReadState(entry)
    local id = entry and entry.ID
    local known, rank, locked, learnable = false, 0, false, false
    if id then
        local ok
        ok, known = pcall(function() return CA.IsKnownID(id) end);         if not ok then known = false end
        ok, rank  = pcall(function() return CA.GetTalentRankByID(id) end);  if not ok then rank  = 0 end
        ok, locked = pcall(function() return CA.IsLockedID(id) end);        if not ok then locked = false end
        if CA.CanLearnID then
            local ok2, can = pcall(function() return CA.CanLearnID(id) end)
            if ok2 and can then learnable = true end
        end
    end
    rank = rank or 0
    local maxRank = (entry and entry.MaxRank) or 1
    return known, rank, (locked == true), learnable, maxRank
end

-- ── builder (one-time per pooled index) ──────────────────────────────────────
-- N.Build(index, parent) -> Button. Creates all sub-regions once; SetEntry skins.
function N.Build(index, parent)
    local btn = CreateFrame("Button", "CQAdvGridNode" .. index, parent)
    btn:SetSize(NODE_SIZE, NODE_SIZE)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    -- empty-slot background (stock texture; CQAdvAtlas has no emptyslot sheet)
    btn.empty = btn:CreateTexture(nil, "BACKGROUND")
    btn.empty:SetTexture("Interface\\Buttons\\UI-EmptySlot")
    btn.empty:SetPoint("TOPLEFT", btn, "TOPLEFT", -5, 5)
    btn.empty:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 5, -5)

    -- known glow (sits BEHIND the icon, lit only when known); bundled atlas
    btn.glow = btn:CreateTexture(nil, "BACKGROUND", nil, 1)
    btn.glow:SetPoint("TOPLEFT", btn, "TOPLEFT", -10, 10)
    btn.glow:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 10, -10)
    btn.glow:SetBlendMode("ADD")
    CQAdv_SetAtlas(btn.glow, "ca_known_glow")
    btn.glow:Hide()

    -- spell icon (cropped like the skill tree)
    btn.icon = btn:CreateTexture(nil, "ARTWORK")
    btn.icon:SetAllPoints(btn)
    btn.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    -- quality ring: the quickslot-border-<quality> atlas (ItemBorders) drives the
    -- colored node ring by entry.Quality (design §3). Two layers like the loot
    -- frame: a solid IconBorder over the icon edge, plus an additive Overlay that
    -- is lit only for non-white qualities so the ring reads as a glow.
    btn.qualBorder = btn:CreateTexture(nil, "OVERLAY")
    btn.qualBorder:SetPoint("TOPLEFT", btn, "TOPLEFT", -6, 6)
    btn.qualBorder:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 6, -6)

    btn.qualOverlay = btn:CreateTexture(nil, "OVERLAY", nil, 1)
    btn.qualOverlay:SetPoint("TOPLEFT", btn, "TOPLEFT", -6, 6)
    btn.qualOverlay:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 6, -6)
    btn.qualOverlay:SetBlendMode("ADD")
    btn.qualOverlay:Hide()

    -- locked overlay (lit only when CA.IsLockedID); bundled padlock atlas
    btn.lockTex = btn:CreateTexture(nil, "OVERLAY", nil, 2)
    btn.lockTex:SetSize(16, 16)
    btn.lockTex:SetPoint("TOPLEFT", btn, "TOPLEFT", -2, 2)
    CQAdv_SetAtlas(btn.lockTex, "communities-icon-lock")
    btn.lockTex:Hide()

    -- highlight on mouseover
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(btn.icon)
    hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    hl:SetBlendMode("ADD")

    -- tinted border frame (state channel), inset -4/+4
    btn.borderFrame = CreateFrame("Frame", nil, btn)
    btn.borderFrame:SetPoint("TOPLEFT", btn, "TOPLEFT", -4, 4)
    btn.borderFrame:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 4, -4)
    btn.borderFrame:SetFrameLevel(btn:GetFrameLevel())
    if btn.borderFrame.SetBackdrop then
        btn.borderFrame:SetBackdrop({
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 16,
            insets = { left = 0, right = 0, top = 0, bottom = 0 },
        })
    end

    -- rank pips overlay: a tiny "x/y" fontstring in the bottom-right corner
    btn.rankText = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.rankText:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
    do
        local fontName = btn.rankText:GetFont()
        btn.rankText:SetFont(fontName, 9, "OUTLINE")
    end

    -- ── Stage 4 actions ──
    btn:SetScript("OnClick", N.OnClick)
    btn:SetScript("OnEnter", N.OnEnter)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    return btn
end

-- DeriveState(known, rank, locked, learnable, maxRank) -> state string.
-- Collapses our cache reads onto skillTree's applyNodeVisual state vocabulary so
-- the border-color logic and the tooltip action hint share one source of truth:
--   "active"   = known with >=1 rank   (green; orange when maxed)
--   "ready"    = learnable now, rank 0 (green)
--   "nopoints" = a real node but not affordable yet (gold, desaturated)
--   "locked"   = server-locked entry   (gray, dim)
local function DeriveState(known, rank, locked, learnable)
    if locked then return "locked" end
    if known and rank > 0 then return "active" end
    if learnable then return "ready" end
    return "nopoints"
end

-- ── visual state application (shared by SetEntry + RefreshState) ──────────────
-- Drives every state-driven region from the cached known/rank/locked/learnable.
-- Border colors are ported verbatim from skillTree.lua:applyNodeVisual (2035-2058).
local function ApplyVisual(btn, known, rank, locked, learnable, maxRank)
    local state = DeriveState(known, rank, locked, learnable)
    btn.state = state

    -- state -> border color + saturation + alpha (applyNodeVisual semantics)
    local col, sat, alpha
    if state == "active" then
        if rank >= maxRank then col = COLOR_ORANGE else col = COLOR_GREEN end
        sat, alpha = false, 1.0
    elseif state == "ready" then
        col, sat, alpha = COLOR_GREEN, false, 1.0
    elseif state == "nopoints" then
        col, sat, alpha = COLOR_GOLD, true, 0.85
    else -- locked
        col, sat, alpha = COLOR_GRAY, true, 0.55
    end

    if btn.borderFrame.SetBackdropBorderColor then
        btn.borderFrame:SetBackdropBorderColor(col[1], col[2], col[3], 1)
    end
    btn.icon:SetDesaturated(sat)
    btn.icon:SetAlpha(alpha)

    -- known glow only when known (spec: "known-glow when CA.IsKnownID(id)")
    if known then btn.glow:Show() else btn.glow:Hide() end

    -- locked overlay
    if locked then btn.lockTex:Show() else btn.lockTex:Hide() end

    -- rank pips: show "rank/max" when there is more than one rank or any known.
    if maxRank > 1 or known then
        btn.rankText:SetText(rank .. "/" .. maxRank)
        if known and rank >= maxRank then
            btn.rankText:SetTextColor(col[1], col[2], col[3], 1)
        elseif known then
            btn.rankText:SetTextColor(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3])
        else
            btn.rankText:SetTextColor(0.8, 0.8, 0.8)
        end
        btn.rankText:Show()
    else
        btn.rankText:Hide()
    end
end

-- ── skin a pooled node from an advancement entry ─────────────────────────────
-- N.SetEntry(btn, entry, x, y): place + skin. x,y are TOP-anchored offsets from
-- Layout.NodePos; anchor is ("TOP", parent, "TOP", x, -y).
function N.SetEntry(btn, entry, x, y)
    btn.entry = entry
    btn.id = entry and entry.ID or nil

    btn:ClearAllPoints()
    btn:SetPoint("TOP", btn:GetParent(), "TOP", x, -y)

    -- icon from the entry's first spell, with custom-id fallback (skillTree pattern)
    local spellID = entry and entry.Spells and entry.Spells[1] or nil
    btn.icon:SetTexture(getSpellIconSafe(spellID or (entry and entry.ID)))
    btn.icon:Show()

    -- quality ring (static per entry): drive both border layers from
    -- quickslot-border-<quality>. White (1) shows the plain ring only; every other
    -- quality also lights the additive overlay so the ring reads colored.
    local q = entry and entry.Quality or 0
    local atlas = QualityBorderAtlas(q)
    CQAdv_SetAtlas(btn.qualBorder, atlas)
    if q == 1 then
        btn.qualOverlay:Hide()
    else
        CQAdv_SetAtlas(btn.qualOverlay, atlas)
        btn.qualOverlay:Show()
    end

    local known, rank, locked, learnable, maxRank = ReadState(entry)
    ApplyVisual(btn, known, rank, locked, learnable, maxRank)

    btn:Show()
    return btn
end

-- ── RefreshState(btn): re-read state WITHOUT re-anchoring (Stage 3 poll path) ──
-- Used by the grid's 0.4s shim-cache poll to reflect known/rank changes cheaply.
-- No relayout, no icon reload — only the state-driven visuals are recomputed.
function N.RefreshState(btn)
    if not btn or not btn.entry or not btn:IsShown() then return end
    local known, rank, locked, learnable, maxRank = ReadState(btn.entry)
    ApplyVisual(btn, known, rank, locked, learnable, maxRank)
end

-- ── Stage 4: click handler (learn / unlearn / ctrl-max) ───────────────────────
-- Mirrors the working list panel's RowClick: it gates on CA.CanLearnID /
-- CA.CanUnlearnID and surfaces the reason on failure. It does NOT touch the
-- provisional connection lines — learning is governed SOLELY by CA.CanLearnID
-- (cost/quality limits), matching the 'free picks with lines' choice. The server
-- reply is reflected by the grid's 0.4s poll (we never register SS 2102 here).
function N.OnClick(btn)
    local id = btn and btn.id
    if not id then return end
    local e = LoomAdv.GetEntry(id)
    local name = (e and e.Name) or ("entry " .. id)

    if IsShiftKeyDown() then
        -- unlearn
        local ok, why = CA.CanUnlearnID(id)
        if not ok then
            say("|cffff8080" .. (why or "Cannot unlearn.") .. "|r")
            return
        end
        CA.UnlearnID(id)
        say("|cff" .. (P.hexFrost or "4cc2ff") .. "Unlearning " .. name .. "...|r")
        return
    end

    -- ctrl-click: loop Learn toward max rank (optional convenience). Each Learn is
    -- gated by CanLearnID; we stop as soon as it refuses (cost/limit/max).
    if IsControlKeyDown() then
        local fired = 0
        for _ = 1, ((e and e.MaxRank) or 1) do
            local ok = CA.CanLearnID(id)
            if not ok then break end
            LoomAdv.Learn(id)
            fired = fired + 1
        end
        if fired == 0 then
            local _, why = CA.CanLearnID(id)
            say("|cffff8080" .. (why or "Cannot learn.") .. "|r")
        else
            say("|cff" .. (P.hexFrost or "4cc2ff") .. "Learning " .. name ..
                " (x" .. fired .. ")...|r")
        end
        return
    end

    -- normal left-click: learn one rank
    local ok, why = CA.CanLearnID(id)
    if not ok then
        say("|cffff8080" .. (why or "Cannot learn.") .. "|r")
        return
    end
    LoomAdv.Learn(id)
    say("|cff" .. (P.hexFrost or "4cc2ff") .. "Learning " .. name .. "...|r")
end

-- ── Stage 4: tooltip on hover (ported from skillTree.lua:ShowNodeInfoTooltip) ──
-- Header is the real spell tooltip when the client knows the spell; otherwise a
-- SYNTHESIZED header (authored entry name / spell name / id) so server-only spell
-- ids never render an empty/"?" tooltip. Then rank, AE/TE/CP cost lines, and an
-- action hint keyed on the node's derived state (set by ApplyVisual as btn.state).
function N.OnEnter(btn)
    local id = btn and btn.id
    if not id then return end
    local e = LoomAdv.GetEntry(id)
    if not e then return end

    GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")

    local rank = 0
    pcall(function() rank = CA.GetTalentRankByID(id) or 0 end)
    local maxRank = e.MaxRank or 1

    -- header: prefer the live spell tooltip; synthesize a fallback otherwise.
    local sid = e.Spells and e.Spells[math.max(1, rank)] or (e.Spells and e.Spells[1])
    local sname = sid and GetSpellInfo(sid)
    if sid and sname then
        pcall(function() GameTooltip:SetHyperlink("spell:" .. sid) end)
    else
        local header = (e.Name and e.Name ~= "" and e.Name)
            or sname or ("Advancement Node " .. tostring(id))
        local r, g, b = 1, 0.82, 0
        pcall(function() local _, qr, qg, qb = CA.GetQualityInfo(e.Quality); r, g, b = qr or r, qg or g, qb or b end)
        GameTooltip:SetText(header, r, g, b)
    end

    -- rank line (green once any rank is held, like the skill tree)
    local rankColor = (rank > 0) and "|cff00FF00" or "|cffFFFFFF"
    GameTooltip:AddLine(rankColor .. string.format("Rank: %d/%d", rank, maxRank) .. "|r", 1, 1, 1)

    -- cost line (AE / TE / CP), mirroring the working panel's CostText
    local parts = {}
    if (e.AECost or 0) > 0 then parts[#parts + 1] = e.AECost .. " AE" end
    if (e.TECost or 0) > 0 then parts[#parts + 1] = e.TECost .. " TE" end
    if (e.CPCost or 0) > 0 then parts[#parts + 1] = e.CPCost .. " CP" end
    if #parts > 0 then
        GameTooltip:AddLine("Cost: " .. table.concat(parts, "  "), 0.8, 0.8, 0.8)
    else
        GameTooltip:AddLine("Cost: free", 0.8, 0.8, 0.8)
    end

    -- action hint keyed on derived state (skillTree's ShowNodeInfoTooltip pattern)
    if btn.state == "active" then
        if rank < maxRank then
            GameTooltip:AddLine("|cff00FF00Left-click to learn next rank|r", 1, 1, 1, true)
        end
        GameTooltip:AddLine("|cffAAAAAAShift-click to unlearn|r", 1, 1, 1, true)
    elseif btn.state == "ready" then
        GameTooltip:AddLine("|cff00FF00Left-click to learn|r", 1, 1, 1, true)
        if maxRank > 1 then
            GameTooltip:AddLine("|cffAAAAAACtrl-click to learn to max|r", 1, 1, 1, true)
        end
    elseif btn.state == "locked" then
        GameTooltip:AddLine("|cffFF8080Locked|r", 1, 1, 1, true)
    else -- nopoints
        GameTooltip:AddLine("|cffFFD200Not enough essence to learn yet|r", 1, 1, 1, true)
    end
    GameTooltip:Show()
end
