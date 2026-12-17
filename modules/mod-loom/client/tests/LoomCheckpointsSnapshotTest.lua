local handlers = {}
LoomBridge = {
    on = function(opcode, callback) handlers[opcode] = callback end
}
SlashCmdList = {}

dofile("../Interface/AddOns/LoomBridge/LoomCheckpoints.lua")

local snapshot = handlers[2956]
assert(type(snapshot) == "function", "checkpoint snapshot handler was not registered")
snapshot("1\t2\n100002\t2\tStormwind, Elwynn\t1\t1\t1")

local values = {}
for index = 1, 20 do
    local name, value = debug.getupvalue(snapshot, index)
    if not name then break end
    values[name] = value
end

assert(values.rank == 2, "Wayfinder rank was not parsed from the snapshot")
assert(type(values.routes) == "table" and #values.routes == 1,
    "checkpoint route was not parsed from the snapshot")
assert(values.routes[1].id == 100002 and values.routes[1].learned,
    "checkpoint route fields were parsed incorrectly")
