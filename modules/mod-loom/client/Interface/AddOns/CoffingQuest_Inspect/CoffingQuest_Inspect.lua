--[[ CoffingQuest — Inspect Hovered
     Appends the hovered item/spell's ItemID/SpellID directly onto its GameTooltip
     (the tooltip already shows the name + description; we just add the ID line).
     No chat output. Toggle on/off with /cqinspect.

     ID extraction mirrors idTip's proven 3.3.5 path (GetItem link,
     select(3,GetSpell()), select(11,UnitAura())) so the ID is reliable across
     every tooltip (bags, character sheet, action bars, spellbook, buffs/debuffs).
     Works with or without DragonUI.
]]

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff" }
local GOLD, FROST = P.hexGold or "ffc94a", P.hexFrost or "4cc2ff"

CoffingQuestInspectDB = CoffingQuestInspectDB or { enabled = true }
local function isOn() return CoffingQuestInspectDB.enabled ~= false end

-- Append one "<label>: <id>" line to the given tooltip, then re-fit it.
local function addId(tip, label, id)
    if not isOn() or not id then return end
    tip:AddLine("|cffffffff" .. label .. ":|r |cff" .. GOLD .. tostring(id) .. "|r")
    tip:Show()   -- recompute size so our extra line isn't clipped
end

-- ── auto-fire on hover (the tooltip set-hooks fire once per tooltip build) ──
GameTooltip:HookScript("OnTooltipSetItem", function(self)
    local _, link = self:GetItem()
    local id = link and tonumber(link:match("item:(%-?%d+)"))
    addId(self, "ItemID", id)
end)
GameTooltip:HookScript("OnTooltipSetSpell", function(self)
    if self:GetSpell() then addId(self, "SpellID", select(3, self:GetSpell())) end
end)
local function auraHook(tip, unit, index, filter)
    if not unit then return end
    addId(tip, "SpellID", select(11, UnitAura(unit, index, filter)))
end
hooksecurefunc(GameTooltip, "SetUnitAura",   function(self, u, i, f) auraHook(self, u, i, f) end)
hooksecurefunc(GameTooltip, "SetUnitBuff",   function(self, u, i, f) auraHook(self, u, i, f or "HELPFUL") end)
hooksecurefunc(GameTooltip, "SetUnitDebuff", function(self, u, i, f) auraHook(self, u, i, f or "HARMFUL") end)

-- ── optional on/off toggle (tooltip IDs are ON by default; no command required) ──
SLASH_CQINSPECT1 = "/cqinspect"
SlashCmdList["CQINSPECT"] = function()
    CoffingQuestInspectDB.enabled = not isOn()
    DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Inspect|r tooltip IDs: " ..
        (isOn() and "|cff33ff99ON|r" or "|cffff8080OFF|r"))
end

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Inspect|r loaded \226\128\148 hover any item/spell to see its ID on the tooltip. /cqinspect toggles it.")
