--[[ CoffingQuest_LootRoll — group-loot AUTO-ROLL engine (need/greed/disenchant/pass), the capability
     CQ lacked (LoomLootRules only drains auto-loot; it never touched roll windows). Lean, no Ace3 —
     fresh on the CQ framework. Rule model mirrors PassLoot but with a full BOOLEAN condition tree
     (PoE2-style): a rule = ORDERED; it fires the first rule whose condition tree MATCHES. The tree is
     OR-of-AND groups (disjunctive normal form) with a per-condition NOT ("exception"), so it expresses
     anything. 3.3.5-safe: pcall-guarded, tooltip-scan for bind, no retail APIs. ]]

local ADDON = "CoffingQuest_LootRoll"
CoffingQuestLootRollDB = CoffingQuestLootRollDB or {}
local DB = CoffingQuestLootRollDB
if DB.enabled == nil then DB.enabled = true end

-- roll type codes (RollOnLoot): 0 pass, 1 need, 2 greed, 3 disenchant
local ROLL = { pass = 0, need = 1, greed = 2, disenchant = 3, de = 3, manual = -1 }
local ROLL_NAME = { [0]="pass", [1]="need", [2]="greed", [3]="disenchant", [-1]="manual" }

local function chat(m) DEFAULT_CHAT_FRAME:AddMessage("|cff8fd15a[LootRoll]|r "..tostring(m)) end

-- ---------- hidden tooltip scanner (bind type isn't in GetLootRollItemInfo reliably) ----------
local scan = CreateFrame("GameTooltip", "CQLootRollScan", nil, "GameTooltipTemplate")
scan:SetOwner(WorldFrame, "ANCHOR_NONE")
local function bindType(link)          -- -> "bop" | "boe" | "bou" | "none"
    if not link then return "none" end
    scan:ClearLines()
    if not pcall(function() scan:SetHyperlink(link) end) then return "none" end
    for i = 2, math.min(6, scan:NumLines()) do
        local t = _G["CQLootRollScanTextLeft"..i]
        local s = t and t:GetText()
        if s then
            if s == ITEM_BIND_ON_PICKUP  then return "bop" end
            if s == ITEM_BIND_ON_EQUIP   then return "boe" end
            if s == ITEM_BIND_ON_USE     then return "bou" end
        end
    end
    return "none"
end

-- ---------- condition primitives: test(item) -> bool ----------
-- item = { link, name, quality, ilvl, class, subclass, equipLoc, bop, canNeed, canGreed, canDE, bind }
local COND = {
    quality   = function(it, v) return (it.quality or 0) >= (tonumber(v) or 0) end,           -- min quality
    qualityEq = function(it, v) return (it.quality or -1) == (tonumber(v) or -1) end,
    ilvlMin   = function(it, v) return (it.ilvl or 0) >= (tonumber(v) or 0) end,
    ilvlMax   = function(it, v) return (it.ilvl or 0) <= (tonumber(v) or 999999) end,
    class     = function(it, v) return it.class and it.class:lower() == tostring(v):lower() end,
    subclass  = function(it, v) return it.subclass and it.subclass:lower() == tostring(v):lower() end,
    equipLoc  = function(it, v) return it.equipLoc == v end,
    nameHas   = function(it, v) return it.name and it.name:lower():find(tostring(v):lower(), 1, true) ~= nil end,
    bind      = function(it, v) return it.bind == tostring(v):lower() end,                     -- bop/boe/bou/none
    usable    = function(it, v) local want=(v==true or v=="1" or v=="true"); return (it.canNeed and true or false) == want end,
    canDE     = function(it, v) local want=(v==true or v=="1" or v=="true"); return (it.canDE and true or false) == want end,
}

-- evaluate one condition {t=type, v=value, neg=bool}
local function evalCond(c, it)
    local fn = COND[c.t]
    if not fn then return false end
    local ok = false
    pcall(function() ok = fn(it, c.v) and true or false end)
    if c.neg then return not ok end   -- exception / NOT
    return ok
end

-- a rule's tree = { groups = { {cond,cond,..}, {..} } }  (groups OR'd, conds within a group AND'd)
local function evalRule(rule, it)
    local groups = rule.groups
    if not groups or #groups == 0 then return true end          -- no conditions = matches all
    for _, grp in ipairs(groups) do
        local all = true
        for _, c in ipairs(grp) do
            if not evalCond(c, it) then all = false; break end
        end
        if all then return true end                              -- any group matches -> rule matches
    end
    return false
end

-- ---------- build the item snapshot for a roll ----------
local function itemFor(rollID)
    local link = GetLootRollItemLink(rollID)
    local texture, name, count, quality, bop, canNeed, canGreed, canDE = GetLootRollItemInfo(rollID)
    local _, _, q2, ilvl, _, cls, subcls, _, equipLoc = GetItemInfo(link or name or "")
    return {
        link = link, name = name or "", quality = quality or q2 or 0, ilvl = ilvl or 0,
        class = cls, subclass = subcls, equipLoc = equipLoc, bop = bop and true or false,
        canNeed = canNeed and true or false, canGreed = canGreed and true or false,
        canDE = canDE and true or false, bind = bop and "bop" or bindType(link),
    }
end

-- pick the first matching rule's action; nil = leave manual
local function decide(it)
    if not DB.enabled or not DB.rules then return nil end
    for _, rule in ipairs(DB.rules) do
        if rule.enabled ~= false and evalRule(rule, it) then
            return rule.action, rule.name
        end
    end
    return nil
end

-- ---------- the roll driver ----------
local function doRoll(rollID)
    if not GetLootRollItemLink(rollID) then return end            -- item not cached yet; OnUpdate retries
    local it = itemFor(rollID)
    local action, ruleName = decide(it)
    if not action or action == "manual" then return end
    local code = ROLL[action]
    if code == nil or code < 0 then return end
    -- respect what the server actually allows
    if code == ROLL.need and not it.canNeed then code = it.canGreed and ROLL.greed or ROLL.pass end
    if code == ROLL.disenchant and not it.canDE then code = it.canGreed and ROLL.greed or ROLL.pass end
    if code == ROLL.greed and not it.canGreed then code = ROLL.pass end
    pcall(RollOnLoot, rollID, code)
    if DB.verbose then chat(("%s -> %s (rule: %s)"):format(it.link or it.name, ROLL_NAME[code] or code, ruleName or "?")) end
end

-- roll windows arrive before GetItemInfo is cached; retry a few frames.
local pending = {}
local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function(self, elapsed)
    if not next(pending) then self._t = 0; return end
    self._t = (self._t or 0) + elapsed
    if self._t < 0.15 then return end
    self._t = 0
    for rollID, tries in pairs(pending) do
        if GetLootRollItemLink(rollID) or tries > 20 then
            pending[rollID] = nil
            doRoll(rollID)
        else
            pending[rollID] = tries + 1
        end
    end
end)

