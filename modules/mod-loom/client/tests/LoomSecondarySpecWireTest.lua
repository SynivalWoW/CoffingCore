-- Exercise the same decoder and stale-pair check used by the Dual Class tab.
local handlers = {}
LoomBridge = {on = function(k, f) handlers[k] = f end, capabilities = {}}
SlashCmdList = {}
GameTooltip = {HookScript = function() end, IsShown = function() return false end}
CreateFrame = function() return {RegisterEvent=function() end, SetScript=function() end} end
dofile("modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomHub.lua")
local function snapshot()
    for i=1,20 do
        local key, val = debug.getupvalue(handlers[2972], i)
        if key == "secondarySpec" then return val end
    end
end
assert(handlers[2972], "secondary specialization reply is not registered")
handlers[2963]("1\t1\t6\t22\n1\tWarrior\n6\tDeath Knight")
local header = "1\t6\t22\t3\t81\t15\t0\t0"
handlers[2972](header .. "\n79\tBlood\n81\tUnholy")
assert(snapshot().selected == 81 and snapshot().tp == 15 and snapshot().choices[2].name == "Unholy")
handlers[2963]("1\t1\t6\t22\n1\tWarrior\n6\tDeath Knight")
assert(snapshot() and snapshot().selected == 81, "same pairing refresh erased selected specialization")
handlers[2972]("1\t6\t22\t2\t79\t15\t0\t0\n79\tBlood")
assert(snapshot().selected == 81, "older specialization revision replaced Unholy")
handlers[2972](header .. "\n81\tUnholy\n81\tDuplicate")
assert(not snapshot())
handlers[2963]("1\t1\t0\t23\n1\tWarrior")
handlers[2972](header .. "\n81\tUnholy")
assert(not snapshot(), "stale secondary snapshot survived clearing the class")
assert(handlers[2974], "secondary catalog handler missing")
-- Delivering an expired catalog page after a clear must neither create a view nor throw.
handlers[2974]("1\t22\t6\t6\t1\t0\t1\n81\t14006\t1148979\t10\t0\t1")
print("Secondary specialization wire fixtures passed")
