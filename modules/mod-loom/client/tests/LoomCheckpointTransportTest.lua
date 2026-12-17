-- Regression: a full taxi catalog must survive the chunked addon transport.
local frame
CreateFrame = function()
    frame = { RegisterEvent = function() end }
    frame.SetScript = function(self, _, callback) self.callback = callback end
    return frame
end
UnitName = function() return "Tester" end
GetTime = function() return 1 end
SlashCmdList = {}

dofile("../Interface/AddOns/LoomBridge/LoomBridge.lua")
dofile("../Interface/AddOns/LoomBridge/LoomCheckpoints.lua")

local rows = { "1\t2" }
for id = 1, 156 do
    rows[#rows + 1] = string.format("%d\t2\tFlight %d\t1\t1\t1", 100000 + id, id)
end
local body = table.concat(rows, "\n")
local total = math.ceil(#body / 180)
for index = 1, total do
    local slice = body:sub((index - 1) * 180 + 1, index * 180)
    local payload = string.format("2956\t@0001\t%03X/%03X\t%s", index, total, slice)
    frame.callback(frame, "CHAT_MSG_ADDON", "AAM0x9", payload, "WHISPER", "Tester")
end

local handlers
for index = 1, 20 do
    local name, value = debug.getupvalue(LoomBridge.on, index)
    if name == "handlers" then handlers = value; break end
end
assert(handlers and handlers[2956], "checkpoint handler missing")
local values = {}
for index = 1, 20 do
    local name, value = debug.getupvalue(handlers[2956], index)
    if not name then break end
    values[name] = value
end
assert(values.rank == 2, "Wayfinder rank was lost in the transport")
assert(#values.routes == 156, "full checkpoint catalog was truncated")
assert(values.routes[156].id == 100156, "final route was corrupted")
