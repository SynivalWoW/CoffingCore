local PREFIX = "AAM0x9"
local MAX_PAYLOAD = 240
local CHUNK_BYTES = 180
local MAX_BODY = 65536
local MAX_CHUNKS = 512
local MAX_INFLIGHT = 4
local LIFETIME = 30
local handlers = {}
local pending = {}
local nextMessageId = 0

LoomBridge = { capabilities = {} }

local function validOpcode(opcode)
    return type(opcode) == "number" and opcode >= 0 and opcode <= 4294967295
        and opcode == math.floor(opcode)
end

function LoomBridge.on(opcode, callback)
    if not validOpcode(opcode) or type(callback) ~= "function" or handlers[opcode] then
        return false
    end
    handlers[opcode] = callback
    return true
end

function LoomBridge.send(opcode, body)
    if not validOpcode(opcode) or (body ~= nil and type(body) ~= "string") then
        return false
    end
    body = body or ""
    if #body > MAX_BODY then return false end

    local token = tostring(opcode)
    local target = UnitName("player")
    if not target or target == "" then return false end
    local payload = token
    if body ~= "" then payload = payload .. "\t" .. body end
    if #payload <= MAX_PAYLOAD and body:sub(1, 1) ~= "@" then
        SendAddonMessage(PREFIX, payload, "WHISPER", target)
        return true
    end

    local total = math.ceil(#body / CHUNK_BYTES)
    if total == 0 or total > MAX_CHUNKS then return false end
    nextMessageId = (nextMessageId + 1) % 65536
    local mid = string.format("%04X", nextMessageId)
    for index = 1, total do
        local slice = body:sub((index - 1) * CHUNK_BYTES + 1, index * CHUNK_BYTES)
        local chunk = string.format("%s\t@%s\t%03X/%03X\t%s", token, mid, index, total, slice)
        if #chunk > MAX_PAYLOAD then return false end
        SendAddonMessage(PREFIX, chunk, "WHISPER", target)
    end
    return true
end

local function expire()
    local now = GetTime()
    for key, state in pairs(pending) do
        if now - state.started > LIFETIME then pending[key] = nil end
    end
end

local function dispatch(opcode, body)
    local callback = handlers[opcode]
    if callback then callback(body) end
end

local function receive(payload)
    -- The server's 255-byte wire includes the seven-byte AAM0x9 prefix/tab.
    if type(payload) ~= "string" or #payload > 248 then return end
    local token, body = payload:match("^(%d+)\t(.*)$")
    if not token then token, body = payload:match("^(%d+)$"), "" end
    local opcode = token and tonumber(token)
    if not validOpcode(opcode) then return end

    if body:sub(1, 1) ~= "@" then
        dispatch(opcode, body)
        return
    end

    local mid, partToken, totalToken, slice = body:match("^@(%x%x%x%x)\t(%x%x%x)/(%x%x%x)\t(.+)$")
    if not mid or #slice > CHUNK_BYTES then return end
    local index, total = tonumber(partToken, 16), tonumber(totalToken, 16)
    if not total or total < 1 or total > MAX_CHUNKS or index < 1 or index > total then return end
    expire()

    local key = token .. ":" .. mid
    local state = pending[key]
    if not state then
        local count = 0
        for _ in pairs(pending) do count = count + 1 end
        if count >= MAX_INFLIGHT then return end
        state = { total = total, parts = {}, received = 0, bytes = 0, started = GetTime() }
        pending[key] = state
    elseif state.total ~= total then
        pending[key] = nil
        return
    end

    if state.parts[index] then
        if state.parts[index] ~= slice then pending[key] = nil end
        return
    end
    if state.bytes + #slice > MAX_BODY then
        pending[key] = nil
        return
    end
    state.parts[index] = slice
    state.bytes = state.bytes + #slice
    state.received = state.received + 1
    if state.received ~= total then return end

    pending[key] = nil
    dispatch(opcode, table.concat(state.parts, "", 1, total))
end

LoomBridge.on(2950, function(body)
    LoomBridge.capabilities = body == "1|loom_hub|wallet"
        and { loom_hub = true, wallet = true, perks = true } or {}
    if LoomBridge.capabilities.loom_hub then LoomBridge.send(2959) end
    if LoomBridge.hubChanged then LoomBridge.hubChanged() end
end)

LoomBridge.on(2959, function(body)
    if not LoomBridge.capabilities.loom_hub or not body:match("^1[|%a_]*$") then return end
    local features = { paragon = true, dual_class = true, secondary_talents = true, secondary_catalog = true, secondary_board = true, hero_constellation = true, auto_loot = true, torment_preview = true }
    for name in pairs(features) do LoomBridge.capabilities[name] = nil end
    for name in body:gmatch("|([%a_]+)") do
        if features[name] then LoomBridge.capabilities[name] = true end
    end
    -- The initial hello does not advertise dual_class; the feature reply does.
    if LoomBridge.capabilities.dual_class then LoomBridge.send(2963) end
    if LoomBridge.hubChanged then LoomBridge.hubChanged() end
end)

LoomBridge.on(2951, function(body)
    local mode, character, account = body:match("^([01])\t(%d+)\t(%d+)$")
    if not mode then return end
    local selected = mode == "1" and "account" or "character"
    LoomBridge.wallet = { mode = selected, character = character, account = account }
    if LoomBridge.walletChanged then LoomBridge.walletChanged() end
    if not LoomBridge.walletChat then return end
    LoomBridge.walletChat = nil
    DEFAULT_CHAT_FRAME:AddMessage(string.format(
        "|cff39c5d8Loom Threads|r: %s selected; character %s, account %s.",
        selected, character, account))
end)

SLASH_LOOMWALLET1 = "/loomwallet"
SlashCmdList.LOOMWALLET = function()
    if LoomBridge.capabilities.wallet then
        LoomBridge.walletChat = true
        LoomBridge.send(2951)
    end
end

SLASH_LOOMMODE1 = "/loommode"
SlashCmdList.LOOMMODE = function(value)
    if not LoomBridge.capabilities.wallet then return end
    local mode = value and value:lower():match("^%s*(%a+)%s*$")
    if mode == "character" or mode == "account" then
        LoomBridge.walletChat = true
        LoomBridge.send(2952, mode)
    else
        DEFAULT_CHAT_FRAME:AddMessage("Loom mode: /loommode character or /loommode account")
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == "LoomBridge" and RegisterAddonMessagePrefix then
            RegisterAddonMessagePrefix(PREFIX)
        end
    elseif event == "PLAYER_LOGIN" then
        pending = {}
        LoomBridge.capabilities = {}
        LoomBridge.wallet = nil
        LoomBridge.send(2950)
    elseif event == "CHAT_MSG_ADDON" then
        local prefix, payload, distribution, sender = ...
        if prefix == PREFIX and distribution == "WHISPER" and sender == UnitName("player") then
            receive(payload)
        end
    end
end)
