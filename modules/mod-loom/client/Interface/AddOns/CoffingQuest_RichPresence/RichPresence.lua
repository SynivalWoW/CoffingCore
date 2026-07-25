--[[ CoffingQuest Discord Rich Presence (addon side)
     Gathers live game state on the main thread and hands it to AwesomeWotlk's
     SetDiscordActivity(...), which forwards it to Discord over the IPC pipe.

     SETUP:
       1) Put your Discord Application ID in APP_ID below.
       2) In the Discord Developer Portal -> your app -> Rich Presence -> Art Assets,
          upload a large image with the key set in LARGE_IMAGE (default "logo"),
          and optional small class icons with the keys in CLASS_ICON (e.g. "druid").
     Nothing else is required — the AwesomeWotlk DLL registers SetDiscordActivity.
--]]

local APP_ID      = "1510919023658012822"
-- These two MUST match the asset NAMES you set in the Discord Dev Portal
-- (your app -> Rich Presence -> Art Assets). Rename them there to match, or edit here.
local LARGE_IMAGE = "logo"        -- big image: the wolf crest
local LARGE_TEXT  = "CoffingQuest"
local SMALL_IMAGE = "sigil"       -- fallback small badge when class is unknown
local UPDATE_SECS = 10            -- how often to refresh (Discord rate-limits ~5/20s)

-- Small image per class: the player's class shows as the small overlay badge.
-- Name these Discord Art Assets to match (warrior, paladin, ...), or change the values.
local CLASS_ICON = {
    WARRIOR = "warrior", PALADIN = "paladin", HUNTER = "hunter", ROGUE = "rogue",
    PRIEST = "priest", DEATHKNIGHT = "deathknight", SHAMAN = "shaman",
    MAGE = "mage", WARLOCK = "warlock", DRUID = "druid",
}

local sessionStart = time()
local enabled = true
local ROMAN = { "I", "II", "III", "IV" }

-- Safe readers for live CoffingQuest state (guarded; never error the addon if a
-- Loom module hasn't loaded yet).
local function safeDifficulty()
    local pe = _G.ProjectEbonhold
    if pe and pe.HardmodeService and pe.HardmodeService.GetCurrentDifficulty then
        local ok, d = pcall(pe.HardmodeService.GetCurrentDifficulty)
        if ok and type(d) == "number" then return d end
    end
end

local function safeEmbers()
    if type(_G.CoffingQuest_GetBankedEmbers) == "function" then
        local ok, e = pcall(_G.CoffingQuest_GetBankedEmbers)
        if ok and type(e) == "number" then return e end
    end
end

local function gather()
    if not enabled then return end
    if type(SetDiscordActivity) ~= "function" then return end   -- AwesomeWotlk lib not present
    local name = UnitName and UnitName("player")
    if not name then return end                                  -- not in world yet

    local level = UnitLevel("player") or 1
    local className, classFile = UnitClass("player")             -- localized, FILE token
    className = className or "Adventurer"

    -- Top line: "Lvl 80 Druid"
    local details = string.format("Lvl %d %s", level, className)

    -- Second line: zone, plus the live Torment tier when above Normal.
    local zone = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText()) or ""
    local state = zone
    local diff = safeDifficulty()
    if diff and diff > 1 then
        local t = ROMAN[diff - 1] or tostring(diff - 1)
        state = (zone ~= "" and (zone .. " · ") or "") .. "Torment " .. t
    end
    -- Optional external override: any Loom addon may define a richer line.
    if type(CoffingQuest_GetPresenceState) == "function" then
        local ok, s = pcall(CoffingQuest_GetPresenceState)
        if ok and s and s ~= "" then state = s end
    end

    -- Small badge: the player's class; hover shows name + banked Embers when available.
    local smallImg = (classFile and CLASS_ICON[classFile]) or SMALL_IMAGE
    local embers = safeEmbers()
    local smallTxt = embers and string.format("%s · %d Embers", name, embers)
                     or (name .. (zone ~= "" and (" — " .. zone) or ""))

    SetDiscordActivity(APP_ID, details, state, LARGE_IMAGE, LARGE_TEXT, smallImg, smallTxt, sessionStart)
end

local f = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP",
                     "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED" }) do
    f:RegisterEvent(e)
end
f:SetScript("OnEvent", function() gather() end)

local acc = 0
f:SetScript("OnUpdate", function(self, elapsed)
    acc = acc + elapsed
    if acc >= UPDATE_SECS then acc = 0; gather() end
end)

-- /cqrp  — toggle / refresh / status
SLASH_CQRP1 = "/cqrp"
SlashCmdList["CQRP"] = function(msg)
    msg = (msg or ""):lower()
    if msg == "off" then
        enabled = false
        if type(ClearDiscordActivity) == "function" then ClearDiscordActivity() end
        DEFAULT_CHAT_FRAME:AddMessage("|cffb98cffCQ Rich Presence:|r off")
    elseif msg == "on" then
        enabled = true; gather()
        DEFAULT_CHAT_FRAME:AddMessage("|cffb98cffCQ Rich Presence:|r on")
    else
        local have = (type(SetDiscordActivity) == "function") and "yes" or "NO (AwesomeWotlk not loaded)"
        local idset = (APP_ID ~= "REPLACE_WITH_YOUR_DISCORD_APPLICATION_ID") and "yes" or "NO (edit RichPresence.lua)"
        DEFAULT_CHAT_FRAME:AddMessage("|cffb98cffCQ Rich Presence|r — enabled: " .. tostring(enabled)
            .. " | AwesomeWotlk API: " .. have .. " | App ID set: " .. idset)
        gather()
    end
end
