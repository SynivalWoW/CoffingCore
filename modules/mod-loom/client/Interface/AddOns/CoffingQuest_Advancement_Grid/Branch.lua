-- CoffingQuest_Advancement_Grid :: Branch.lua  (Stage 2)
-- Draws a connection between two node positions.
--
-- Two renderers share this file:
--  (1) CQAdvBranch.NewLine / ConfigureLine / HideLine — the reusable rotated
--      WHITE8x8 segment lifted verbatim from skillTree.lua's linkPool (length =
--      euclidean distance set as texture WIDTH, angle = atan2(dy,dx) fed to a
--      Rotation animation, since 3.3.5 textures cannot be statically rotated).
--      This is what Grid.lua uses to draw the provisional link set node->node.
--  (2) CQAdvBranch.NewSegment / SetSegmentAtlas — a pooled texture skinned with
--      the bundled talentbranch atlases (horizontal/vertical/corners/arrows) via
--      CQAdv_SetAtlas, for the L-shaped step rendering from Layout.GetConnectionOrder.
--
-- 3.3.5 rules: no CreateLine, no SetAtlas (only CQAdv_SetAtlas), no retail mixins.

CQAdvBranch = CQAdvBranch or {}
local B = CQAdvBranch

-- ── (1) rotated WHITE8x8 line (skillTree.lua:2113-2170, verbatim math) ─────────

