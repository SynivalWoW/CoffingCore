--[[ CoffingQuest_AscensionLaunch — REPURPOSED 2026-07-17.

     The Ascension Character Advancement window (Ascension_Collections +
     Ascension_CharacterAdvancement — the retail-mixin "shim swamp") is ABANDONED.
     Advancement now lives NATIVELY in the Loom Hub (CoffingQuest_AdvancementCA:
     pick a class, spells LEFT / talents RIGHT). This file no longer loads any
     Ascension UI; it only ROUTES the old entry points — the N key, the
     /advancement /ca /adv slashes, and the legacy CoffingQuest_OpenAscensionAdvancement
     opener — to the Hub's Advancement panel, so nothing that referenced them breaks. ]]

-- Open the Loom Hub focused on the native Advancement panel (toggle if already up).
local function ToggleHubAdvancement()
    local hub = _G.LoomHubFrame
    if hub and hub:IsShown() then hub:Hide(); return end
    if type(LoomHub_Show) == "function" then
        LoomHub_Show("Advancement")
    elseif type(CoffingQuest_ToggleAdvancementCA) == "function" then
        CoffingQuest_ToggleAdvancementCA()
    end
end

-- Back-compat redirect: any lingering caller of the old opener lands on the Hub panel.
function CoffingQuest_OpenAscensionAdvancement() ToggleHubAdvancement() end

SLASH_CQADVANCEMENT1 = "/advancement"; SLASH_CQADVANCEMENT2 = "/ca"; SLASH_CQADVANCEMENT3 = "/adv"
SlashCmdList["CQADVANCEMENT"] = ToggleHubAdvancement

-- N key: keep the CoffingQuest convention of N opening Advancement (Ascension-style)
-- instead of the stock class talent frame — now pointed at the native Hub panel.
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    if not CoffingQuest_TalentToggleHooked then
        CoffingQuest_TalentToggleHooked = true
        CoffingQuest_StockToggleTalentFrame = _G.ToggleTalentFrame
        _G.ToggleTalentFrame = ToggleHubAdvancement
    end
end)