local ev = CreateFrame("Frame")
ev:RegisterEvent("START_LOOT_ROLL")
ev:RegisterEvent("CONFIRM_LOOT_ROLL")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, event, a, b)
    if event == "START_LOOT_ROLL" then
        pending[a] = 0                                            -- a = rollID; driver resolves when cached
    elseif event == "CONFIRM_LOOT_ROLL" then
        pcall(ConfirmLootRoll, a, b)                             -- auto-confirm the BoP need/greed popup we chose
        StaticPopup_Hide("CONFIRM_LOOT_ROLL")
    elseif event == "PLAYER_LOGIN" then
        if not DB.rules then                                     -- seed a sensible default ruleset once
            DB.rules = {
                { name = "Pass junk",     action = "pass",  groups = {{ { t="qualityEq", v=0 } }} },      -- grey
                { name = "Disenchant BoP uncommon+", action = "disenchant", groups = {{ { t="quality", v=2 }, { t="bind", v="bop" } }} },
                { name = "Greed everything else", action = "greed", groups = {} },                        -- catch-all
            }
        end
        chat(("loaded — auto-roll %s, %d rules. /lootroll"):format(DB.enabled and "|cff44ff44ON|r" or "|cffff5555OFF|r", #(DB.rules or {})))
    end
end)

-- ---------- slash config (lean; full GUI is a follow-up LoomPanel) ----------
SLASH_CQLOOTROLL1 = "/lootroll"; SLASH_CQLOOTROLL2 = "/lr"
SlashCmdList["CQLOOTROLL"] = function(msg)
    msg = (msg or ""):lower():gsub("^%s+",""):gsub("%s+$","")
    if msg == "on"  then DB.enabled = true;  chat("auto-roll ON")
    elseif msg == "off" then DB.enabled = false; chat("auto-roll OFF")
    elseif msg == "verbose" then DB.verbose = not DB.verbose; chat("verbose "..(DB.verbose and "on" or "off"))
    elseif msg == "list" then
        chat("rules (first match wins):")
        for i, r in ipairs(DB.rules or {}) do
            local n = 0; for _, g in ipairs(r.groups or {}) do n = n + #g end
            chat(("  %d. %s -> %s  (%d conditions%s)"):format(i, r.name or "?", r.action or "?", n, r.enabled==false and ", DISABLED" or ""))
        end
    else
        chat("commands: |cffffff00on|r / |cffffff00off|r / |cffffff00list|r / |cffffff00verbose|r  (rule editor GUI: coming to the Loom Hub)")
    end
end
