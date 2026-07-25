local addonName, addon = ...

------------------------------------------------------------

local HardmodeService = {}
ProjectEbonhold.HardmodeService = HardmodeService

------------------------------------------------------------
-- STATE
------------------------------------------------------------

local currentDifficulty = 1   -- 1 = Normal, 2-5 = Hardmode tiers
ProjectEbonhold.currentHardmodeTier = currentDifficulty

------------------------------------------------------------
-- REWARDS TABLE
------------------------------------------------------------

-- Indexed by difficulty tier (1 = Normal, 2-5 = Hardmode tiers)
local HARDMODE_REWARDS = {
  -- [difficulty] = { context_type, gold_multiplier, extra_loot_chance, extra_loot_count, quest_xp_multiplier, creature_xp_multiplier, soul_ash_multiplier, reagent_multiplier }
  [1] = { context_type = 0, gold_multiplier = 1,    extra_loot_chance = 0,  extra_loot_count = 0, quest_xp_multiplier = 1,    creature_xp_multiplier = 1,    soul_ash_multiplier = 1,    reagent_multiplier = 1    },
  [2] = { context_type = 0, gold_multiplier = 1.25, extra_loot_chance = 5,  extra_loot_count = 1, quest_xp_multiplier = 1.25, creature_xp_multiplier = 1.15, soul_ash_multiplier = 1.25, reagent_multiplier = 1.25 },
  [3] = { context_type = 0, gold_multiplier = 1.5,  extra_loot_chance = 10, extra_loot_count = 2, quest_xp_multiplier = 1.5,  creature_xp_multiplier = 1.3,  soul_ash_multiplier = 1.5,  reagent_multiplier = 1.5  },
  [4] = { context_type = 0, gold_multiplier = 2,    extra_loot_chance = 15, extra_loot_count = 3, quest_xp_multiplier = 2,    creature_xp_multiplier = 1.75, soul_ash_multiplier = 2,    reagent_multiplier = 1.75 },
  [5] = { context_type = 0, gold_multiplier = 2.5,  extra_loot_chance = 20, extra_loot_count = 4, quest_xp_multiplier = 2.5,  creature_xp_multiplier = 2,    soul_ash_multiplier = 2.5,  reagent_multiplier = 2    },
}
HardmodeService.HARDMODE_REWARDS = HARDMODE_REWARDS

------------------------------------------------------------
-- ACCESSORS
------------------------------------------------------------

function HardmodeService.GetCurrentDifficulty()
  return currentDifficulty
end

function HardmodeService.IsHardmodeActive()
  return currentDifficulty > 1
end

--- Returns the reward multipliers for the given difficulty tier (defaults to current)
function HardmodeService.GetRewardsForDifficulty(tier)
  tier = tier or currentDifficulty
  return HARDMODE_REWARDS[tier] or HARDMODE_REWARDS[1]
end

------------------------------------------------------------
-- CLIENT → SERVER
------------------------------------------------------------

--- Ask the server what tier the player is on
function HardmodeService.RequestHardmodeData()
  ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_HARDMODE_DATA, "")
end

--- Tell the server to change difficulty (1 = Normal)
function HardmodeService.SetDifficulty(tier)
  tier = math.max(1, math.min(tier, 5))
  ProjectEbonhold.sendToServer(
    ProjectEbonhold.CS.REQUEST_HARDMODE_SET_DIFFICULTY,
    tostring(tier)
  )
end

------------------------------------------------------------
-- SERVER → CLIENT
------------------------------------------------------------

