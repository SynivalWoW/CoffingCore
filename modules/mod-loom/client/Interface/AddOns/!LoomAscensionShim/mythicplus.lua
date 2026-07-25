--[[ !LoomAscensionShim/mythicplus.lua

     Client reconstruction of Ascension's C_MythicPlus + C_Keystones engine,
     for the bundled Ascension_MythicPlus UI (keystone socket, objective tracker,
     completion banner). Caches active-run state + per-dungeon map data from the
     mod-loom server (LoomMythicPlus.cpp) over LoomNet and answers the UI's
     synchronous C_ queries from cache. Opcodes 2510-2513 (see net.lua).

     Contract (from the original Ascension_MythicPlus source):
       C_MythicPlus.IsKeystoneActive() -> bool
       C_MythicPlus.GetActiveKeystoneInfo() -> { keystoneLevel, activeAffixes={}, dungeonID }
       C_MythicPlus.GetKeystoneInfo(itemID) -> { keystoneLevel, dungeonID }
       C_MythicPlus.GetActiveKeystoneTime() -> timeLeft, timeLimit
       C_MythicPlus.GetActiveKeystoneTrash() -> { trashDead, trashRequired }
       C_MythicPlus.GetActiveKeystoneChampions() -> { championsDead, championsRequired }
       C_MythicPlus.GetActiveKeystoneEncounters() -> { encountersCompleted, encountersRequired }
       C_MythicPlus.GetMapEncounters(dungeonID) -> { {id,name}, ... }
       C_MythicPlus.GetMapFinalEncounter(dungeonID) -> { id, name }
       C_MythicPlus.ActivateKeystone()
       C_Keystones.GetKeystoneInInventoryItemID() -> itemID|nil
]]

local MP = C_MythicPlus
local KS = C_Keystones
local CS = LoomNet.CS
local SS = LoomNet.SS

-- The persistent keystone token item (matches Loom.Mplus.KeystoneItem / item_template 700000).
LoomMythicKeystoneItem = LoomMythicKeystoneItem or 700000

-- ── cache ────────────────────────────────────────────────────────────────────
local state = {          -- active run
    active = false, level = 0, dungeon = 0,
    timeLeft = 0, timeLimit = 0,
    trashDead = 0, trashRequired = 0,
    encountersCompleted = 0, encountersRequired = 0,
    championsDead = 0, championsRequired = 0,
    affixes = {},
}
local keystoneInfo = {}  -- [itemID] = { keystoneLevel, dungeonID }
local mapData = {}       -- [dungeonID] = { final = {id,name}, encounters = {...}, trashRequired }
local lastTimeStamp = 0  -- GetTime() when state was received (for live timer)

-- ── LoomNet receive ────────────────────────────────────────────────────────--
LoomNet.on(SS.SEND_MPLUS_STATE, function(body)
    local head, afx = body:match("^([^|]*)|?(.*)$")
    local t = {}
    for v in string.gmatch(head or "", "([^,]+)") do t[#t + 1] = tonumber(v) or 0 end
    state.active              = (t[1] or 0) ~= 0
    state.level               = t[2] or 0
    state.dungeon             = t[3] or 0
    state.timeLeft            = t[4] or 0
    state.timeLimit           = t[5] or 0
    state.trashDead           = t[6] or 0
    state.trashRequired       = t[7] or 0
    state.encountersCompleted = t[8] or 0
    state.encountersRequired  = t[9] or 0
    state.championsDead       = t[10] or 0
    state.championsRequired   = t[11] or 0
    state.affixes = {}
    for a in string.gmatch(afx or "", "([^;]+)") do
        local n = tonumber(a); if n then table.insert(state.affixes, n) end
    end
    lastTimeStamp = GetTime()
end)

LoomNet.on(SS.SEND_KEYSTONE_INFO, function(body)
    local item, lvl, dun = body:match("(%d+),(%d+),(%d+)")
    if item then keystoneInfo[tonumber(item)] = { keystoneLevel = tonumber(lvl), dungeonID = tonumber(dun) } end
end)

LoomNet.on(SS.SEND_MPLUS_MAPDATA, function(body)
    local head, encs = body:match("^([^|]*)|?(.*)$")
    local dun, final, trashReq = head:match("(%d+),(%d+),(%d+)")
    if not dun then return end
    dun = tonumber(dun)
    local md = { final = { id = tonumber(final), name = "" }, encounters = {}, trashRequired = tonumber(trashReq) }
    for rec in string.gmatch(encs or "", "([^;]+)") do
        local id, name = rec:match("(%d+):(.*)")
        if id then table.insert(md.encounters, { id = tonumber(id), name = name }) end
    end
    mapData[dun] = md
end)

-- ── live timer: tick down between server pushes ───────────────────────────────
local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", function()
    if state.active and state.timeLimit > 0 then
        local elapsed = GetTime() - lastTimeStamp
        local left = state.timeLimit - ((state.timeLimit - state.timeLeft) + elapsed)
        state._displayLeft = left > 0 and left or 0
    end
end)

local function refresh() LoomNet.send(CS.REQUEST_MPLUS_STATE, "") end
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_ENTERING_WORLD")
boot:SetScript("OnEvent", refresh)

-- ── C_MythicPlus ──────────────────────────────────────────────────────────────
MP.IsKeystoneActive = function() return state.active end

MP.GetActiveKeystoneInfo = function()
    if not state.active then return nil end
    return { keystoneLevel = state.level, dungeonID = state.dungeon, activeAffixes = state.affixes }
end

MP.GetKeystoneInfo = function(itemID)
    local info = keystoneInfo[itemID]
    if not info then
        LoomNet.send(CS.REQUEST_KEYSTONE_INFO, tostring(itemID or LoomMythicKeystoneItem))
        return { keystoneLevel = 0, dungeonID = 0 }
    end
    return info
end

MP.GetActiveKeystoneTime = function()
    return (state._displayLeft or state.timeLeft), state.timeLimit
end

MP.GetActiveKeystoneTrash = function()
    return { trashDead = state.trashDead, trashRequired = state.trashRequired }
end

MP.GetActiveKeystoneChampions = function()
    return { championsDead = state.championsDead, championsRequired = state.championsRequired }
end

MP.GetActiveKeystoneEncounters = function()
    return { encountersCompleted = state.encountersCompleted, encountersRequired = state.encountersRequired }
end

MP.GetMapEncounters = function(dungeonID)
    local md = mapData[dungeonID]
    if not md then LoomNet.send(CS.REQUEST_MPLUS_MAPDATA, tostring(dungeonID or 0)); return {} end
    return md.encounters
end

MP.GetMapFinalEncounter = function(dungeonID)
    local md = mapData[dungeonID]
    if not md then LoomNet.send(CS.REQUEST_MPLUS_MAPDATA, tostring(dungeonID or 0)); return nil end
    return md.final
end

MP.ActivateKeystone = function()
    LoomNet.send(CS.REQUEST_MPLUS_ACTIVATE, "")
end

-- ── C_Keystones ────────────────────────────────────────────────────────────--
-- The keystone item in the player's bags (server tells us which item id is the
-- keystone; we scan bags for it). Falls back to nil.
KS.GetKeystoneInInventoryItemID = function()
    local id = LoomMythicKeystoneItem  -- set by server push / constants
    if not id then return nil end
    if GetItemCount and GetItemCount(id) and GetItemCount(id) > 0 then return id end
    return nil
end