-- Shared OnUpdate fallback: force a line visible once its rotate-in animation
-- should have completed (the animation's OnFinished can be missed after alt-tab).
local function LineDriverOnUpdate(self, elapsed)
    elapsed = math.min(elapsed, 0.1)
    self.elapsed = self.elapsed + elapsed
    if self.elapsed >= self.animDuration + 0.1 then
        if self.tex:GetAlpha() < 1 then self.tex:SetAlpha(1) end
        self:SetScript("OnUpdate", nil)
        self:Hide()
    end
end

-- NewLine(canvas) -> entry { tex, ag, rot, driver }
-- A bare, reusable link entry: texture + rotation animation + driver frame.
function B.NewLine(canvas)
    local tex = canvas:CreateTexture(nil, "BACKGROUND")
    tex:SetTexture("Interface\\Buttons\\WHITE8x8")
    tex:SetBlendMode("BLEND")
    local ag = tex:CreateAnimationGroup()
    local rot = ag:CreateAnimation("Rotation")
    rot:SetOrder(1)
    rot:SetOrigin("CENTER", 0, 0)
    rot:SetEndDelay(999999) -- hold the final rotated state indefinitely
    ag:SetLooping("NONE")
    rot:SetScript("OnFinished", function() tex:SetAlpha(1) end)
    local driver = CreateFrame("Frame")
    driver.tex = tex
    return { tex = tex, ag = ag, rot = rot, driver = driver, canvas = canvas }
end

-- ConfigureLine(entry, x1,y1, x2,y2, thickness, duration) -> bool
-- (Re)aim along x1,y1 -> x2,y2 and replay the draw-in. ag:Stop() reverts the
-- texture to its un-rotated base so the next Play rotates from scratch. The
-- CENTER is anchored at the segment midpoint relative to canvas TOPLEFT (the
-- same TOPLEFT-relative, downward-negative y space the node offsets live in).
-- Returns false for a degenerate (zero-length) link.
function B.ConfigureLine(entry, x1, y1, x2, y2, thickness, duration)
    local dx, dy = x2 - x1, y2 - y1
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist < 1 then return false end
    local animDuration = duration or 1
    local tex, ag, rot, driver = entry.tex, entry.ag, entry.rot, entry.driver

    ag:Stop()
    tex:SetSize(dist, thickness or 2)
    tex:ClearAllPoints()
    tex:SetPoint("CENTER", entry.canvas, "TOPLEFT", (x1 + x2) / 2, (y1 + y2) / 2)
    tex:SetAlpha(0)
    tex:Show()

    rot:SetDegrees(math.deg(math.atan2(dy, dx)))
    rot:SetDuration(animDuration)

    driver.elapsed = 0
    driver.animDuration = animDuration
    driver.tex = tex
    driver:Show()
    driver:SetScript("OnUpdate", LineDriverOnUpdate)

    ag:Play()
    return true
end

-- ConfigureLineTop(entry, x1,y1, x2,y2, thickness, duration) -> bool
-- Same as ConfigureLine but anchors the segment CENTER relative to canvas TOP
-- (matching the TOP-anchored node grid). Here y values are in NODE space (grow
-- downward, positive); we negate them so the line lands at the node centers.
-- Pass node x (symmetric around 0) and node y (positive, top-down) for both ends.
function B.ConfigureLineTop(entry, x1, y1, x2, y2, thickness, duration)
    local dx, dy = x2 - x1, y2 - y1
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist < 1 then return false end
    local animDuration = duration or 1
    local tex, ag, rot, driver = entry.tex, entry.ag, entry.rot, entry.driver

    ag:Stop()
    tex:SetSize(dist, thickness or 2)
    tex:ClearAllPoints()
    -- midpoint anchored to canvas TOP; node y is top-down so negate for the anchor
    tex:SetPoint("CENTER", entry.canvas, "TOP", (x1 + x2) / 2, -(y1 + y2) / 2)
    tex:SetAlpha(0)
    tex:Show()

    -- angle in screen space: y axis points UP for the anchor, so use -dy
    rot:SetDegrees(math.deg(math.atan2(-dy, dx)))
    rot:SetDuration(animDuration)

    driver.elapsed = 0
    driver.animDuration = animDuration
    driver.tex = tex
    driver:Show()
    driver:SetScript("OnUpdate", LineDriverOnUpdate)

    ag:Play()
    return true
end

-- HideLine(entry): release a line entry (mirror of skillTree.lua HideLineEntry).
function B.HideLine(entry)
    if not entry then return end
    entry.ag:Stop()
    entry.tex:Hide()
    entry.driver:SetScript("OnUpdate", nil)
    entry.driver:Hide()
end

-- ── (2) atlas-skinned branch segment (talentbranch sheets via CQAdv_SetAtlas) ──
-- A pooled Texture on a parent frame, ready to be skinned with a talentbranch
-- atlas and anchored at a grid cell. Segments are drawn at "BACKGROUND" so they
-- sit under node buttons (which are children of the same canvas / ARTWORK+).
function B.NewSegment(canvas)
    local tex = canvas:CreateTexture(nil, "BACKGROUND")
    tex.canvas = canvas
    return tex
end

-- SegmentAtlasFor(node, disabled) -> atlas name for an L-route step node.
-- node carries direction + left/right/up/down booleans (from Layout builders).
-- A node with BOTH a horizontal and a vertical flag is a corner; pick bl/tl/br/tr.
-- Otherwise it is a straight horizontal or vertical run. Pass disabled=true to get
-- the dimmed "-disabled" TalentBranch variant (used when a step connects toward a
-- not-yet-learned node); enabled by default for the free-pick port.
function B.SegmentAtlasFor(node, disabled)
    local suffix = disabled and "-disabled" or ""
    local h = node.left or node.right
    local v = node.up or node.down
    local name
    if h and v then
        -- corner: choose by which sides are lit
        local left  = node.left
        local up    = node.up
        if left and up        then name = "ui-talentbranch-tl"
        elseif left           then name = "ui-talentbranch-bl"
        elseif up             then name = "ui-talentbranch-tr"
        else                       name = "ui-talentbranch-br" end
    elseif v then
        name = "!ui-talentbranch-vertical"
    else
        name = "_ui-talentbranch-horizontal"
    end
    return name .. suffix
end

-- SetSegmentAtlas(tex, atlasName, x, anchorY, w, h): skin + place a segment.
-- Anchored ("TOP", canvas, "TOP", x, anchorY) like Ascension's branch frames.
function B.SetSegmentAtlas(tex, atlasName, x, anchorY, w, h)
    local e = CQAdv_SetAtlas(tex, atlasName)
    tex:ClearAllPoints()
    tex:SetPoint("CENTER", tex.canvas, "TOP", x, anchorY)
    -- Fall back to the atlas' native size if no explicit size given.
    local tw = w or (e and e.w) or 12
    local th = h or (e and e.h) or 12
    tex:SetSize(tw, th)
    tex:Show()
    return e
end

-- Arrowhead atlas for an end-node direction (cosmetic; optional for Grid use).
-- Pass disabled=true for the dimmed "-disabled" arrow variant.
function B.ArrowAtlasFor(direction, disabled)
    local suffix = disabled and "-disabled" or ""
    if direction == "left"  then return "ui-talentbranch-arrow-left"  .. suffix end
    if direction == "right" then return "ui-talentbranch-arrow-right" .. suffix end
    if direction == "up"    then return "ui-talentbranch-arrow-up"    .. suffix end
    return "ui-talentbranch-arrow-down" .. suffix
end
