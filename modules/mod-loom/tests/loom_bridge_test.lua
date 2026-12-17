local sent = {}
local frame
local now = 0
local chat = {}

SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, message) chat[#chat + 1] = message end }

function CreateFrame()
    frame = {
        RegisterEvent = function() end,
        SetScript = function(_, _, callback) frame.event = callback end,
    }
    return frame
end
function RegisterAddonMessagePrefix(prefix) assert(prefix == "AAM0x9") end
function SendAddonMessage(prefix, payload, distribution, target)
    sent[#sent + 1] = {prefix, payload, distribution, target}
end
function UnitName() return "Tester" end
function GetTime() return now end

dofile("modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomBridge.lua")
assert(LoomBridge and LoomBridge.send and LoomBridge.on)

frame.event(frame, "ADDON_LOADED", "LoomBridge")
frame.event(frame, "PLAYER_LOGIN")
assert(#sent == 1 and sent[1][1] == "AAM0x9")
assert(sent[1][2] == "2950" and sent[1][3] == "WHISPER" and sent[1][4] == "Tester")

frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "2950\t1|loom_hub", "WHISPER", "Intruder")
assert(not LoomBridge.capabilities.loom_hub)
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "2950\t1|loom_hub", "PARTY", "Tester")
assert(not LoomBridge.capabilities.loom_hub)
frame.event(frame, "CHAT_MSG_ADDON", "OTHER", "2950\t1|loom_hub", "WHISPER", "Tester")
assert(not LoomBridge.capabilities.loom_hub)
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "2950\t1|loom_hub,unported", "WHISPER", "Tester")
assert(not LoomBridge.capabilities.loom_hub)
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "2950\t1|loom_hub|wallet", "WHISPER", "Tester")
assert(LoomBridge.capabilities.loom_hub)
assert(LoomBridge.capabilities.wallet)
assert(LoomBridge.capabilities.perks)
assert(sent[#sent][2] == "2959")
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "2959\t1|paragon|auto_loot", "WHISPER", "Tester")
assert(LoomBridge.capabilities.paragon and LoomBridge.capabilities.auto_loot)
assert(not LoomBridge.capabilities.dual_class)
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "2959\t1|dual_class", "WHISPER", "Tester")
assert(LoomBridge.capabilities.dual_class and not LoomBridge.capabilities.paragon)

sent = {}
SlashCmdList.LOOMWALLET()
assert(#sent == 1 and sent[1][2] == "2951")
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "2951\t0\t21\t43", "WHISPER", "Tester")
assert(chat[#chat]:find("character 21, account 43", 1, true))
assert(LoomBridge.wallet.mode == "character" and LoomBridge.wallet.account == "43")
SlashCmdList.LOOMMODE(" account ")
assert(#sent == 2 and sent[2][2] == "2952\taccount")

local received
LoomBridge.on(3000, function(body) received = body end)
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "3000\t@ABCD\t001/002\thello", "WHISPER", "Tester")
assert(received == nil)
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "3000\t@ABCD\t002/002\t world", "WHISPER", "Tester")
assert(received == "hello world")

LoomBridge.on(3002, function(body) received = body end)
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "3002\t" .. string.rep("a", 243), "WHISPER", "Tester")
assert(received == string.rep("a", 243))
frame.event(frame, "CHAT_MSG_ADDON", "AAM0x9", "3002\t" .. string.rep("b", 244), "WHISPER", "Tester")
assert(received == string.rep("a", 243))

sent = {}
LoomBridge.send(3001, string.rep("x", 400))
assert(#sent == 3)
assert(sent[1][2]:match("^3001\t@%x%x%x%x\t001/003\t"))
assert(sent[3][2]:match("^3001\t@%x%x%x%x\t003/003\t"))
for _, message in ipairs(sent) do assert(#message[2] <= 240) end

sent = {}
assert(LoomBridge.send(3001, "@raw"))
assert(#sent == 1 and sent[1][2]:match("^3001\t@%x%x%x%x\t001/001\t@raw$"))

print("loom bridge tests passed")
