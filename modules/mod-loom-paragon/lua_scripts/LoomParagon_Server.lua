--[[ LoomParagon_Server.lua — AIO server endpoint (Eluna / mod-ale)
     Deploy to: <server>/lua_scripts/   (alongside a copy of ParagonGraph.lua)

     Authoritative side of the rebuild:
       - regenerates the per-class graph with the SAME generator the client uses
         (LoomParagon_BuildGraph from the shared ParagonGraph.lua)
       - validates allocate/refund (cost <= embers, direct adjacency to an
         allocated node), persists to the character DB, and pushes ReceiveState
       - Phase 1: persistence + authority. Stat application is Phase 3 (C++).

     Requires: AIO (Rochet2) installed server-side; ParagonGraph.lua present in lua_scripts.
]]

local AIO = AIO or require("AIO")
if not AIO then
  print("[LoomParagon] AIO not found — server endpoint disabled.")
  return
end

-- If this is somehow loaded on the client copy of AIO, do nothing here.
if AIO.AddAddon then AIO.AddAddon() end

local PREFIX = "LoomParagon"
local DEFAULT_EMBERS, DEFAULT_CAP = 48, 120

local CLASS_TOKEN = {
  [1] = "WARRIOR", [2] = "PALADIN", [3] = "HUNTER", [4] = "ROGUE", [5] = "PRIEST",
  [6] = "DEATHKNIGHT", [7] = "SHAMAN", [8] = "MAGE", [9] = "WARLOCK", [11] = "DRUID",
}

-- ── stat resolver: SPEC node text -> (stat_type, value, mode) ────────────────
-- stat_type uses the legacy ParagonStatType enum; mode 0 = flat, 1 = percent.
-- Clearly-statted smalls resolve to real stats; spell-specific / proc flavor
-- resolves to 0 (no stat) and is applied as flavor only (Phase 4 procs).
local PRIMARY_FLAT = {
  ["sta"] = 3, ["stamina"] = 3, ["str"] = 1, ["strength"] = 1, ["agi"] = 2, ["agility"] = 2,
  ["int"] = 4, ["intellect"] = 4, ["spi"] = 5, ["spirit"] = 5, ["armor"] = 6, ["ap"] = 10, ["sp"] = 9,
}
local PRIMARY_PCT = {
  ["str"] = 1, ["strength"] = 1, ["agi"] = 2, ["agility"] = 2, ["sta"] = 3, ["stamina"] = 3,
  ["int"] = 4, ["intellect"] = 4, ["spi"] = 5, ["spirit"] = 5,
}

-- Phase 4: notables / keystones / jewels grant a role-appropriate PRIMARY % bonus
-- (a meaningful, themed effect without hand-authoring 200 unique procs — full
--  proc effects remain a later pass). Role is derived from the spec key.
local SPEC_ROLE = {
  Deathknight_blood = "tank",   Deathknight_frost = "mdps",  Deathknight_unholy = "mdps",
  Druid_balance = "caster",     Druid_feral = "mdps",        Druid_resto = "healer",
  Hunter_beast = "rdps",        Hunter_marksman = "rdps",    Hunter_survival = "rdps",
  Mage_arcane = "caster",       Mage_fire = "caster",        Mage_frost = "caster",
  Paladin_holy = "healer",      Paladin_prot = "tank",       Paladin_ret = "mdps",
  Priest_disc = "healer",       Priest_holy = "healer",      Priest_shadow = "caster",
  Rogue_assn = "mdps",          Rogue_combat = "mdps",       Rogue_sub = "mdps",
  Shaman_ele = "caster",        Shaman_enh = "mdps",         Shaman_resto = "healer",
  Warlock_aff = "caster",       Warlock_demo = "caster",     Warlock_destro = "caster",
  Warrior_arms = "mdps",        Warrior_fury = "mdps",       Warrior_prot = "tank",
}
-- role -> primary ParagonStatType:  tank=STA(3) mdps/rdps=AP(10) caster/healer=SP(9->INT)
local ROLE_PRIMARY = { tank = 3, mdps = 10, rdps = 10, caster = 9, healer = 9 }
-- % bonus by node kind
local KIND_PCT = { notable = 3, keystone = 6, jewel = 2 }

