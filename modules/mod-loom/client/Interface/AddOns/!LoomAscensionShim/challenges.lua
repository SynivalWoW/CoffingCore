--[[ !LoomAscensionShim/challenges.lua
     C_Challenge + C_TrialCreator reconstruction for Ascension_ChallengesUI.
     Server-backed by LoomChallenges.cpp (opcodes 2800-2815); answers the UI's
     synchronous queries from a LoomNet state cache.
]]
local CH = C_Challenge
local TC = C_TrialCreator
local CS, SS = LoomNet.CS, LoomNet.SS

local challenges = {}    -- array { id, name, groupId, active, completions }
local completions = {}   -- [id] = { count, best }
local trials = {}        -- array { id, name, owned, active, rating }
local cfilter, tfilter = nil, nil

LoomNet.on(SS.SEND_CHALLENGES_LIST, function(body)
    challenges = {}
    for rec in body:gmatch("([^;]+)") do
        local id, name, grp, active, comp = rec:match("(%d+),([^,]*),(%d+),([01]),(%d+)")
        if id then challenges[#challenges+1] = { id = tonumber(id), name = name, groupId = tonumber(grp),
            active = active == "1", completions = tonumber(comp) } end
    end
end)
LoomNet.on(SS.SEND_CHALLENGE_COMPLETIONS, function(body)
    completions = {}
    for rec in body:gmatch("([^;]+)") do
        local id, c, b = rec:match("(%d+):(%d+):(%d+)")
        if id then completions[tonumber(id)] = { count = tonumber(c), best = tonumber(b) } end
    end
end)
LoomNet.on(SS.SEND_TRIALS_LIST, function(body)
    trials = {}
    for rec in body:gmatch("([^;]+)") do
        local id, name, owned, active, rating = rec:match("(%d+),([^,]*),([01]),([01]),(%-?%d+)")
        if id then trials[#trials+1] = { id = tonumber(id), name = name, owned = owned == "1",
            active = active == "1", rating = tonumber(rating) } end
    end
end)

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    LoomNet.send(CS.REQUEST_CHALLENGES_QUERY, "")
    LoomNet.send(CS.REQUEST_CHALLENGE_COMPLETIONS, "")
    LoomNet.send(CS.REQUEST_TRIALS_QUERY, "")
end)

local function cfiltered()
    if not cfilter then return challenges end
    local t = {}; for _, c in ipairs(challenges) do if c.groupId == cfilter then t[#t+1] = c end end; return t
end

-- ── C_Challenge ──────────────────────────────────────────────────────────────
CH.GetNumChallenges        = function() return #cfiltered() end
CH.GetChallengeAtIndex     = function(i) return cfiltered()[i] end
CH.GetChallengeIDByIndex   = function(i) local c = cfiltered()[i]; return c and c.id end
CH.GetChallengeInfo        = function(id) for _, c in ipairs(challenges) do if c.id == id then return c end end end
CH.GetChallengesWithGroupID= function(g) local t = {}; for _, c in ipairs(challenges) do if c.groupId == g then t[#t+1] = c end end return t end
CH.SetChallengeFilter      = function(g) cfilter = g end
CH.IsChallengeActive       = function(id) local c = CH.GetChallengeInfo(id); return c and c.active end
CH.CanActivateChallenge    = function(id) local c = CH.GetChallengeInfo(id); return c ~= nil and not c.active end
CH.CanDeactivateChallenge  = function(id) local c = CH.GetChallengeInfo(id); return c ~= nil and c.active end
CH.StartChallenge          = function(id) LoomNet.send(CS.REQUEST_CHALLENGE_START, tostring(id)) end
CH.StopChallenge           = function(id) LoomNet.send(CS.REQUEST_CHALLENGE_STOP, tostring(id or 0)) end
CH.QueryChallengeCompletions = function() LoomNet.send(CS.REQUEST_CHALLENGE_COMPLETIONS, "") end
CH.GetChallengeCompletion  = function(id) local d = completions[id]; return d and d.count or 0, d and d.best or 0 end
CH.GetChallengeCompletions = function() return completions end
CH.GetChallengeLevels      = function() return { 1, 2, 3, 4, 5 } end
CH.HasBrokenChallengeRule   = function() return false end
CH.GetConditionLocalization = function(_c) return "" end
CH.GetModifierLocalization  = function(_m) return "" end
CH.GetRuleLocalization      = function(_r) return "" end

-- ── C_TrialCreator ───────────────────────────────────────────────────────────
local function tfiltered() return trials end
TC.QueryTrials          = function() LoomNet.send(CS.REQUEST_TRIALS_QUERY, "") end
TC.SetTrialFilter       = function(f) tfilter = f end
TC.GetNumTrials         = function() return #tfiltered() end
TC.GetTrialAtIndex      = function(i) return tfiltered()[i] end
TC.GetTrialIDByIndex    = function(i) local t = tfiltered()[i]; return t and t.id end
TC.GetTrialInfo         = function(id) for _, t in ipairs(trials) do if t.id == id then return t end end end
TC.GetActiveTrial       = function() for _, t in ipairs(trials) do if t.active then return t end end end
TC.CanActivateTrial     = function(id) local t = TC.GetTrialInfo(id); return t ~= nil and not t.active end
TC.CanDeactivateTrial   = function(id) local t = TC.GetTrialInfo(id); return t ~= nil and t.active end
TC.CanEditTrial         = function(id) local t = TC.GetTrialInfo(id); return t ~= nil and t.owned end
TC.CanSaveTrial         = function() return true end
TC.ActivateTrial        = function(id) LoomNet.send(CS.REQUEST_TRIAL_ACTIVATE, tostring(id)) end
TC.DeactivateTrial      = function(id) LoomNet.send(CS.REQUEST_TRIAL_DEACTIVATE, tostring(id or 0)) end
TC.DeleteTrial          = function(id) LoomNet.send(CS.REQUEST_TRIAL_DELETE, tostring(id)) end
TC.RateTrial            = function(id) LoomNet.send(CS.REQUEST_TRIAL_RATE, tostring(id)) end
TC.SaveTrial            = function(name, body) LoomNet.send(CS.REQUEST_TRIAL_SAVE, (name or "Trial") .. "\t" .. (body or "")) end
TC.GetTrialCompletion   = function(_id) return 0 end
TC.GetTrialCompletions  = function() return {} end
TC.QueryTrialCompletions= function() end
