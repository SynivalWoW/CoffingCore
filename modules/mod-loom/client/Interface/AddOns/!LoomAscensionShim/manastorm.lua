--[[ !LoomAscensionShim/manastorm.lua

     Client reconstruction of Ascension's C_Manastorm API, backed by
     LoomManastorm.cpp over LoomNet (opcodes 2400+).

     The server pushes a state string on login and after every state change:
       "<inManastorm>,<level>,<sessionId>,<type>,<bossEntry>,<chaoticStacks>,"
       "<bossHpPct>,<bossDmgPct>,<levelDone>"
     Events are delivered via SS_EVENT (2404) as "<eventName>[,<args>]".

     All C_Manastorm.* functions are answered synchronously from this cache
     so the UI's immediate-return calls work correctly.
]]

local CS = LoomNet.CS
local SS = LoomNet.SS

-- ── state cache ──────────────────────────────────────────────────────────────
local state = {
    inManastorm    = false,
    level          = 0,
    sessionId      = 0,
    manastormType  = "SOLO",
    bossEntry      = 0,
    chaoticStacks  = 0,
    bossHpPct      = 100,
    bossDmgPct     = 100,
    levelDone      = false,
}

-- Max completed levels per type (updated by MAX_COMPLETED_MANASTORM_LEVEL_UPDATED)
local maxCompleted = { total = 0, solo = 0, duo = 0, trio = 0, group = 0 }

-- Loadout: server-side, 4 slots
local loadoutSpells = { 0, 0, 0, 0 }
local NUM_LOADOUT_SLOTS = 4

-- Available spell pool for the loadout UI (all player spells, simplified)
local availableSpells = {}

-- Reward modifier (static table mirroring hardmode rewards — scales with level)
local function RewardForLevel(level)
    local mult = 1.0 + (level - 1) * 0.1
    return mult, mult, mult * 1.25, mult * 1.25
end

-- ── parse server state ────────────────────────────────────────────────────────
local function ParseState(body)
    local inM, lvl, sid, mtype, boss, stacks, hpPct, dmgPct, done =
        body:match("^(%d+),(%d+),(%d+),(%a+),(%d+),(%d+),(%d+),(%d+),(%d+)$")
    if not inM then return end
    state.inManastorm   = inM == "1"
    state.level         = tonumber(lvl) or 0
    state.sessionId     = tonumber(sid) or 0
    state.manastormType = mtype or "SOLO"
    state.bossEntry     = tonumber(boss) or 0
    state.chaoticStacks = tonumber(stacks) or 0
    state.bossHpPct     = tonumber(hpPct) or 100
    state.bossDmgPct    = tonumber(dmgPct) or 100
    state.levelDone     = done == "1"
end

-- ── LoomNet handlers ──────────────────────────────────────────────────────────
LoomNet.on(SS.SEND_MANASTORM_STATE, function(body)
    ParseState(body)
    -- Notify UI
    if ManastormObjectiveTrackerMixin then
        pcall(ManastormObjectiveTrackerMixin.Update, ManastormObjectiveTrackerMixin)
    end
end)

LoomNet.on(SS.SEND_MANASTORM_ENTER_RESULT, function(body)
    if body == "ENTER_MANASTORM_OK" then
        -- state will arrive via SS_STATE; request it explicitly
        LoomNet.send(CS.REQUEST_MANASTORM_STATE, "")
    end
end)

LoomNet.on(SS.SEND_MANASTORM_LEAVE_RESULT, function(body)
    if body == "LEAVE_MANASTORM_OK" then
        state.inManastorm = false
        state.level       = 0
        state.levelDone   = false
        state.chaoticStacks = 0
    end
end)

LoomNet.on(SS.SEND_MANASTORM_LOADOUT, function(body)
    -- "<numSlots>|<spellId>;<spellId>;..."
    local _, rest = body:match("^(%d+)|(.*)$")
    if not rest then return end
    local i = 1
    for s in rest:gmatch("([^;]+)") do
        loadoutSpells[i] = tonumber(s) or 0
        i = i + 1
    end
    -- Fire event
    local f = CreateFrame("Frame")
    f:RegisterEvent("MANASTORM_LOADOUT_UPDATE")
    f:SetScript("OnEvent", function(self) self:UnregisterEvent("MANASTORM_LOADOUT_UPDATE"); self:SetScript("OnEvent", nil) end)
end)

