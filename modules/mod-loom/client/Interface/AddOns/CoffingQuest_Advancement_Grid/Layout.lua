-- CoffingQuest_Advancement_Grid :: Layout.lua  (Stage 2)
-- Pure node-grid math + ported L-shaped connection routing. No frames here.
--
-- Grid math is lifted verbatim from Ascension's CharacterAdvancement.lua SetTalents:
--   x = -58 - 26 + (Column-1)*52      (= -84 + (Column-1)*52)
--   y = yStarting + Row*44
-- node anchored TOP, offset (x, -y). CoffingQuest is classless, so we pin a single
-- yStarting (no IsDefaultClass branch) and drop the gates-debug shift entirely.
--
-- Routing is ported from Templates\CAConnectedNodes.lua: an L-shape (one corner)
-- chosen by trying horizontal-then-vertical first, then vertical-then-horizontal,
-- gated only by geometric collision checks against a FilledNodes[col][row] map.
-- The known Ascension bug (V-first horizontal sub-leg called BuildVertical*) is
-- FIXED here to BuildHorizontal*. No class / prereq gating — free-pick port.
--
-- 3.3.5 safe: plain functions on a global table, no mixins.

CQAdvLayout = CQAdvLayout or {}
local L = CQAdvLayout

-- ── grid constants (exact, from the STUDY) ───────────────────────────────────
L.X_ORIGIN  = -84    -- -58 - 26 ; -26 centers the columns under the essence text
L.COL_STEP  = 52     -- horizontal pitch
L.ROW_STEP  = 44     -- vertical pitch
L.Y_STARTING = 56    -- single classless top padding (Ascension's IsDefaultClass value)

-- Line grid is offset from the node grid by -6 in y, with a +4 added at anchor
-- time (net -2px vertical); same x. See DrawConnectedNodes in the source.
L.LINE_Y_BIAS   = -6
L.LINE_ANCHOR_Y = 4

-- NodePos(entry) -> column0, row, x, y
--   column0 is the 0-based column (Column-1); row is entry.Row (NOT decremented).
--   x,y are the TOP-anchored node offsets; anchor as ("TOP", parent, "TOP", x, -y).
function L.NodePos(entry)
    local column0 = (entry.Column or 1) - 1
    local row     = entry.Row or 0
    local x = L.X_ORIGIN + column0 * L.COL_STEP
    local y = L.Y_STARTING + row * L.ROW_STEP
    return column0, row, x, y
end

-- LinePos(column0, row) -> x, anchorY
--   x is the same as nodes; anchorY is what you pass as the y in
--   ("TOP", parent, "TOP", x, anchorY). Matches DrawConnectedNodes' (x, -y+4).
function L.LinePos(column0, row)
    local x = L.X_ORIGIN + column0 * L.COL_STEP
    local y = L.LINE_Y_BIAS + L.Y_STARTING + row * L.ROW_STEP
    return x, -y + L.LINE_ANCHOR_Y
end

-- ── canvas-bounds sizing (skillTree ComputeLayout convention) ────────────────
-- BuildFilled(entryList) -> filled, where filled[col0][row] = entry. This is the
-- collision/obstacle map the L-router walks, AND the placement index the renderer
-- uses. One pass so node placement and routing share identical cell keys.
function L.BuildFilled(entryList)
    local filled = {}
    for _, e in ipairs(entryList) do
        local c0, r = L.NodePos(e)
        filled[c0] = filled[c0] or {}
        filled[c0][r] = e
    end
    return filled
end

-- ComputeBounds(entryList) -> minX, maxX, minY, maxY (pixel extents of the grid).
-- Empty list yields all-zero. Mirrors skillTree.ComputeLayout's min/max scan; the
-- caller pads these to a canvas size so pan/zoom stays stable across categories
-- (the canvas never shrinks below the viewport — enforced by the caller).
function L.ComputeBounds(entryList)
    local minX, maxX, minY, maxY
    for _, e in ipairs(entryList) do
        local _, _, x, y = L.NodePos(e)
        if not minX or x < minX then minX = x end
        if not maxX or x > maxX then maxX = x end
        if not minY or y < minY then minY = y end
        if not maxY or y > maxY then maxY = y end
    end
    return minX or 0, maxX or 0, minY or 0, maxY or 0
end

-- ── collision checks (geometric only) ────────────────────────────────────────
-- CanMakeHorizontalConnection(filled, startCol, endCol, row): walk columns
-- STRICTLY BETWEEN start and end; false if any is occupied. Ported from
-- CAConnectedNodes.lua:115-149.
function L.CanMakeHorizontalConnection(filled, startCol, endCol, row)
    local step = (endCol > startCol) and 1 or -1
    local i = startCol + step
    while i ~= endCol do
        local colmap = filled[i]
        if colmap and colmap[row] then return false end
        i = i + step
    end
    return true
end

-- CanMakeVerticalConnection(filled, startRow, endRow, col): column-fixed analog.
function L.CanMakeVerticalConnection(filled, startRow, endRow, col)
    local colmap = filled[col]
    if not colmap then return true end
    local step = (endRow > startRow) and 1 or -1
    local r = startRow + step
    while r ~= endRow do
        if colmap[r] then return false end
        r = r + step
    end
    return true
end

-- ── L-route builders ─────────────────────────────────────────────────────────
-- Each emitted step-node carries a direction plus left/right/up/down booleans so
-- the branch renderer can pick straight vs corner atlases. The sub-leg writes the
-- perpendicular flag onto the PREVIOUS node to encode the bend (bl/tl/br/tr).
--
-- BuildHorizontal: emits one step per intermediate column. For the non-subnode
-- (first) leg numNodes = max(1, abs(end-start)-1); for a subnode leg it is
-- abs(end-start)-1 (may be 0). The 2-apart special case lights both side flags.
local function BuildHorizontal(order, isSubnode, startCol, endCol, last)
    local dir = (endCol > startCol) and "right" or "left"
    local span = math.abs(endCol - startCol)
    local numNodes = span - 1
    if not isSubnode then numNodes = math.max(1, numNodes) end

    -- encode the corner on the previous node (perpendicular leg start)
    if isSubnode and last then
        last.left  = last.left  or (dir == "left")
        last.right = last.right or (dir == "right")
    end

    local newLast = last
    for _ = 1, numNodes do
        -- a straight horizontal pass-through lights BOTH side stubs so adjacent
        -- segments read as continuous (the 2-apart full-length connector case).
        local node = { direction = dir, left = true, right = true, up = false, down = false }
        order[#order + 1] = node
        newLast = node
    end
    return newLast
end

local function BuildVertical(order, isSubnode, startRow, endRow, last)
    local dir = (endRow > startRow) and "down" or "up"
    local span = math.abs(endRow - startRow)
    local numNodes = span - 1
    if not isSubnode then numNodes = math.max(1, numNodes) end

    if isSubnode and last then
        last.up   = last.up   or (dir == "up")
        last.down = last.down or (dir == "down")
    end

    local newLast = last
    for _ = 1, numNodes do
        local node = { direction = dir, left = false, right = false, up = false, down = false }
        node.up = true; node.down = true
        order[#order + 1] = node
        newLast = node
    end
    return newLast
end

L.BuildHorizontalConnectionOrder = BuildHorizontal
L.BuildVerticalConnectionOrder   = BuildVertical

-- GetConnectionOrder(filled, sc, sr, ec, er) -> order|false
-- Try H-first L-route; else V-first L-route; else false (no clean 1-corner path).
-- Ported from CAConnectedNodes.lua:151-192 with the V-first horizontal sub-leg
-- bug FIXED (uses BuildHorizontal, not BuildVertical).
function L.GetConnectionOrder(filled, sc, sr, ec, er)
    local needH = (sc ~= ec)
    local needV = (sr ~= er)
    if not needH and not needV then return false end

    -- H-first
    if needH and L.CanMakeHorizontalConnection(filled, sc, ec, sr) then
        local order = {}
        local last = BuildHorizontal(order, false, sc, ec, nil)
        local stillV = needV
        if stillV and L.CanMakeVerticalConnection(filled, sr, er, ec) then
            stillV = false
            BuildVertical(order, true, sr, er, last)
        end
        if not stillV then return order end
        -- H worked but V leg blocked: fall through to try V-first.
    end

    -- V-first
    if needV and L.CanMakeVerticalConnection(filled, sr, er, sc) then
        local order = {}
        local last = BuildVertical(order, false, sr, er, nil)
        local stillH = needH
        if stillH and L.CanMakeHorizontalConnection(filled, sc, ec, er) then
            stillH = false
            BuildHorizontal(order, true, sc, ec, last)   -- FIXED: was BuildVertical in source
        end
        if not stillH then return order end
    end

    return false
end
