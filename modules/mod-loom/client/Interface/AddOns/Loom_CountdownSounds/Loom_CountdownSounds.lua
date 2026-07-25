-- Loom Countdown Sounds — plays the countdown tick/finish cues on run-start
-- countdowns (Manastorm / Mythic+ / Challenge). Original CoffingQuest addon;
-- no edits to Ascension's files. 3.3.5.12340-safe (frame OnUpdate, no C_Timer).

local SND_TICK   = "Interface\\AddOns\\AscensionUI\\Sounds\\UI_COUNTDOWN_TIMER.wav"
local SND_FINISH = "Interface\\AddOns\\AscensionUI\\Sounds\\UI_COUNTDOWN_FINISHED.wav"

local defaults = { enabled = true, seconds = 5 }

local f = CreateFrame("Frame")
local active, remaining, accum = false, 0, 0

local function DB()
    LoomCountdownSoundsDB = LoomCountdownSoundsDB or {}
    for k, v in pairs(defaults) do
        if LoomCountdownSoundsDB[k] == nil then LoomCountdownSoundsDB[k] = v end
    end
    return LoomCountdownSoundsDB
end

-- Begin an N-second audible countdown: a tick on each whole second, the finish
-- cue at zero. Re-triggering restarts it.
local function StartCountdown(seconds)
    local db = DB()
    if not db.enabled then return end
    seconds = seconds or db.seconds or 5
    if seconds < 1 then seconds = 1 end
    remaining, accum, active = seconds, 0, true
    PlaySoundFile(SND_TICK)           -- first tick immediately
    f:SetScript("OnUpdate", function(_, elapsed)
        accum = accum + elapsed
        if accum < 1 then return end
        accum = accum - 1
        remaining = remaining - 1
        if remaining > 0 then
            PlaySoundFile(SND_TICK)
        else
            PlaySoundFile(SND_FINISH)
            active = false
            f:SetScript("OnUpdate", nil)
        end
    end)
end
_G.LoomCountdownSounds_Start = StartCountdown   -- exposed for other code to call

-- ── Triggers ────────────────────────────────────────────────────────────────
-- Challenge start is a real client event in this build.
local function tryRegister(ev)
    local ok = pcall(function() f:RegisterEvent(ev) end)
    return ok
end

f:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        DB()
        -- Mythic+ countdown fires through the Ascension mixin method; hook it so
        -- we react without owning the event bus. Guard for load order.
        local mix = _G.MythicPlusObjectiveTrackerMixin
        if mix and type(mix.MYTHIC_PLUS_COUNTDOWN_STARTED) == "function" then
            hooksecurefunc(mix, "MYTHIC_PLUS_COUNTDOWN_STARTED", function()
                StartCountdown()
            end)
        end
        tryRegister("CHALLENGE_START_RESPONSE")
        -- Manastorm: add its start event here once identified, e.g.
        -- tryRegister("MANASTORM_RUN_STARTED")
    elseif event == "CHALLENGE_START_RESPONSE" then
        StartCountdown()
    end
end)
f:RegisterEvent("PLAYER_LOGIN")

-- ── Slash: /cqcd  test ;  /cqcd 7  set seconds ;  /cqcd off|on ────────────────
SLASH_LOOMCD1 = "/cqcd"
SlashCmdList["LOOMCD"] = function(msg)
    local db = DB()
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "off" then db.enabled = false; print("|cff66ccffCountdown sounds:|r off")
    elseif msg == "on" then db.enabled = true; print("|cff66ccffCountdown sounds:|r on")
    elseif tonumber(msg) then db.seconds = tonumber(msg); print("|cff66ccffCountdown length:|r "..db.seconds.."s")
    else print("|cff66ccffCountdown test|r ("..(db.seconds or 5).."s):"); StartCountdown() end
end
