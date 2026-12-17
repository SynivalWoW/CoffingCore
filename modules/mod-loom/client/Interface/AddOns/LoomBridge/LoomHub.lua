local hub, current, selected, tree, branch
local views, tabs = {}, {}
local board, boardDiag, pairing, loot
local secondarySpec
local sourceClass, pageKind, pageIndex, pageTotal, specFilter = nil, 1, 0, 0, 0
local catalogNonce, awaitingPage, renderedPage, buying, buyingKey, buyingAt = 0
local secondaryBoard, secondaryBoardNonce, secondarySelected
local secondaryMode, secondaryLane = "list", 0
local constellation, constellationNonce, constellationSelected
local constellationZoom, constellationPanX, constellationPanY = 0.6, 0, 0
local constellationBuying, constellationOwner
local CONSTELLATION_SCALE = 0.85
local CONSTELLATION_FIT_ZOOM = 0.1
local reasons
local zoom, panX, panY = 1, 0, 0
local pending

local themes = {
    Classic = {0.09, 0.08, 0.08, 0.98, 0.68, 0.60, 0.44},
    Material = {0.08, 0.10, 0.13, 0.98, 0.63, 0.44, 0.24},
    Cognac = {0.15, 0.09, 0.07, 0.97, 0.88, 0.57, 0.27},
}

function LoomApplyTheme(frame)
    local color = themes[LoomHubTheme] or themes.Classic
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 24, insets = {left = 5, right = 5, top = 5, bottom = 5},
    })
    frame:SetBackdropColor(color[1], color[2], color[3], color[4])
    frame:SetBackdropBorderColor(color[5], color[6], color[7], 1)
end

local function tabFields(value, count)
    local fields = {}
    for field in (value .. "\t"):gmatch("([^\t]*)\t") do fields[#fields + 1] = field end
    if #fields == count then return fields end
end

local function amount(value, limit)
    if not value or not value:match("^%d+$") then return end
    local n = tonumber(value)
    if n and n <= limit then return n end
end

local function fieldCount(value)
    local count = 0
    for _ in (value .. "\t"):gmatch("([^\t]*)\t") do count = count + 1 end
    return count
end

local function short(value)
    if value == nil then return "nil" end
    value = tostring(value)
    if #value > 20 then value = value:sub(1, 17) .. "..." end
    return "'" .. value .. "'"
end

local function decodeBoard(body)
    if type(body) ~= "string" or body == "" then
        return nil, "empty snapshot"
    end
    local head, lines = body:match("^([^\n]+)\n?(.*)$")
    local rowCount = 0
    if lines then
        for _ in lines:gmatch("[^\n]+") do rowCount = rowCount + 1 end
    end
    local prefix = string.format("%d B, %d rows", #body, rowCount)
    local function fail(reason)
        return nil, prefix .. ": " .. reason
    end
    if not head then return fail("no header line") end
    head = head:gsub("\r$", "")
    lines = lines or ""
    local version = head:match("^(%d+)\t")
    if not version then return fail("header has no version") end
    if version ~= "2" and version ~= "3" then
        return fail("unsupported snapshot v" .. version)
    end
    local want = version == "2" and 5 or 10
    local f = tabFields(head, want)
    if not f then
        return fail(string.format("v%s header has %d fields, want %d",
            version, fieldCount(head), want))
    end
    local selected, primary, secondary, mode, balance, active, unlocked
    local secondaryLevel, secondaryMax
    if version == "2" then
        local legacySelected = amount(f[2], 32)
        if not legacySelected or legacySelected == 0 then
            return fail("v2 selected " .. short(f[2]) .. " not 1..32")
        end
        if not f[3]:match("^[01]$") then
            return fail("v2 mode " .. short(f[3]) .. " not 0/1")
        end
        if not f[4]:match("^%d+$") then
            return fail("v2 balance " .. short(f[4]) .. " not digits")
        end
        if not amount(f[5], 32) then
            return fail("v2 active " .. short(f[5]) .. " not 0..32")
        end
        selected, primary, secondary = tonumber(f[2]), tonumber(f[2]), 0
        mode, balance, active, unlocked = f[3], f[4], tonumber(f[5]), true
        secondaryLevel, secondaryMax = 0, 0
    else
        selected = amount(f[2], 32)
        if not selected or selected == 0 then
            return fail("v3 selected " .. short(f[2]) .. " not 1..32")
        end
        primary = amount(f[3], 32)
        if not primary or primary == 0 then
            return fail("v3 primary " .. short(f[3]) .. " not 1..32")
        end
        secondary = amount(f[4], 32)
        if not secondary then
            return fail("v3 secondary " .. short(f[4]) .. " not 0..32")
        end
        if not f[5]:match("^[01]$") then
            return fail("v3 mode " .. short(f[5]) .. " not 0/1")
        end
        if not f[6]:match("^%d+$") then
            return fail("v3 balance " .. short(f[6]) .. " not digits")
        end
        active = amount(f[7], 32)
        if not active then
            return fail("v3 active " .. short(f[7]) .. " not 0..32")
        end
        if not f[8]:match("^[01]$") then
            return fail("v3 unlocked " .. short(f[8]) .. " not 0/1")
        end
        secondaryLevel = amount(f[9], 255)
        if not secondaryLevel then
            return fail("v3 secondary level " .. short(f[9]) .. " not 0..255")
        end
        secondaryMax = amount(f[10], 255)
        if not secondaryMax then
            return fail("v3 secondary max " .. short(f[10]) .. " not 0..255")
        end
        mode, balance, unlocked = f[5], f[6], f[8] == "1"
        if selected ~= primary and (secondary == 0 or selected ~= secondary) then
            return fail("v3 selected " .. selected .. " is neither primary " .. primary
                .. " nor secondary " .. secondary)
        end
        if secondary ~= 0 and secondary == primary then
            return fail("v3 secondary equals primary (" .. secondary .. ")")
        end
    end
    local data = {version=tonumber(version), bytes=#body, rows=rowCount, nodeCount=0,
        selected=selected, primary=primary, secondary=secondary, balance=balance, mode=mode,
        active=active, unlocked=unlocked, secondaryLevel=secondaryLevel, secondaryMax=secondaryMax,
        groups={{}, {}}, nodes={}}
    local lineNo = 0
    for rawLine in lines:gmatch("[^\n]+") do
        lineNo = lineNo + 1
        local line = rawLine:gsub("\r$", "")
        local n = tabFields(line, 13)
        if not n then
            return fail(string.format("node row %d has %d fields, want 13",
                lineNo, fieldCount(line)))
        end
        local id = amount(n[1], 4294967295)
        if not id or id == 0 then
            return fail(string.format("node row %d id %s not 1..4294967295",
                lineNo, short(n[1])))
        end
        if data.nodes[id] then
            return fail(string.format("node row %d duplicates id %d", lineNo, id))
        end
        local kind = amount(n[2], 2)
        if not kind or kind == 0 then
            return fail(string.format("node row %d tree %s not 1..2", lineNo, short(n[2])))
        end
        local group = amount(n[3], 32)
        if not group then
            return fail(string.format("node row %d branch %s not 0..32", lineNo, short(n[3])))
        end
        local parent = amount(n[4], 4294967295)
        if not parent then
            return fail(string.format("node row %d parent %s not 0..4294967295",
                lineNo, short(n[4])))
        end
        if id < selected * 100 + 1 or id > selected * 100 + 32 then
            return fail(string.format("node row %d id %d outside class range %d..%d",
                lineNo, id, selected * 100 + 1, selected * 100 + 32))
        end
        if parent ~= 0 and (parent < selected * 100 + 1 or parent > selected * 100 + 32) then
            return fail(string.format("node row %d parent %d outside class range", lineNo, parent))
        end
        local x, y = tonumber(n[5]), tonumber(n[6])
        if not x or not y or math.abs(x) > 10000 or math.abs(y) > 10000 then
            return fail(string.format("node row %d coords %s/%s", lineNo, short(n[5]), short(n[6])))
        end
        local rank = amount(n[7], 1000)
        if not rank then
            return fail(string.format("node row %d rank %s not 0..1000", lineNo, short(n[7])))
        end
        local maxRank = amount(n[8], 26)
        if not maxRank then
            return fail(string.format("node row %d max rank %s not 0..26", lineNo, short(n[8])))
        end
        if maxRank > 0 and rank > maxRank then
            return fail(string.format("node row %d rank %d > max %d", lineNo, rank, maxRank))
        end
        if not n[9]:match("^%d+$") then
            return fail(string.format("node row %d cost %s not digits", lineNo, short(n[9])))
        end
        if n[10] == "" then
            return fail(string.format("node row %d id %d has empty state", lineNo, id))
        end
        if n[11] == "" then
            return fail(string.format("node row %d id %d has empty name", lineNo, id))
        end
        if n[13] == "" then
            return fail(string.format("node row %d id %d has empty icon", lineNo, id))
        end
        local node = {id = id, tree = kind, branch = group, parent = parent, x = x, y = y,
            rank = rank, maxRank = maxRank, cost = n[9], state = n[10], name = n[11],
            description = n[12], icon = n[13]}
        data.nodes[id] = node
        data.nodeCount = data.nodeCount + 1
        local list = data.groups[kind][group] or {}
        data.groups[kind][group] = list
        list[#list + 1] = node
    end
    if data.nodeCount == 0 then return fail("snapshot has 0 node rows") end
    return data
end

local decodeSecondaryBoard = LoomBoardWire.DecodeSecondaryBoard

local function decodePairing(body)
    local head, lines = body:match("^([^\n]+)\n?(.*)$")
    local f = head and tabFields(head, 4)
    if not f or f[1] ~= "1" or not amount(f[2], 32) or not amount(f[3], 32)
        or not f[4]:match("^%d+$") then return end
    local data = { primary = tonumber(f[2]), secondary = tonumber(f[3]), revision = f[4], choices = {} }
    for line in lines:gmatch("[^\n]+") do
        local id, name = line:match("^(%d+)\t([^\t]+)$")
        id = amount(id, 32)
        if not id or id == 0 or data.choices[id] then return end
        data.choices[id] = name
    end
    return data
end

local function textAt(parent, x, y, template)
    local font = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    font:SetPoint("TOPLEFT", x, y)
    font:SetJustifyH("LEFT")
    return font
end

local function buttonAt(parent, label, x, y, width, click)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 23)
    button:SetPoint("TOPLEFT", x, y)
    button:SetText(label)
    button:SetScript("OnClick", click)
    return button
end

local function dropdownAt(parent, name, x, y, width)
    -- SharedXML's dropdown helpers concatenate frame:GetName(); an unnamed
    -- template frame throws inside SetWidth and again inside
    -- ToggleDropDownMenu, so every dropdown needs a global name.
    local control = CreateFrame("Frame", name, parent, "UIDropDownMenuTemplate")
    control:SetPoint("TOPLEFT", x, y)
    UIDropDownMenu_SetWidth(control, width)
    return control
end

local function panelAt(parent, x, y, width, height)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", x, y)
    frame:SetSize(width, height)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 12, insets = {left = 3, right = 3, top = 3, bottom = 3},
    })
    frame:SetBackdropColor(0.01, 0.01, 0.015, 0.42)
    frame:SetBackdropBorderColor(0.38, 0.32, 0.23, 0.9)
    return frame
end

local function modal(title, text, accept)
    local key = "LOOM_HUB_CONFIRM"
    StaticPopupDialogs[key] = {
        text = title .. "\n" .. text, button1 = ACCEPT, button2 = CANCEL,
        OnAccept = accept, timeout = 0, whileDead = true, hideOnEscape = true,
    }
    StaticPopup_Show(key)
end

local function clear(pool)
    for _, item in pairs(pool) do item:Hide() end
end

local function groupName(kind, value)
    local list = board and board.groups[kind] and board.groups[kind][value]
    if not list then return nil end
    for _, n in ipairs(list) do
        local parent = n.parent ~= 0 and board.nodes[n.parent] or nil
        -- Gate nodes carry the server's board title (class + wing).
        if n.name ~= "" and (n.parent == 0 or (parent and parent.tree ~= kind)) then return n.name end
    end
    for _, n in ipairs(list) do
        if n.name ~= "" then return n.name end
    end
    return "Board " .. value
end


local function boardUnavailableText()
    return "Board data unavailable.\n" .. (boardDiag or "unknown decode failure")
        .. "\nPress Refresh to request a new snapshot. /loomdiag prints this line."
end

local boardRequestAt
local boardWatch = CreateFrame("Frame")
boardWatch:SetSize(1, 1)
boardWatch:Hide()
boardWatch:SetScript("OnUpdate", function(self, elapsed)
    self.elapsed = (self.elapsed or 0) + elapsed
    if self.elapsed < 10 then return end
    self:Hide()
    if not boardRequestAt then return end
    boardRequestAt = nil
    if board then return end
    boardDiag = "no 2960 response after 10s"
    local view = views.paragon
    if view and view.notice then
        view.notice:SetText(boardUnavailableText())
        view.notice:Show()
    end
end)

local function requestBoard(which)
    boardDiag = nil
    boardRequestAt = nil
    local view = views.paragon
    if view and view.notice and not board then
        view.notice:SetText("Waiting for board data...")
        view.notice:Show()
    end
    if not LoomBridge.send(2960, which) then
        boardDiag = "2960 request could not be sent"
        if view and view.notice then
            if board then
                if view.result then view.result:SetText(boardDiag) end
            else
                view.notice:SetText(boardUnavailableText())
                view.notice:Show()
            end
        end
        return false
    end
    boardRequestAt = GetTime()
    boardWatch.elapsed = 0
    boardWatch:Show()
    return true
end