local function ResolveStat(node)
  if not node or not node.text then return 0, 0, 0 end

  -- notable / keystone / jewel -> role-based primary % bonus
  if node.kind == "notable" or node.kind == "keystone" or node.kind == "jewel" then
    local role = SPEC_ROLE[node.branch]
    if not role then return 0, 0, 0 end
    return ROLE_PRIMARY[role], KIND_PCT[node.kind] or 2, 1
  end

  if node.kind ~= "small" then return 0, 0, 0 end
  local text = node.text

  -- percent: "+3% <rest>"
  local pnum, prest = string.match(text, "^%+(%d+)%%%s+(.+)$")
  if pnum then
    local low = string.lower(prest)
    if string.find(low, "crit", 1, true) then return 7, tonumber(pnum), 1 end
    if string.find(low, "haste", 1, true) then return 8, tonumber(pnum), 1 end
    if string.find(low, "dodge", 1, true) then return 11, tonumber(pnum), 1 end
    if string.find(low, "parry", 1, true) then return 12, tonumber(pnum), 1 end
    if string.find(low, "max hp", 1, true) then return 3, tonumber(pnum), 1 end
    local key = string.match(low, "^(%a+)")
    if key and PRIMARY_PCT[key] then return PRIMARY_PCT[key], tonumber(pnum), 1 end
    return 0, 0, 0  -- spell-specific percent -> flavor
  end

  -- flat: "+50 <rest>"
  local fnum, frest = string.match(text, "^%+(%d+)%s+(.+)$")
  if fnum then
    local low = string.lower(frest)
    if string.find(low, "wpn dmg", 1, true) then return 10, tonumber(fnum), 0 end  -- weapon dmg -> AP
    local key = string.match(low, "^(%a+)")
    if key and PRIMARY_FLAT[key] then return PRIMARY_FLAT[key], tonumber(fnum), 0 end
    return 0, 0, 0
  end

  return 0, 0, 0
end

-- ── DB helpers (character DB) ────────────────────────────────────────────────
local function EnsureRow(guid)
  local q = CharDBQuery("SELECT embers, total_earned, capacity, reset_count FROM character_paragon_embers WHERE guid = " .. guid)
  if not q then
    CharDBExecute(string.format(
      "INSERT INTO character_paragon_embers (guid, embers, total_earned, capacity, reset_count, alloc_version) VALUES (%d, %d, %d, %d, 0, 0)",
      guid, DEFAULT_EMBERS, DEFAULT_EMBERS, DEFAULT_CAP))
    return { embers = DEFAULT_EMBERS, total = DEFAULT_EMBERS, cap = DEFAULT_CAP, resets = 0 }
  end
  return { embers = q:GetUInt32(0), total = q:GetUInt32(1), cap = q:GetUInt32(2), resets = q:GetUInt32(3) }
end

