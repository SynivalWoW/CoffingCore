--[[ !LoomShim/net.lua — LoomNet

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

local function on(id, fn) if id == nil then return end handlers[id] = fn end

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
        if name == "!LoomShim" and RegisterAddonMessagePrefix then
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
        -- Skill-tree spec loadouts (Ebonhold low band). The 5 reserved spec slots
        -- (1-5) reuse the existing loadout opcodes for save/select; only rename is
        -- new. REQUEST_RENAME_SPEC body = "<slot 1-5>|<name>"; the server replies
        -- with the normal SEND_LOADOUTS (3) state re-push. Lockstep w/ LoomComm.h.
        REQUEST_RENAME_SPEC          = 6,     -- "<slot>|<name>" rename a reserved spec slot
        -- Loom Item Attunement (CoffingQuest_Attunement). 70-72. Lockstep w/ LoomComm.h CS.
        REQUEST_ATTUNE_STATE         = 70,    -- "" -> SS 116 + SS 117 meters
        REQUEST_ATTUNE_ACTION        = 71,    -- "equip" | "vendor"
        REQUEST_ATTUNE_DIVIDEND      = 72,    -- "" -> SS 118 per-category dividend dump
        REQUEST_APPEARANCE_CATALOG   = 2000,
        REQUEST_APPEARANCE_COLLECTED = 2001,
        REQUEST_SET_APPEARANCE       = 2002,
        REQUEST_SET_ILLUSION         = 2003,  -- "<slot>,<enchantId>" (0 = clear); slot = eq 15/16/17
        REQUEST_OUTFITS              = 2004,  -- "L" list | "S,<id>,<name>,<payload>" save (id 0=new) | "D,<id>" delete
        REQUEST_BUY_ILLUSION         = 2005,  -- "<enchantId>" — buy a weapon illusion with Realm Coins
        REQUEST_VANITY               = 2006,  -- "" — request the unified vanity collection (companions/toys/mounts)
        -- Warbands (account-wide Bank/Currency/Reputation/XP-bonus umbrella). Keep in lockstep with LoomComm.h.
        REQUEST_WARBAND_GOLD_STATE       = 2026,  -- "" -> SS 2036
        REQUEST_WARBAND_GOLD_DEPOSIT     = 2027,  -- "<copper>"
        REQUEST_WARBAND_GOLD_WITHDRAW    = 2028,  -- "<copper>"
        REQUEST_WARBAND_TAB_PURCHASE     = 2029,  -- "<tab_index>"
        REQUEST_WARBAND_CURRENCY_STATE   = 2030,  -- "" -> SS 2037
        REQUEST_WARBAND_REPUTATION_STATE = 2031,  -- "" -> SS 2038
        REQUEST_WARBAND_XP_BONUS_STATE   = 2032,  -- "" -> SS 2039
        REQUEST_WARBAND_BANK_DEPOSIT     = 2033,  -- "item,<entry>,<amt>" deposit into the open Realm Bank tab
        REQUEST_WARBOUND_STATE           = 2034,  -- "" -> SS 2041
        REQUEST_WARBOUND_DEPOSIT         = 2035,  -- "item,<entry>"
        REQUEST_WARBOUND_WITHDRAW        = 2036,  -- "<slot>"
        REQUEST_WARBOUND_CATALOG         = 2037,  -- "" -> SS 2042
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
        -- CoffingQuest Perks (Worldsoul -> XP perks; server LoomPerks.cpp). 2210-2213.
        REQUEST_PERKS_STATE          = 2210,  -- "" -> SS 2210 full perk state
        REQUEST_PERK_RANKUP          = 2211,  -- "<perkId>" rank up by one
        REQUEST_PERK_RESPEC          = 2212,  -- "" clear all allocations (free refund)
        REQUEST_PERK_TOGGLE          = 2213,  -- "<0|1>" set the 10%-of-XP siphon
        -- Mystic Enchants
        REQUEST_ENCHANT_CATALOG      = 2300,
        REQUEST_ENCHANT_KNOWN        = 2301,
        REQUEST_BUY_MYSTIC_EXTRACT   = 2302,  -- RETIRED (v1 gamble)
        REQUEST_APPLY_MYSTIC_ENCHANTS     = 2303,  -- "<gear>:<affix>:<enchant>:<tier>;..."
        REQUEST_MYSTIC_TIER_UP            = 2304,  -- Phase3 Catalyst tier-up: "<enchant>"
        REQUEST_MYSTIC_TARGET_CRAFT       = 2305,  -- Phase3 Essence target-craft: "<enchant>"
        REQUEST_MYSTIC_LOCK_SOCKET        = 2306,  -- Phase3 lock/fracture: "<gear>:<affix>[:<0|1>]"
        REQUEST_COLLECTION_REFORGE_MYSTIC = 2307,  -- RETIRED (v1 gamble)
        REQUEST_DESTROY_MYSTIC_ENCHANT    = 2308,  -- "<gear>:<affix>"
        REQUEST_MYSTIC_SCROLLS            = 2309,  -- RETIRED (v1 gamble)
        -- Manastorm
        REQUEST_MANASTORM_STATE      = 2400,
        REQUEST_MANASTORM_ENTER      = 2401,
        REQUEST_MANASTORM_LEAVE      = 2402,
        REQUEST_MANASTORM_LOADOUT_GET = 2403,
        REQUEST_MANASTORM_LOADOUT_SET = 2404,
        -- Stage-4 in-run spell vendor (2405/2406)
        REQUEST_MANASTORM_SPELL_CATALOG = 2405,  -- "" -> SS 2405 catalog + balances + owned
        REQUEST_MANASTORM_SPELL_BUY     = 2406,  -- "<catalogId>" -> SS 2406 result + SS 2405
        -- Mythic Plus
        REQUEST_MPLUS_STATE          = 2510,  -- ask for active-keystone state
        REQUEST_MPLUS_ACTIVATE       = 2511,  -- activate the socketed keystone
        REQUEST_KEYSTONE_INFO        = 2512,  -- "<keystoneItemId>"
        REQUEST_MPLUS_MAPDATA        = 2513,  -- "<dungeonId>"
        -- Mythic menu (Option B — Mythic intent flag layered on a Heroic instance)
        REQUEST_MYTHIC_MENU_SET      = 2530,  -- "<0|1>" arm/disarm Mythic intent for next entry
        REQUEST_MYTHIC_MENU_STATE    = 2531,  -- "" -> SS 2530 (armed/available/level)
        -- Ser Coffington's Trader Emporium (R2-16)
        REQUEST_EMPORIUM_CATALOG     = 2700,  -- "" -> SS 2700 catalog + Coins/Soul-Shard balances
        REQUEST_EMPORIUM_PURCHASE    = 2701,  -- "<category>,<entryId>" -> SS 2701 result
        -- The Bazaar (rotating cosmetics store; sibling of the Emporium). 2710/2711.
        REQUEST_BAZAAR_CATALOG       = 2710,  -- "" -> SS 2710 current stock + balances + rotation timer
        REQUEST_BAZAAR_PURCHASE      = 2711,  -- "<entryId>" -> SS 2711 result
        -- In-game NPC Creator (GM-only). 2720-2729 (2700/2701 taken by the Emporium).
        REQUEST_NPC_LIST             = 2720,  -- ""        list all custom NPCs
        REQUEST_NPC_GET              = 2721,  -- "<entry>" full row for the editor
        REQUEST_NPC_SAVE             = 2722,  -- "<scalars>|<equip>|<behav>|<name>"  entry 0 = create (old 3-section still accepted)
        REQUEST_NPC_SPAWN            = 2723,  -- "<entry>" spawn at GM position
        REQUEST_NPC_DELETE           = 2724,  -- "<entry>" despawn + drop rows
        REQUEST_NPC_EQUIP            = 2725,  -- "<entry>,<slot>,<a|w>,<value>"  one slot
        REQUEST_NPC_PREVIEW          = 2726,  -- "<entry>" temp-spawn the real mirror path
        REQUEST_NPC_SPAWNS           = 2727,  -- "<entry>" list persisted spawns (guid/map/coords)
        REQUEST_NPC_DESPAWN          = 2728,  -- "<entry>[,<spawnId>]" despawn one spawn (or ALL when spawnId omitted); keeps the definition
        REQUEST_NPC_GOSSIP_CHECK     = 2729,  -- "<menuId>" validate a gossip_menu id (editor affordance)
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
        -- Affix Collection (account-wide unlock store; mod-loom-loot owns the handlers)
        REQUEST_AFFIX_COLLECTION       = 2600,  -- "" (asks for catalog + account collection)
        REQUEST_AFFIX_UNLOCK           = 2601,  -- "<affixId>"
        REQUEST_AFFIX_COLLECTION_APPLY = 2602,  -- "<affixId>,<bag>,<slot>" (server bag/slot coords)
        REQUEST_AFFIX_GRANT_ALL        = 2603,  -- "" (GM only)
        -- Mounts collection — GM-only "Grant All Mounts" (CoffingQuest_Mounts).
        REQUEST_MOUNT_GRANT_ALL        = 2604,  -- "" (GM only)
        -- B2 — per-item affix rank upgrade (mod-loom-loot handlers).
        REQUEST_AFFIX_UPGRADE          = 2605,  -- "<bag>,<slot>,<slotIdx>"
        REQUEST_AFFIX_ITEM_STATE       = 2606,  -- "<bag>,<slot>"
        -- Companions (Option C — lightweight summoned friendly ally; LoomCompanions.cpp).
        -- 2920-2929 band. Lockstep w/ LoomComm.h CS. Per-character selection persisted.
        REQUEST_COMPANION_STATE        = 2920,  -- "" -> SS 2920 (catalog + selected + summoned)
        REQUEST_COMPANION_SELECT       = 2921,  -- "<companionId>" pick + persist the active companion
        REQUEST_COMPANION_SUMMON       = 2922,  -- "" summon the selected companion (follow + assist)
        REQUEST_COMPANION_DISMISS      = 2923,  -- "" despawn the active companion
        REQUEST_COMPANION_CREATE       = 2924,  -- "<displayId>|<name>" create a personal companion
        REQUEST_COMPANION_DELETE       = 2925,  -- "<companionId>" delete one of your own personal companions
        -- Full Character Names (RPHeaven-style First/Middle/Last; LoomFullNames.cpp).
        -- 2940/2941 band. Lockstep w/ LoomComm.h CS. CoffingQuest_FullName addon.
        REQUEST_FULLNAME_GET           = 2940,  -- "" own | "<charName>" by-name -> SS 2940
        REQUEST_FULLNAME_SET           = 2941,  -- "<first>|<middle>|<last>" (middle may be empty) -> SS 2941 + SS 2940
    },
    SS = {
        -- Loom Item Attunement replies. 116-118. Lockstep w/ LoomComm.h SS.
        SEND_ATTUNE_STATE            = 116,   -- "<entry>:<progress>;..."
        SEND_ATTUNE_METERS           = 117,   -- "bagPct,bagN,eqPct,eqN,attunablesInBags"
        SEND_ATTUNE_DIVIDEND         = 118,   -- "<pct>|<cat>#<activeN>#<aStats>#<iStats>~..." (cat order Cloth/Leather/Mail/Plate/Weapon/Misc; stat token "<key>:<val>", ARMOR key -1)
        SEND_APPEARANCE_CATALOG      = 2000,
        SEND_APPEARANCE_COLLECTED    = 2001,
        SEND_SET_APPEARANCE_RESULT   = 2002,
        SEND_ILLUSION_STATE          = 2003,  -- "*<slot>:<enchantId>;..." full per-weapon-slot map (bare "*" = none)
        SEND_OUTFITS                 = 2004,  -- "<id>,<name>,<payload>|..." saved-outfit list (payload = client slot:appId;...)
        SEND_ILLUSION_COLLECTED      = 2005,  -- "<cost>|<id> <id> ..." owned illusion set + buy price | "!<reason>" buy fail
        SEND_VANITY                  = 2006,  -- "<cO>/<cT>,<tO>/<tT>,<mO>|C:<e>:<o> ...;T:<e>:<o> ...;M:<spell> ..."
        -- Warbands replies. Keep in lockstep with LoomComm.h.
        SEND_WARBAND_GOLD_STATE       = 2036,  -- "<copper>,<tabsUnlocked>,<nextTabCostCopper|0>"
        SEND_WARBAND_CURRENCY_STATE   = 2037,  -- "<key>,<amount>;..."
        SEND_WARBAND_REPUTATION_STATE = 2038,  -- "<factionId>,<standing>;..."
        SEND_WARBAND_XP_BONUS_STATE   = 2039,  -- "<altCount>,<pct>"
        SEND_WARBAND_RESULT           = 2040,  -- "1,<msg>" | "0,<msg>"
        SEND_WARBOUND_STATE           = 2041,  -- "<slot>,<entry>,<enchant>,<gem1>,<gem2>,<gem3>,<randomProp>,<durability>;..."
        SEND_WARBOUND_CATALOG         = 2042,  -- "<entry>;<entry>;..."
        -- Character Advancement
        SEND_ADV_CATALOG             = 2100,
        SEND_ADV_KNOWN               = 2101,
        SEND_ADV_ACTION_RESULT       = 2102,  -- "<entryId>,<0|1>,<reason?>"
        SEND_ADV_INSPECT             = 2105,  -- "<guidLow>,<ae>,<te>,<cp>|<entry>:<rank>:<locked>;..."
        -- Skill Cards
        SEND_CARDS_OWNED             = 2200,  -- "<packCost>|<cardId>;<cardId>;..."
        SEND_BOOSTER_RESULT          = 2201,  -- "<0|1>|<cardId>;<cardId>;..."
        -- CoffingQuest Perks (2210-2212)
        SEND_PERKS_STATE             = 2210,  -- "<spendable>,<lifetime>,<committed>,<toggle>_<perkId>:<rank>;..."
        SEND_PERK_RESULT             = 2211,  -- "1,<perkId>,<rank>,<spendable>" | "0,<reason>"
        SEND_PERK_XP                 = 2212,  -- "<spendable>,<lifetime>,<committed>,<toggle>"
        -- Mystic Enchants
        SEND_ENCHANT_CATALOG         = 2300,  -- "<spell>,<name>,<desc>,<quality>,<maxstack>,<icon>,<affix>,<baseMag>;..."
        SEND_ENCHANT_KNOWN           = 2301,  -- "<unlockedTier>,<known>,<level>,<socketCostBase>,<catalyst>,<essence>|<spell>:<stacks>:<maxTier>;..."
        SEND_MYSTIC_RESULT           = 2302,  -- RETIRED (v1 gamble)
        SEND_MYSTIC_ENCHANT_APPLY_RESULT              = 2303,  -- "<token>" (RE_APPLY_OK|RE_APPLY_FAIL)
        SEND_MYSTIC_TIER_UP_RESULT                    = 2304,  -- Phase3: "1,<enchant>,<newTier>" | "0,<reason>"
        SEND_MYSTIC_TARGET_CRAFT_RESULT               = 2305,  -- Phase3: "1,<enchant>" | "0,<reason>"
        SEND_MYSTIC_LOCK_RESULT                       = 2306,  -- Phase3: "1,<gear>,<affix>,<locked>" | "0,<reason>"
        SEND_MYSTIC_ENCHANT_COLLECTION_REFORGE_RESULT = 2307,  -- RETIRED (v1 gamble)
        SEND_MYSTIC_ENCHANT_DESTROY_RESULT            = 2308,  -- "RE_DESTROY_OK,<gear>,<affix>" | "RE_DESTROY_FAIL_LOCKED,..."
        SEND_MYSTIC_SCROLLS                           = 2310,  -- RETIRED (v1 gamble)
        SEND_MYSTIC_SLOTS                             = 2311,  -- "<gear>:<affix>:<enchant>:<tier>:<locked>;..."
        -- Manastorm
        SEND_MANASTORM_STATE         = 2400,  -- "<inM>,<lvl>,<sid>,<type>,<boss>,<stacks>,<hpPct>,<dmgPct>,<done>"
        SEND_MANASTORM_ENTER_RESULT  = 2401,  -- "ENTER_MANASTORM_OK" | "FAIL,<reason>"
        SEND_MANASTORM_LEAVE_RESULT  = 2402,  -- "LEAVE_MANASTORM_OK" | "FAIL,<reason>"
        SEND_MANASTORM_LOADOUT       = 2403,  -- "<numSlots>|<spellId>;<spellId>;..."
        SEND_MANASTORM_EVENT         = 2404,  -- "<eventName>[,<args>]"
        -- Stage-4 in-run spell vendor replies (2405/2406)
        SEND_MANASTORM_SPELL_CATALOG    = 2405,  -- "<coinItem>,<shardItem>,<coins>,<shards>|<id>#<spellId>#<coins>#<shards>#<owned>#<name>---..."
        SEND_MANASTORM_SPELL_BUY_RESULT = 2406,  -- "1,<catalogId>" | "0,<reason>"
        -- Mythic Plus
        SEND_MPLUS_STATE             = 2510,  -- "<active>,<lvl>,<dungeon>,<timeLeft>,<timeLimit>,<trashDead>,<trashReq>,<encDone>,<encReq>,<champDead>,<champReq>|<affix>;<affix>;..."
        SEND_MPLUS_ACTIVATE_RESULT   = 2511,  -- "1" | "0,<reason>"
        SEND_KEYSTONE_INFO           = 2512,  -- "<keystoneItemId>,<level>,<dungeon>"
        SEND_MPLUS_MAPDATA           = 2513,  -- "<dungeon>,<finalEncounter>,<trashReq>|<encId>:<encName>;..."
        -- Mythic menu state (Option B)
        SEND_MYTHIC_MENU_STATE       = 2530,  -- "<armed>,<available>,<level>"
        -- Ser Coffington's Trader Emporium (R2-16)
        SEND_EMPORIUM_CATALOG        = 2700,  -- "<coins>,<shards>|<cat>:<entryId>:<displayId>:<name>;..."
        SEND_EMPORIUM_PURCHASE_RESULT= 2701,  -- "1,<entryId>" | "0,<reason>"
        -- The Bazaar (rotating cosmetics store). 2710/2711.
        SEND_BAZAAR_CATALOG          = 2710,  -- "<coinItem>,<shardItem>,<coins>,<shards>,<secsToRotation>|P<cat>:<rarity>:<c>:<s>;...|<entry>#<cat>#<deliverType>#<assetId>#<rarity>#<owned>---..."
        SEND_BAZAAR_PURCHASE_RESULT  = 2711,  -- "1,<entry>" | "0,<reason>"
        -- In-game NPC Creator (GM-only) replies (2720-2726)
        SEND_NPC_LIST                = 2720,  -- "<entry>,<race>,<gender>,<base>,<scale>\t<name>\n..."
        SEND_NPC_DATA                = 2721,  -- "<scalars>|<equip>|<behav>|<name>"
        SEND_NPC_SAVE_RESULT         = 2722,  -- "1,<entry>" | "0,<reason>"
        SEND_NPC_SPAWN_RESULT        = 2723,  -- "1,<entry>,<spawnId>" | "0,<reason>"
        SEND_NPC_DELETE_RESULT       = 2724,  -- "1,<entry>" | "0,<reason>"
        SEND_NPC_EQUIP_RESULT        = 2725,  -- "1,<entry>,<refreshed>" | "0,<reason>"
        SEND_NPC_PREVIEW_RESULT      = 2726,  -- "1,<entry>,<spawnId>" | "0,<reason>"
        SEND_NPC_SPAWNS              = 2727,  -- "<entry>|<guid>,<map>,<x>,<y>,<z>\n..." (bare "<entry>|" = none)
        SEND_NPC_DESPAWN_RESULT      = 2728,  -- "1,<entry>,<removed>" | "0,<reason>"
        SEND_NPC_GOSSIP_RESULT       = 2729,  -- "1,<menuId>,<textId;...>" | "0,<menuId>"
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
        -- Affix Collection
        SEND_AFFIX_COLLECTION              = 2600,  -- "<ownedCsv>|<affixId>,<tier>,<gold>,<stat>,<name>;..."
        SEND_AFFIX_UNLOCK_RESULT           = 2601,  -- "1,<affixId>" | "0,<reason>"
        SEND_AFFIX_COLLECTION_APPLY_RESULT = 2602,  -- "1,<affixName>" | "0,<reason>"
        SEND_AFFIX_GRANT_ALL_RESULT        = 2603,  -- "1,<count>" | "0,<reason>"
        -- Mounts collection — GM-only "Grant All Mounts" reply.
        SEND_MOUNT_GRANT_ALL_RESULT        = 2604,  -- "1,<count>" | "0,<reason>"
        -- B2 — per-item affix rank upgrade replies.
        SEND_AFFIX_UPGRADE_RESULT          = 2605,  -- "1,<newRank>,<goldNext>,<embNext>" | "0,<reason>"
        SEND_AFFIX_ITEM_STATE              = 2606,  -- "<slotIdx>,<kind>,<affixId>,<rank>,<goldNext>,<embNext>,<name>;..."
        -- Companions (Option C) replies. 2920/2921. Lockstep w/ LoomComm.h SS.
        SEND_COMPANION_STATE               = 2920,  -- "<selected>,<summoned0|1>|<id>:<creatureEntry>:<name>;..."
        SEND_COMPANION_RESULT              = 2921,  -- "1,<msg>" | "0,<msg>"  (status toast)
        -- Full Character Names replies. 2940/2941. Lockstep w/ LoomComm.h SS.
        SEND_FULLNAME                      = 2940,  -- "<charName>|<first>|<middle>|<last>" (all-empty fields = no record)
        SEND_FULLNAME_RESULT               = 2941,  -- "1,<msg>" | "0,<msg>"  (status toast)
    },
}
