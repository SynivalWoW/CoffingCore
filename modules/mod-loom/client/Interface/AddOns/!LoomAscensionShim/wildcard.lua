--[[ !LoomAscensionShim/wildcard.lua
     C_Wildcard reconstruction for Ascension_WildCard (the random-ability roll /
     RapidRolling UI). Pure client logic over the advancement cache (LoomAdv):
     desired/undesired filters + a roll that learns a random eligible unlearned
     entry. No new server — rolls just call the advancement learn path.
]]
local W  = C_Wildcard
local CA = C_CharacterAdvancement

local desired, undesired = {}, {}     -- [entryId] = true
local fDesired, fUndesired = {}, {}   -- sorted id lists for the UI

local function entries() return (LoomAdv and LoomAdv.Entries()) or {} end
local function known()   return (LoomAdv and LoomAdv.Known()) or {} end
local function isLearnable(id)
    local e = entries()[id]
    return e ~= nil and not known()[id]
end

local function rebuild()
    fDesired, fUndesired = {}, {}
    for id in pairs(desired) do if isLearnable(id) then fDesired[#fDesired+1] = id end end
    for id in pairs(undesired) do if entries()[id] then fUndesired[#fUndesired+1] = id end end
    table.sort(fDesired); table.sort(fUndesired)
end

W.AddDesiredID        = function(id) desired[id] = true; undesired[id] = nil; rebuild() end
W.RemoveDesiredID     = function(id) desired[id] = nil; rebuild() end
W.AddUndesiredID      = function(id) undesired[id] = true; desired[id] = nil; rebuild() end
W.RemoveUndesiredID   = function(id) undesired[id] = nil; rebuild() end
W.IsDesiredID         = function(id) return desired[id] == true end
W.IsUndesiredID       = function(id) return undesired[id] == true end
W.ClearDesiredSpells  = function() desired = {}; rebuild() end
W.ClearUndesiredSpells= function() undesired = {}; rebuild() end
W.CanAddDesiredID     = function(id) return isLearnable(id) and not undesired[id] end
W.CanAddUndesiredID   = function(id) return entries()[id] ~= nil and not desired[id] end
W.AddAllDesiredFilter = function() for id in pairs(entries()) do if isLearnable(id) and not undesired[id] then desired[id] = true end end rebuild() end

W.SetFilteredDesiredEntries        = function() rebuild() end
W.SetFilteredUndesiredEntries      = function() rebuild() end
W.GetNumFilteredDesiredEntries     = function() return #fDesired end
W.GetNumFilteredUndesiredEntries   = function() return #fUndesired end
W.GetFilteredDesiredEntryAtIndex   = function(i) return entries()[fDesired[i]] end
W.GetFilteredUndesiredEntryAtIndex = function(i) return entries()[fUndesired[i]] end

-- pool of eligible unlearned entries (desired first, undesired excluded)
local function pool()
    local p = {}
    if next(desired) then
        for id in pairs(desired) do if isLearnable(id) then p[#p+1] = id end end
    end
    if #p == 0 then
        for id in pairs(entries()) do if isLearnable(id) and not undesired[id] then p[#p+1] = id end end
    end
    return p
end

W.CanRollAbilities = function() return #pool() > 0 end
W.GetNextUnlearnedID = function() return CA.GetNextUnlearnedID and CA.GetNextUnlearnedID() or nil end
W.RollAbilities = function()
    local p = pool()
    if #p == 0 then return end
    local id = p[math.random(1, #p)]
    if LoomAdv then LoomAdv.Learn(id) end
    return id
end
W.UnlearnAbility = function(id) if CA.UnlearnID then CA.UnlearnID(id) end end
W.CanResetAbilities = function() return next(known()) ~= nil end
W.ResetAbilities    = function() for id, k in pairs(known()) do if not k.locked and CA.UnlearnID then CA.UnlearnID(id) end end end

-- RapidRolling: roll repeatedly up to a cap.
W.CanUseRapidRolling   = function() return true end
W.CanStartRapidRolling = function() return #pool() > 0 end
W.GetMaximumRapidRolls = function() return math.min(#pool(), 20) end
W.StartRapidRolling = function(n)
    n = math.min(n or W.GetMaximumRapidRolls(), W.GetMaximumRapidRolls())
    for _ = 1, n do W.RollAbilities() end
end
W.GetRapidRollAbilityBreakpointInfo = function() return { current = 0, next = 0 } end
W.GetRapidRollTalentBreakpointInfo  = function() return { current = 0, next = 0 } end
W.GetRollIcons = function() return { "Interface\\Icons\\INV_Misc_Dice_01", "Interface\\Icons\\INV_Misc_Dice_02" } end

-- Repurchase economy doesn't exist on CoffingQuest (rolls are free) -> inert.
W.CanRepurchaseAnyRolls        = function() return false end
W.CanRepurchaseRolls           = function() return false end
W.CanRepurchaseTalentRolls     = function() return false end
W.GetNumRepurchasableRolls     = function() return 0 end
W.GetNumRepurchasableTalentRolls = function() return 0 end
W.GetRepurchaseRollCost        = function() return 0 end
W.GetRepurchaseTalentRollCost  = function() return 0 end
W.RepurchaseRolls              = function() end
W.RepurchaseTalentRolls        = function() end
