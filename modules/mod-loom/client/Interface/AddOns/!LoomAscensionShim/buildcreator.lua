--[[ !LoomAscensionShim/buildcreator.lua
     C_BuildCreator (shared build library) + C_BuildEditor (build authoring) for
     Ascension_BuildCreator / Ascension_CoATalents. Library is server-backed
     (LoomBuilds.cpp, opcodes 2900-2905); activating a build stages it onto the
     advancement engine via LoomAdv. The editor is a client-local composer that
     PublishBuild()s to the server.
]]
local BC = C_BuildCreator
local BE = C_BuildEditor
local CS, SS = LoomNet.CS, LoomNet.SS

-- ── library cache ────────────────────────────────────────────────────────────
local list = {}            -- array of { id, name, class, spec, rating, owned, bookmarked }
local detail = {}          -- [buildId] = { {entry=,rank=}, ... }
local filter = { class = nil, spec = nil }
local listeners = {}       -- change callbacks fn(what, body): "list" | "detail",id | "result",body
local function notify(what, body) for _, fn in ipairs(listeners) do pcall(fn, what, body) end end

LoomNet.on(SS.SEND_BUILDS_LIST, function(body)
    list = {}
    for rec in body:gmatch("([^;]+)") do
        local id, name, cls, spec, rating, owned, bm = rec:match("(%d+),([^,]*),(%d+),(%d+),(%-?%d+),([01]),([01])")
        if id then
            list[#list+1] = { id = tonumber(id), name = name, class = tonumber(cls), spec = tonumber(spec),
                rating = tonumber(rating), owned = owned == "1", bookmarked = bm == "1" }
        end
    end
    notify("list")
end)

LoomNet.on(SS.SEND_BUILD_DETAIL, function(body)
    local id, rest = body:match("^(%d+)|(.*)$")
    if not id then return end
    local d = {}
    for rec in (rest or ""):gmatch("([^;]+)") do
        local e, r = rec:match("(%d+):(%d+)")
        if e then d[#d+1] = { entry = tonumber(e), rank = tonumber(r) } end
    end
    detail[tonumber(id)] = d
    notify("detail", tonumber(id))
end)

LoomNet.on(SS.SEND_BUILD_RESULT, function(body)
    notify("result", body)
    LoomNet.send(CS.REQUEST_BUILDS_QUERY, "")
end)

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function() LoomNet.send(CS.REQUEST_BUILDS_QUERY, "") end)

