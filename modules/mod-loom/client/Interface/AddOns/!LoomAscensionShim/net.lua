--[[ !LoomAscensionShim/net.lua — LoomNet

     The AAM0x9 client transport for the bundled Ascension addons. They are
     separate addons from the Loom (Ebonhold) addon, so they get their own copy
     of the comm core here in the shim (which loads first). Both talk to the
     same server-side LoomComm — the server doesn't care which client addon a
     frame came from.

       LoomNet.send(opcode, body)        -- client -> server
       LoomNet.on(opcode, handler)       -- server -> client  (handler(body))

     The Ascension C_* reconstructions (Collections, Manastorm, ...) request and
     receive their data over this. Ascension opcodes live in a high range
     (2000+) to stay clear of the Ebonhold opcode space.
]]

local PREFIX = "AAM0x9"
local handlers = {}

local function on(id, fn) handlers[id] = fn end

local function send(id, body)
    local me = UnitName("player")
    local payload = tostring(id)
    if body and body ~= "" then payload = payload .. "\t" .. body end

    if string.len(payload) <= 240 then
        SendAddonMessage(PREFIX, payload, "WHISPER", me)
    else
        local b = body or ""
        local chunks, pos = {}, 1
        while pos <= string.len(b) do
            table.insert(chunks, string.sub(b, pos, pos + 179))
            pos = pos + 180
        end
        local mid = string.format("%04X", math.random(0, 65535))
        for idx, chunk in ipairs(chunks) do
            SendAddonMessage(PREFIX, string.format("%s\t@%s\t%03X/%03X\t%s",
                tostring(id), mid, idx, #chunks, chunk), "WHISPER", me)
        end
    end
end

local inflight = {}
-- Expire partial reassemblies so a single dropped chunk cannot pin a mid forever
-- (without this, a lost frame leaks the buffer and blocks any later same-mid reuse).
local function cleanupExpired()
    local now = GetTime()
    for k, v in pairs(inflight) do
        if now - (v.t0 or now) > 15 then inflight[k] = nil end
    end
end
local function dispatch(prefix, payload)
    if prefix ~= PREFIX then return end
    cleanupExpired()
    local evtStr, rest = payload:match("^(%d+)\t(.*)$")
    if not evtStr then return end
    local evt = tonumber(evtStr, 10)

    local mid, idx, tot, slice = rest:match(
        "^@([0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])\t([0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])/([0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])\t(.*)$")
    if mid then
        local key = evt .. ":" .. mid
        local rec = inflight[key]
        if not rec then rec = { total = tonumber(tot, 16), got = 0, parts = {}, t0 = GetTime() }; inflight[key] = rec end
        local i = tonumber(idx, 16)
        if i >= 1 and i <= rec.total and not rec.parts[i] then
            rec.parts[i] = slice; rec.got = rec.got + 1
        end
        if rec.got == rec.total then
            local out = table.concat(rec.parts, "", 1, rec.total)
            inflight[key] = nil
            local h = handlers[evt]
            if h then pcall(h, out) end
        end
        return
    end

    local h = handlers[evt]
    if h then pcall(h, rest) end
end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("CHAT_MSG_ADDON")
f:SetScript("OnEvent", function(_, e, ...)
    if e == "ADDON_LOADED" then
        local name = ...
        if name == "!LoomAscensionShim" and RegisterAddonMessagePrefix then
            RegisterAddonMessagePrefix(PREFIX)
        end
    elseif e == "CHAT_MSG_ADDON" then
        local prefix, payload = ...
        if payload and payload ~= "" then dispatch(prefix, payload) end
    end
end)

-- Ascension server-backed opcodes (2000+; CS = client->server, SS = server->client)
LoomNet = {
    send = send,
    on = on,
    CS = {
        REQUEST_APPEARANCE_CATALOG   = 2000,
        REQUEST_APPEARANCE_COLLECTED = 2001,
        REQUEST_SET_APPEARANCE       = 2002,
        -- Character Advancement
        REQUEST_ADV_CATALOG          = 2100,
        REQUEST_ADV_KNOWN            = 2101,
        REQUEST_ADV_LEARN            = 2102,  -- "<entryId>"
        REQUEST_ADV_UNLEARN          = 2103,  -- "<entryId>"
        REQUEST_ADV_LOCK             = 2104,  -- "<entryId>,<0|1>"
        REQUEST_ADV_INSPECT          = 2105,  -- "<targetName>"
        REQUEST_ADV_APPLY_BUILD      = 2106,  -- "<entry>:<rank>;..."
        -- Skill Cards
        REQUEST_CARDS_OWNED          = 2200,
        REQUEST_BUY_BOOSTER          = 2201,  -- "<amount>"
        -- Mystic Enchants
        REQUEST_ENCHANT_CATALOG      = 2300,
        REQUEST_ENCHANT_KNOWN        = 2301,
        REQUEST_BUY_MYSTIC_EXTRACT   = 2302,
        REQUEST_APPLY_MYSTIC_ENCHANTS     = 2303,  -- "<slot>:C:<spellID>;..."
        REQUEST_REFORGE_MYSTIC_ITEM       = 2304,  -- "" (consumes one untarnished scroll)
        REQUEST_DISENCHANT_MYSTIC_ITEM    = 2305,  -- "<scrollId>,<needExtract 0|1>"
        REQUEST_PURCHASE_MYSTIC_SCROLL    = 2306,  -- ""
        REQUEST_COLLECTION_REFORGE_MYSTIC = 2307,  -- "0,<spellID>"
        REQUEST_DESTROY_MYSTIC_ENCHANT    = 2308,  -- "<slot>"
        REQUEST_MYSTIC_SCROLLS            = 2309,  -- ""
        -- Manastorm
        REQUEST_MANASTORM_STATE      = 2400,
        REQUEST_MANASTORM_ENTER      = 2401,
        REQUEST_MANASTORM_LEAVE      = 2402,
        REQUEST_MANASTORM_LOADOUT_GET = 2403,
        REQUEST_MANASTORM_LOADOUT_SET = 2404,
        -- Mythic Plus
        REQUEST_MPLUS_STATE          = 2510,  -- ask for active-keystone state
        REQUEST_MPLUS_ACTIVATE       = 2511,  -- activate the socketed keystone
        REQUEST_KEYSTONE_INFO        = 2512,  -- "<keystoneItemId>"
        REQUEST_MPLUS_MAPDATA        = 2513,  -- "<dungeonId>"
        -- Challenges / Trials
        REQUEST_CHALLENGES_QUERY     = 2800,
        REQUEST_CHALLENGE_START      = 2801,  -- "<challengeId>"
        REQUEST_CHALLENGE_STOP       = 2802,
        REQUEST_CHALLENGE_COMPLETIONS= 2803,
        REQUEST_TRIALS_QUERY         = 2810,
        REQUEST_TRIAL_ACTIVATE       = 2811,  -- "<trialId>"
        REQUEST_TRIAL_DEACTIVATE     = 2812,
        REQUEST_TRIAL_SAVE           = 2813,  -- "<name>\t<body>"
        REQUEST_TRIAL_DELETE         = 2814,  -- "<trialId>"
        REQUEST_TRIAL_RATE           = 2815,  -- "<trialId>"
        -- Build library / editor
        REQUEST_BUILDS_QUERY         = 2900,  -- "<filter>"
        REQUEST_BUILD_GET            = 2901,  -- "<buildId>"
        REQUEST_BUILD_SAVE           = 2902,  -- "<name>\t<class>\t<spec>\t<body>"
        REQUEST_BUILD_RATE           = 2903,  -- "<buildId>"
        REQUEST_BUILD_DELETE         = 2904,  -- "<buildId>"
        REQUEST_BUILD_BOOKMARK       = 2905,  -- "<buildId>,<0|1>"
    },
    SS = {
        SEND_APPEARANCE_CATALOG      = 2000,
        SEND_APPEARANCE_COLLECTED    = 2001,
        SEND_SET_APPEARANCE_RESULT   = 2002,
        -- Character Advancement
        SEND_ADV_CATALOG             = 2100,
        SEND_ADV_KNOWN               = 2101,
        SEND_ADV_ACTION_RESULT       = 2102,  -- "<entryId>,<0|1>,<reason?>"
        SEND_ADV_INSPECT             = 2105,  -- "<guidLow>,<ae>,<te>,<cp>|<entry>:<rank>:<locked>;..."
        -- Skill Cards
        SEND_CARDS_OWNED             = 2200,  -- "<packCost>|<cardId>;<cardId>;..."
        SEND_BOOSTER_RESULT          = 2201,  -- "<0|1>|<cardId>;<cardId>;..."
        -- Mystic Enchants
        SEND_ENCHANT_CATALOG         = 2300,  -- "<spell>,<name>,<desc>,<quality>,<maxstack>,<icon>;..."
        SEND_ENCHANT_KNOWN           = 2301,  -- "<scrolls>,<progress>,<level>,<cost>|<spell>:<stacks>;..."
        SEND_MYSTIC_RESULT           = 2302,  -- "<0|1>|<spell>"
        SEND_MYSTIC_ENCHANT_APPLY_RESULT              = 2303,  -- "<token>"
        SEND_MYSTIC_ENCHANT_REFORGE_RESULT            = 2304,  -- "<token>,<newSpell>"
        SEND_MYSTIC_ENCHANT_DISENCHANT_RESULT         = 2305,  -- "<token>,<spell>"
        SEND_MYSTIC_ENCHANT_PURCHASE_RESULT           = 2306,  -- "<token>"
        SEND_MYSTIC_ENCHANT_COLLECTION_REFORGE_RESULT = 2307,  -- "<token>,<newSpell>"
        SEND_MYSTIC_ENCHANT_DESTROY_RESULT            = 2308,  -- "<token>,<slot>"
        SEND_MYSTIC_SCROLLS                           = 2310,  -- "<scrollId>:<enchantSpell>;..."
        SEND_MYSTIC_SLOTS                             = 2311,  -- "<slot>:<spell>;..."
        -- Manastorm
        SEND_MANASTORM_STATE         = 2400,  -- "<inM>,<lvl>,<sid>,<type>,<boss>,<stacks>,<hpPct>,<dmgPct>,<done>"
        SEND_MANASTORM_ENTER_RESULT  = 2401,  -- "ENTER_MANASTORM_OK" | "FAIL,<reason>"
        SEND_MANASTORM_LEAVE_RESULT  = 2402,  -- "LEAVE_MANASTORM_OK" | "FAIL,<reason>"
        SEND_MANASTORM_LOADOUT       = 2403,  -- "<numSlots>|<spellId>;<spellId>;..."
        SEND_MANASTORM_EVENT         = 2404,  -- "<eventName>[,<args>]"
        -- Mythic Plus
        SEND_MPLUS_STATE             = 2510,  -- "<active>,<lvl>,<dungeon>,<timeLeft>,<timeLimit>,<trashDead>,<trashReq>,<encDone>,<encReq>,<champDead>,<champReq>|<affix>;<affix>;..."
        SEND_MPLUS_ACTIVATE_RESULT   = 2511,  -- "1" | "0,<reason>"
        SEND_KEYSTONE_INFO           = 2512,  -- "<keystoneItemId>,<level>,<dungeon>"
        SEND_MPLUS_MAPDATA           = 2513,  -- "<dungeon>,<finalEncounter>,<trashReq>|<encId>:<encName>;..."
        -- Challenges / Trials
        SEND_CHALLENGES_LIST         = 2800,  -- "<id>,<name>,<groupId>,<active>,<completions>;..."
        SEND_CHALLENGE_RESULT        = 2801,  -- "1" | "0,<reason>"
        SEND_CHALLENGE_COMPLETIONS   = 2803,  -- "<id>:<count>:<bestLevel>;..."
        SEND_TRIALS_LIST             = 2810,  -- "<id>,<name>,<owned>,<active>,<rating>;..."
        SEND_TRIAL_RESULT            = 2811,  -- "1" | "0,<reason>"
        -- Build library
        SEND_BUILDS_LIST             = 2900,  -- "<id>,<name>,<class>,<spec>,<rating>,<owned>,<bookmarked>;..."
        SEND_BUILD_DETAIL            = 2901,  -- "<id>|<entry>:<rank>;..."
        SEND_BUILD_RESULT            = 2902,  -- "1,<newId?>" | "0,<reason>"
    },
}