local function GetAllocated(guid, classId)
  local set, arr = {}, {}
  local q = CharDBQuery("SELECT node_id FROM character_paragon_alloc WHERE guid = " .. guid .. " AND class_id = " .. classId)
  if q then
    repeat
      local id = q:GetString(0)
      set[id] = true
      arr[#arr + 1] = id
    until not q:NextRow()
  end
  set["start"] = true
  return set, arr
end

local function GetGlyphs(guid, classId)
  local map = {}
  local q = CharDBQuery("SELECT node_id, glyph_id FROM character_paragon_glyphs WHERE guid = " .. guid .. " AND class_id = " .. classId)
  if q then
    repeat map[q:GetString(0)] = q:GetUInt32(1) until not q:NextRow()
  end
  return map
end

-- ── graph cache (per class) ──────────────────────────────────────────────────
local graphCache = {}
local function GetGraph(token)
  if not graphCache[token] then graphCache[token] = LoomParagon_BuildGraph(token) end
  return graphCache[token]
end

local function NodeIndex(graph)
  if graph._byId then return graph._byId, graph._adj end
  local byId, adj = {}, {}
  for _, n in ipairs(graph.nodes) do byId[n.id] = n end
  for _, e in ipairs(graph.edges) do
    adj[e[1]] = adj[e[1]] or {}; adj[e[1]][e[2]] = true
    adj[e[2]] = adj[e[2]] or {}; adj[e[2]][e[1]] = true
  end
  graph._byId, graph._adj = byId, adj
  return byId, adj
end

-- ── recompute every allocated node's stat (incl. glyph amplification) -> DB ──
-- Glyphs amplify allocated notable/keystone nodes within their jewel's radius.
local function RecomputeClass(guid, classId, token)
  token = token or CLASS_TOKEN[classId]
  if not token then return end
  local graph = GetGraph(token)
  local byId = NodeIndex(graph)
  local _, allocArr = GetAllocated(guid, classId)
  local glyphs = GetGlyphs(guid, classId)

  -- socketed glyph positions/effects
  local sockets = {}
  for jewelId, gid in pairs(glyphs) do
    local jn = byId[jewelId]
    local gdef = LoomParagon_GLYPHS[gid]
    if jn and gdef then sockets[#sockets + 1] = { x = jn.x, y = jn.y, amp = gdef.amp, r2 = gdef.radius * gdef.radius } end
  end

  for _, nodeId in ipairs(allocArr) do
    if nodeId ~= "start" then
      local node = byId[nodeId]
      if node then
        local st, sv, sm = ResolveStat(node)
        if st ~= 0 and (node.kind == "notable" or node.kind == "keystone") and #sockets > 0 then
          local mult = 1.0
          for _, s in ipairs(sockets) do
            local dx, dy = node.x - s.x, node.y - s.y
            if (dx * dx + dy * dy) <= s.r2 then mult = mult + s.amp / 100 end
          end
          sv = sv * mult
        end
        CharDBExecute(string.format(
          "UPDATE character_paragon_alloc SET stat_type=%d, stat_value=%f, stat_mode=%d WHERE guid=%d AND class_id=%d AND node_id='%s'",
          st, sv, sm, guid, classId, nodeId))
      end
    end
  end
  CharDBExecute("UPDATE character_paragon_embers SET dirty = 1 WHERE guid = " .. guid)
end

local function SafeNodeId(s) return type(s) == "string" and string.match(s, "^[%w_]+$") ~= nil end

-- ── push state to a player ───────────────────────────────────────────────────
local function SendState(player)
  local guid = player:GetGUIDLow()
  local classId = player:GetClass()
  local token = CLASS_TOKEN[classId]
  local row = EnsureRow(guid)
  local _, arr = GetAllocated(guid, classId)
  AIO.Handle(player, PREFIX, "ReceiveState", {
    embers = row.embers, capacity = row.cap, totalEarned = row.total,
    classToken = token, allocated = arr, glyphs = GetGlyphs(guid, classId),
  })
end

-- ── handlers (client -> server) ──────────────────────────────────────────────
local Handlers = AIO.AddHandlers(PREFIX, {})

function Handlers.RequestState(player)
  SendState(player)
end

function Handlers.Allocate(player, _, nodeId)
  local guid = player:GetGUIDLow()
  local classId = player:GetClass()
  local token = CLASS_TOKEN[classId]
  if not token or type(nodeId) ~= "string" then return end

  local graph = GetGraph(token)
  local byId, adj = NodeIndex(graph)
  local node = byId[nodeId]
  if not node then AIO.Handle(player, PREFIX, "Notify", "error", "Unknown node."); return end

  local set = GetAllocated(guid, classId)
  if set[nodeId] then AIO.Handle(player, PREFIX, "Notify", "info", "Already kindled."); SendState(player); return end

  local cost = (LoomParagon_NODE_COST[node.kind] or 1)
  local row = EnsureRow(guid)
  if row.embers < cost then AIO.Handle(player, PREFIX, "Notify", "error", "Not enough Rune Embers."); SendState(player); return end

  -- direct adjacency to an allocated node
  local ok = false
  local nb = adj[nodeId]
  if nb then for n in pairs(nb) do if set[n] then ok = true break end end end
  if not ok then AIO.Handle(player, PREFIX, "Notify", "error", "No path to that node."); SendState(player); return end

  -- commit the node, spend embers, then recompute stats (applies glyph amplification)
  CharDBExecute(string.format(
    "INSERT IGNORE INTO character_paragon_alloc (guid, class_id, node_id) VALUES (%d, %d, '%s')",
    guid, classId, nodeId))
  CharDBExecute(string.format("UPDATE character_paragon_embers SET embers = embers - %d, alloc_version = alloc_version + 1 WHERE guid = %d", cost, guid))
  RecomputeClass(guid, classId, token)  -- sets stat_value (+glyphs) and dirty=1
  AIO.Handle(player, PREFIX, "Notify", "ok", node.text .. " kindled.")
  SendState(player)
end

function Handlers.Refund(player)
  local guid = player:GetGUIDLow()
  local classId = player:GetClass()
  local row = EnsureRow(guid)
  CharDBExecute("DELETE FROM character_paragon_alloc WHERE guid = " .. guid .. " AND class_id = " .. classId)
  CharDBExecute("DELETE FROM character_paragon_glyphs WHERE guid = " .. guid .. " AND class_id = " .. classId)
  -- restore the spendable pool to min(total_earned, capacity)
  local restored = math.min(row.total, row.cap)
  CharDBExecute(string.format("UPDATE character_paragon_embers SET embers = %d, alloc_version = alloc_version + 1, dirty = 1 WHERE guid = %d", restored, guid))
  AIO.Handle(player, PREFIX, "Notify", "ok", "Board refunded. Embers restored.")
  SendState(player)
end

-- ── glyph sockets ────────────────────────────────────────────────────────────
function Handlers.SocketGlyph(player, nodeId, glyphId)
  local guid = player:GetGUIDLow()
  local classId = player:GetClass()
  local token = CLASS_TOKEN[classId]
  if not token or not SafeNodeId(nodeId) then return end
  glyphId = tonumber(glyphId)
  local gdef = glyphId and LoomParagon_GLYPHS[glyphId]
  if not gdef then AIO.Handle(player, PREFIX, "Notify", "error", "Unknown glyph."); return end

  local byId = NodeIndex(GetGraph(token))
  local node = byId[nodeId]
  if not node or node.kind ~= "jewel" then AIO.Handle(player, PREFIX, "Notify", "error", "That is not a Rune Socket."); SendState(player); return end

  local set = GetAllocated(guid, classId)
  if not set[nodeId] then AIO.Handle(player, PREFIX, "Notify", "error", "Allocate the socket first."); SendState(player); return end

  local glyphs = GetGlyphs(guid, classId)
  if not glyphs[nodeId] then  -- only charge when filling an empty socket
    local row = EnsureRow(guid)
    if row.embers < gdef.cost then AIO.Handle(player, PREFIX, "Notify", "error", "Not enough Rune Embers."); SendState(player); return end
    CharDBExecute(string.format("UPDATE character_paragon_embers SET embers = embers - %d WHERE guid = %d", gdef.cost, guid))
  end
  CharDBExecute(string.format("REPLACE INTO character_paragon_glyphs (guid, class_id, node_id, glyph_id) VALUES (%d, %d, '%s', %d)", guid, classId, nodeId, glyphId))
  RecomputeClass(guid, classId, token)
  AIO.Handle(player, PREFIX, "Notify", "ok", gdef.name .. " socketed.")
  SendState(player)
end

function Handlers.RemoveGlyph(player, nodeId)
  local guid = player:GetGUIDLow()
  local classId = player:GetClass()
  local token = CLASS_TOKEN[classId]
  if not SafeNodeId(nodeId) then return end
  local glyphs = GetGlyphs(guid, classId)
  local gid = glyphs[nodeId]
  if gid then
    local gdef = LoomParagon_GLYPHS[gid]
    CharDBExecute("DELETE FROM character_paragon_glyphs WHERE guid = " .. guid .. " AND class_id = " .. classId .. " AND node_id = '" .. nodeId .. "'")
    if gdef then CharDBExecute(string.format("UPDATE character_paragon_embers SET embers = LEAST(embers + %d, capacity) WHERE guid = %d", gdef.cost, guid)) end
    RecomputeClass(guid, classId, token)
    AIO.Handle(player, PREFIX, "Notify", "ok", "Rune Socket cleared.")
  end
  SendState(player)
end

print("[LoomParagon] AIO server endpoint registered (prefix: " .. PREFIX .. ").")
