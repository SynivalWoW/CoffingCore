--[[ !LoomShim/illusions.lua

     Client half of the weapon-illusion opcode pair (CS/SS 2003), the collections
     wave's AD-14 surface. An "illusion" is the WotLK visible weapon-enchant
     subfield: illusionId == SpellItemEnchantment.dbc id, whose ItemVisual drives
     the on-weapon glow. The server (LoomCollections.cpp HandleSetIllusion) owns
     the apply; this file is the THIN client send/receive surface.

     THIS FILE IS THE ONLY SS 2003 HANDLER OWNER (LoomNet is last-registrant-wins).
     It does NOT touch the SS 2000/2001/2002 handlers in collections.lua — the
     single-handler-per-opcode rule is preserved (COLLECTIONS_WAVE_DESIGN §6.4).
     LoomWardrobe never registers a handler here: it calls the C_Illusion
     accessors and is repainted via LoomWardrobe_OnData() when state lands.

     Wire contract (COLLECTIONS_WAVE_DESIGN §2.5):
       2003 CS "<slot>,<enchantId>" — slot = EQUIPMENT_SLOT_MAINHAND(15) /
               OFFHAND(16) / RANGED(17); enchantId = SpellItemEnchantment id,
               or 0 to clear.
       2003 SS "*<slot>:<enchantId>;..." — full per-weapon-slot illusion map
               (mirror of the "*" transmog-state push); a bare "*" means none.
               Pushed on login and after every successful CS 2003.

     There is NO illusion preview on 3.3.5 (DressUpModel exposes no enchant-glow
     API), so this surface carries no model logic — only the active-illusion map
     that drives the wardrobe grid's gold selected-ring. The real glow appears on
     the LIVE player after the server applies it.
]]

-- [eqSlot 15/16/17] = active SpellItemEnchantment id (0 / absent = none); from
-- the "*" SS 2003 push. The wardrobe reads this for the selected-ring.
local activeIllusion = {}
local illusionStateKnown = false

-- Weapon equipment slots an illusion may target (matches the server's validation
-- in HandleSetIllusion). 1-based GetInventoryItemID indices are +1 of these.
local ILLUSION_EQSLOTS = { 15, 16, 17 }   -- MAINHAND / OFFHAND / RANGED

local function poke()
    if LoomWardrobe_OnData then LoomWardrobe_OnData() end
end

-- ── SS 2003: full per-weapon-slot illusion map ───────────────────────────────
-- "*<slot>:<enchantId>;..." (reset+set); a bare "*" clears all. Mirrors the
-- collections.lua transmog-state "*" push exactly, on its own opcode.
LoomNet.on(LoomNet.SS.SEND_ILLUSION_STATE, function(body)
    body = body or ""
    if body:sub(1, 1) ~= "*" then return end   -- only the state push lives on SS 2003
    for k in pairs(activeIllusion) do activeIllusion[k] = nil end
    for slot, enchantId in string.gmatch(body, "(%d+):(%d+)") do
        slot = tonumber(slot)
        enchantId = tonumber(enchantId)
        if slot and enchantId and enchantId ~= 0 then
            activeIllusion[slot] = enchantId
        end
    end
    illusionStateKnown = true
    poke()
end)

-- ── C_Illusion (consumed by LoomWardrobe) ────────────────────────────────────
C_Illusion = C_Illusion or {}

-- Equipment slots an illusion may target (read-only copy).
C_Illusion.GetWeaponSlots = function()
    local out = {}
    for i = 1, #ILLUSION_EQSLOTS do out[i] = ILLUSION_EQSLOTS[i] end
    return out
end

C_Illusion.IsWeaponSlot = function(eqSlot)
    for i = 1, #ILLUSION_EQSLOTS do
        if ILLUSION_EQSLOTS[i] == eqSlot then return true end
    end
    return false
end

-- Active SpellItemEnchantment id applied to an equipment slot, or nil/0 = none.
C_Illusion.GetActiveIllusion = function(eqSlot)
    return activeIllusion[eqSlot]
end

-- Snapshot of the whole map (fresh table; caller-owned).
C_Illusion.GetActiveIllusions = function()
    local out = {}
    for slot, id in pairs(activeIllusion) do out[slot] = id end
    return out
end

C_Illusion.IsIllusionStateKnown = function()
    return illusionStateKnown
end

-- Apply / clear an illusion on a weapon slot. enchantId == 0 (or nil) clears.
-- Fire-and-forget CS 2003; the server validates ownership + equipped-item and
-- answers with the "*" SS 2003 push, which updates activeIllusion and repaints.
C_Illusion.SetIllusion = function(eqSlot, enchantId)
    if not C_Illusion.IsWeaponSlot(eqSlot) then return false end
    enchantId = tonumber(enchantId) or 0
    LoomNet.send(LoomNet.CS.REQUEST_SET_ILLUSION, tostring(eqSlot) .. "," .. tostring(enchantId))
    return true
end

C_Illusion.ClearIllusion = function(eqSlot)
    return C_Illusion.SetIllusion(eqSlot, 0)
end
