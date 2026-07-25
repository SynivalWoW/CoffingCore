--[[ !LoomShim/advancement.lua

     Client reconstruction of Ascension's C_CharacterAdvancement engine — the
     classless ability system. Caches the catalog + this character's known/pool
     state from the mod-loom server (LoomAdvancement.cpp) over LoomNet, answers
     the UI's SYNCHRONOUS queries from cache, and sends learn/unlearn/lock
     actions back. Entry field names (ID/Name/Row/Column/Spells/ConnectedNodes)
     match what the Ascension UI reads.

     v1: actions apply immediately (no client-side pending queue). The real
     ability catalog is huge Ascension custom data — seed it server-side
     (mod_loom_advancement_* tables); until then the engine runs on the sample.
]]

local CA  = C_CharacterAdvancement
local CS  = LoomNet.CS
local SS  = LoomNet.SS

-- ── free-pick gate (locked product decision #2) ──────────────────────────────
-- The Ascension-style node grid is FREE PICK: connection lines are decorative
-- only, so a node is NOT gated on owning a connected/prereq node. When this flag
-- is true, canLearn() skips the "No connected path." prereq test below. The
-- max-rank, quality-limit and essence-cost checks stay fully intact. Default on;
-- flip to false to restore strict connected-path gating if authored topology and
-- a server-side prereq pass ever land.
LOOM_ADV_FREE_PICKS = true

-- ── caches ───────────────────────────────────────────────────────────────────
local entries     = {}   -- [id] = { ID, Name, Category, Quality, Row, Column, MaxRank, AECost, TECost, CPCost, IsTalent, Spells={}, ConnectedNodes={} }
local categories  = {}   -- [id] = { name, icon }
local qualities   = {}   -- [id] = { name, r, g, b, limit }
local spellIndex  = {}   -- [spellID] = entryID
local known       = {}   -- [id] = { rank, locked }
local pools       = { ae = 0, te = 0, cp = 0 }   -- AVAILABLE
local activeSpec  = 0
local filtered    = {}   -- current filter result: list of entry ids
local catRequested= {}   -- [categoryID] = true once its full entry set was pulled

-- Per-unit inspect cache: [unitToken] = { guidLow, pools={ae,te,cp}, known={[id]={rank,locked}} }
local inspected   = {}

-- FORWARD DECLARATION (critical): the SS.SEND_ADV_CATALOG header handler below calls
-- prefetchAllCategories() at file-load time of its closure — but the function is a `local` defined
-- ~120 lines further down, so without this forward decl the handler captured a nil GLOBAL instead and
-- the per-category stream silently never ran (only the 1500-entry header loaded; /loomadv showed
-- prefetched=0/93). Declaring it here makes the handler close over THIS upvalue, which the later
-- `function prefetchAllCategories()` assignment fills in.
local prefetchAllCategories

-- ── data fetch (LoomNet) ─────────────────────────────────────────────────────
-- A SS 2100 message is EITHER:
--   * the HEADER message — contains a "C|" (categories) line, optionally "Q|" and
--     a capped "E|" set. This is a FULL refresh: reset every cache, then load.
--   * a PER-CATEGORY message — "E|" lines ONLY (no "C|"). This is ADDITIVE: it
--     streams every entry of one category, merged into the existing caches so the
--     FULL ~12k-entry catalog can be assembled category-by-category without each
--     message clobbering the last.
-- We detect the header by scanning for a leading "C" line before deciding to reset.
LoomNet.on(SS.SEND_ADV_CATALOG, function(body)
    local isHeader = false
    for line in string.gmatch(body, "([^\n]+)") do
        if line:sub(1, 1) == "C" then isHeader = true; break end
    end
    if isHeader then
        -- Full refresh: header carries the authoritative category/quality tables.
        -- The capped E set the header ships is a partial first-paint, so every
        -- category must be re-pulled in full on demand — wipe the requested set.
        entries, categories, qualities, spellIndex = {}, {}, {}, {}
        catRequested = {}
    end
    -- Additive (per-category) messages keep the existing caches and merge into them.
    for line in string.gmatch(body, "([^\n]+)") do
        local kind = line:sub(1, 1)
        local rest = line:sub(3)   -- skip "X|"
        if kind == "C" then
            for rec in string.gmatch(rest, "([^;]+)") do
                local id, name, icon = rec:match("(%d+),([^,]*),([^,]*)")
                if id then categories[tonumber(id)] = { name = name, icon = icon } end
            end
        elseif kind == "Q" then
            for rec in string.gmatch(rest, "([^;]+)") do
                local id, name, r, g, b, lim =
                    rec:match("(%d+),([^,]*),([^,]*),([^,]*),([^,]*),(%d+)")
                if id then
                    qualities[tonumber(id)] = { name = name, r = tonumber(r),
                        g = tonumber(g), b = tonumber(b), limit = tonumber(lim) }
                end
            end
        elseif kind == "E" then
            for rec in string.gmatch(rest, "([^;]+)") do
                -- field 12 = class (Ascension class-organized UI), spells follow. Back-compat: if the
                -- server hasn't been rebuilt with the class field yet, `class` captures the first spell and
                -- `spells` the rest — so guard: a class token is non-numeric; if it's all digits treat it as
                -- a spell (no class) and prepend it back to the spell list.
                local id, name, cat, qual, row, col, maxr, ae, te, cp, talent, class, spells =
                    rec:match("(%d+),([^,]*),(%d+),(%d+),(%-?%d+),(%-?%d+),(%d+),(%d+),(%d+),(%d+),([01]),([^,]*),(.*)")
                if not id then
                    -- old wire without the class field
                    id, name, cat, qual, row, col, maxr, ae, te, cp, talent, spells =
                        rec:match("(%d+),([^,]*),(%d+),(%d+),(%-?%d+),(%-?%d+),(%d+),(%d+),(%d+),(%d+),([01]),(.*)")
                    class = ""
                elseif class and class:match("^%d+$") then
                    spells = class .. "," .. (spells or ""); class = ""   -- captured a spell, not a class
                end
                if id then
                    id = tonumber(id)
                    local e = {
                        ID = id, Name = name, Category = tonumber(cat),
                        Quality = tonumber(qual), Row = tonumber(row),
                        Column = tonumber(col), MaxRank = tonumber(maxr),
                        AECost = tonumber(ae), TECost = tonumber(te),
                        CPCost = tonumber(cp), IsTalent = (talent == "1"),
                        Class = (class ~= "" and class) or nil,
                        Spells = {}, ConnectedNodes = {}, Masteries = {},  -- Masteries: CASpellButton.lua:61 does next(entry.Masteries); CQ folds masteries into ranks so it's always empty (never nil)
                        RequiredLevel = 0,  -- CASpellButton.lua:113 does entry.RequiredLevel <= GetLevel(); CQ has no per-node level gate, so 0 (always met, never nil)
                    }
                    for s in string.gmatch(spells or "", "(%d+)") do
                        local sid = tonumber(s)
                        table.insert(e.Spells, sid)
                        spellIndex[sid] = id
                    end
                    entries[id] = e
                end
            end
        elseif kind == "L" then
            for rec in string.gmatch(rest, "([^;]+)") do
                local a, b = rec:match("(%d+):(%d+)")
                if a then
                    a, b = tonumber(a), tonumber(b)
                    if entries[a] then table.insert(entries[a].ConnectedNodes, b) end
                    if entries[b] then table.insert(entries[b].ConnectedNodes, a) end
                end
            end
        end
    end
    -- After a HEADER refresh (which wiped catRequested), stream every category in full
    -- so the class-organized grid sees all 7747 nodes, not just the 1500-entry header.
    if isHeader then
        prefetchAllCategories()
    end
end)

LoomNet.on(SS.SEND_ADV_KNOWN, function(body)
    local head, list = body:match("^([^|]*)|(.*)$")
    if head then
        local ae, te, cp = head:match("(%d+),(%d+),(%d+)")
        pools = { ae = tonumber(ae) or 0, te = tonumber(te) or 0, cp = tonumber(cp) or 0 }
    end
    known = {}
    for rec in string.gmatch(list or "", "([^;]+)") do
        local id, rank, locked = rec:match("(%d+):(%d+):(%d+)")
        if id then known[tonumber(id)] = { rank = tonumber(rank), locked = locked == "1" } end
    end
end)

LoomNet.on(SS.SEND_ADV_ACTION_RESULT, function(body)
    -- "<entryId>,<0|1>,<reason>" — refresh known after any action
    LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
end)

-- Per-category fetch: pull EVERY entry of one category from the server (the boot
-- header only ships a capped first-paint of the global set). Each category is
-- requested at most once per header refresh; the server replies with an additive
-- E|-only SS 2100 that merges into the cache.
local function requestCategory(cat)
    if cat == nil then return end
    if catRequested[cat] then return end
    catRequested[cat] = true
    LoomNet.send(CS.REQUEST_ADV_CATALOG, "#" .. tostring(cat))
end

-- Full-catalog prefetch (THROTTLED). The header ships only a capped ~1500 of 7747
-- entries; the class-organized UI filters `entries` by Class across the WHOLE set, so
-- any class whose nodes live in an un-pulled category renders blank. Nothing else
-- calls requestCategory for every category, so kick it here. LoomNet.send has no
-- ChatThrottleLib, so firing ~93 SendAddonMessage-to-self in one frame would hit the
-- 3.3.5 addon-message throttle and silently drop sends -> partial grid. Drain a few
-- per tick instead (~93 cats in ~8s, well under the throttle).
local prefetchTicker
-- NOTE: no `local` here — assigns to the forward-declared upvalue above so the header handler's
-- prefetchAllCategories() call resolves to THIS function (see the forward-decl comment).
function prefetchAllCategories()
    if prefetchTicker then prefetchTicker:Cancel(); prefetchTicker = nil end
    local queue = {}
    for id in pairs(categories) do
        if not catRequested[id] then queue[#queue + 1] = id end
    end
    if #queue == 0 then return end
    local i = 1
    prefetchTicker = C_Timer.NewTicker(0.25, function()
        for _ = 1, 3 do
            local cat = queue[i]
            if not cat then
                if prefetchTicker then prefetchTicker:Cancel(); prefetchTicker = nil end
                return
            end
            requestCategory(cat)
            i = i + 1
        end
    end)
end

-- prefetch on login
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    LoomNet.send(CS.REQUEST_ADV_CATALOG, "")
    LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
    -- Robustness: if this login request raced LoomNet's transport init (or the reply was dropped),
    -- the caches stay empty and the node grid is blank with NO error — exactly the symptom seen. Retry
    -- on a backoff until `entries` fills (or we give up), so a single missed handshake self-heals
    -- instead of needing a manual /loomadv refetch. Cheap: just re-sends two addon messages.
    local tries = 0
    local retry
    retry = C_Timer.NewTicker(3, function()
        tries = tries + 1
        if next(entries) ~= nil or tries >= 6 then
            if retry then retry:Cancel(); retry = nil end
            return
        end
        LoomNet.send(CS.REQUEST_ADV_CATALOG, "")
        LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
    end)
end)

-- ── helpers ──────────────────────────────────────────────────────────────────
local function qualityCount(qID)
    local c = 0
    for id in pairs(known) do
        local e = entries[id]
        if e and e.Quality == qID then c = c + 1 end
    end
    return c
end

local function canLearn(id)
    local e = entries[id]
    if not e then return false, "Unknown entry." end
    local k = known[id]
    local rank = k and k.rank or 0
    if rank >= e.MaxRank then return false, "Already at max rank." end
    if rank == 0 then
        -- Free-pick decouple: only enforce the connected-path prereq when free
        -- picks are OFF. With LOOM_ADV_FREE_PICKS the lines are purely decorative,
        -- so any affordable node is learnable (quality-limit + cost still apply).
        if not LOOM_ADV_FREE_PICKS then
            if e.ConnectedNodes and #e.ConnectedNodes > 0 then
                local ok = false
                for _, n in ipairs(e.ConnectedNodes) do if known[n] then ok = true; break end end
                if not ok then return false, "No connected path." end
            end
        end
        local q = qualities[e.Quality]
        if q and q.limit > 0 and qualityCount(e.Quality) >= q.limit then
            return false, "Quality limit reached."
        end
    end
    if pools.ae < e.AECost or pools.te < e.TECost or pools.cp < e.CPCost then
        return false, "Not enough essence."
    end
    return true
end

-- ── C_CharacterAdvancement (queries) ─────────────────────────────────────────
CA.GetEntryByInternalID  = function(id) return entries[id] end
CA.GetEntryBySpellID     = function(spellID) local id = spellIndex[spellID]; return id and entries[id] or nil end
CA.IsKnownID             = function(id) return known[id] ~= nil end
CA.UnitKnownID           = function(unit, id)
    if unit == "player" or unit == nil then return known[id] ~= nil end
    local c = inspected[unit]
    return c ~= nil and c.known[id] ~= nil
end
CA.IsKnownSpellID        = function(spellID) local id = spellIndex[spellID]; return id ~= nil and known[id] ~= nil end
CA.IsLockedID            = function(id) return known[id] ~= nil and known[id].locked end
CA.GetTalentRankByID     = function(id) return known[id] and known[id].rank or 0 end
CA.UnitTalentRankByID    = function(unit, id)
    if unit == "player" or unit == nil then return known[id] and known[id].rank or 0 end
    local c = inspected[unit]
    return (c and c.known[id] and c.known[id].rank) or 0
end
CA.IsTalentID            = function(id) local e = entries[id]; return e ~= nil and e.IsTalent end
CA.IsTalentSpellID       = function(spellID) local id = spellIndex[spellID]; local e = id and entries[id]; return e ~= nil and e.IsTalent end
CA.IsTalentAbilityID     = function(id) local e = entries[id]; return e ~= nil and not e.IsTalent end
CA.IsTalentAbilitySpellID= function(spellID) local id = spellIndex[spellID]; local e = id and entries[id]; return e ~= nil and not e.IsTalent end
CA.IsMastery             = function(_id) return false end
CA.IsPending             = function(_id) return false end
CA.IsPendingEntryID      = function(_id) return false end
CA.GetActiveChrSpec      = function() return activeSpec end
CA.CanUseBrowser         = function() return true end

CA.GetCategories = function()
    local t = {}
    for id in pairs(categories) do table.insert(t, id) end
    table.sort(t)
    return t
end
CA.GetCategoryDisplayInfo = function(catID)
    -- Callers (CharacterAdvancementBrowser.lua:498/563/624/717) expect
    -- (reqLevel, name, icon, description, shouldStaggerDisplayingEntries) — reqLevel FIRST, a number
    -- (compared `reqLevel <= UnitLevel`). Returning name first made it "compare string with number".
    -- CQ has no per-category level gate, so reqLevel = 0 (always met).
    local c = categories[catID]
    if c then return 0, c.name, c.icon, nil, false end
    return 0, "Unknown", "INV_Misc_QuestionMark", nil, false
end
CA.GetQualityInfo = function(qID)
    local q = qualities[qID]
    if q then return q.name, q.r, q.g, q.b end
    return "Common", 0.62, 0.62, 0.62
end
CA.GetQualityLimit = function(qID) local q = qualities[qID]; return q and q.limit or 0 end
CA.GetQualityCount = function(qID) return qualityCount(qID) end

CA.GetAbilityEssenceCost   = function(id) local e = entries[id]; return e and e.AECost or 0 end
CA.GetClassPointInvestment = function()
    local s = 0
    for id, k in pairs(known) do local e = entries[id]; if e then s = s + e.CPCost * k.rank end end
    return s
end
CA.GetGlobalAEInvestment = function()
    local s = 0
    for id, k in pairs(known) do local e = entries[id]; if e then s = s + e.AECost * k.rank end end
    return s
end
CA.GetTabTEInvestment = function(cat)
    local s = 0
    for id, k in pairs(known) do
        local e = entries[id]
        if e and e.Category == cat then s = s + e.TECost * k.rank end
    end
    return s
end
CA.GetPendingTabAEInvestment = function(_cat) return 0 end
CA.GetLearnedAE = function() return CA.GetGlobalAEInvestment() end
CA.GetLearnedTE = function()
    local s = 0
    for id, k in pairs(known) do local e = entries[id]; if e then s = s + e.TECost * k.rank end end
    return s
end
CA.GetPendingRankByEntryID = function(id) return known[id] and known[id].rank or 0 end
CA.GetPendingRemainingAE   = function() return pools.ae end
CA.GetPendingRemainingTE   = function() return pools.te end

-- known/spell lists
CA.GetKnownSpells = function()
    local t = {}
    for id in pairs(known) do local e = entries[id]; if e then for _, s in ipairs(e.Spells) do table.insert(t, s) end end end
    return t
end
CA.GetKnownSpellEntries  = function() local t = {}; for id in pairs(known) do if entries[id] then table.insert(t, entries[id]) end end; return t end
CA.GetKnownTalentEntries = function() local t = {}; for id in pairs(known) do local e = entries[id]; if e and e.IsTalent then table.insert(t, e) end end; return t end
-- Ascension class-organized UI: group nodes by their Class field (streamed on the wire as E| field 12)
-- and the IsTalent flag. Returns a list of ENTRY OBJECTS (the UI does `for i,entry in ipairs(...)`).
local function entriesForClass(class, wantTalent)
    local t = {}
    if not class then return t end
    for _, e in pairs(entries) do
        if e.Class == class and ((e.IsTalent and true or false) == wantTalent) then
            t[#t + 1] = e
        end
    end
    table.sort(t, function(a, b) return (a.ID or 0) < (b.ID or 0) end)
    return t
end
CA.GetTalentsByClass     = function(class) return entriesForClass(class, true) end
CA.GetSpellsByClass      = function(class) return entriesForClass(class, false) end
CA.GetInspectInfo        = function(unit)
    if unit == "player" or unit == nil then return activeSpec, {} end
    local c = inspected[unit]
    if c then return 1, {} end  -- spec 1; full spec system is future work
    return nil
end
CA.GetInspectedBuild     = function(unit, _spec)
    if unit == "player" or unit == nil then return CA.GetKnownSpellEntries() end
    local c = inspected[unit]
    if not c then return {} end
    local t = {}
    for id in pairs(c.known) do
        if entries[id] then table.insert(t, entries[id]) end
    end
    return t
end
CA.GetSpellTagTypeDisplayInfo = function(_t) return "", "" end

-- can-do checks
CA.CanLearnID       = function(id) return canLearn(id) end
CA.CanAddByEntryID  = function(id) return canLearn(id) end
CA.CanUnlearnID     = function(id)
    local k = known[id]
    if not k then return false, "Not known." end
    if k.locked then return false, "Entry is locked." end
    return true
end
CA.CanRemoveByEntryID = function(id) return CA.CanUnlearnID(id) end

-- ── C_CharacterAdvancement (actions → server) ────────────────────────────────
CA.LearnID        = function(id) LoomNet.send(CS.REQUEST_ADV_LEARN, tostring(id)) end
CA.AddByEntryID   = function(id) LoomNet.send(CS.REQUEST_ADV_LEARN, tostring(id)) end
CA.UnlearnID      = function(id) LoomNet.send(CS.REQUEST_ADV_UNLEARN, tostring(id)) end
CA.RemoveByEntryID= function(id) LoomNet.send(CS.REQUEST_ADV_UNLEARN, tostring(id)) end
CA.LockID         = function(id) LoomNet.send(CS.REQUEST_ADV_LOCK, tostring(id) .. ",1") end
CA.UnlockID       = function(id) LoomNet.send(CS.REQUEST_ADV_LOCK, tostring(id) .. ",0") end

-- InspectUnit: request another player's build. The unit token is cached so the
-- INSPECT_CHARACTER_ADVANCEMENT_RESULT event can associate the reply.
local pendingInspectUnit = nil
CA.InspectUnit = function(unit)
    pendingInspectUnit = unit
    local name = UnitName(unit)
    if name then LoomNet.send(CS.REQUEST_ADV_INSPECT, name) end
end

-- SS reply: "<guidLow>,<aeAvail>,<teAvail>,<cpAvail>|<entry>:<rank>:<locked>;..."
LoomNet.on(SS.SEND_ADV_INSPECT, function(body)
    local headerRest = body:match("^([^|]*)|?(.*)")
    local guidLow, ae, te, cp = headerRest:match("(%d+),(%d+),(%d+),(%d+)")
    if not guidLow then
        -- Error reply ("0,ERR")
        if pendingInspectUnit then
            local unit = pendingInspectUnit
            pendingInspectUnit = nil
            if unit then
                local frame = CreateFrame("Frame")
                frame:RegisterEvent("INSPECT_CHARACTER_ADVANCEMENT_RESULT")
                frame:SetScript("OnEvent", function(self)
                    self:UnregisterEvent("INSPECT_CHARACTER_ADVANCEMENT_RESULT")
                    self:SetScript("OnEvent", nil)
                end)
                frame:GetScript("OnEvent")(frame) -- immediate fire with no arg triggers error branch
            end
        end
        return
    end

    local unit = pendingInspectUnit or "target"
    pendingInspectUnit = nil

    local cache = { guidLow = tonumber(guidLow),
                    pools = { ae = tonumber(ae), te = tonumber(te), cp = tonumber(cp) },
                    known = {} }
    local rest = body:match("|(.*)$") or ""
    for rec in rest:gmatch("([^;]+)") do
        local eid, rank, locked = rec:match("(%d+):(%d+):(%d+)")
        if eid then
            cache.known[tonumber(eid)] = { rank = tonumber(rank), locked = locked == "1" }
        end
    end
    inspected[unit] = cache

    -- Fire the event the UI waits on.
    local event = "INSPECT_CHARACTER_ADVANCEMENT_RESULT"
    local f = CreateFrame("Frame")
    f:RegisterEvent(event)
    f:SetScript("OnEvent", function(self, _, ...)
        self:UnregisterEvent(event)
        self:SetScript("OnEvent", nil)
    end)
    -- Trigger handlers registered on this event with "CA_INSPECT_OK" as result.
    if AscensionInspectFrame and AscensionInspectFrame.InspectBuildPanel then
        local panel = AscensionInspectFrame.InspectBuildPanel
        if panel[event] then panel[event](panel, "CA_INSPECT_OK") end
    end
end)

-- ── browser filtering ────────────────────────────────────────────────────────
local function rebuildFiltered()
    filtered = {}
    for id in pairs(entries) do table.insert(filtered, id) end
    table.sort(filtered)
end
CA.SetFilteredEntries           = function(_filter) rebuildFiltered() end
CA.SetFilteredEntriesByCategory = function(_cat) rebuildFiltered() end
CA.GetNumFilteredEntries        = function() return #filtered end
CA.GetNumFilteredEntriesByCategory = function(cat)
    local c = 0
    for _, id in ipairs(filtered) do local e = entries[id]; if e and e.Category == cat then c = c + 1 end end
    return c
end
CA.GetFilteredEntryAtIndexByCategory = function(cat, idx)
    local c = 0
    for _, id in ipairs(filtered) do
        local e = entries[id]
        if e and e.Category == cat then c = c + 1; if c == idx then return e end end
    end
    return nil
end

-- suggestion-context overrides (no-ops; cosmetic UI hints)
CA.IsSuggestionContextOverride       = function() return false end
CA.HasAnySuggestionContextOverrides  = function() return false end
CA.ClearSuggestionContextOverrides   = function() end
CA.RemoveSuggestionContextOverride   = function() end
CA.ClearRecentlyLearnedEntries       = function() end

-- remaining UI surface — safe defaults so the UI never hits a nil result.
-- List-returning ones return {} (or a sensible reuse); numerics 0; bools false.
CA.GetEntriesAvailableForSwap    = function() return {} end
CA.GetEntriesAvailableForTrade   = function() return {} end
CA.GetImplicitByClass            = function(_c) return {} end   -- CQ has no implicit-node data yet
CA.GetMasteriesByClass           = function(_c) return {} end   -- masteries fold into ranks; none separate
local CLASS_ICON = {
    Warrior="ClassIcon_Warrior", Paladin="ClassIcon_Paladin", Hunter="ClassIcon_Hunter",
    Rogue="ClassIcon_Rogue", Priest="ClassIcon_Priest", DeathKnight="ClassIcon_DeathKnight",
    Shaman="ClassIcon_Shaman", Mage="ClassIcon_Mage", Warlock="ClassIcon_Warlock",
    Druid="ClassIcon_Druid", Monk="ClassIcon_Monk",
}
CA.GetClassInfo = function(class)
    local icon = CLASS_ICON[class]
    return {
        name = class or "Unknown", className = class,
        icon = icon and ("Interface\\Icons\\" .. icon) or "Interface\\Icons\\INV_Misc_QuestionMark",
    }
end
CA.GetKnownSpellEntriesForClass  = function(_c) return CA.GetKnownSpellEntries() end
CA.GetKnownTalentEntriesForClass = function(_c) return CA.GetKnownTalentEntries() end
CA.GetExpectedAE                 = function() return 0 end
CA.GetGlobalTEInvestment         = function() return CA.GetLearnedTE() end
CA.GetPendingTabTEInvestment     = function(_cat) return 0 end
CA.KnowsConnectedNodesFor = function(id)
    local e = entries[id]
    if not e or not e.ConnectedNodes or #e.ConnectedNodes == 0 then return true end
    for _, n in ipairs(e.ConnectedNodes) do if known[n] then return true end end
    return false
end
-- ── pending build (BuildCreator / CoATalents "apply build") ──────────────────
-- A staged set of entry->rank changes. ApplyPendingBuild sends them as ONE batch
-- (OP_ADV_APPLY_BUILD 2106); the server reconciles known ranks and grants spells.
local pending = {}   -- [entryId] = targetRank
CA.IsPending              = function(id) return pending[id] ~= nil end
CA.IsPendingEntryID       = function(id) return pending[id] ~= nil end
CA.GetPendingRankByEntryID= function(id) return pending[id] or (known[id] and known[id].rank) or 0 end
CA.CanApplyPendingBuild   = function() return next(pending) ~= nil end
CA.CanClearPendingBuild   = function() return next(pending) ~= nil end
CA.CanSwitchActiveChrSpec = function() return true end
CA.CanUnlearnAllTalents   = function() return true end
CA.StagePendingRank       = function(id, rank) if entries[id] then pending[id] = rank or ((known[id] and known[id].rank or 0) + 1) end end
CA.ApplyPendingBuild = function()
    local parts = {}
    for id, rank in pairs(pending) do parts[#parts + 1] = id .. ":" .. rank end
    if #parts > 0 then LoomNet.send(CS.REQUEST_ADV_APPLY_BUILD, table.concat(parts, ";")) end
    pending = {}
end
CA.CancelPendingBuild     = function() pending = {} end
CA.ClearPendingBuild      = function() pending = {} end
CA.SwitchActiveChrSpec    = function(s) activeSpec = s or 0 end
CA.AddSuggestionContextOverride = function() end
CA.PickupSpell            = function(spellID) if PickupSpell then PickupSpell(spellID) end end

-- ── extra read methods (Draft / WildCard / BuildCreator) ─────────────────────
CA.GetTalentEssenceCost = function(id) local e = entries[id]; return e and e.TECost or 0 end
CA.IsAbilityID          = function(id) local e = entries[id]; return e ~= nil and not e.IsTalent end
CA.IsTraitID            = function(_id) return false end   -- no separate "trait" tier on CQ
CA.GetInternalID        = function(spellID) return spellIndex[spellID] end
CA.GetNextUnlearnedID   = function()
    for id in pairs(entries) do if not known[id] then return id end end
    return nil
end

-- Expose the cached catalog + helpers so sibling layers (SkillCards, WildCard,
-- BuildCreator) can read/stage without duplicating the cache.
LoomAdv = {
    GetEntry   = function(id) return entries[id] end,
    Entries    = function() return entries end,
    Known      = function() return known end,
    IsKnown    = function(id) return known[id] ~= nil end,
    CanLearn   = function(id) return canLearn(id) end,
    StageRank  = function(id, rank) CA.StagePendingRank(id, rank) end,
    ApplyBuild = function(list) for _, id in ipairs(list) do CA.StagePendingRank(id) end CA.ApplyPendingBuild() end,
    Learn      = function(id) LoomNet.send(CS.REQUEST_ADV_LEARN, tostring(id)) end,
    -- Pull every entry of a category on demand (once per header refresh). The grid
    -- calls this when the player opens/switches to a category so the FULL Ascension
    -- catalog streams category-by-category instead of all at once.
    RequestCategory   = function(cat) requestCategory(cat) end,
    IsCategoryLoaded  = function(cat) return catRequested[cat] == true end,
}

-- ── /loomadv diagnostic ──────────────────────────────────────────────────────
-- One-shot report of the CLIENT's actual received CA state, to distinguish the
-- three ways the node grid can be empty:
--   * entries=0                       -> catalog never arrived (transport / server not sending)
--   * entries>0, classTagged=0        -> data arrived but WITHOUT class tags (old server wire)
--   * classTagged>0 but a class -> 0  -> data+tags present but the class token doesn't match
--   * a class -> N>0                  -> data+match fine; empty grid is a RENDER (art/position) issue
-- Also `/loomadv refetch` re-requests the catalog (recovers a missed boot fetch).
local function countKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
SLASH_LOOMADV1 = "/loomadv"
SlashCmdList["LOOMADV"] = function(arg)
    arg = (arg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if arg == "refetch" then
        LoomNet.send(CS.REQUEST_ADV_CATALOG, "")
        LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
        print("|cff88ccff[LoomAdv]|r re-requested catalog + known. Run /loomadv again in ~10s to see if entries filled in.")
        return
    end

    local nE, nTag, byClass = 0, 0, {}
    for _, e in pairs(entries) do
        nE = nE + 1
        if e.Class then nTag = nTag + 1; byClass[e.Class] = (byClass[e.Class] or 0) + 1 end
    end
    print(("|cff88ccff[LoomAdv]|r entries=%d classTagged=%d categories=%d prefetched=%d/%d known=%d")
        :format(nE, nTag, countKeys(categories), countKeys(catRequested), countKeys(categories), countKeys(known)))
    print(("|cff88ccff[LoomAdv]|r pools AE=%d TE=%d CP=%d  activeSpec=%d"):format(pools.ae, pools.te, pools.cp, activeSpec))

    -- actual class keys present (proves whether tags arrived AND their exact casing)
    local parts = {}
    for cls, n in pairs(byClass) do parts[#parts + 1] = { cls, n } end
    table.sort(parts, function(a, b) return a[2] > b[2] end)
    local line = ""
    for i = 1, math.min(#parts, 12) do line = line .. parts[i][1] .. "=" .. parts[i][2] .. " " end
    print("|cff88ccff[LoomAdv]|r byClass: " .. (line ~= "" and line or "|cffff5555(NONE — no class-tagged entries received)|r"))

    -- trace the exact chain SetSpells uses: classFile -> GetClassDBCByFile -> entriesForClass
    local token = (arg ~= "" and arg)
        or (C_CVar and C_CVar.Get and C_CVar.Get("caLastClass"))
        or (C_Player and C_Player.GetClass and C_Player:GetClass())
        or "MAGE"
    local dbc = CharacterAdvancementUtil and CharacterAdvancementUtil.GetClassDBCByFile and CharacterAdvancementUtil.GetClassDBCByFile(token)
    local sp = entriesForClass(dbc, false)
    local ta = entriesForClass(dbc, true)
    print(("|cff88ccff[LoomAdv]|r token=%s -> GetClassDBCByFile=%s -> entriesForClass: spells=%d talents=%d")
        :format(tostring(token), tostring(dbc), #sp, #ta))
    if #sp > 0 then
        local e = sp[1]
        print(("|cff88ccff[LoomAdv]|r sample node: ID=%d Name=%s Row=%s Col=%s Spell1=%s")
            :format(e.ID or 0, tostring(e.Name), tostring(e.Row), tostring(e.Column), tostring(e.Spells and e.Spells[1])))
    end
    print("|cff88ccff[LoomAdv]|r tip: /loomadv <CLASS> tests another class; /loomadv refetch re-pulls the catalog.")
end

-- ── CA dim-killer + /loomdim diagnostic ─────────────────────────────────────────────────────────
--    The CA book kept rendering dark while the parchment margins were bright => a dark scrim sits on
--    top of the (already-brightened) book art. The addon's own guard for it (ScrollBackground) went
--    stale, so instead of chasing one texture we (a) run a tiny watcher that hides ANY dark solid-
--    colour scrim among the Content's own regions whenever the CA is open (view-switch-proof), and
--    (b) expose /loomdim to dump the exact texture stack for anything the watcher can't reach.
do
    -- The CA frame's _G is nil under the shim, so locate it structurally: the frame whose .Content
    -- owns a .ScrollBackground.
    local function findCA()
        local f = EnumerateFrames()
        while f do
            local ok, v = pcall(function() return (f.Content and f.Content.ScrollBackground and (f:GetWidth() or 0) > 900) and true or false end)
            if ok and v then return f end
            f = EnumerateFrames(f)
        end
    end

    -- Hide dark solid-colour / dark-tinted scrims among the Content's OWN regions only (never the
    -- ScrollChild nodes, never the book art itself). Returns how many it hid.
    local function killScrims(ca)
        local c = ca and ca.Content; if not c then return 0 end
        local ok, regs = pcall(function() return { c:GetRegions() } end); if not ok then return 0 end
        local n = 0
        for _, r in ipairs(regs) do
            local isTex = false; pcall(function() isTex = (r.GetObjectType and r:GetObjectType() == "Texture") end)
            if isTex then
                local shown, tex, vr, vg, vb, a = false, nil, 1, 1, 1, 1
                pcall(function() shown = r:IsShown() end)
                pcall(function() tex = r:GetTexture() end)
                pcall(function() vr, vg, vb = r:GetVertexColor() end)
                pcall(function() a = r:GetAlpha() end)
                local isBook = tex and tostring(tex):lower():find("characteradvancementbackgrounds", 1, true)
                if shown and not isBook and ((tex == nil) or ((vr or 1) + (vg or 1) + (vb or 1)) < 1.5) and (a or 1) > 0.15 then
                    pcall(function() r:Hide() end); n = n + 1
                end
            end
        end
        return n
    end

    local caFrame, acc = nil, 0
    local watcher = CreateFrame("Frame")
    watcher:SetScript("OnUpdate", function(_, dt)
        acc = acc + dt
        if not caFrame then
            if acc < 1 then return end
            acc = 0; caFrame = findCA(); return
        end
        if acc < 0.3 then return end
        acc = 0
        local sh = false; pcall(function() sh = caFrame:IsShown() end)
        if sh then
            killScrims(caFrame)
            -- THE dim: the shim's NineSlicePanelMixin:OnLoad (fw_nineslice.lua:89) gives every
            -- NineSlice an 85% BLACK backdrop fill. The CA Content's NineSlice is setAllPoints over
            -- the whole book, so that black paints across the book art (art x0.15 ~= luma 25). We
            -- can't strip it globally (CollectionsBackgroundTemplate legitimately uses that fill),
            -- so neutralise it on the CA's Content NineSlice only: transparent fill (keeps any
            -- border), and hide the shadow frame. Re-applied each tick so view switches can't undo it.
            local c = caFrame.Content
            if c then
                pcall(function() if c.NineSlice and c.NineSlice.SetBackdropColor then c.NineSlice:SetBackdropColor(0, 0, 0, 0) end end)
                pcall(function() if c.NineSlice and c.NineSlice.SetBackdrop then c.NineSlice:SetBackdrop(nil) end end)
                pcall(function() if c.NineSliceShadow then c.NineSliceShadow:Hide() end end)
            end
        end
    end)

    SLASH_LOOMDIM1 = "/loomdim"
    SlashCmdList["LOOMDIM"] = function()
        local ca = findCA()
        if not ca then print("|cffff5555[LoomDim]|r open CA first, then /loomdim"); return end
        local sh = false; pcall(function() sh = ca:IsShown() end)
        print(("|cff88ccff[LoomDim]|r frame=%s %dx%d shown=%s"):format(ca:GetName() or "anon",
            math.floor(ca:GetWidth() or 0), math.floor(ca:GetHeight() or 0), tostring(sh)))
        local c = ca.Content
        local function line(tag, r)
            local nm = (r.GetName and r:GetName()) or "?"
            local tex, a, vr, vg, vb, shown, lyr, sub = nil, 1, 1, 1, 1, false, "?", 0
            pcall(function() shown = r:IsShown() end)
            pcall(function() tex = r:GetTexture() end)
            pcall(function() a = r:GetAlpha() end)
            pcall(function() vr, vg, vb = r:GetVertexColor() end)
            pcall(function() lyr, sub = r:GetDrawLayer() end)
            if shown then
                print(("  %s %s.%s %s tex=%s a=%.2f rgb=%.2f,%.2f,%.2f"):format(tag, tostring(lyr),
                    tostring(sub), nm, tostring(tex), a or 1, vr or 1, vg or 1, vb or 1))
            end
        end
        pcall(function() if c.Background then line("BOOK", c.Background) end end)
        local ok, regs = pcall(function() return { c:GetRegions() } end)
        if ok then for _, r in ipairs(regs) do
            local isTex = false; pcall(function() isTex = (r.GetObjectType and r:GetObjectType() == "Texture") end)
            if isTex then line("C", r) end
        end end
        local ok2, kids = pcall(function() return { c:GetChildren() } end)
        if ok2 then for _, k in ipairs(kids) do
            local s = false; pcall(function() s = k:IsShown() end)
            if s then print("  CHILD " .. ((k.GetName and k:GetName()) or "?")) end
        end end
        print(("|cff88ccff[LoomDim]|r auto-hid %d content scrim(s). Paste the BOOK + C + CHILD lines here."):format(killScrims(ca)))
    end
end