local function renderBoard()
    local view = views.paragon
    if not view or not view.canvas or not view.buy or not view.notice
        or not view.detailIcon or not view.detailName or not view.detailBody then return end
    clear(view.nodes)
    clear(view.edges)
    view.buy:Disable()
    view.detailIcon:Hide()
    view.detailName:SetText("Choose a node")
    view.detailState:SetText("")
    view.detailBody:SetText("Click a node to inspect its cost, prerequisites and effect.")
    if not board then
        if boardDiag then
            view.notice:SetText(boardUnavailableText())
            view.notice:Show()
        end
        return
    end
    view.notice:Hide()
    local viewing = board.selected == board.primary and "Primary board" or "Secondary board"
    local lock = not board.unlocked and "   |cffff7a5cParagon locked: both classes must be at maximum level|r" or ""
    view.summary:SetText("Loom Threads (" .. (board.mode == "1" and "account" or "character") .. "): "
        .. board.balance .. "   |   " .. viewing .. lock)
    view.primaryBoard:SetEnabled(board.selected ~= board.primary)
    view.secondaryBoard:SetText(board.secondary ~= 0 and "Secondary board" or "Secondary (none)")
    view.secondaryBoard:SetEnabled(board.secondary ~= 0 and board.selected ~= board.secondary)
    local groups = board.groups[tree] or {}
    if branch == nil or not groups[branch] then
        branch = nil
        for value = 0, 32 do
            if groups[value] then branch = value; break end
        end
    end
    UIDropDownMenu_SetText(view.systemDD, tree == 2 and "Ascendance" or "Paragon")
    local boardName = branch and groupName(tree, branch)
    if boardName and tree == 2 and board.active == branch then boardName = boardName .. " *" end
    UIDropDownMenu_SetText(view.boardDD, boardName or "Boards")
    local list = branch and groups[branch] or nil
    if not list or #list == 0 then
        view.notice:SetText(tree == 2 and "No Ascendance board is available for this class."
            or "No Paragon board is available for this class.")
        view.notice:Show()
        return
    end
    local minX, maxX, minY, maxY = list[1].x, list[1].x, list[1].y, list[1].y
    for _, n in ipairs(list) do
        minX, maxX = math.min(minX, n.x), math.max(maxX, n.x)
        minY, maxY = math.min(minY, n.y), math.max(maxY, n.y)
    end
    local cw, ch = view.canvas:GetWidth(), view.canvas:GetHeight()
    local spanX, spanY = math.max(1, maxX - minX), math.max(1, maxY - minY)
    local spacing = math.min(140, (cw - 68) / spanX, (ch - 60) / spanY) * zoom
    local originX = 34 + ((cw - 68) - spanX * spacing) / 2 + panX
    local originY = 30 + ((ch - 60) - spanY * spacing) / 2 + panY
    local function position(node)
        return originX + (node.x - minX) * spacing, originY + (node.y - minY) * spacing
    end
    local function edge(index, x, y, width, height, active)
        local t = view.edges[index]
        if not t then
            t = view.canvas:CreateTexture(nil, "BACKGROUND")
            t:SetTexture("Interface\\Buttons\\WHITE8X8")
            view.edges[index] = t
        end
        t:SetVertexColor(active and 0.92 or 0.26, active and 0.72 or 0.25, active and 0.34 or 0.23, 1)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", x, -y)
        t:SetSize(math.max(width, 2), math.max(height, 2))
        t:Show()
    end
    for i, n in ipairs(list) do
        local x, y = position(n)
        local parent = board.nodes[n.parent]
        if parent and parent.tree == tree and parent.branch == branch then
            local px, py = position(parent)
            edge(i * 2 - 1, math.min(x, px), y, math.abs(x - px), 2, parent.rank > 0)
            edge(i * 2, px, math.min(y, py), 2, math.abs(y - py), parent.rank > 0)
        end
        local b = view.nodes[i]
        if not b then
            b = CreateFrame("Button", nil, view.canvas)
            b:SetSize(42, 42)
            b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
            local highlight = b:GetHighlightTexture()
            if highlight then highlight:SetAlpha(0.35) end
            b.icon = b:CreateTexture(nil, "ARTWORK")
            -- The native action-button proportion is a 64px quickslot ring
            -- around a 37px icon. A 36px icon on the old 56px ring crossed
            -- the inner edge; 64/34 keeps the art inside the ring.
            b.icon:SetPoint("TOPLEFT", 4, -4)
            b.icon:SetPoint("BOTTOMRIGHT", -4, 4)
            b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            b.border = b:CreateTexture(nil, "OVERLAY")
            b.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
            b.border:SetPoint("CENTER")
            b.border:SetSize(64, 64)
            b.selected = b:CreateTexture(nil, "OVERLAY")
            b.selected:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
            b.selected:SetVertexColor(1, 0.82, 0.32)
            b.selected:SetBlendMode("ADD")
            b.selected:SetAllPoints()
            b.selected:SetAlpha(0)
            b.count = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            b.count:SetPoint("BOTTOM", 0, 7)
            b.count:SetShadowOffset(1, -1)
            b:SetScript("OnClick", function(self) selected = self.node.id; renderBoard() end)
            b:SetScript("OnEnter", function(self)
                local node = self.node
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(node.name ~= "" and node.name or "Board gate")
                GameTooltip:AddLine(node.description ~= "" and node.description or "Opens this board.", 1, 1, 1, true)
                GameTooltip:AddLine((node.maxRank == 0 and ("Rank " .. node.rank .. " (endless)")
                    or ("Rank " .. node.rank .. "/" .. node.maxRank)) .. "   |   " .. node.cost .. " Loom Threads",
                    0.75, 0.75, 0.75)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            view.nodes[i] = b
        end
        b.node = n
        b:ClearAllPoints()
        b:SetPoint("CENTER", view.canvas, "TOPLEFT", x, -y)
        b.icon:SetTexture(n.icon)
        b.icon:SetDesaturated(n.state ~= "ready" and n.rank == 0)
        b.count:SetText(n.maxRank == 0 and tostring(n.rank) or (n.rank .. "/" .. n.maxRank))
        b.selected:SetAlpha(selected == n.id and 0.4 or 0)
        b:Show()
    end
    local node = board.nodes[selected]
    if node and node.tree == tree and node.branch == branch then
        local reasons = {ready = "Available", funds = "Insufficient Loom Threads", level = "Level requirement",
            prerequisite = "Requires a connected node", branch = "Another Ascendance is active",
            capped = "Maximum rank", boards = "Five-board character limit reached"}
        local ready = node.state == "ready"
        view.detailIcon:SetTexture(node.icon)
        view.detailIcon:Show()
        view.detailName:SetText(node.name ~= "" and node.name or "Board gate")
        view.detailState:SetText(reasons[node.state] or node.state)
        view.detailState:SetTextColor(ready and 0.55 or 0.87, ready and 0.94 or 0.52, ready and 0.55 or 0.36)
        local rank = node.maxRank == 0 and ("Rank " .. node.rank .. "   |   Endless")
            or ("Rank " .. node.rank .. "/" .. node.maxRank)
        local cost = node.state == "capped" and "Maximum rank" or ("Next rank: " .. node.cost .. " Loom Threads")
        local requirement = not board.unlocked and ("\n\nBoth classes must be at maximum level to allocate Paragon ranks."
            .. "\nPrimary: " .. UnitLevel("player") .. "   Secondary: " .. board.secondaryLevel
            .. "/" .. board.secondaryMax) or ""
        view.detailBody:SetText((node.description ~= "" and node.description or "This gate opens the board.")
            .. "\n\n" .. rank .. "\n" .. cost .. requirement)
        view.buy:SetEnabled(ready and board.unlocked and not pending)
    end
end

local function initSystemMenu(self, level)
    for i, label in ipairs({"Paragon", "Ascendance"}) do
        UIDropDownMenu_AddButton({
            text = label,
            checked = tree == i,
            func = function()
                CloseDropDownMenus()
                if tree ~= i then
                    tree, branch, selected, zoom, panX, panY = i, nil, nil, 1, 0, 0
                    renderBoard()
                end
            end,
        })
    end
end

local function initBoardMenu(self, level)
    local groups = board and board.groups[tree]
    local index = 0
    if groups then
        for value = 0, 32 do
            local name = groupName(tree, value)
            if name then
                local kind = value
                index = index + 1
                if tree == 2 and board.active == value then name = name .. " *" end
                UIDropDownMenu_AddButton({
                    text = name,
                    checked = branch == value,
                    func = function()
                        CloseDropDownMenus()
                        branch, selected, zoom, panX, panY = kind, nil, 1, 0, 0
                        renderBoard()
                    end,
                })
            end
        end
    end
    if index == 0 then
        UIDropDownMenu_AddButton({text = "No boards", isTitle = true, notCheckable = true, disabled = true})
    end
end

local function buildBoard(view)
    view.nodes, view.edges = {}, {}
    view.summary = textAt(view, 14, -38, "GameFontHighlightSmall")
    view.summary:SetText("Waiting for board data...")
    view.primaryBoard = buttonAt(view, "Primary board", 14, -10, 118, function()
        branch, selected, zoom, panX, panY = nil, nil, 1, 0, 0
        requestBoard("p")
    end)
    view.secondaryBoard = buttonAt(view, "Secondary board", 140, -10, 132, function()
        branch, selected, zoom, panX, panY = nil, nil, 1, 0, 0
        requestBoard("s")
    end)
    view.systemDD = dropdownAt(view, "LoomHubParagonSystemDropdown", 282, -4, 116)
    UIDropDownMenu_Initialize(view.systemDD, initSystemMenu)
    view.boardDD = dropdownAt(view, "LoomHubParagonBoardDropdown", 468, -4, 236)
    UIDropDownMenu_Initialize(view.boardDD, initBoardMenu)
    UIDropDownMenu_SetText(view.systemDD, "Paragon")
    UIDropDownMenu_SetText(view.boardDD, "Boards")
    tree = 1

    local boardPanel = panelAt(view, 14, -62, 704, 430)
    local detailPanel = panelAt(view, 730, -62, 256, 430)
    local viewport = CreateFrame("ScrollFrame", nil, boardPanel)
    viewport:SetPoint("TOPLEFT", 10, -10)
    viewport:SetSize(684, 410)
    view.canvas = CreateFrame("Frame", nil, viewport)
    view.canvas:SetSize(684, 410)
    viewport:SetScrollChild(view.canvas)
    viewport:EnableMouse(true)
    viewport:EnableMouseWheel(true)
    viewport:SetScript("OnMouseWheel", function(_, delta)
        zoom = math.min(3, math.max(0.55, zoom + delta * 0.12))
        renderBoard()
    end)
    viewport:SetScript("OnMouseDown", function(self)
        self.lastX, self.lastY = GetCursorPosition()
        self:SetScript("OnUpdate", function(scroller)
            if not IsMouseButtonDown("LeftButton") then scroller:SetScript("OnUpdate", nil); return end
            local x, y = GetCursorPosition()
            local scale = scroller:GetEffectiveScale()
            panX = math.max(-2000, math.min(2000, panX + (x - scroller.lastX) / scale))
            panY = math.max(-2000, math.min(2000, panY - (y - scroller.lastY) / scale))
            scroller.lastX, scroller.lastY = x, y
            renderBoard()
        end)
    end)
    view.notice = view.canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    view.notice:SetPoint("CENTER", view.canvas, "CENTER", 0, 0)
    view.notice:SetWidth(620)
    view.notice:SetWordWrap(true)
    view.notice:SetJustifyH("CENTER")
    view.notice:SetText("Waiting for board data...")

    view.detailIcon = detailPanel:CreateTexture(nil, "ARTWORK")
    view.detailIcon:SetPoint("TOPLEFT", 14, -14)
    view.detailIcon:SetSize(44, 44)
    view.detailIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    view.detailIcon:Hide()
    view.detailName = textAt(detailPanel, 68, -18, "GameFontNormal")
    view.detailName:SetWidth(174)
    view.detailName:SetWordWrap(true)
    view.detailState = textAt(detailPanel, 68, -44, "GameFontNormalSmall")
    view.detailState:SetWidth(174)
    view.detailBody = textAt(detailPanel, 14, -76)
    view.detailBody:SetWidth(228)
    view.detailBody:SetWordWrap(true)
    view.buy = buttonAt(detailPanel, "Allocate Rank", 14, -390, 228, function()
        local node = board and board.nodes[selected]
        if not node or node.state ~= "ready" or pending then return end
        local warning = node.tree == 2 and board.active == 0
            and "\nThis chooses your only Ascendance. Switching is not supported." or ""
        modal(node.name ~= "" and node.name or "Board gate", "Spend " .. node.cost .. " Loom Threads?" .. warning, function()
            if pending then return end
            local op = string.format("%08x%08x%08x%08x", math.random(0, 0x7fffffff), math.random(0, 0x7fffffff),
                math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
            if LoomBridge.send(2961, "buy\t" .. node.id .. "\t" .. node.rank .. "\t" .. op) then
                pending = true
                view.buy:Disable()
            end
        end)
    end)
    view.buy:SetHeight(26)

    buttonAt(view, "Reset View", 14, -506, 104, function() zoom, panX, panY = 1, 0, 0; renderBoard() end)
    buttonAt(view, "Refresh", 126, -506, 104, function()
        local which = board and board.secondary ~= 0 and board.selected == board.secondary and "s" or "p"
        requestBoard(which)
    end)
    local hint = textAt(view, 246, -510, "GameFontNormalSmall")
    hint:SetText("Drag to pan   |   Mouse wheel to zoom")
    hint:SetTextColor(0.58, 0.58, 0.58)
    view.result = textAt(view, 540, -510)
    view.result:SetWidth(440)
    view.result:SetJustifyH("RIGHT")
end

local classConstellationColors = {
    [0] = {0.92, 0.74, 0.32}, [1] = {0.78, 0.61, 0.43}, [2] = {0.96, 0.55, 0.73},
    [3] = {0.67, 0.83, 0.45}, [4] = {1.00, 0.96, 0.41}, [5] = {1.00, 1.00, 1.00},
    [6] = {0.77, 0.12, 0.23}, [7] = {0.00, 0.44, 0.87}, [8] = {0.41, 0.80, 0.94},
    [9] = {0.53, 0.53, 0.93}, [11] = {1.00, 0.49, 0.04},
}

local function constellationColor(classId)
    local color = classConstellationColors[classId] or classConstellationColors[11]
    return color[1], color[2], color[3]
end

local function constellationRow(node)
    return constellation and constellation.rows[node.id] or {rank = 0, state = "locked", cost = node.cost}
end

local function constellationStateColor(state)
    if state == "ready" then return 0.55, 0.94, 0.55 end
    if state == "owned" then return 0.95, 0.78, 0.32 end
    if state == "funds" or state == "level" then return 0.92, 0.56, 0.36 end
    return 0.68, 0.68, 0.68
end

local function frameConstellationHub(hubId)
    local view = views.constellations
    if not view or not view.canvas or not LoomConstellation then return end
    local minX, maxX, minY, maxY
    for _, node in pairs(LoomConstellation.nodes) do
        if node.hub == hubId then
            minX = minX and math.min(minX, node.x) or node.x
            maxX = maxX and math.max(maxX, node.x) or node.x
            minY = minY and math.min(minY, node.y) or node.y
            maxY = maxY and math.max(maxY, node.y) or node.y
        end
    end
    if not minX then return end
    local cw, ch = view.canvas:GetWidth(), view.canvas:GetHeight()
    local spanX, spanY = math.max(120, maxX - minX), math.max(120, maxY - minY)
    constellationZoom = math.max(0.1, math.min(2.0,
        math.min((cw - 120) / (spanX * CONSTELLATION_SCALE), (ch - 150) / (spanY * CONSTELLATION_SCALE))))
    local scale = constellationZoom * CONSTELLATION_SCALE
    local cx, cy = (minX + maxX) / 2, (minY + maxY) / 2
    constellationPanX, constellationPanY = -cx * scale, cy * scale
    renderConstellations()
end

local function requestConstellations()
    local view = views.constellations
    if not view or not pairing or pairing.primary == 10 or not LoomBridge.capabilities.hero_constellation then return end
    if not LoomConstellation or not LoomConstellation.catalogHash then
        view.result:SetText("Constellation layout data is missing. Reinstall the Loom patch.")
        return
    end
    constellationNonce = (constellationNonce or 0) % 4294967295 + 1
    view.result:SetText("Loading constellation...")
    local body = table.concat({pairing.revision, constellationNonce, LoomConstellation.catalogHash}, "\t")
    if not LoomBridge.send(2978, body) then
        view.result:SetText("Constellation request could not be sent.")
    end
end

local function renderConstellations()
    local view = views.constellations
    if not view or not view.canvas then return end
    clear(view.nodes)
    clear(view.links)
    clear(view.hubs)
    view.learn:Disable()
    view.detailIcon:Hide()
    view.detailName:SetText("Choose a node")
    view.detailState:SetText("")
    view.detailBody:SetText("Click a star to inspect its Hero level, prerequisite and Loom Thread cost.")
    local data = constellation
    if not data then
        view.notice:SetText(view.diag or "Waiting for constellation state...")
        view.notice:Show()
        view.stats:SetText("Hero constellation")
        view.wallet:SetText("")
        return
    end
    view.notice:Hide()
    view.stats:SetText(string.format("Hero %d/30", data.heroLevel))
    view.wallet:SetText(string.format("XP %d   |   Hero Threads %d", data.xp, data.threads))
    local cw, ch = view.canvas:GetWidth(), view.canvas:GetHeight()
    local scale = constellationZoom * CONSTELLATION_SCALE
    local nodeSize = math.max(8, math.min(30, 30 * constellationZoom))
    local hubSize = math.max(44, math.min(96, 96 * constellationZoom / 0.6))
    local function position(x, y)
        return cw / 2 + x * scale + constellationPanX, ch / 2 - y * scale + constellationPanY
    end
    local query = (view.searchBox:GetText() or ""):lower()
    for index, link in ipairs(LoomConstellation.links) do
        local parent = LoomConstellation.nodes[link[1]]
        local child = LoomConstellation.nodes[link[2]]
        if parent and child then
            local line = view.links[index]
            if not line then
                line = view.canvas:CreateTexture(nil, "BACKGROUND")
                line:SetTexture("Interface\\Buttons\\WHITE8X8")
                view.links[index] = line
            end
            local x1, y1 = position(parent.x, parent.y)
            local x2, y2 = position(child.x, child.y)
            local dx, dy = x2 - x1, y2 - y1
            local distance = math.sqrt(dx * dx + dy * dy)
            line:ClearAllPoints()
            line:SetPoint("CENTER", view.canvas, "TOPLEFT", (x1 + x2) / 2, -(y1 + y2) / 2)
            line:SetSize(math.max(distance, 2), 2)
            line:SetRotation(math.atan2(-dy, dx))
            local owned = constellationRow(child).rank > 0
            line:SetVertexColor(owned and 0.94 or 0.25, owned and 0.72 or 0.24, owned and 0.34 or 0.22, 1)
            line:Show()
        end
    end
    for _, hub in pairs(LoomConstellation.hubs) do
        local x, y = position(hub.x, hub.y)
        local button = view.hubs[hub.id]
        if not button then
            button = CreateFrame("Button", nil, view.canvas)
            button:SetSize(96, 96)
            button.ring = button:CreateTexture(nil, "OVERLAY")
            button.ring:SetTexture("Interface\\Buttons\\UI-Quickslot2")
            button.ring:SetAllPoints()
            button.icon = button:CreateTexture(nil, "ARTWORK")
            button.icon:SetPoint("CENTER")
            button.icon:SetSize(64, 64)
            button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            button.name = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            button.name:SetPoint("BOTTOM", button, "TOP", 0, 4)
            button.name:SetShadowOffset(1, -1)
            button.count = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            button.count:SetPoint("TOP", button, "BOTTOM", 0, -3)
            button.count:SetShadowOffset(1, -1)
            button.barBack = button:CreateTexture(nil, "BACKGROUND")
            button.barBack:SetTexture("Interface\\Buttons\\WHITE8X8")
            button.barBack:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 8, -17)
            button.barBack:SetSize(80, 4)
            button.barBack:SetVertexColor(0.08, 0.08, 0.08, 0.9)
            button.bar = button:CreateTexture(nil, "OVERLAY")
            button.bar:SetTexture("Interface\\Buttons\\WHITE8X8")
            button.bar:SetPoint("TOPLEFT", button.barBack, "TOPLEFT", 0, 0)
            button.bar:SetHeight(4)
            button.lastClick = 0
            button:SetScript("OnClick", function(self)
                local now = GetTime()
                if now - (self.lastClick or 0) < 0.35 then
                    frameConstellationHub(self.hub.id)
                end
                self.lastClick = now
            end)
            button:SetScript("OnEnter", function(self)
                local owned, total = 0, 0
                for _, node in pairs(LoomConstellation.nodes) do
                    if node.hub == self.hub.id then
                        total = total + 1
                        if constellationRow(node).rank > 0 then owned = owned + 1 end
                    end
                end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(self.hub.name)
                GameTooltip:AddLine(string.format("%d / %d nodes owned", owned, total), 1, 1, 1)
                GameTooltip:AddLine("Double-click to frame this constellation.", 0.75, 0.75, 0.75)
                GameTooltip:Show()
            end)
            button:SetScript("OnLeave", function() GameTooltip:Hide() end)
            view.hubs[hub.id] = button
        end
        button.hub = hub
        button:SetSize(hubSize, hubSize)
        button.icon:SetSize(hubSize * 2 / 3, hubSize * 2 / 3)
        button.name:SetText(hub.name)
        button.name:SetShown(hubSize >= 68)
        button.count:SetShown(hubSize >= 60)
        button.barBack:SetShown(hubSize >= 60)
        button.bar:SetShown(hubSize >= 60)
        button.icon:SetTexture(hub.icon)
        local red, green, blue = constellationColor(hub.class)
        button.ring:SetVertexColor(red, green, blue)
        local owned, total = 0, 0
        for _, node in pairs(LoomConstellation.nodes) do
            if node.hub == hub.id then
                total = total + 1
                if constellationRow(node).rank > 0 then owned = owned + 1 end
            end
        end
        button.count:SetText(owned .. "/" .. total)
        button.barBack:SetSize(hubSize * 0.83, 4)
        button.bar:SetWidth(hubSize * 0.83 * (total > 0 and owned / total or 0))
        button.bar:SetVertexColor(red, green, blue)
        button:ClearAllPoints()
        button:SetPoint("CENTER", view.canvas, "TOPLEFT", x, -y)
        button:Show()
    end
    for _, node in pairs(LoomConstellation.nodes) do
        local row = constellationRow(node)
        local x, y = position(node.x, node.y)
        local button = view.nodes[node.id]
        if not button then
            button = CreateFrame("Button", nil, view.canvas)
            button:SetSize(30, 30)
            button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
            button.icon = button:CreateTexture(nil, "ARTWORK")
            button.icon:SetAllPoints()
            button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            button.border = button:CreateTexture(nil, "OVERLAY")
            button.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
            button.border:SetPoint("CENTER")
            button.border:SetSize(38, 38)
            button.rank = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            button.rank:SetPoint("BOTTOM", 0, 2)
            button.rank:SetShadowOffset(1, -1)
            button:SetScript("OnClick", function(self)
                constellationSelected = self.node.id
                renderConstellations()
            end)
            button:SetScript("OnEnter", function(self)
                local item = self.node
                local state = constellationRow(item)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(item.name)
                GameTooltip:AddLine(item.description ~= "" and item.description or "No description.", 1, 1, 1, true)
                GameTooltip:AddLine(string.format("Hero level %d   |   %d Hero Threads   |   %s",
                    item.requiredLevel, state.cost, reasons[state.state] or state.state), 0.75, 0.75, 0.75)
                GameTooltip:Show()
            end)
            button:SetScript("OnLeave", function() GameTooltip:Hide() end)
            view.nodes[node.id] = button
        end
        button.node = node
        button:SetSize(nodeSize, nodeSize)
        button.border:SetSize(nodeSize, nodeSize)
        button.rank:SetShown(nodeSize >= 18)
        button:ClearAllPoints()
        button:SetPoint("CENTER", view.canvas, "TOPLEFT", x, -y)
        button.icon:SetTexture(node.icon)
        button.icon:SetDesaturated(row.rank == 0 and row.state ~= "ready")
        button.rank:SetText(row.rank > 0 and "1" or "")
        local red, green, blue = constellationStateColor(row.state)
        button.border:SetVertexColor(red, green, blue)
        local matched = query == "" or node.name:lower():find(query, 1, true) or node.description:lower():find(query, 1, true)
        button:SetAlpha(matched and 1 or 0.18)
        button:Show()
    end
    local selected = constellationSelected and LoomConstellation.nodes[constellationSelected]
    if not selected then
        for _, node in pairs(LoomConstellation.nodes) do
            if constellationRow(node).state == "ready" then selected = node; break end
        end
        selected = selected or LoomConstellation.nodes[40001]
        constellationSelected = selected and selected.id
    end
    if selected then
        local row = constellationRow(selected)
        local ready = row.state == "ready"
        view.detailIcon:SetTexture(selected.icon)
        view.detailIcon:Show()
        view.detailName:SetText(selected.name)
        view.detailState:SetText(reasons[row.state] or row.state)
        view.detailState:SetTextColor(constellationStateColor(row.state))
        local owned = row.rank > 0 and "Owned" or "Not owned"
        view.detailBody:SetText((selected.description ~= "" and selected.description or "No description.")
            .. string.format("\n\n%s\nHero level %d required\nCost: %d Hero Threads",
                owned, selected.requiredLevel, row.cost))
        if constellationBuying then
            view.learn:SetText("Retry")
            view.learn:Enable()
        else
            view.learn:SetEnabled(ready)
            view.learn:SetText(row.state == "owned" and "Learned" or "Learn")
        end
    end
end

local function buildConstellations(view)
    view.nodes, view.links, view.hubs = {}, {}, {}
    view.stats = textAt(view, 14, -10, "GameFontHighlightLarge")
    view.stats:SetText("Hero constellation")
    view.wallet = textAt(view, 330, -12, "GameFontHighlightSmall")
    local searchLabel = textAt(view, 674, -12, "GameFontNormalSmall")
    searchLabel:SetText("Search")
    view.searchBox = CreateFrame("EditBox", nil, view, "InputBoxTemplate")
    view.searchBox:SetPoint("TOPLEFT", 720, -7)
    view.searchBox:SetSize(166, 22)
    view.searchBox:SetAutoFocus(false)
    view.searchBox:SetScript("OnTextChanged", function() renderConstellations() end)
    view.searchBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    buttonAt(view, "Refresh", 894, -6, 88, requestConstellations)
    local panel = panelAt(view, 10, -42, 980, 534)
    view.canvas = CreateFrame("Frame", nil, panel)
    view.canvas:SetAllPoints(panel)
    view.canvas:EnableMouse(true)
    view.canvas:EnableMouseWheel(true)
    view.canvas:SetScript("OnMouseWheel", function(_, delta)
        constellationZoom = math.max(0.1, math.min(2.0, constellationZoom + delta * 0.1))
        renderConstellations()
    end)
    view.canvas:SetScript("OnMouseDown", function(self)
        self.lastX, self.lastY = GetCursorPosition()
        self:SetScript("OnUpdate", function(frame)
            if not IsMouseButtonDown("LeftButton") then frame:SetScript("OnUpdate", nil); return end
            local x, y = GetCursorPosition()
            local scale = frame:GetEffectiveScale()
            constellationPanX = math.max(-3000, math.min(3000, constellationPanX + (x - frame.lastX) / scale))
            constellationPanY = math.max(-3000, math.min(3000, constellationPanY - (y - frame.lastY) / scale))
            frame.lastX, frame.lastY = x, y
            renderConstellations()
        end)
    end)
    view.notice = view.canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    view.notice:SetPoint("CENTER")
    view.notice:SetWidth(700)
    view.notice:SetWordWrap(true)
    view.notice:SetJustifyH("CENTER")
    view.notice:SetText("Waiting for constellation state...")
    buttonAt(view.canvas, "Fit All", 12, -506, 88, function()
        constellationZoom, constellationPanX, constellationPanY = CONSTELLATION_FIT_ZOOM, 0, 0
        renderConstellations()
    end)
    buttonAt(view.canvas, "Reset", 108, -506, 88, function()
        constellationZoom, constellationPanX, constellationPanY = 0.6, 0, 0
        renderConstellations()
    end)
    view.result = view.canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    view.result:SetPoint("BOTTOMLEFT", 208, 15)
    view.result:SetWidth(680)
    view.result:SetJustifyH("LEFT")
    local detail = panelAt(view.canvas, 674, -12, 286, 220)
    view.detailIcon = detail:CreateTexture(nil, "ARTWORK")
    view.detailIcon:SetPoint("TOPLEFT", 12, -12)
    view.detailIcon:SetSize(44, 44)
    view.detailIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    view.detailName = textAt(detail, 64, -14, "GameFontNormal")
    view.detailName:SetWidth(202)
    view.detailName:SetWordWrap(true)
    view.detailState = textAt(detail, 64, -42, "GameFontNormalSmall")
    view.detailState:SetWidth(202)
    view.detailBody = textAt(detail, 12, -66, "GameFontHighlightSmall")
    view.detailBody:SetWidth(260)
    view.detailBody:SetWordWrap(true)
    view.learn = buttonAt(detail, "Learn", 12, -183, 260, function()
        local node = constellationSelected and LoomConstellation.nodes[constellationSelected] or nil
        if not node or not pairing then return end
        if constellationBuying then
            if not LoomBridge.send(2975, constellationBuying) then
                view.result:SetText("Retry could not be sent. Press Learn again.")
            end
            return
        end
        local row = constellationRow(node)
        if row.state ~= "ready" then return end
        modal(node.name, string.format("Spend %d Hero Threads to unlock this node?", row.cost), function()
            if constellationBuying then return end
            local operation = string.format("%08x%08x%08x%08x", math.random(0, 0x7fffffff),
                math.random(0, 0x7fffffff), math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
            local wire = table.concat({pairing.revision, 0, 10, node.source, node.entry, node.rank}, "\t")
            constellationBuying = wire .. "\t" .. operation
            view.learn:Disable()
            view.result:SetText("Learning " .. node.name .. "...")
            if not LoomBridge.send(2975, constellationBuying) then
                constellationBuying = nil
                view.result:SetText("Purchase request could not be sent.")
                renderConstellations()
            end
        end)
    end)
end

local function requestSecondaryBoard()
    local v = views.secondary
    if not v or not pairing or pairing.secondary == 0 or not LoomBridge.capabilities.secondary_board then return end
    sourceClass = sourceClass or (pairing.secondary == 10 and 1 or pairing.secondary)
    v.source:SetText(pairing.choices[sourceClass] or ("Class " .. sourceClass))
    v.source:SetEnabled(pairing.secondary == 10)
    secondaryBoardNonce = secondaryBoardNonce % 4294967295 + 1
    v.result:SetText("Loading board...")
    if not LoomBridge.send(2977, table.concat({pairing.revision, pairing.secondary, sourceClass,
        secondaryLane, secondaryBoardNonce}, "\t")) then
        v.result:SetText("Board request could not be sent.")
    end
end

local function renderSecondaryBoard()
    local v = views.secondary
    if not v or not v.sbCanvas then return end
    clear(v.sbNodes)
    clear(v.sbEdges)
    v.sbLearn:Disable()
    v.sbName:SetText("Choose a node")
    v.sbState:SetText("")
    v.sbBody:SetText("Click a node to inspect its cost, prerequisites and effect.")
    local data = secondaryBoard
    if not data then
        v.sbNotice:SetText(v.sbDiag and ("Board unavailable: " .. v.sbDiag) or "Waiting for board data...")
        v.sbNotice:Show()
        return
    end
    v.sbNotice:Hide()
    local list = data.lanes[secondaryLane == 0 and 1 or 2]
    if not list or #list == 0 then
        v.sbNotice:SetText("No nodes in this lane.")
        v.sbNotice:Show()
        return
    end
    local minX, maxX, minY, maxY = list[1].x, list[1].x, list[1].y, list[1].y
    for _, n in ipairs(list) do
        minX, maxX = math.min(minX, n.x), math.max(maxX, n.x)
        minY, maxY = math.min(minY, n.y), math.max(maxY, n.y)
    end
    local cw, ch = v.sbCanvas:GetWidth(), v.sbCanvas:GetHeight()
    local spanX, spanY = math.max(1, maxX - minX), math.max(1, maxY - minY)
    local spacing = math.min(132, (cw - 68) / spanX, (ch - 60) / spanY)
    local originX = 34 + ((cw - 68) - spanX * spacing) / 2
    local originY = 30 + ((ch - 60) - spanY * spacing) / 2
    local function position(node)
        return originX + (node.x - minX) * spacing, originY + (node.y - minY) * spacing
    end
    local function edge(index, x, y, width, height, active)
        local t = v.sbEdges[index]
        if not t then
            t = v.sbCanvas:CreateTexture(nil, "BACKGROUND")
            t:SetTexture("Interface\\Buttons\\WHITE8X8")
            v.sbEdges[index] = t
        end
        t:SetVertexColor(active and 0.92 or 0.26, active and 0.72 or 0.25, active and 0.34 or 0.23, 1)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", x, -y)
        t:SetSize(math.max(width, 2), math.max(height, 2))
        t:Show()
    end
    for i, n in ipairs(list) do
        local x, y = position(n)
        for slot, parentId in ipairs(n.parents) do
            local parent = parentId ~= 0 and data.nodes[parentId] or nil
            if parent then
                local px, py = position(parent)
                edge(i * 3 + slot * 2 - 2, math.min(x, px), y, math.abs(x - px), 2, parent.rank > 0)
                edge(i * 3 + slot * 2 - 1, px, math.min(y, py), 2, math.abs(y - py), parent.rank > 0)
            end
        end
        local b = v.sbNodes[i]
        if not b then
            b = CreateFrame("Button", nil, v.sbCanvas)
            b:SetSize(42, 42)
            b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
            local highlight = b:GetHighlightTexture()
            if highlight then highlight:SetAlpha(0.35) end
            b.icon = b:CreateTexture(nil, "ARTWORK")
            b.icon:SetPoint("TOPLEFT", 4, -4)
            b.icon:SetPoint("BOTTOMRIGHT", -4, 4)
            b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            b.border = b:CreateTexture(nil, "OVERLAY")
            b.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
            b.border:SetPoint("CENTER")
            b.border:SetSize(64, 64)
            b.selected = b:CreateTexture(nil, "OVERLAY")
            b.selected:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
            b.selected:SetVertexColor(1, 0.82, 0.32)
            b.selected:SetBlendMode("ADD")
            b.selected:SetAllPoints()
            b.selected:SetAlpha(0)
            b.count = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            b.count:SetPoint("BOTTOM", 0, 7)
            b.count:SetShadowOffset(1, -1)
            b:SetScript("OnClick", function(self)
                secondarySelected = self.node.id
                renderSecondaryBoard()
            end)
            b:SetScript("OnEnter", function(self)
                local node = self.node
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(node.name)
                GameTooltip:AddLine(node.description ~= "" and node.description or "No description.", 1, 1, 1, true)
                GameTooltip:AddLine((node.maxRank == 0 and ("Rank " .. node.rank)
                    or ("Rank " .. node.rank .. "/" .. node.maxRank)) .. "   |   " .. node.cost .. " Loom Threads",
                    0.75, 0.75, 0.75)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            v.sbNodes[i] = b
        end
        b.node = n
        b:ClearAllPoints()
        b:SetPoint("CENTER", v.sbCanvas, "TOPLEFT", x, -y)
        b.icon:SetTexture(n.icon)
        b.icon:SetDesaturated(n.state ~= "ready" and n.rank == 0)
        b.count:SetText(n.maxRank == 0 and tostring(n.rank) or (n.rank .. "/" .. n.maxRank))
        b.selected:SetAlpha(secondarySelected == n.id and 0.4 or 0)
        b:Show()
    end
    local node = secondarySelected and data.nodes[secondarySelected] or nil
    if node and node.lane == (secondaryLane == 0 and 0 or 1) then
        local ready = node.state == "ready"
        v.sbName:SetText(node.name)
        v.sbState:SetText(reasons[node.state] or node.state)
        v.sbState:SetTextColor(ready and 0.55 or 0.87, ready and 0.94 or 0.52, ready and 0.55 or 0.36)
        local rank = node.maxRank == 0 and ("Rank " .. node.rank .. "   |   Endless")
            or ("Rank " .. node.rank .. "/" .. node.maxRank)
        local cost = node.state == "owned" and "Maximum rank" or ("Next rank: " .. node.cost .. " Loom Threads")
        v.sbBody:SetText((node.description ~= "" and node.description or "No description.")
            .. "\n\n" .. rank .. "\n" .. cost)
        v.sbLearn:SetEnabled(ready)
    end
end

local function decodeSecondarySpec(body)
    local head, lines = body:match("^([^\n]+)\n?(.*)$")
    local f = head and tabFields(head, 8)
    if not f or f[1] ~= "1" or not pairing or pairing.secondary == 0 or
        amount(f[2], 32) ~= pairing.secondary or f[3] ~= pairing.revision or
        not f[4]:match("^%d+$") then return end
    local selected, tp, ae, te = amount(f[5], 4294967295), amount(f[6], 4294967295),
        amount(f[7], 4294967295), amount(f[8], 4294967295)
    if not selected or not tp or not ae or not te then return end
    local data = {selected=selected, tp=tp, ae=ae, te=te, revision=f[4], choices={}}
    local seen = {}
    for line in lines:gmatch("[^\n]+") do
        local id, name = line:match("^(%d+)\t([^\t\r\n]+)$")
        id = amount(id, 4294967295)
        if not id or id == 0 or seen[id] or #data.choices == 12 then return end
        seen[id] = true
        data.choices[#data.choices+1] = {id=id, name=name}
    end
    if selected ~= 0 and not seen[selected] then return end
    return data
end

local function renderSecondarySpec()
    local view = views.dual_class
    if not view then return end
    clear(view.specButtons)
    if not pairing or pairing.secondary == 0 or not LoomBridge.capabilities.secondary_talents then
        view.specSummary:SetText("")
        return
    end
    if not secondarySpec then
        view.specSummary:SetText("Secondary specialization data unavailable.")
        return
    end
    local state = secondarySpec
    if pairing.secondary == 10 then
        view.specSummary:SetText(string.format("Wildcard Hero   |   Shared budget: %d AE / %d TE", state.ae, state.te))
        return
    end
    if UnitLevel("player") < 10 then
        view.specSummary:SetText("Secondary specializations unlock at level 10.")
        return
    end
    if #state.choices == 0 then
        view.specSummary:SetText("No selectable specialization for this secondary class.")
        return
    end
    local headline = state.selected == 0 and "Choose a secondary specialization to activate the pair bonus."
        or "Secondary specialization"
    view.specSummary:SetText(string.format("%s   |   Rank budget: %d TP / %d AE / %d TE", headline, state.tp, state.ae, state.te))
    for index, row in ipairs(state.choices) do
        local id = row.id
        local btn = view.specButtons[index] or buttonAt(view, "", 20+((index-1)%4)*225,
            -415-math.floor((index-1)/4)*30, 215, nil)
        view.specButtons[index] = btn
        btn:SetText(row.name)
        btn:SetEnabled(id ~= state.selected)
        btn:SetScript("OnClick", function()
            if state == secondarySpec and pairing then
                LoomBridge.send(2973, table.concat({pairing.revision, state.revision, pairing.secondary, id}, "\t"))
            end
        end)
        btn:Show()
    end
end

local function renderPairing()
    local view = views.dual_class
    if not view then return end
    clear(view.choices)
    renderSecondarySpec()
    if not pairing then return end
    local primaryName = pairing.choices[pairing.primary] or (UnitClass("player"))
    if pairing.primary == 10 then
        view.summary:SetText("Primary: Hero (grandfathered)    Secondary: " ..
            (pairing.choices[pairing.secondary] or "legacy"))
        view.result:SetText("Hero-primary characters are excluded from the constellation and are not rewritten.")
        return
    end
    local title = LoomPairName and LoomPairName(pairing.primary, 10) or "Unbound"
    view.summary:SetText("Primary: " .. primaryName .. "    Secondary: Hero")
    view.result:SetText(title .. "   |   Shared Loom progression")
end

local function renderWallet()
    local view, wallet = views.account, LoomBridge.wallet
    if not view or not wallet then return end
    view.summary:SetText("Active: " .. wallet.mode .. "\n\nCharacter Loom Threads: " .. wallet.character ..
        "\nAccount Loom Threads: " .. wallet.account ..
        "\n\nHero Threads are per character and shown on the Constellations page.")
end

local function renderLoot()
    local view = views.auto_loot
    if not view then return end
    view.summary:SetText(loot == nil and "Waiting for Auto Loot settings..." or loot == "disabled" and
        "Auto Loot is disabled by the realm." or "Creature Auto Loot: " .. (loot and "On" or "Off"))
    view.enable:SetEnabled(loot == false)
    view.disable:SetEnabled(loot == true)
end

local pages = {
    {"perks", "Perks", "perks"}, {"paragon", "Skill Tree", "paragon"},
    {"dual_class", "Dual Class", "dual_class"}, {"constellations", "Constellations", "hero_constellation"},
    {"secondary", "Secondary Advancement", "secondary_catalog"},
    {"prestige", "Prestige"}, {"account", "Account", "wallet"},
    {"auto_loot", "Auto Loot", "auto_loot"},
    {"torment", "Torment", "torment_preview"}, {"vigil", "Last Vigil"},
    {"stronghold", "Stronghold"}, {"guild", "Guild"},
}

local sections = { [1] = "Character", [8] = "Loot", [9] = "World & Guild" }

local function canBrowse()
    return pairing and pairing.secondary ~= 0 and LoomBridge.capabilities.secondary_catalog
end

local function clearPending()
    buying, buyingKey, buyingAt = nil, nil, nil
end

local function resetCatalog(view)
    -- A pending operation survives page changes so a lost reply can still be
    -- retried against the exact entry that was charged.
    awaitingPage, renderedPage = nil, nil
    for _, row in ipairs(view.rows) do
        row.text:Hide()
        row.learn:Hide()
        row.learn:SetScript("OnClick", nil)
    end
end

local function specLabel()
    if specFilter == 0 then return "All specializations" end
    for _, row in ipairs((secondarySpec and secondarySpec.choices) or {}) do
        if row.id == specFilter then return row.name end
    end
    return "Specialization " .. specFilter
end

local function refreshCatalogControls()
    local v = views.secondary
    if not v then return end
    if v.kindDD then
        UIDropDownMenu_SetText(v.kindDD, pageKind == 1 and "Talent Trees" or "Learnable Spells")
    end
    if v.specDD then UIDropDownMenu_SetText(v.specDD, specLabel()) end
    if v.laneDD then
        UIDropDownMenu_SetText(v.laneDD, secondaryLane == 0 and "Shared" or "Specialization")
    end
    if v.source then
        if pairing and pairing.secondary == 10 then v.source:Show() else v.source:Hide() end
    end
end

local function requestPage()
    local v = views.secondary
    if not v or not canBrowse() then return end
    resetCatalog(v)
    sourceClass = sourceClass or (pairing.secondary == 10 and 1 or pairing.secondary)
    v.source:SetText(pairing.choices[sourceClass] or ("Class " .. sourceClass))
    v.source:SetEnabled(pairing.secondary == 10)
    refreshCatalogControls()
    v.list:SetText("Loading catalog...")
    v.nextPage:Disable()
    v.prev:SetEnabled(pageIndex > 0)
    catalogNonce = catalogNonce % 4294967295 + 1
    awaitingPage = tostring(catalogNonce)
    if not LoomBridge.send(2974, table.concat({pairing.revision, pairing.secondary, sourceClass, pageKind, pageIndex, awaitingPage, specFilter}, "\t")) then
        awaitingPage = nil
        v.list:SetText("Catalog request could not be sent. Press Refresh.")
    end
end

local function initKindMenu(self, level)
    for _, entry in ipairs({{0, "Learnable Spells"}, {1, "Talent Trees"}}) do
        local value, label = entry[1], entry[2]
        UIDropDownMenu_AddButton({
            text = label,
            checked = pageKind == value,
            func = function()
                CloseDropDownMenus()
                if pageKind ~= value then pageKind, pageIndex = value, 0; clearPending(); requestPage() end
            end,
        })
    end
end

local function initSpecMenu(self, level)
    UIDropDownMenu_AddButton({
        text = "All specializations",
        checked = specFilter == 0,
        func = function()
            CloseDropDownMenus()
            if specFilter ~= 0 then specFilter, pageIndex = 0, 0; clearPending(); requestPage() end
        end,
    })
    if not secondarySpec or (pairing and pairing.secondary == 10) then return end
    for _, row in ipairs(secondarySpec.choices) do
        local id = row.id
        UIDropDownMenu_AddButton({
            text = row.name,
            checked = specFilter == id,
            func = function()
                CloseDropDownMenus()
                if specFilter ~= id then specFilter, pageIndex = id, 0; clearPending(); requestPage() end
            end,
        })
    end
end

reasons = {ready="Available", funds="Not enough Loom Threads", points="Native rank budget reached", requirements="Prerequisites not met",
    level="Level too low", locked="Not available for this build", owned="Already learned", capped="Max rank",
    rank="Rank unavailable", stale="Selection changed", blocked="Cannot learn right now", throttled="Try again shortly",
    unavailable="Service unavailable", review="Not yet verified", spec="Different specialization",
    prerequisite="Prerequisite not met"}

-- ChrSpecs.dbc field 0 -> field 29 (enUS). Hero has no active source-spec choices.
local specNamesByID = {
    [1]="Headhunting", [2]="Brutality", [3]="Ancestry", [4]="Shadowhunting",
    [5]="Voodoo", [6]="Brewing", [7]="Infernal", [8]="Slayer",
    [9]="Tyrant", [10]="Boltslinger", [11]="Houndmaster", [12]="Inquisition",
    [13]="Wind", [14]="Maelstrom", [15]="Lightning", [16]="Hellfire",
    [17]="Defiance", [18]="War", [19]="Gladiator", [20]="Inspiration",
    [21]="Vanguard", [22]="Oathkeeper", [23]="Zealot", [24]="Crusader",
    [25]="Fleshweaver", [26]="Sanguine", [27]="Accursed", [28]="Archery",
    [29]="Farstrider", [30]="Brigand", [31]="Time", [32]="Infinite",
    [33]="Artificer", [34]="Death", [35]="Animation", [36]="Rime",
    [37]="Flameweaving", [38]="Incineration", [39]="Draconic", [40]="Heretic",
    [41]="Corruption", [42]="Godblade", [43]="Moon Priest", [44]="Sentinel",
    [45]="Warden", [46]="Piety", [47]="Valkyrie", [48]="Seraphim",
    [49]="Demolition", [50]="Mechanics", [51]="Invention", [52]="Fortitude",
    [53]="Stalking", [54]="Rot", [55]="Soul", [56]="Harvest",
    [57]="Domination", [58]="Grovekeeper", [59]="Wildwalker", [60]="Mountain King",
    [61]="Engravement", [62]="Glyphic", [63]="Riftblade", [64]="Arms",
    [65]="Fury", [66]="Protection", [67]="Holy", [68]="Protection",
    [69]="Retribution", [70]="Beast Mastery", [71]="Marksmanship", [72]="Survival",
    [73]="Assassination", [74]="Combat", [75]="Subtlety", [76]="Discipline",
    [77]="Holy", [78]="Shadow", [79]="Blood", [80]="Frost",
    [81]="Unholy", [82]="Elemental", [83]="Enhancement", [84]="Restoration",
    [85]="Arcane", [86]="Fire", [87]="Frost", [88]="Affliction",
    [89]="Destruction", [90]="Demonology", [91]="Balance", [92]="Feral",
    [93]="Restoration", [94]="Hero", [95]="Geomancy", [96]="Dreadnought",
    [97]="Black Knight", [98]="Blessings", [99]="Eternal", [100]="Moon Guard",
    [101]="Vizier",
}

local function costLabel(loom)
    return loom .. " Loom Threads"
end

local function paintNavigation()
    local color = themes[LoomHubTheme] or themes.Classic
    for _, tab in ipairs(tabs) do
        if tab.page[1] == "secondary" then
            if canBrowse() and pairing and pairing.primary ~= 10 then tab.button:Show() else tab.button:Hide() end
        elseif tab.page[1] == "constellations" then
            if pairing and pairing.primary ~= 10 then tab.button:Show() else tab.button:Hide() end
        end
        local active = tab.page == current
        tab.button.fill:SetVertexColor(color[5], color[6], color[7], active and 0.28 or 0)
        if active then tab.button.label:SetTextColor(1, 0.86, 0.54)
        elseif tab.page[3] and not LoomBridge.capabilities[tab.page[3]] then
            tab.button.label:SetTextColor(0.55, 0.55, 0.55)
        else tab.button.label:SetTextColor(0.88, 0.88, 0.88) end
    end
end

local function applySecondaryMode()
    local v = views.secondary
    if not v or not v.sbPanel then return end
    local boardMode = secondaryMode == "board" and LoomBridge.capabilities.secondary_board
    if boardMode then
        v.kindDD:Hide()
        v.specDD:Hide()
        v.list:Hide()
        for _, row in ipairs(v.rows) do row.text:Hide(); row.learn:Hide() end
        v.prev:Hide()
        v.nextPage:Hide()
        v.sbPanel:Show()
        v.sbName:Show()
        v.sbState:Show()
        v.sbBody:Show()
        v.sbLearn:Show()
    else
        v.kindDD:Show()
        v.specDD:Show()
        v.list:Show()
        v.prev:Show()
        v.nextPage:Show()
        v.sbPanel:Hide()
        v.sbName:Hide()
        v.sbState:Hide()
        v.sbBody:Hide()
        v.sbLearn:Hide()
    end
end

local function initLaneMenu(self, level)
    UIDropDownMenu_AddButton({
        text = "Shared",
        checked = secondaryLane == 0,
        func = function()
            CloseDropDownMenus()
            if secondaryLane ~= 0 then
                secondaryLane, secondarySelected, secondaryBoard = 0, nil, nil
                requestSecondaryBoard()
            end
        end,
    })
    local seen = {}
    local function add(id, name)
        if id == 0 or seen[id] then return end
        seen[id] = true
        UIDropDownMenu_AddButton({
            text = name,
            checked = secondaryLane == id,
            func = function()
                CloseDropDownMenus()
                if secondaryLane ~= id then
                    secondaryLane, secondarySelected, secondaryBoard = id, nil, nil
                    requestSecondaryBoard()
                end
            end,
        })
    end
    for _, row in ipairs((secondarySpec and secondarySpec.choices) or {}) do add(row.id, row.name) end
    if pairing and pairing.secondary == 10 then
        for id = 1, 101 do
            if specNamesByID[id] then add(id, specNamesByID[id]) end
        end
    end
end

local function switch(page)
    if page[1] == "secondary" and not canBrowse() then page = pages[3] end
    if page[1] == "constellations" and (not pairing or pairing.primary == 10) then page = pages[3] end
    local key, label, capability = page[1], page[2], page[3]
    current = page
    for _, view in pairs(views) do view:Hide() end
    paintNavigation()
    hub.title:SetText(label)
    if capability and not LoomBridge.capabilities[capability] then
        hub.unavailable:SetText(label .. " is not available on the connected worldserver.")
        return
    end
    hub.unavailable:SetText("")
    local view = views[key]
    if not view then
        view = CreateFrame("Frame", nil, hub.body)
        view:SetAllPoints(hub.body)
        view:Hide()
        views[key] = view
        if key == "perks" then
            LoomPerks.CreatePanel(view)
        elseif key == "paragon" then
            buildBoard(view)
        elseif key == "dual_class" then
            view.summary = textAt(view, 22, -22)
            view.summary:SetText("Waiting for Hero identity...")
            local desc = textAt(view, 22, -55)
            desc:SetText("Hero is the fixed secondary class. Its shared constellation is paid for with per-character Hero Threads and gated by that character's lifetime XP.")
            view.result = textAt(view, 22, -82)
            view.choices = {}
            view.specSummary = textAt(view, 22, -386)
            view.specButtons = {}
        elseif key == "secondary" then
            view.rows = {}
            view.kindDD = dropdownAt(view, "LoomHubCatalogKindDropdown", 12, -6, 150)
            UIDropDownMenu_Initialize(view.kindDD, initKindMenu)
            view.specDD = dropdownAt(view, "LoomHubCatalogSpecDropdown", 226, -6, 200)
            UIDropDownMenu_Initialize(view.specDD, initSpecMenu)
            view.laneDD = dropdownAt(view, "LoomHubSecondaryLaneDropdown", 440, -6, 200)
            UIDropDownMenu_Initialize(view.laneDD, initLaneMenu)
            view.source = buttonAt(view, "", 660, -16, 140, function()
                repeat sourceClass = sourceClass % 32 + 1 until sourceClass ~= 10
                pageIndex = 0; clearPending()
                if secondaryMode == "board" then requestSecondaryBoard() else requestPage() end
            end)
            view.mode = buttonAt(view, "View: Board", 826, -16, 132, function()
                if not LoomBridge.capabilities.secondary_board then return end
                secondaryMode = secondaryMode == "board" and "list" or "board"
                view.mode:SetText(secondaryMode == "board" and "View: List" or "View: Board")
                applySecondaryMode()
                if secondaryMode == "board" then requestSecondaryBoard() else requestPage() end
            end)
            refreshCatalogControls()
            view.list = textAt(view, 24, -68)

            view.sbPanel = panelAt(view, 12, -60, 976, 340)
            view.sbCanvas = CreateFrame("Frame", nil, view.sbPanel)
            view.sbCanvas:SetPoint("TOPLEFT", 8, -8)
            view.sbCanvas:SetSize(960, 324)
            view.sbNodes, view.sbEdges = {}, {}
            view.sbNotice = view.sbCanvas:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            view.sbNotice:SetPoint("CENTER", view.sbCanvas, "CENTER", 0, 0)
            view.sbNotice:SetWidth(700)
            view.sbNotice:SetWordWrap(true)
            view.sbNotice:SetJustifyH("CENTER")
            view.sbNotice:SetText("Waiting for board data...")
            view.sbName = textAt(view, 14, -408, "GameFontNormal")
            view.sbName:SetWidth(470)
            view.sbState = textAt(view, 500, -410, "GameFontNormalSmall")
            view.sbState:SetWidth(460)
            view.sbBody = textAt(view, 14, -432)
            view.sbBody:SetWidth(820)
            view.sbBody:SetWordWrap(true)
            view.sbLearn = buttonAt(view, "Learn", 858, -408, 116, function()
                local node = secondarySelected and secondaryBoard and secondaryBoard.nodes[secondarySelected] or nil
                if not node or node.state ~= "ready" or not pairing then return end
                local rank = node.rank + 1
                local wire = table.concat({pairing.revision, secondaryBoard.specRevision,
                    pairing.secondary, sourceClass, node.id, rank}, "\t")
                if buying then
                    -- Retry the exact pending operation, never a fresh one.
                    if buyingKey ~= wire then return end
                    if not LoomBridge.send(2975, buying) then
                        view.result:SetText("Purchase request could not be sent.")
                    end
                    return
                end
                modal(node.name, string.format("Learn rank %d for %d Loom Threads?", rank, node.cost), function()
                    if buying then return end
                    local operation = string.format("%08x%08x%08x%08x", math.random(0, 0x7fffffff),
                        math.random(0, 0x7fffffff), math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
                    buyingKey, buyingAt, buying = wire, GetTime(), wire .. "\t" .. operation
                    view.sbLearn:Disable()
                    view.result:SetText("Learning " .. node.name .. "...")
                    if not LoomBridge.send(2975, buying) then
                        clearPending()
                        view.result:SetText("Purchase request could not be sent.")
                        renderSecondaryBoard()
                    end
                end)
            end)
            for i=1,10 do
                local y = -96 - (i-1)*31
                local row = {text=textAt(view,24,y-3), learn=buttonAt(view,"Learn",810,y,100,nil)}
                row.text:SetWidth(775)
                row.text:SetWordWrap(false)
                row.text:Hide()
                row.learn:Hide()
                view.rows[i] = row
            end
            view.result = textAt(view,24,-500)
            view.result:SetWidth(940)
            view.prev = buttonAt(view, "Previous", 18, -450, 100, function() pageIndex = math.max(0, pageIndex-1); requestPage() end)
            view.nextPage = buttonAt(view, "Next", 125, -450, 100, function()
                if (pageIndex+1)*10 < pageTotal then pageIndex = pageIndex+1; requestPage() end
            end)
            buttonAt(view, "Refresh", 232, -450, 100, requestPage)
            applySecondaryMode()
        elseif key == "constellations" then
            buildConstellations(view)
        elseif key == "account" then
            view.summary = textAt(view, 24, -98, "GameFontHighlightLarge")
            view.summary:SetText("Waiting for wallet...")
            buttonAt(view, "Character Wallet", 24, -22, 155, function() LoomBridge.send(2952, "character") end)
            buttonAt(view, "Account Wallet", 186, -22, 155, function() LoomBridge.send(2952, "account") end)
            buttonAt(view, "Refresh", 346, -22, 98, function() LoomBridge.send(2951) end)
            local desc = textAt(view, 24, -55)
            desc:SetText("Switching wallets changes future awards and spending. Existing balances are not transferred.")
        elseif key == "auto_loot" then
            view.summary = textAt(view, 24, -24)
            view.summary:SetText("Waiting for Auto Loot settings...")
            local desc = textAt(view, 24, -56)
            desc:SetText("Collects eligible solo and party loot. Native rolls, master assignment, and bag limits still apply.")
            view.enable = buttonAt(view, "Enable", 24, -95, 110, function() LoomBridge.send(2967, "1") end)
            view.disable = buttonAt(view, "Disable", 142, -95, 110, function() LoomBridge.send(2967, "0") end)
        elseif key == "prestige" then
            view.summary = textAt(view, 24, -24, "GameFontHighlightLarge")
            local desc = textAt(view, 24, -66)
            desc:SetText("Talk to Chromie in Stormwind or Orgrimmar to open CoAC Prestige and review its reset rules.")
        else
            local notice = textAt(view, 24, -24)
            if key == "torment" then
                view.status = notice
                notice:SetText("Effective difficulty: Normal. Select a tier to check eligibility.")
                local labels = {"Normal", "Torment I", "Torment II", "Torment III", "Torment IV", "Torment V",
                    "Torment VI", "Torment VII", "Torment VIII", "Torment IX", "Torment X"}
                for tier, label in ipairs(labels) do
                    local value = tier
                    buttonAt(view, label, 24 + math.floor((tier-1)/6)*164, -58 - ((tier-1)%6)*34, 150,
                        function() LoomBridge.send(2970, tostring(value)) end)
                end
            else
                notice:SetText("No Loom service is available for " .. label .. ".")
            end
        end
    end
    view:Show()
    if key == "paragon" then renderBoard(); requestBoard()
    elseif key == "constellations" then
        renderConstellations()
        requestConstellations()
    elseif key == "secondary" then
        if LoomBridge.capabilities.secondary_board and not view.modeChosen then
            secondaryMode, view.modeChosen = "board", true
        end
        if not LoomBridge.capabilities.secondary_board then secondaryMode = "list" end
        view.mode:SetText(secondaryMode == "board" and "View: List" or "View: Board")
        applySecondaryMode()
        if LoomBridge.capabilities.secondary_talents then LoomBridge.send(2972) end
        if secondaryMode == "board" then requestSecondaryBoard() else requestPage() end
    elseif key == "dual_class" then renderPairing(); LoomBridge.send(2963)
    elseif key == "account" then renderWallet(); LoomBridge.send(2951)
    elseif key == "auto_loot" then renderLoot(); LoomBridge.send(2966)
    elseif key == "prestige" then
        local character, account
        if type(GetPrestigeLevel) == "function" then character, account = GetPrestigeLevel() end
        if type(character) == "number" and type(account) == "number" then
            view.summary:SetText("Character Prestige: " .. character .. "    Account Prestige: " .. account)
        else
            view.summary:SetText("CoAC Prestige")
        end
    end
end

local function toggleHub()
    if not hub then
        hub = CreateFrame("Frame", "LoomHubFrame", UIParent)
        hub:SetSize(1190, 650)
        hub:SetScale(math.min(1, UIParent:GetWidth() / 1222, UIParent:GetHeight() / 676))
        hub:SetPoint("CENTER")
        hub:SetFrameStrata("DIALOG")
        hub:EnableMouse(true)
        hub:SetMovable(true)
        hub:SetClampedToScreen(true)
        hub:RegisterForDrag("LeftButton")
        hub:SetScript("OnDragStart", hub.StartMoving)
        hub:SetScript("OnDragStop", hub.StopMovingOrSizing)
        LoomApplyTheme(hub)
        textAt(hub, 22, -19, "GameFontNormalLarge"):SetText("Loom Hub")
        hub.title = textAt(hub, 192, -20, "GameFontHighlightLarge")
        hub.unavailable = textAt(hub, 196, -82)
        hub.rail = CreateFrame("Frame", nil, hub)
        hub.rail:SetPoint("TOPLEFT", 12, -58)
        hub.rail:SetPoint("BOTTOMLEFT", 12, 14)
        hub.rail:SetWidth(163)
        LoomApplyTheme(hub.rail)
        hub.body = CreateFrame("Frame", nil, hub)
        hub.body:SetPoint("TOPLEFT", 180, -58)
        hub.body:SetPoint("BOTTOMRIGHT", -10, 14)
        local close = CreateFrame("Button", nil, hub, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
        for i, theme in ipairs({"Classic", "Material", "Cognac"}) do
            local key = theme
            buttonAt(hub, key, 838 + (i - 1) * 101, -15, 94, function()
                LoomHubTheme = key
                LoomApplyTheme(hub)
                LoomApplyTheme(hub.rail)
                paintNavigation()
                if LoomPerks.ApplyTheme then LoomPerks.ApplyTheme() end
            end)
        end
        local y = -12
        for i, page in ipairs(pages) do
            local item = page
            if sections[i] then
                textAt(hub.rail, 15, y, "GameFontNormalSmall"):SetText(sections[i])
                y = y - 21
            end
            local b = CreateFrame("Button", nil, hub.rail)
            b:SetPoint("TOPLEFT", 8, y)
            b:SetSize(147, 26)
            b.fill = b:CreateTexture(nil, "BACKGROUND")
            b.fill:SetTexture("Interface\\Buttons\\WHITE8X8")
            b.fill:SetAllPoints()
            b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
            b.label = textAt(b, 11, -7, "GameFontHighlight")
            b.label:SetText(page[2])
            -- The rail is 147 px wide. "Secondary Advancement" at the default
            -- 14 px runs past its right edge; shrink that label until it fits.
            b.label:SetWidth(132)
            b.label:SetWordWrap(false)
            local font, size, flags = b.label:GetFont()
            if font and size then
                while size > 10 and b.label:GetStringWidth() > 132 do
                    size = size - 1
                    b.label:SetFont(font, size, flags)
                end
            end
            b:SetScript("OnClick", function() switch(item) end)
            y = y - 29
            tabs[#tabs + 1] = {button = b, page = item}
        end
        UISpecialFrames[#UISpecialFrames + 1] = "LoomHubFrame"
        hub:HookScript("OnShow", function()
            local button = _G.LoomHubMicroButton
            if button then button:SetButtonState("PUSHED", 1) end
        end)
        hub:HookScript("OnHide", function()
            local button = _G.LoomHubMicroButton
            if button then button:SetButtonState("NORMAL") end
        end)
        hub:Hide()
    end
    if hub:IsShown() then hub:Hide(); return end
    hub:Show()
    switch(current or pages[1])
end

LoomBridge.hubChanged = function()
    if hub and hub:IsShown() and current and current[3] then switch(current) end
end
LoomBridge.walletChanged = renderWallet
LoomBridge.on(2970, function(body)
    if views.torment and views.torment.status then views.torment.status:SetText(body) end
end)
LoomBridge.on(2960, function(body)
    boardRequestAt = nil
    boardWatch:Hide()
    if body == "error" then
        board, boardDiag = nil, "server returned error (no authoritative catalog)"
    else
        local decoded, reason = decodeBoard(body)
        board, boardDiag = decoded, decoded and nil or reason
    end
    pending = nil
    local view = views.paragon
    if view and view.notice then
        if not board then
            view.notice:SetText(boardUnavailableText())
            view.notice:Show()
        end
        renderBoard()
    end
end)
LoomBridge.on(2962, function(body)
    local view = views.paragon
    if view and view.result then view.result:SetText("Allocation: " .. body) end
    pending = nil
end)
local sheetLine, original, painted
local function paintClass()
    local line = AscensionCharacterFrame and AscensionCharacterFrame.ClassLevelLabel or CharacterLevelText
    if not line then return end
    if sheetLine ~= line then
        sheetLine, original, painted = line, nil, nil
        hooksecurefunc(line, "SetText", function(self)
            if self == sheetLine and self:GetText() ~= painted then paintClass() end
        end)
    end
    local current = line:GetText()
    if current ~= painted then original = current end
    if not original then return end
    local title = pairing and LoomPairName(pairing.primary, pairing.secondary)
    local base = pairing and pairing.choices[pairing.primary]
    local a, b
    if title and base then a, b = original:find(base, 1, true) end
    painted = a and (original:sub(1,a-1) .. title .. original:sub(b+1)) or original
    if painted ~= current then line:SetText(painted) end
end
if PaperDollFrame_SetLevel then hooksecurefunc("PaperDollFrame_SetLevel", paintClass) end
if AscensionCharacterFrame and AscensionCharacterFrame.UpdateCharacterInfo then
    hooksecurefunc(AscensionCharacterFrame, "UpdateCharacterInfo", paintClass)
end
-- DragonUI refreshes unit tips through SetUnit. Keep its name, guild,
-- item-level and health lines intact. Inspect only the currently selected player.
local inspectGuid, inspectTitle, nextInspect
local function targetLow()
    local guid = UnitGUID("target")
    return guid and tonumber(guid:sub(-8), 16)
end
local targetEvents = CreateFrame("Frame")
targetEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
targetEvents:SetScript("OnEvent", function()
    inspectGuid, inspectTitle, nextInspect = nil, nil, nil
end)
LoomBridge.on(2971, function(body)
    local guid, p, s = body:match("^(%d+)\t(%d+)\t(%d+)$")
    if not guid or tonumber(guid) ~= targetLow() or inspectGuid ~= tonumber(guid) then return end
    inspectTitle = LoomPairName(tonumber(p), tonumber(s))
    nextInspect = GetTime() + 3
    local _, unit = GameTooltip:GetUnit()
    if GameTooltip:IsShown() and unit and UnitIsUnit(unit, "target") then GameTooltip:SetUnit(unit) end
end)
GameTooltip:HookScript("OnTooltipSetUnit", function(tip)
    local _, unit = tip:GetUnit()
    if not unit then return end
    local title
    if UnitIsUnit(unit, "player") then
        title = pairing and LoomPairName(pairing.primary, pairing.secondary)
    elseif UnitIsPlayer(unit) and UnitIsUnit(unit, "target") and LoomBridge.capabilities.dual_class then
        local guid = targetLow()
        if not guid then return end
        if guid ~= inspectGuid then inspectGuid, inspectTitle, nextInspect = guid, nil, nil end
        if not nextInspect or GetTime() >= nextInspect then
            nextInspect = GetTime() + 3
            LoomBridge.send(2971)
        end
        title = inspectTitle
    end
    local base, race = UnitClass(unit), UnitRace(unit)
    if not title or not base or not race then return end
    for i = 2, tip:NumLines() do
        local line = _G["GameTooltipTextLeft" .. i]
        local text = line and line:GetText()
        local _, raceEnd
        if text then _, raceEnd = text:find(race, 1, true) end
        if raceEnd then
            local first, last = text:find(base, raceEnd + 1, true)
            if first then
                line:SetText(text:sub(1, first-1) .. title .. text:sub(last+1))
                return
            end
        end
    end
end)
LoomBridge.on(2963, function(body)
    local previous = pairing
    pairing = decodePairing(body)
    if not previous or not pairing or previous.primary ~= pairing.primary or previous.secondary ~= pairing.secondary
        or previous.revision ~= pairing.revision then
        secondarySpec, sourceClass, pageIndex, pageTotal, specFilter = nil, nil, 0, 0, 0
        secondaryBoard, secondaryLane, secondarySelected = nil, 0, nil
        clearPending()
        if views.secondary then resetCatalog(views.secondary); views.secondary.result:SetText("") end
        if current and current[1] == "secondary" then switch(canBrowse() and current or pages[3]) end
    end
    if hub then paintNavigation() end
    if views.dual_class and views.dual_class:IsShown() and pairing and pairing.secondary ~= 0
        and LoomBridge.capabilities.secondary_talents then LoomBridge.send(2972) end
    paintClass()
    if GameTooltip:IsShown() then
        local _, unit = GameTooltip:GetUnit()
        if unit and UnitIsUnit(unit, "player") then GameTooltip:SetUnit(unit) end
    end
    if views.dual_class and not pairing then views.dual_class.summary:SetText("Hero identity unavailable.") end
    renderPairing()
    if current and current[1] == "constellations" and pairing and pairing.primary ~= 10 then
        requestConstellations()
    end
end)
LoomBridge.on(2972, function(body)
    local updated = decodeSecondarySpec(body)
    if updated and secondarySpec and tonumber(updated.revision) < tonumber(secondarySpec.revision) then return end
    secondarySpec = updated
    renderSecondarySpec()
    refreshCatalogControls()
    if current and current[1] == "secondary" and canBrowse() and updated and renderedPage
        and tonumber(renderedPage.revision) < tonumber(updated.revision) then requestPage() end
end)
LoomBridge.on(2973, function(body)
    if views.dual_class then views.dual_class.result:SetText("Specialization: " .. body) end
end)
LoomBridge.on(2974, function(body)
    local v = views.secondary
    if not awaitingPage or not v or not current or current[1] ~= "secondary" or not canBrowse() then return end
    local err, errNonce = body:match("^(%a+)\t(%d+)$")
    if err and errNonce == awaitingPage then
        awaitingPage = nil
        v.list:SetText(err == "busy" and "Catalog busy. Press Refresh." or "Catalog unavailable. Press Refresh.")
        return
    end
    local head, lines = body:match("^([^\n]+)\n?(.*)$")
    local f = head and tabFields(head, 13)
    if not f or f[1] ~= "1" or f[2] ~= pairing.revision or tonumber(f[3]) ~= pairing.secondary or
        tonumber(f[4]) ~= sourceClass or tonumber(f[5]) ~= pageKind or tonumber(f[6]) ~= pageIndex or
        f[12] ~= awaitingPage or not amount(f[8],4294967295) or
        not amount(f[9],4294967295) or not amount(f[10],4294967295) or not amount(f[11],4294967295) or
        not f[13]:match("^%d+$") or
        (secondarySpec and tonumber(f[8]) < tonumber(secondarySpec.revision)) then return end
    local total = amount(f[7], 100000)
    if not total then return end
    local page = {revision=f[8], rows={}}
    local seen = {}
    for row in lines:gmatch("[^\n]+") do
        local r = tabFields(row, 10)
        if not r or #page.rows >= 10 then return end
        for i=1,8 do if not amount(r[i], 4294967295) then return end end
        if not amount(r[10], 4294967295) then return end
        if r[2]=="0" or seen[r[2]] or tonumber(r[8])>5 or tonumber(r[7])>tonumber(r[8]) or
            not r[9]:match("^[%a_]+$") or (r[9]=="ready" and (r[3]=="0" or tonumber(r[7])>=tonumber(r[8]))) then return end
        seen[r[2]] = true
        page.rows[#page.rows+1] = r
    end
    if #page.rows ~= math.min(10, math.max(0,total-pageIndex*10)) then return end
    awaitingPage, renderedPage, pageTotal = nil, page, total
    local filter = specFilter ~= 0 and ("   |   " .. specLabel()) or ""
    local summary = string.format("%s%s   |   Page %d of %d   |   %d entries", pageKind == 1 and "Talents" or "Spells",
        filter, pageIndex+1, math.max(1, math.ceil(total/10)), total)
    v.list:SetText(summary .. "   |   Balance: " .. f[13] .. " Loom Threads")
    for i,r in ipairs(page.rows) do
        local name = (r[3]~="0" and GetSpellInfo(tonumber(r[3]))) or ("Entry " .. r[2])
        local spec = "Shared"
        if r[1] ~= "0" then
            spec = specNamesByID[tonumber(r[1])] or ("Unknown specialization (" .. r[1] .. ")")
            for _, choice in ipairs(secondarySpec and secondarySpec.choices or {}) do
                if choice.id == tonumber(r[1]) then spec = choice.name; break end
            end
        end
        local cost = costLabel(tonumber(r[10]))
        local result = reasons[r[9]] or ("Locked: " .. r[9])
        if r[9] == "spec" and specFilter ~= 0 and secondarySpec and specFilter ~= secondarySpec.selected then
            result = "View only (activate in Dual Class)"
        end
        local widget = v.rows[i]
        widget.text:SetText(string.format("%s  |  %s  |  Lv %s  |  %s/%s  |  %s  |  %s",name,spec,r[4],r[7],r[8],cost,result))
        widget.text:Show()
        if r[9]=="ready" then
            local rank = tonumber(r[7])+1
            local wire = table.concat({pairing.revision,page.revision,pairing.secondary,sourceClass,r[2],rank},"\t")
            widget.learn:SetScript("OnClick",function()
                -- An abandoned retry must not block the page forever.
                if buying and GetTime() - (buyingAt or 0) > 60 then clearPending() end
                if buying then
                    if buyingKey ~= wire then
                        v.result:SetText("A purchase is awaiting confirmation. Retry its Learn button or wait 60 seconds.")
                        return
                    end
                    -- A lost reply can leave the charge committed without its
                    -- rank. Resend the same operation id so the wallet debit
                    -- is classified as already applied instead of charged twice.
                    buyingAt = GetTime()
                    v.result:SetText("Retrying " .. name .. "...")
                    if not LoomBridge.send(2975,buying) then
                        v.result:SetText("Retry could not be sent.")
                    end
                    return
                end
                modal(name,string.format("Learn rank %d for %s?",rank,cost),function()
                    if buying or renderedPage~=page or not canBrowse() or not v:IsVisible() then return end
                    local operation = string.format("%08x%08x%08x%08x", math.random(0, 0x7fffffff),
                        math.random(0, 0x7fffffff), math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
                    buyingKey, buyingAt = wire, GetTime()
                    buying = wire .. "\t" .. operation
                    for _, slot in ipairs(v.rows) do slot.learn:Disable() end
                    v.result:SetText("Learning " .. name .. "...")
                    if not LoomBridge.send(2975,buying) then
                        clearPending()
                        v.result:SetText("Purchase request could not be sent.")
                        requestPage()
                    end
                end)
            end)
            widget.learn:Enable()
            widget.learn:Show()
        end
    end
    v.nextPage:SetEnabled((pageIndex+1)*10 < total)
end)
LoomBridge.on(2977, function(body)
    local v = views.secondary
    if not v or not current or current[1] ~= "secondary" or not pairing then return end
    local err, errNonce = body:match("^(%a+)\t(%d+)$")
    if err then
        if errNonce ~= tostring(secondaryBoardNonce) then return end
        secondaryBoard = nil
        v.sbDiag = err == "busy" and "request throttled" or "server unavailable"
        renderSecondaryBoard()
        return
    end
    local data, reason = decodeSecondaryBoard(body)
    if not data then
        secondaryBoard = nil
        v.sbDiag = reason
        renderSecondaryBoard()
        return
    end
    if data.nonce ~= tostring(secondaryBoardNonce) or data.revision ~= pairing.revision or
        data.secondary ~= pairing.secondary or data.source ~= sourceClass or data.spec ~= secondaryLane then
        return
    end
    secondaryBoard, v.sbDiag = data, nil
    secondarySelected = nil
    renderSecondaryBoard()
end)
LoomBridge.on(2978, function(body)
    local v = views.constellations
    local err, errNonce = body:match("^(%a+)\t(%d+)$")
    if err then
        if not v or tonumber(errNonce) ~= constellationNonce then return end
        v.diag = err == "busy" and "Constellation request throttled. Press Refresh."
            or err == "stale" and "Constellation data or revision is stale. Reopen the hub after the update."
            or "Constellation service unavailable."
        renderConstellations()
        return
    end
    local data, reason = LoomConstellationWire.Decode(body)
    if not v or not data then
        if v then
            v.diag = reason or "Constellation snapshot rejected."
            renderConstellations()
        end
        return
    end
    if not pairing or data.nonce ~= constellationNonce or data.revision ~= tonumber(pairing.revision) then return end
    constellation = data
    v.diag = nil
    if not constellationSelected or not data.rows[constellationSelected] then
        constellationSelected = 40001
    end
    renderConstellations()
end)

LoomBridge.on(2975, function(body)
    local request, status = body:match("^(.*)\t([%a_]+)$")
    if current and current[1] == "constellations" then
        if not constellationBuying or request ~= constellationBuying then return end
        local v = views.constellations
        if status == "unavailable" then
            v.result:SetText("Purchase could not be confirmed. Press Learn again to retry the same charge.")
            if v.learn then
                v.learn:SetText("Retry")
                v.learn:Enable()
            end
            return
        end
        constellationBuying = nil
        v.result:SetText(status == "ok" and "Node unlocked." or (reasons[status] or ("Purchase: " .. status)))
        requestConstellations()
        return
    end
    if not buying or request ~= buying or not current or current[1] ~= "secondary" then return end
    if secondaryMode == "board" and LoomBridge.capabilities.secondary_board then
        local v = views.secondary
        if status == "unavailable" then
            -- Keep the operation id so a retry cannot debit twice if the
            -- first charge committed before its reply was lost.
            v.result:SetText("Purchase could not be confirmed. Press Learn again to retry the same charge.")
            renderSecondaryBoard()
            return
        end
        clearPending()
        v.result:SetText(status == "ok" and "Rank learned." or (reasons[status] or ("Purchase: " .. status)))
        if LoomBridge.capabilities.secondary_talents then LoomBridge.send(2972) end
        requestSecondaryBoard()
        return
    end
    if not canBrowse() then return end
    local v = views.secondary
    if status == "unavailable" then
        -- Keep the operation id. The next Learn click retries this exact
        -- request, which the server treats as already applied if the debit
        -- committed before the rank insert failed.
        v.result:SetText("Purchase could not be confirmed. Press Learn again to retry the same charge.")
        for _, slot in ipairs(v.rows) do
            if slot.learn:GetScript("OnClick") then slot.learn:Enable() end
        end
        return
    end
    clearPending()
    v.result:SetText(status=="ok" and "Rank learned." or (reasons[status] or ("Purchase: "..status)))
    if LoomBridge.capabilities.secondary_talents then LoomBridge.send(2972) end
    requestPage()
end)
LoomBridge.on(2965, function(body)
    if views.dual_class then views.dual_class.result:SetText("Selection: " .. body) end
end)
LoomBridge.on(2966, function(body)
    if body == "1\t1" then loot = true
    elseif body == "1\t0" then loot = false
    else loot = "disabled" end
    renderLoot()
end)

SLASH_LOOMHUB1 = "/loom"
SLASH_LOOMHUB2 = "/loomhub"
SlashCmdList.LOOMHUB = toggleHub

SLASH_LOOMDIAG1 = "/loomdiag"
SlashCmdList.LOOMDIAG = function()
    local line
    if boardDiag then
        line = boardDiag
    elseif board then
        line = string.format("snapshot v%d, %d nodes, %d B",
            board.version or 3, board.nodeCount or 0, board.bytes or 0)
    else
        line = "no board snapshot received yet"
    end
    DEFAULT_CHAT_FRAME:AddMessage("|cff39c5d8Loom board|r: " .. line)
end

local launch
local MICRO_STEMS = {
    "Character", "Profession", "Spellbook", "Talent", "Achievement", "QuestLog", "Socials",
    "LFD", "Collections", "PathToAscension", "Challenges", "PVP", "Store", "Shop", "Guild",
    "Communities", "MainMenu", "Help",
}

local function microFrame(stem)
    return _G[stem .. "MicroButton"]
end

local function microUsable(frame)
    if not frame then return false end
    local shown = frame.IsVisible and frame:IsVisible() or frame:IsShown()
    if not shown then return false end
    local alpha = frame.GetEffectiveAlpha and frame:GetEffectiveAlpha()
        or (frame.GetAlpha and frame:GetAlpha())
    if alpha and alpha <= 0.01 then return false end
    local width, height = frame:GetWidth(), frame:GetHeight()
    if not width or not height or width <= 0 or height <= 0 then return false end
    return frame:GetLeft() and frame:GetRight() and frame:GetTop() and frame:GetBottom()
end

-- A row is decided by centre and button height, not a fixed 28px window: a
-- 19px DragonUI grayscale row has a 20px pitch, so a fixed window can jump
-- into the next row.
local function sameRow(frame, reference)
    if not reference then return true end
    local height = math.min(frame:GetHeight() or 0, reference:GetHeight() or 0)
    local centre = (frame:GetTop() + frame:GetBottom()) / 2
    local refCentre = (reference:GetTop() + reference:GetBottom()) / 2
    return math.abs(centre - refCentre) <= math.max(2, height / 2 - 1)
end

-- Guild and Communities live near the minimap on some skins. They must not
-- define the action-bar row when the real micro row is hidden.
local ROW_STEMS = {
    "Character", "Profession", "Spellbook", "Talent", "Achievement", "QuestLog", "Socials",
    "LFD", "Collections", "PathToAscension", "Challenges", "PVP", "Store", "Shop", "MainMenu", "Help",
}

local function microEdges(parent, rowRef)
    local first, last, left, right
    for _, stem in ipairs(MICRO_STEMS) do
        local frame = microFrame(stem)
        if microUsable(frame) and (not parent or frame:GetParent() == parent)
            and sameRow(frame, rowRef) then
            -- Ascension adds stems that may live under a different parent; keep
            -- the row together by vertical centre instead of by parent alone.
            local frameLeft, frameRight = frame:GetLeft(), frame:GetRight()
            if not left or frameLeft < left then first, left = frame, frameLeft end
            if not right or frameRight > right then last, right = frame, frameRight end
        end
    end
    return first, last, left, right
end

-- DragonUI's default spacing is negative: the next button overlaps the last
-- one. Find the immediate predecessor in the same row and continue its actual
-- rhythm; a nearest-edge scan would skip every overlapping button.
local function microGap(last, rowRef, parent)
    local lastLeft = last and last:GetLeft()
    if not lastLeft then return end
    local right, previousLeft
    for _, stem in ipairs(MICRO_STEMS) do
        local frame = microFrame(stem)
        if frame ~= last and microUsable(frame) and sameRow(frame, rowRef)
            and (not parent or frame:GetParent() == parent) then
            local left = frame:GetLeft()
            if left and left < lastLeft and (not previousLeft or left > previousLeft) then
                previousLeft, right = left, frame:GetRight()
            end
        end
    end
    return right and (lastLeft - right) or nil
end

-- Stock micro buttons are 28x58 tabs: the art's clickable face is the lower
-- 40 pixels and the top 18 are a dead zone. The character art is used here
-- because its portrait socket is empty, so the Loom icon sits inside a native
-- ring instead of on top of another button's glyph.
local function screenRight(frame)
    local right = frame and frame:GetRight()
    local scale = frame and frame.GetEffectiveScale and frame:GetEffectiveScale() or 1
    return right and right * scale
end

local function screenLeft(frame)
    local left = frame and frame:GetLeft()
    local scale = frame and frame.GetEffectiveScale and frame:GetEffectiveScale() or 1
    return left and left * scale
end

local function nativeMicroArt(button)
    button:SetNormalTexture("Interface\\Buttons\\UI-MicroButtonCharacter-Up")
    button:SetPushedTexture("Interface\\Buttons\\UI-MicroButtonCharacter-Down")
    button:SetDisabledTexture("Interface\\Buttons\\UI-MicroButtonCharacter-Disabled")
    button:SetHighlightTexture("Interface\\Buttons\\UI-MicroButton-Hilight")
    local highlight = button:GetHighlightTexture()
    if highlight then highlight:SetAlpha(1) end
end

local function plainMicroArt(button)
    button:SetNormalTexture("")
    button:SetPushedTexture("")
    button:SetDisabledTexture("")
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
    local highlight = button:GetHighlightTexture()
    if highlight then highlight:SetAlpha(0.45) end
end

-- DragonUI's colored skin paints every micro button from one sheet. The
-- character slot is the only one without a baked glyph, so its empty frame
-- carries the Loom book in the same ring as the rest of the row. Grayscale
-- mode keeps the shape but desaturates it to match the 14x19 strip.
local DRAGON_MICRO = "Interface\\AddOns\\ProjectEbonhold\\DragonUI\\Textures\\Micromenu\\uimicromenu2x"
local function dragonMicroArt(button, gray)
    local function state(setter, getter, coords, desaturate)
        button[setter](button, DRAGON_MICRO)
        local texture = button[getter](button)
        if not texture then return end
        texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
        if texture.SetDesaturated then texture:SetDesaturated(desaturate and true or false) end
    end
    state("SetNormalTexture", "GetNormalTexture",
        {0.0654297, 0.12793, 0.330078, 0.490234}, gray)
    state("SetPushedTexture", "GetPushedTexture",
        {0.0654297, 0.12793, 0.494141, 0.654297}, gray)
    state("SetDisabledTexture", "GetDisabledTexture",
        {0.0654297, 0.12793, 0.330078, 0.490234}, true)
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
    local highlight = button:GetHighlightTexture()
    if highlight then highlight:SetAlpha(0.35) end
end

-- DragonUI ships an editor registry: a frame created through it can be
-- dragged, reset and saved from the layout editor. Use that container when the
-- API is loaded, and keep the row-anchored button for every other skin.
local DRAGON_LOOM_DEFAULT = {"BOTTOMRIGHT", -38, 80}
local function dragonEditorMicro()
    if not (DragonUI and DragonUI.CreateUIFrame and DragonUI.RegisterEditableFrame and DragonUI.db) then
        return nil
    end
    local container = _G.DragonUI_LoomMicro
    if container and container.__loomButton then
        launch = container.__loomButton
        return container
    end
    container = DragonUI.CreateUIFrame(29, 29, "LoomMicro")
    container:SetFrameStrata("MEDIUM")
    container:SetClampedToScreen(true)
    container:SetPoint(DRAGON_LOOM_DEFAULT[1], UIParent, DRAGON_LOOM_DEFAULT[1],
        DRAGON_LOOM_DEFAULT[2], DRAGON_LOOM_DEFAULT[3])
    local button = CreateFrame("Button", "LoomHubMicroButton", container)
    button:SetAllPoints(container)
    button:SetHitRectInsets(0, 0, 0, 0)
    button.icon = button:CreateTexture(nil, "OVERLAY")
    button.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
    button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    button.icon:SetPoint("CENTER")
    button.icon:SetSize(20, 20)
    button:SetScript("OnClick", toggleHub)
    button:SetScript("OnEnter", function(self)
        if GameTooltip_AddNewbieTip then
            GameTooltip_AddNewbieTip(self, "Loom Hub", 1, 1, 1,
                "Open progression, dual-class and loot settings.")
        else
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Loom Hub")
            GameTooltip:AddLine("Open progression, dual-class and loot settings.", 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    container.__loomButton = button
    local function defaultPosition(frame)
        frame:ClearAllPoints()
        frame:SetPoint(DRAGON_LOOM_DEFAULT[1], UIParent, DRAGON_LOOM_DEFAULT[1],
            DRAGON_LOOM_DEFAULT[2], DRAGON_LOOM_DEFAULT[3])
    end
    DragonUI:RegisterEditableFrame({
        name = "loom_micro",
        frame = container,
        configPath = {"widgets", "loom_micro"},
        editorVisible = function() return true end,
        hasTarget = function() return true end,
        onShow = function(frame)
            frame:EnableMouse(true)
            frame.__loomButton:EnableMouse(false)
        end,
        onHide = function(frame)
            frame:EnableMouse(false)
            frame.__loomButton:EnableMouse(true)
        end,
        resetPosition = defaultPosition,
        applyPosition = function(frame)
            if DragonUI.ApplyWidgetPositionFromDB then
                DragonUI.ApplyWidgetPositionFromDB("loom_micro", frame)
            else
                defaultPosition(frame)
            end
        end,
    })
    if DragonUI.ApplyWidgetPositionFromDB then
        DragonUI.ApplyWidgetPositionFromDB("loom_micro", container)
    end
    launch = button
    return container
end

local function installMicroButton()
    local editor = dragonEditorMicro()
    if editor then
        editor:Show()
        return
    end
    -- DragonUI re-parents the row onto its strip; every other skin keeps a
    -- native row whose extra Ascension stems may sit under a different frame.
    local strip = _G.DragonUI_MicroButtonBar
    local dragon, rowRef, coreVisible
    for _, stem in ipairs(ROW_STEMS) do
        local frame = microFrame(stem)
        if microUsable(frame) then
            coreVisible = true
            if not rowRef then rowRef = frame end
            if strip and frame:GetParent() == strip then dragon = true end
        end
    end
    if dragon then
        for _, stem in ipairs(ROW_STEMS) do
            local frame = microFrame(stem)
            if microUsable(frame) and frame:GetParent() == strip then
                rowRef = frame
                break
            end
        end
    end
    local first, last, rowFirst, gap
    if coreVisible then
        if dragon then
            -- DragonUI can wrap into multiple rows. Anchor after the
            -- rightmost button across all rows, then use that button's own
            -- row for the gap and for the left-growth fallback.
            local _, allLast = microEdges(strip, nil)
            last = allLast
            if last then
                rowFirst = microEdges(strip, last)
                first = rowFirst or last
                gap = microGap(last, last, strip) or 0
            end
        else
            first, last = microEdges(nil, rowRef)
            rowFirst = first
            gap = microGap(last, rowRef) or -3
        end
    end
    if not launch then
        launch = CreateFrame("Button", "LoomHubMicroButton", last and last:GetParent() or UIParent)
        launch.icon = launch:CreateTexture(nil, "OVERLAY")
        launch.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
        launch.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        launch:SetScript("OnClick", toggleHub)
        launch:SetScript("OnEnter", function(self)
            if GameTooltip_AddNewbieTip then
                GameTooltip_AddNewbieTip(self, "Loom Hub", 1, 1, 1,
                    "Open progression, dual-class and loot settings.")
            else
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:AddLine("Loom Hub")
                GameTooltip:AddLine("Open progression, dual-class and loot settings.", 1, 1, 1, true)
                GameTooltip:Show()
            end
        end)
        launch:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    if not last then
        plainMicroArt(launch)
        launch:SetParent(UIParent)
        launch:SetSize(29, 29)
        launch:SetHitRectInsets(0, 0, 0, 0)
        launch:ClearAllPoints()
        launch:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -38, 80)
        launch.icon:SetPoint("CENTER")
        launch.icon:SetSize(20, 20)
        launch:Show()
        return
    end

    local width, height = last:GetWidth(), last:GetHeight()
    launch:SetParent(last:GetParent() or UIParent)
    launch:SetFrameStrata(last:GetFrameStrata())
    launch:SetFrameLevel(last:GetFrameLevel())
    launch:ClearAllPoints()

    if dragon then
        local gray = DragonUI and DragonUI.db and DragonUI.db.profile
            and DragonUI.db.profile.micromenu and DragonUI.db.profile.micromenu.grayscale_icons
        dragonMicroArt(launch, gray)
        launch:SetSize(width, height)
        launch:SetHitRectInsets(0, 0, 0, 0)
        local lastRight, uiRight = screenRight(last), screenRight(UIParent)
        local rowLeft, uiLeft = screenLeft(rowFirst or first), screenLeft(UIParent)
        local lastScale = last.GetEffectiveScale and last:GetEffectiveScale() or 1
        local uiScale = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
        local rightEdge = lastRight and lastRight + (gap + width) * lastScale
        local screenRightEdge = uiRight and uiRight - 8 * uiScale
        local leftEdge = rowLeft and rowLeft - (gap + width) * lastScale
        local leftFallbackRight = rowLeft and rowLeft - gap * lastScale
        local screenLeftEdge = uiLeft and uiLeft + 8 * uiScale or 0
        if rowFirst and rightEdge and screenRightEdge and leftEdge and leftFallbackRight
            and rightEdge > screenRightEdge and leftEdge >= screenLeftEdge
            and leftFallbackRight <= screenRightEdge then
            launch:SetPoint("BOTTOMRIGHT", rowFirst, "BOTTOMLEFT", -gap, 0)
        elseif not rightEdge or not screenRightEdge or rightEdge <= screenRightEdge then
            launch:SetPoint("BOTTOMLEFT", last, "BOTTOMRIGHT", gap, 0)
        else
            -- No side fits the full gap: clamp to the right margin instead of
            -- leaving the button beyond the screen edge.
            local maxLeft = screenRightEdge - width * lastScale
            local finalLeft = math.max(screenLeftEdge, math.min(lastRight + gap * lastScale, maxLeft))
            launch:SetPoint("BOTTOMLEFT", last, "BOTTOMRIGHT", (finalLeft - lastRight) / lastScale, 0)
        end
        local icon = math.max(8, math.min(width * 0.56, height * 0.42))
        launch.icon:SetPoint("CENTER")
        launch.icon:SetSize(icon, icon)
    else
        width, height = math.max(24, width or 28), math.max(24, height or 58)
        launch:SetSize(width, height)
        local inset = math.max(0, height - 40)
        launch:SetHitRectInsets(0, 0, inset, 0)
        nativeMicroArt(launch)
        -- The stock row grows rightward from CharacterMicroButton. If a custom
        -- row already reaches the screen edge, grow left from the first button
        -- instead of hanging the new button off-screen.
        local lastRight, uiRight = screenRight(last), screenRight(UIParent)
        local rowLeft, uiLeft = screenLeft(rowFirst or first), screenLeft(UIParent)
        local lastScale = last.GetEffectiveScale and last:GetEffectiveScale() or 1
        local uiScale = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
        local rightEdge = lastRight and lastRight + (gap + width) * lastScale
        local screenRightEdge = uiRight and uiRight - 8 * uiScale
        local leftEdge = rowLeft and rowLeft - (gap + width) * lastScale
        local leftFallbackRight = rowLeft and rowLeft - gap * lastScale
        local screenLeftEdge = uiLeft and uiLeft + 8 * uiScale or 0
        if rowFirst and rightEdge and screenRightEdge and leftEdge and leftFallbackRight
            and rightEdge > screenRightEdge and leftEdge >= screenLeftEdge
            and leftFallbackRight <= screenRightEdge then
            launch:SetPoint("BOTTOMRIGHT", rowFirst, "BOTTOMLEFT", -gap, 0)
        elseif not rightEdge or not screenRightEdge or rightEdge <= screenRightEdge then
            launch:SetPoint("BOTTOMLEFT", last, "BOTTOMRIGHT", gap, 0)
        else
            -- No side fits the full gap: clamp to the right margin instead of
            -- leaving the button beyond the screen edge.
            local maxLeft = screenRightEdge - width * lastScale
            local finalLeft = math.max(screenLeftEdge, math.min(lastRight + gap * lastScale, maxLeft))
            launch:SetPoint("BOTTOMLEFT", last, "BOTTOMRIGHT", (finalLeft - lastRight) / lastScale, 0)
        end
        local visible = height - inset
        local icon = math.max(14, math.min(width, visible) - 8)
        launch.icon:SetPoint("CENTER", 0, -inset / 2)
        launch.icon:SetSize(icon, icon)
    end
    -- DragonUI owns the strip's anchor. Re-install whenever the editor moves
    -- it or switches back out, so the Loom button travels with the row and
    -- never keeps a stale gap from a previous column/scale setting.
    if dragon then
        if strip and not strip.__loomRowHook then
            strip.__loomRowHook = true
            if hooksecurefunc then
                hooksecurefunc(strip, "SetPoint", function() installMicroButton() end)
            end
            strip:HookScript("OnShow", function() installMicroButton() end)
        end
        local editor = strip and strip.editorFrame
        if editor and not editor.__loomEditorHook then
            editor.__loomEditorHook = true
            editor:HookScript("OnHide", function() installMicroButton() end)
        end
    end
    launch:Show()
end

local entry = CreateFrame("Frame")
entry:RegisterEvent("PLAYER_LOGIN")
entry:RegisterEvent("PLAYER_ENTERING_WORLD")
local age, settle = 0, 0
entry:SetScript("OnEvent", function(self, event)
    installMicroButton()
    if event == "PLAYER_ENTERING_WORLD" then
        -- A pending receipt belongs to the character that created it. Zone
        -- changes keep the same GUID and keep the page state.
        local guid = UnitGUID and UnitGUID("player")
        if guid ~= constellationOwner then
            constellationBuying, constellationSelected, constellation = nil, nil, nil
            constellationOwner = guid
        end
    end
    if event == "PLAYER_LOGIN" then
        age, settle = 0, 0
        self:SetScript("OnUpdate", function(frame, elapsed)
            age = age + elapsed
            settle = settle + elapsed
            if settle >= 0.5 then
                settle = 0
                installMicroButton()
            end
            if age >= 10 then frame:SetScript("OnUpdate", nil) end
        end)
    end
end)