LoomNet.on(SS.SEND_MANASTORM_EVENT, function(body)
    -- "<eventName>[,<args>]"
    local eventName, args = body:match("^([^,]+),?(.*)$")
    if not eventName then return end
    -- Fire the WoW client event so registered addon frames see it.
    -- We call registered handlers directly (no C_ event dispatch on 3.3.5).
    if eventName == "MANASTORM_CHAOTIC_LINK_UPDATED" then
        local old = state.chaoticStacks
        LoomNet.send(CS.REQUEST_MANASTORM_STATE, "")
        if ManastormObjectiveTrackerMixin and ManastormObjectiveTrackerMixin.MANASTORM_CHAOTIC_LINK_UPDATED then
            pcall(ManastormObjectiveTrackerMixin.MANASTORM_CHAOTIC_LINK_UPDATED, ManastormObjectiveTrackerMixin, old, state.chaoticStacks)
        end
    elseif eventName == "MANASTORM_LEVEL_COMPLETED" then
        state.levelDone = true
        if ManastormObjectiveTrackerMixin and ManastormObjectiveTrackerMixin.MANASTORM_LEVEL_COMPLETED then
            pcall(ManastormObjectiveTrackerMixin.MANASTORM_LEVEL_COMPLETED, ManastormObjectiveTrackerMixin)
        end
    elseif eventName == "MAX_COMPLETED_MANASTORM_LEVEL_UPDATED" then
        -- Re-request state to refresh max levels; UI refreshes on next poll
        LoomNet.send(CS.REQUEST_MANASTORM_STATE, "")
    elseif eventName == "ACTIVE_MANASTORM_UPDATED" then
        if ManastormObjectiveTrackerMixin and ManastormObjectiveTrackerMixin.ACTIVE_MANASTORM_UPDATED then
            pcall(ManastormObjectiveTrackerMixin.ACTIVE_MANASTORM_UPDATED, ManastormObjectiveTrackerMixin)
        end
    elseif eventName == "ENTER_MANASTORM_RESULT" then
        if ManastormQueueMixin then
            pcall(ManastormQueueMixin.OnEvent, ManastormQueueMixin, "ENTER_MANASTORM_RESULT", args)
        end
    elseif eventName == "LEAVE_MANASTORM_RESULT" then
        if ManastormQueueMixin then
            pcall(ManastormQueueMixin.OnEvent, ManastormQueueMixin, "LEAVE_MANASTORM_RESULT", args)
        end
    end
end)

-- Request state on login.
local loginFrame = CreateFrame("Frame")
loginFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
loginFrame:SetScript("OnEvent", function(self)
    LoomNet.send(CS.REQUEST_MANASTORM_STATE, "")
    LoomNet.send(CS.REQUEST_MANASTORM_LOADOUT_GET, "")
end)

-- ── C_Manastorm API ───────────────────────────────────────────────────────────
C_Manastorm = C_Manastorm or {}
local CM = C_Manastorm

CM.IsInManastorm         = function() return state.inManastorm end
CM.GetActiveLevel        = function() return state.level end
CM.GetActiveManastormID  = function() return state.inManastorm and state.sessionId or nil end
CM.GetActiveManastormType = function() return state.manastormType end

CM.GetBoss = function()
    -- encounterID, chaoticStacks, bossHpPct, bossDmgPct
    return state.bossEntry, state.chaoticStacks, state.bossHpPct, state.bossDmgPct
end

CM.GetManastormCacheInfo = function()
    -- numCaches, additionalCacheChance, itemID
    -- Reward a bonus cache at every 5th level completed (simplified).
    local caches = state.level > 0 and math.floor(state.level / 5) or 0
    local chance  = math.min(95, state.level * 5)
    return caches, chance, 49426  -- 49426 = Satchel of Spoils placeholder
end

CM.GetStageBonusExperience = function()
    if state.level == 0 then return nil end
    return 1.0 + state.level * 0.05  -- +5% XP per level
end

CM.GetRewardModifier = function(_manastormId)
    local e, enc, ge, genc = RewardForLevel(state.level > 0 and state.level or 1)
    return e, enc, ge, genc
end

CM.GetExperienceModifier = function(groupSizeBonus, level)
    level = level or state.level or 1
    return 1.0 + (level * 0.05) + ((groupSizeBonus or 0) * 0.02)
end

CM.GetEnterableLevels = function()
    -- Levels 1-20; highlight max-completed+1 as suggested.
    local levels = {}
    local maxDone = math.max(maxCompleted.solo, maxCompleted.duo,
                             maxCompleted.trio, maxCompleted.group)
    for i = maxDone + 1, 1, -1 do table.insert(levels, i) end
    -- Ensure at least level 1 is available.
    if #levels == 0 then table.insert(levels, 1) end
    return levels
end

CM.GetMaxCompletedLevels = function(_unit)
    return maxCompleted.total, maxCompleted.solo, maxCompleted.duo,
           maxCompleted.trio,  maxCompleted.group
end

CM.CanEnter = function(level)
    if state.inManastorm then return false, { "ALREADY_IN_MANASTORM" } end
    if not level or level < 1 or level > 20 then
        return false, { "INVALID_MANASTORM_LEVEL" }
    end
    return true, {}
end

CM.CanLeave = function()
    if not state.inManastorm then return false, { "NOT_IN_MANASTORM" } end
    if state.bossHpPct > 50 then
        return false, { "CANNOT_LEAVE_DURING_ENCOUNTER" }
    end
    return true, {}
end

CM.Enter = function(level)
    LoomNet.send(CS.REQUEST_MANASTORM_ENTER, tostring(level or 1))
end

-- Loadout API
CM.GetNumLoadoutSlots       = function() return NUM_LOADOUT_SLOTS end
CM.GetLoadoutSpellAtIndex   = function(i)
    local id = loadoutSpells[i]
    if not id or id == 0 then return nil end
    return { spellID = id }
end
CM.SetLoadoutSpellAtIndex   = function(i, spellId)
    LoomNet.send(CS.REQUEST_MANASTORM_LOADOUT_SET, tostring(i) .. "," .. tostring(spellId or 0))
end
CM.GetAvailableLoadoutSpells = function()
    -- Return the player's known spells as candidates.
    if #availableSpells == 0 then
        for i = 1, GetNumSpellTabs() do
            local _, _, offset, numSpells = GetSpellTabInfo(i)
            for j = offset + 1, offset + numSpells do
                local name, _, spellId = GetSpellBookItemInfo(j, BOOKTYPE_SPELL)
                if name and spellId then
                    table.insert(availableSpells, { spellID = spellId, name = name })
                end
            end
        end
    end
    return availableSpells
end
