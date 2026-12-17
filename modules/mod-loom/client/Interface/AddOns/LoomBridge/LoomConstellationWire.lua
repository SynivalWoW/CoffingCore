LoomConstellationWire = {}

local MAX_EXACT = 9007199254740991
local MAX_NODES = 330
local STATES = {owned=true, ready=true, level=true, funds=true, requirements=true, locked=true, blocked=true}

local function fields(value, count)
    local result = {}
    for field in (value .. "\t"):gmatch("([^\t]*)\t") do result[#result + 1] = field end
    if #result == count then return result end
end

local function amount(value, limit)
    if not value or not value:match("^%d+$") then return end
    local number = tonumber(value)
    if number and number <= limit then return number end
end

local function decode(body)
    if type(body) ~= "string" or body == "" then return nil, "empty constellation" end
    if not LoomConstellation or LoomConstellation.nodeCount ~= MAX_NODES then
        return nil, "static constellation data missing"
    end
    local head, lines = body:match("^([^\n]+)\n?(.*)$")
    local header = head and fields(head, 8)
    if not header or header[1] ~= "1" then return nil, "constellation header" end
    local hash = amount(header[2], 4294967295)
    local revision = amount(header[3], 4294967295)
    local heroLevel = amount(header[4], 30)
    local xp = amount(header[5], MAX_EXACT)
    local threads = amount(header[6], MAX_EXACT)
    local total = amount(header[7], MAX_NODES)
    local nonce = amount(header[8], 4294967295)
    if not hash or tostring(hash) ~= LoomConstellation.catalogHash or not revision or not heroLevel
        or not xp or not threads or not total or not nonce then
        return nil, "constellation header fields"
    end
    local data = {hash = hash, revision = revision, heroLevel = heroLevel, xp = xp,
        threads = threads, total = total, nonce = nonce, rows = {}}
    local seen, count = {}, 0
    for line in lines:gmatch("[^\n]+") do
        local row = fields((line:gsub("\r$", "")), 4)
        if not row then return nil, "constellation row" end
        local id = amount(row[1], 4294967295)
        local rank = amount(row[2], 1)
        local cost = amount(row[4], 4294967295)
        if not id or not rank or not cost or not LoomConstellation.nodes[id] then
            return nil, "constellation row fields"
        end
        if seen[id] then return nil, "duplicate constellation node" end
        if not STATES[row[3]] then return nil, "constellation state" end
        seen[id] = true
        count = count + 1
        data.rows[id] = {id = id, rank = rank, state = row[3], cost = cost}
    end
    if count ~= total or total ~= MAX_NODES then
        return nil, "constellation count"
    end
    return data, nil
end

LoomConstellationWire.Decode = decode
