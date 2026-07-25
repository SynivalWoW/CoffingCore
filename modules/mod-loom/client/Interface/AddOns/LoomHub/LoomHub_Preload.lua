--[[ Loom Hub — preload-on-open (R2-13)

     Problem: every hub panel lazily fires its own data request on its OnShow
     (Advancement -> CS 2100/2101, Wardrobe -> CS 2001, Enchants -> CS 2300/2301,
     Mythic+ -> CS 2510/2512, Challenges -> CS 2800/2803/2810, Builds -> CS 2900,
     Affixes -> CS 2600). So the FIRST time you open a panel inside the hub you sit
     on an empty frame while the round-trip happens — and if you click through
     several panels quickly you flood the AAM0x9 transport (the 3.3.5 client
     rate-limits addon whispers to a handful per frame; bursting causes drops).

     Fix (lowest-risk, client-only): when the hub WINDOW opens, warm every panel's
     data in the background by firing those same catalog/state requests ourselves,
     STAGGERED across several phases so AAM0x9 is never flooded. By the time the
     user clicks a sidebar entry its data has usually already arrived, so the panel
     paints populated. Each panel's own OnShow request still runs as a fallback /
     refresh — we add NO new behaviour to the panels and remove none.

     Why no new opcode and no server change:
       * We reuse the EXISTING client->server requests over the EXISTING LoomNet
         (AAM0x9) transport. The server already handles every one of these opcodes
         (LoomAdvancement/Enchants/MythicPlus/Challenges/BuildLibrary + loom-loot
         affixes). Firing them early just primes the same caches sooner.
       * We register ZERO LoomNet.on handlers here. LoomNet.on is last-wins, so a
         duplicate registration would STEAL a panel's responses — we never touch it.
         Responses land in each panel's already-registered listener, exactly as if
         the panel had opened and asked itself.

     Integration: we hooksecurefunc the hub's public open entry points
     (LoomHub_Toggle / LoomHub_Show / LoomHub_ShowCategory). No edits to the hub's
     internal logic; if this file is absent the hub behaves exactly as before.
]]

-- Bail cleanly if the transport isn't present (hub can still open; panels self-load).
if not (LoomNet and LoomNet.send and LoomNet.CS) then return end

local CS = LoomNet.CS

-- ── tiny OnUpdate scheduler ───────────────────────────────────────────────────
-- 3.3.5 has no C_Timer.After (the rest of this codebase schedules via OnUpdate,
-- e.g. Advancement_Grid/Grid.lua). One driver frame walks a queue of {at, fn}.
local driver = CreateFrame("Frame")
local queue = {}
local clock = 0
driver:Hide()
driver:SetScript("OnUpdate", function(_, dt)
    clock = clock + dt
    local i = 1
    while i <= #queue do
        local job = queue[i]
        if clock >= job.at then
            table.remove(queue, i)
            pcall(job.fn)          -- a thrown request must not stall the rest
        else
            i = i + 1
        end
    end
    if #queue == 0 then driver:Hide() end
end)