--- Server sends back the current tier (just a number)
ProjectEbonhold.onEventReceived(ProjectEbonhold.SS.SEND_HARDMODE_DATA,
  function(body)
    if not body or body == "" then return end
    -- payload: "<tier>" (legacy), "<tier>;<prestigeRank>;<grantedTier>", or the
    -- extended "<tier>;<prestige>;<grant>;<gold%>;<killXP%>;<questXP%>;<dmgTaken%>;<ember%>;<hp%>;<extraLoot>".
    -- Parse field-wise — the old anchored match ("^(%d+);(%d+);(%d+)$") failed on
    -- the extended payload, fell through to tonumber(<whole body>) == nil and
    -- reset the tier to 1, which is why the run HUD snapped back to "Normal".
    -- Prestige/grant are kept in a dedicated global so they survive the
    -- frequent rebuilds of EbonholdPlayerRunData (see hardmode.lua gating).
    -- Fields 4-7 (gold/killXP/questXP/dmgTaken) and the newer 8-10
    -- (ember%, hp%, extraLoot) describe the CURRENT tier's live rewards; the
    -- Torment panel reads them back to show server-authoritative values.
    -- Percent fields are integers (250 = 2.50x); divide by 100. Missing fields
    -- (older payload) default to ember=1.0, hp=1.0, extraLoot=0 — never error.
    local fields = {}
    for num in body:gmatch("([^;]+)") do
      fields[#fields + 1] = num
    end
    currentDifficulty = tonumber(fields[1]) or 1
    if fields[2] or fields[3] then
      _G["EbonholdTormentData"] = {
        prestigeRank     = tonumber(fields[2]) or 0,
        hardcoreGrant    = tonumber(fields[3]) or 0,
        -- Live per-tier reward multipliers for the CURRENT tier (field index).
        rewardTier       = currentDifficulty,
        rewardEmber      = (tonumber(fields[8]) or 100) / 100, -- Rune Ember mult (1.0 default)
        rewardHp         = (tonumber(fields[9]) or 100) / 100, -- enemy HP mult (1.0 default)
        rewardExtraLoot  = tonumber(fields[10]) or 0,          -- bonus loot rolls (0 default)
      }
    end
    ProjectEbonhold.currentHardmodeTier = currentDifficulty

    -- Notify UI
    if ProjectEbonhold.HardmodeUI and ProjectEbonhold.HardmodeUI.Refresh then
      ProjectEbonhold.HardmodeUI.Refresh()
    end
    -- Refresh intensity icons (6th icon depends on hardmode)
    if ProjectEbonhold.PlayerRunUI and ProjectEbonhold.PlayerRunUI.UpdateIntensity then
      local intensityData = _G["EbonholdIntensityData"] or { intensity = 0 }
      ProjectEbonhold.PlayerRunUI.UpdateIntensity(intensityData)
    end
    -- Repaint the run-panel HUD tier label directly (it re-reads
    -- HardmodeService.GetCurrentDifficulty()). Falls back to a full UpdateData
    -- push for older PlayerRunUI builds without RefreshTierLabel.
    if ProjectEbonhold.PlayerRunUI and ProjectEbonhold.PlayerRunUI.RefreshTierLabel then
      ProjectEbonhold.PlayerRunUI.RefreshTierLabel()
    elseif ProjectEbonhold.PlayerRunUI and ProjectEbonhold.PlayerRunUI.UpdateData then
      ProjectEbonhold.PlayerRunUI.UpdateData(_G["EbonholdPlayerRunData"] or {})
    end
  end
)

--- Result of a set-difficulty request: "OK,<tier>" or "FAIL,<reason>"
ProjectEbonhold.onEventReceived(ProjectEbonhold.SS.SEND_HARDMODE_SET_RESULT,
  function(body)
    if not body or body == "" then return end

    local status, payload = body:match("^(%a+),(.+)$")
    if status == "OK" then
      local newTier = tonumber(payload) or 1
      currentDifficulty = newTier
      ProjectEbonhold.currentHardmodeTier = newTier

      if newTier == 1 then
        DEFAULT_CHAT_FRAME:AddMessage("|cff66E0FF[Torment]|r The world is no longer tormented, Hero. Worry no longer.")
      else
        local roman = ({ [2] = "I", [3] = "II", [4] = "III", [5] = "IV" })[newTier] or tostring(newTier - 1)
        DEFAULT_CHAT_FRAME:AddMessage("|cffCC3355[Torment]|r You have entered Torment " .. roman .. ", tread lightly.")
      end
    else
      DEFAULT_CHAT_FRAME:AddMessage(
        "|cffFF0000[Hardmode] Failed to change difficulty: " .. tostring(payload) .. "|r"
      )
    end

    -- Notify UI
    if ProjectEbonhold.HardmodeUI and ProjectEbonhold.HardmodeUI.Refresh then
      ProjectEbonhold.HardmodeUI.Refresh()
    end
    -- Refresh intensity icons (6th icon depends on hardmode)
    if ProjectEbonhold.PlayerRunUI and ProjectEbonhold.PlayerRunUI.UpdateIntensity then
      local intensityData = _G["EbonholdIntensityData"] or { intensity = 0 }
      ProjectEbonhold.PlayerRunUI.UpdateIntensity(intensityData)
    end
    -- Repaint the run-panel HUD tier label directly (it re-reads
    -- HardmodeService.GetCurrentDifficulty()). Falls back to a full UpdateData
    -- push for older PlayerRunUI builds without RefreshTierLabel.
    if ProjectEbonhold.PlayerRunUI and ProjectEbonhold.PlayerRunUI.RefreshTierLabel then
      ProjectEbonhold.PlayerRunUI.RefreshTierLabel()
    elseif ProjectEbonhold.PlayerRunUI and ProjectEbonhold.PlayerRunUI.UpdateData then
      ProjectEbonhold.PlayerRunUI.UpdateData(_G["EbonholdPlayerRunData"] or {})
    end
  end
)

------------------------------------------------------------
-- AUTO-REQUEST ON LOGIN
------------------------------------------------------------

local loginFrame = CreateFrame("Frame")
loginFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
loginFrame:SetScript("OnEvent", function(self, event)
  HardmodeService.RequestHardmodeData()
end)
