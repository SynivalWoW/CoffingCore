LoomBoardWire = {}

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

-- C++ encodes the wallet balance as uint64. Lua 5.1 numbers are doubles, so
-- 2^53 is the last integer that survives the trip without losing cents.
local MAX_EXACT = 9007199254740991

local function decodeSecondaryBoard(body)
    if type(body) ~= "string" or body == "" then return nil, "empty board" end
    local head, lines = body:match("^([^\n]+)\n?(.*)$")
    local f = head and tabFields(head, 9)
    if not f or f[1] ~= "1" then return nil, "board header" end
    local revision = amount(f[2], 4294967295)
    local secondary = amount(f[3], 32)
    local source = amount(f[4], 32)
    local spec = amount(f[5], 1000)
    local specRevision = amount(f[6], 4294967295)
    local balance = amount(f[7], MAX_EXACT)
    local total = amount(f[8], 100)
    local nonce = amount(f[9], 4294967295)
    if not revision or not secondary or not source or not spec or not specRevision
        or not balance or not total or not nonce then return nil, "board header fields" end
    if secondary == 0 or source == 0 or (secondary ~= 10 and secondary ~= source) then
        return nil, "board pairing"
    end
    local data = { revision=f[2], secondary=secondary, source=source, spec=spec,
        specRevision=f[6], balance=f[7], nonce=f[9], nodes={}, lanes={{}, {}} }
    for line in lines:gmatch("[^\n]+") do
        local r = tabFields((line:gsub("\r$", "")), 15)
        if not r or #data.nodes >= 100 then return nil, "board row" end
        local entry = amount(r[1], 4294967295)
        local lane = amount(r[2], 1)
        local branch = amount(r[3], 1000)
        local p1, p2, p3 = amount(r[4], 4294967295), amount(r[5], 4294967295), amount(r[6], 4294967295)
        local x, y = amount(r[7], 10000), amount(r[8], 10000)
        local rank, maxRank, cost = amount(r[9], 1000), amount(r[10], 5), amount(r[11], 4294967295)
        if not entry or entry == 0 or not lane or not branch or p1 == nil or p2 == nil or p3 == nil
            or not x or not y or not rank or not maxRank or not cost then return nil, "board row fields" end
        if data.nodes[entry] or rank > maxRank then return nil, "board duplicate" end
        if not r[12]:match("^[%a_]+$") or r[13] == "" or r[15] == "" then return nil, "board text" end
        local node = {id=entry, lane=lane, branch=branch, parents={p1,p2,p3}, x=x, y=y,
            rank=rank, maxRank=maxRank, cost=cost, state=r[12], name=r[13],
            description=r[14], icon=r[15]}
        data.nodes[entry] = node
        local list = data.lanes[lane + 1]
        list[#list + 1] = node
    end
    -- An empty shared lane is a valid snapshot: the class may have no shared
    -- nodes. The renderer shows "No nodes in this lane" for it.
    if #data.lanes[1] + #data.lanes[2] ~= total then
        return nil, "board count"
    end
    return data, nil
end
LoomBoardWire.DecodeSecondaryBoard = decodeSecondaryBoard