local function After(delay, fn)
    queue[#queue + 1] = { at = clock + delay, fn = fn }
    driver:Show()
end

-- ── one safe request ──────────────────────────────────────────────────────────
-- pcall-guarded so a nil opcode (a panel/system not installed in this build) is a
-- no-op rather than an error. body defaults to "" (the "give me everything" form
-- every catalog/state request below expects).
local function Req(opcode, body)
    if opcode == nil then return end
    pcall(LoomNet.send, opcode, body or "")
end

-- ── the preload sequence ──────────────────────────────────────────────────────
-- Ordered cheap -> heavy, staggered so we never put more than ~3 whispers on the
-- wire in one frame (well under the client's per-frame addon-message budget).
--
-- Phase 0 (t=0.00) cheap state, instant-feel panels:
--     Mythic+ state + keystone (2510/2512)
-- Phase 1 (t=0.15) medium catalogs:
--     Advancement catalog+known (2100/2101)
--     Enchants catalog+known    (2300/2301)
-- Phase 2 (t=0.35) heavy / list-bearing:
--     Challenges + completions + trials (2800/2803/2810)
--     Builds library query              (2900)
-- Phase 3 (t=0.60) heaviest catalogs:
--     Wardrobe collected appearances (2001)
--     Affix collection               (2600)
--
-- Each panel still re-requests on its own OnShow, so even if a phase response is
-- dropped the panel self-heals when actually opened. Spacing means a dropped
-- preload is the exception, not the rule.

-- Match CoffingQuest_MythicPlus exactly (same global + same fallback) so the
-- keystone-info warm-up keys the same cache entry the panel will read.
local KEYSTONE_ITEM = _G.LoomMythicKeystoneItem or 700000

local preloadInFlight = false   -- coalesce: one warm-up per open burst

local function RunPreload()
    if preloadInFlight then return end
    preloadInFlight = true

    -- Phase 0 — cheapest, snappiest panels first.
    Req(CS.REQUEST_MPLUS_STATE, "")
    Req(CS.REQUEST_KEYSTONE_INFO, tostring(KEYSTONE_ITEM))

    -- Phase 1 — medium catalogs.
    After(0.15, function()
        Req(CS.REQUEST_ADV_CATALOG, "")
        Req(CS.REQUEST_ADV_KNOWN, "")
    end)
    After(0.22, function()
        Req(CS.REQUEST_ENCHANT_CATALOG, "")
        Req(CS.REQUEST_ENCHANT_KNOWN, "")
    end)

    -- Phase 2 — list-bearing systems.
    After(0.35, function()
        Req(CS.REQUEST_CHALLENGES_QUERY, "")
        Req(CS.REQUEST_CHALLENGE_COMPLETIONS, "")
    end)
    After(0.45, function()
        Req(CS.REQUEST_TRIALS_QUERY, "")
        Req(CS.REQUEST_BUILDS_QUERY, "")
    end)

    -- Phase 3 — heaviest catalogs (chunked on the wire).
    After(0.60, function()
        Req(CS.REQUEST_APPEARANCE_COLLECTED, "")
    end)
    After(0.72, function()
        Req(CS.REQUEST_AFFIX_COLLECTION, "")
    end)

    -- Release the coalesce latch shortly after the last phase so a LATER, separate
    -- open of the hub warms again (data may have changed between sessions of use).
    After(1.0, function() preloadInFlight = false end)
end

-- ── hook the hub's open entry points ──────────────────────────────────────────
-- Only warm when the window actually becomes visible. LoomHub_Toggle flips
-- shown/hidden, so we read the frame state AFTER the toggle and only preload on
-- the showing edge. _Show / _ShowCategory always end shown -> always warm.
local function PreloadIfShown()
    local hub = _G.LoomHubFrame
    if hub and hub:IsShown() then RunPreload() end
end

local installed = false
local function Install()
    if installed then return end
    if type(_G.LoomHub_Toggle) ~= "function" then return false end
    hooksecurefunc("LoomHub_Toggle", PreloadIfShown)
    if type(_G.LoomHub_Show) == "function" then
        hooksecurefunc("LoomHub_Show", function() RunPreload() end)
    end
    if type(_G.LoomHub_ShowCategory) == "function" then
        hooksecurefunc("LoomHub_ShowCategory", function() RunPreload() end)
    end
    installed = true
    return true
end

-- LoomHub.lua defines the globals at file load; this file is listed AFTER it in
-- the .toc, so they already exist. PLAYER_LOGIN is a belt-and-suspenders retry in
-- case load order ever changes.
if not Install() then
    local boot = CreateFrame("Frame")
    boot:RegisterEvent("PLAYER_LOGIN")
    boot:SetScript("OnEvent", function(self)
        self:UnregisterEvent("PLAYER_LOGIN")
        Install()
    end)
end