local function filtered()
    if not filter.class and not filter.spec then return list end
    local t = {}
    for _, b in ipairs(list) do
        if (not filter.class or b.class == filter.class) and (not filter.spec or b.spec == filter.spec) then t[#t+1] = b end
    end
    return t
end

BC.QueryAllBuilds  = function() LoomNet.send(CS.REQUEST_BUILDS_QUERY, "") end
BC.QueryBuild      = function(id) LoomNet.send(CS.REQUEST_BUILD_GET, tostring(id)) end
BC.UpdateFilter    = function(f) filter = f or {}; end
BC.GetNumBuilds    = function() return #filtered() end
BC.GetBuildAtIndex = function(i) return filtered()[i] end
BC.GetBuild        = function(id) for _, b in ipairs(list) do if b.id == id then return b end end end
BC.GetSpell        = function(id, i) local d = detail[id]; local n = d and d[i]; if not n then return nil end
                        local e = LoomAdv and LoomAdv.GetEntry(n.entry); return e and e.Spells and e.Spells[1] or nil end
BC.IsOwnedBuild    = function(id) local b = BC.GetBuild(id); return b and b.owned end
BC.IsUpvotedBuild  = function(_id) return false end   -- vote state is server-side; UI re-queries after rate
BC.CanActivateBuild= function(id) return detail[id] ~= nil or true end
BC.RateBuild       = function(id) LoomNet.send(CS.REQUEST_BUILD_RATE, tostring(id)) end
BC.DeleteBuild     = function(id) LoomNet.send(CS.REQUEST_BUILD_DELETE, tostring(id)) end
BC.BookmarkBuild   = function(id, on) LoomNet.send(CS.REQUEST_BUILD_BOOKMARK, tostring(id) .. "," .. (on and "1" or "0")) end
BC.GetNumBookmarkedBuilds = function() local n = 0; for _, b in ipairs(list) do if b.bookmarked then n = n + 1 end end return n end
BC.GetBookmarkedBuildAtIndex = function(i) local n = 0; for _, b in ipairs(list) do if b.bookmarked then n = n + 1; if n == i then return b end end end end
-- CoffingQuest extensions: raw detail access + change notifications (CoffingQuest_Builds panel)
BC.GetBuildDetail   = function(id) return detail[id] end   -- { {entry=,rank=}, ... } or nil
BC.RegisterListener = function(fn) if type(fn) == "function" then listeners[#listeners + 1] = fn end end

-- Activate a library build: pull its detail, then stage onto the advancement
-- engine. (The UI calls QueryBuild first; we apply once detail arrives.)
BC.ActivateBuild = function(id)
    local d = detail[id]
    if not d then LoomNet.send(CS.REQUEST_BUILD_GET, tostring(id)); return end
    for _, n in ipairs(d) do if C_CharacterAdvancement.StagePendingRank then C_CharacterAdvancement.StagePendingRank(n.entry, n.rank) end end
    C_CharacterAdvancement.ApplyPendingBuild()
end

-- ── C_BuildEditor: client-local build composer ───────────────────────────────
local pendingBuild = { name = "", class = 0, spec = 0, description = "", icon = "",
    roles = 0, primaryStat = 0, difficulty = 0, spells = {}, armor = {}, weapons = {}, enchants = {} }
local function newBuild() return { name="", class=0, spec=0, description="", icon="", roles=0,
    primaryStat=0, difficulty=0, spells={}, armor={}, weapons={}, enchants={} } end

BE.GetPendingBuild     = function() return pendingBuild end
BE.EditBuild           = function(id) pendingBuild = newBuild(); local d = detail[id]
                            if d then for _, n in ipairs(d) do pendingBuild.spells[n.entry] = n.rank end end end
BE.DiscardPendingBuild = function() pendingBuild = newBuild() end
BE.AddSpell            = function(id, rank) pendingBuild.spells[id] = rank or 1 end
BE.RemoveSpell         = function(id) pendingBuild.spells[id] = nil end
BE.DoesBuildHaveSpellID= function(id) return pendingBuild.spells[id] ~= nil end
BE.GetSpellByID        = function(id) return LoomAdv and LoomAdv.GetEntry(id) end
BE.AddArmorType        = function(t) pendingBuild.armor[t] = true end
BE.RemoveArmorType     = function(t) pendingBuild.armor[t] = nil end
BE.AddWeaponType       = function(t) pendingBuild.weapons[t] = true end
BE.RemoveWeaponType    = function(t) pendingBuild.weapons[t] = nil end
BE.AddRandomEnchant    = function(e) pendingBuild.enchants[e] = true end
BE.RemoveRandomEnchant = function(e) pendingBuild.enchants[e] = nil end
BE.DoesBuildHaveEnchant= function(e) return pendingBuild.enchants[e] ~= nil end
BE.CanAddSpell         = function() return true end
BE.CanAddArmorType     = function() return true end
BE.CanAddWeaponType    = function() return true end
BE.SetName             = function(n) pendingBuild.name = n or "" end
BE.SetDescription      = function(d) pendingBuild.description = d or "" end
BE.SetIcon             = function(i) pendingBuild.icon = i or "" end
BE.SetCategory         = function(c) pendingBuild.category = c end
BE.SetRoles            = function(r) pendingBuild.roles = r or 0 end
BE.SetPrimaryStat      = function(s) pendingBuild.primaryStat = s or 0 end
BE.SetDifficultyRating = function(d) pendingBuild.difficulty = d or 0 end
BE.SetSpellLevel       = function(id, lvl) pendingBuild.spells[id] = lvl end
-- per-spell flag setters (cosmetic metadata) — accepted + ignored
for _, m in ipairs({ "SetIsCoreAbility","SetIsEmpoweringAbility","SetIsOptimalAbility",
    "SetIsSynergisticAbility","SetSpellFlags","SetEnchantFlags","SetEnchantStacks" }) do BE[m] = function() end end
for _, m in ipairs({ "CanSetIsCoreAbility","CanSetIsEmpoweringAbility","CanSetIsOptimalAbility",
    "CanSetIsSynergisticAbility","CanSetSpellFlags","CanSetEnchantFlags" }) do BE[m] = function() return true end end
BE.GetEssenceForLevel    = function(lvl) return (lvl or 1) * 10 end
BE.GetQualityInfoForLevel = function() return "Common", 0.62, 0.62, 0.62 end
BE.SetFilteredEntries    = function() if C_CharacterAdvancement.SetFilteredEntries then C_CharacterAdvancement.SetFilteredEntries() end end
BE.GetNumFilteredEntries = function() return C_CharacterAdvancement.GetNumFilteredEntries and C_CharacterAdvancement.GetNumFilteredEntries() or 0 end
BE.CanPublishBuild       = function() return pendingBuild.name ~= "" and next(pendingBuild.spells) ~= nil end
BE.PublishBuild = function()
    local parts = {}
    for id, rank in pairs(pendingBuild.spells) do parts[#parts+1] = id .. ":" .. rank end
    local payload = (pendingBuild.name or "Build") .. "\t" .. (pendingBuild.class or 0) .. "\t" ..
                    (pendingBuild.spec or 0) .. "\t" .. table.concat(parts, ";")
    LoomNet.send(CS.REQUEST_BUILD_SAVE, payload)
    pendingBuild = newBuild()
end
