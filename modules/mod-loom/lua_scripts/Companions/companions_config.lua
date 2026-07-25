-- ============================================================================
-- companions_config.lua  (CoffingQuest / mod-loom — ALE adaptation)
-- ----------------------------------------------------------------------------
-- Shared config + global dismiss handler for the Companions system.
-- Adapted from Felskorn-WoW/companions_system for AzerothCore Lua Engine (ALE).
--
-- One companions_<name>.lua per companion registers its own summon spell; this
-- file owns the spellID -> NPC entry map and the single global dismiss spell.
--
-- Spell choices (stock 3.3.5a, all ZERO-effect / no gameplay — they exist only
-- to fire PLAYER_EVENT_ON_SPELL_CAST so ALE can summon/dismiss the creature):
--   42880 "Cosmetic - Combat Attack 1H"  -> Coffing Squire  (600400)
--   64446 "Teleport Visual Only"         -> Ember Acolyte    (600401)
--   45451 "Cosmetic Hearthstone"       -> Soulbound Wolf   (600402)
--   24875 "Undercity Mint"               -> DISMISS (global)
-- All four were verified zero-effect, non-passive, non-hidden, instant,
-- no weapon requirement, and collision-free against mod-loom data.
-- ============================================================================

local DISMISS_SPELL_ID = 24875 -- "Undercity Mint" (zero-effect dummy) = dismiss

-- SpellID -> NPC_ENTRY mapping. Keep in sync with each companions_<name>.lua.
local COMPANION_SPELLS = {
    [42880] = 600400, -- Coffing Squire
    [64446] = 600401, -- Ember Acolyte
    [45451] = 600402, -- Soulbound Wolf
}

local VALID_COMPANION_ENTRIES = {}
for _, npcEntry in pairs(COMPANION_SPELLS) do
    VALID_COMPANION_ENTRIES[npcEntry] = true
end

local function OnDismissSpellCast(event, caster, spell, skipCheck)
    if spell:GetEntry() ~= DISMISS_SPELL_ID then return end

    local nearby = caster:GetCreaturesInRange(100, 0, 0)
    local dismissed = 0

    for _, creature in ipairs(nearby) do
        if VALID_COMPANION_ENTRIES[creature:GetEntry()]
            and tostring(creature:GetOwnerGUID()) == tostring(caster:GetGUID()) then
            creature:DespawnOrUnsummon(1)
            dismissed = dismissed + 1
        end
    end

    if dismissed > 0 then
        local guid = tostring(caster:GetGUID())
        for _, fileFlag in ipairs({
            "wasSummonedBeforeFlying",
            "isCurrentlyFlying",
            "stationaryTime",
            "lastPlayerPosition",
            "lastSummonedCompanionEntry"
        }) do
            _G[fileFlag] = _G[fileFlag] or {}
            _G[fileFlag][guid] = nil
        end

        caster:SendBroadcastMessage("|cFF00FF00Your companion has been dismissed.|r")
    else
        caster:SendBroadcastMessage("|cFFFF0000You have no companion to dismiss.|r")
    end
end

local function CleanupExtraCompanions(player)
    local count = 0
    local toRemove = {}

    local nearby = player:GetCreaturesInRange(100, 0, 0)
    for _, creature in ipairs(nearby) do
        if VALID_COMPANION_ENTRIES[creature:GetEntry()]
            and tostring(creature:GetOwnerGUID()) == tostring(player:GetGUID())
            and creature:IsAlive() then

            count = count + 1
            if count > 1 then
                table.insert(toRemove, creature)
            end
        end
    end

    if #toRemove > 0 then
        for _, creature in ipairs(toRemove) do
            player:SendBroadcastMessage("|cFFFF0000You can only have one companion active.|r")
            creature:DespawnOrUnsummon(1)
        end
    end
end

local function OnCompanionSpellCast(event, player, spell, skipCheck)
    local spellId = spell:GetEntry()
    if not COMPANION_SPELLS[spellId] then return end

    -- Delay so the per-companion summon (also on event 5) finishes first,
    -- then prune any duplicate companion the player may have left active.
    player:RegisterEvent(function(_, _, _, p)
        CleanupExtraCompanions(p)
    end, 50, 1)
end

RegisterPlayerEvent(5, OnCompanionSpellCast)
RegisterPlayerEvent(5, OnDismissSpellCast)
