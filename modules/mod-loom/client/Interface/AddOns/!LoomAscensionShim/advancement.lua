--[[ !LoomAscensionShim/advancement.lua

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

-- ── caches ───────────────────────────────────────────────────────────────────
local entries     = {}   -- [id] = { ID, Name, Category, Quality, Row, Column, MaxRank, AECost, TECost, CPCost, IsTalent, Spells={}, ConnectedNodes={} }
local categories  = {}   -- [id] = { name, icon }
local qualities   = {}   -- [id] = { name, r, g, b, limit }
local spellIndex  = {}   -- [spellID] = entryID
local known       = {}   -- [id] = { rank, locked }
local pools       = { ae = 0, te = 0, cp = 0 }   -- AVAILABLE
local activeSpec  = 0
local filtered    = {}   -- current filter result: list of entry ids

-- Per-unit inspect cache: [unitToken] = { guidLow, pools={ae,te,cp}, known={[id]={rank,locked}} }
local inspected   = {}

-- ── data fetch (LoomNet) ─────────────────────────────────────────────────────
LoomNet.on(SS.SEND_ADV_CATALOG, function(body)
    entries, categories, qualities, spellIndex = {}, {}, {}, {}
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
                local id, name, cat, qual, row, col, maxr, ae, te, cp, talent, spells =
                    rec:match("(%d+),([^,]*),(%d+),(%d+),(%-?%d+),(%-?%d+),(%d+),(%d+),(%d+),(%d+),([01]),(.*)")
                if id then
                    id = tonumber(id)
                    local e = {
                        ID = id, Name = name, Category = tonumber(cat),
                        Quality = tonumber(qual), Row = tonumber(row),
                        Column = tonumber(col), MaxRank = tonumber(maxr),
                        AECost = tonumber(ae), TECost = tonumber(te),
                        CPCost = tonumber(cp), IsTalent = (talent == "1"),
                        Spells = {}, ConnectedNodes = {},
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

-- prefetch on login
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    LoomNet.send(CS.REQUEST_ADV_CATALOG, "")
    LoomNet.send(CS.REQUEST_ADV_KNOWN, "")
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
        if e.ConnectedNodes and #e.ConnectedNodes > 0 then
            local ok = false
            for _, n in ipairs(e.ConnectedNodes) do if known[n] then ok = true; break end end
            if not ok then return false, "No connected path." end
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
    local c = categories[catID]
    if c then return c.name, c.icon end
    return "Unknown", "INV_Misc_QuestionMark"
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
CA.GetTalentsByClass     = function(_class) return {} end
CA.GetSpellsByClass      = function(_class) return {} end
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
CA.GetImplicitByClass            = function(_c) return {} end
CA.GetMasteriesByClass           = function(_c) return {} end
CA.GetClassInfo                  = function(_c) return {} end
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
}
