-- perks2_service.lua — CoffingQuest Perks net/state layer.
-- Talks to mod-loom LoomPerks.cpp over LoomNet (AAM0x9) opcodes 2210-2213. The static
-- catalog lives in PerkDatabase.lua; the server sends only dynamic state (balances + ranks).

local CS, SS = LoomNet.CS, LoomNet.SS

CoffingQuest_Perks = CoffingQuest_Perks or {}
local P = CoffingQuest_Perks
P.state = P.state or { spendable = 0, lifetime = 0, committed = 0, toggle = true, ranks = {} }
P._listeners = P._listeners or {}

-- Panels register a refresh callback here; fired whenever server state changes.
function P.OnUpdate(fn) table.insert(P._listeners, fn) end
local function fire()
    for _, fn in ipairs(P._listeners) do pcall(fn) end
end

-- ── requests ────────────────────────────────────────────────────────────────
function P.RequestState() LoomNet.send(CS.REQUEST_PERKS_STATE, "") end
function P.RankUp(perkId)  if perkId then LoomNet.send(CS.REQUEST_PERK_RANKUP, tostring(perkId)) end end
function P.Respec()        LoomNet.send(CS.REQUEST_PERK_RESPEC, "") end
function P.SetToggle(on)   LoomNet.send(CS.REQUEST_PERK_TOGGLE, on and "1" or "0") end

-- ── helpers ─────────────────────────────────────────────────────────────────
function P.RankOf(perkId)  return P.state.ranks[perkId] or 0 end

-- ── replies ─────────────────────────────────────────────────────────────────
local function parseHeader(head)
    local sp, lt, cm, tg = head:match("^(%-?%d+),(%-?%d+),(%-?%d+),(%d)")
    if sp then
        P.state.spendable = tonumber(sp)
        P.state.lifetime  = tonumber(lt)
        P.state.committed = tonumber(cm)
        P.state.toggle    = (tonumber(tg) or 1) ~= 0
        return true
    end
    return false
end

-- "<spendable>,<lifetime>,<committed>,<toggle>_<perkId>:<rank>;..."
LoomNet.on(SS.SEND_PERKS_STATE, function(body)
    body = body or ""
    local head, list = body:match("^([^_]*)_(.*)$")
    if not head then head = body; list = "" end
    parseHeader(head)
    P.state.ranks = {}
    if list and list ~= "" then
        for pair in string.gmatch(list, "([^;]+)") do
            local id, rk = pair:match("^(%d+):(%d+)$")
            if id then P.state.ranks[tonumber(id)] = tonumber(rk) end
        end
    end
    fire()
end)

-- "<spendable>,<lifetime>,<committed>,<toggle>"  (lightweight live XP push)
LoomNet.on(SS.SEND_PERK_XP, function(body)
    if parseHeader(body or "") then fire() end
end)

-- "1,<perkId>,<rank>,<spendable>" | "0,<reason>"   (a full SEND_PERKS_STATE follows a success)
LoomNet.on(SS.SEND_PERK_RESULT, function(body)
    local ok, rest = (body or ""):match("^([01]),?(.*)$")
    if ok == "0" then
        UIErrorsFrame:AddMessage("|cffff5555Perk: " .. ((rest and rest ~= "") and rest or "failed") .. "|r",
                                 1, 0.3, 0.3, 1, 3)
    end
end)

-- Pull state once the player is in the world (so the header/XP is warm before the panel opens).
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_ENTERING_WORLD")
boot:SetScript("OnEvent", function() P.RequestState() end)
