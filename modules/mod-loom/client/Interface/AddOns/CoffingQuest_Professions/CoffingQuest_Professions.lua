--[[
  CoffingQuest Professions  (client addon for the WS5 crafting suite)

  TWO jobs, no floating window any more (the Loom Hub replaces it):

  1) Inject a contextual "X All" button into the STOCK trade-skill window, sitting
     between the Create/Enchant button and the Close/Exit button:
        Enchanting   -> Disenchant All
        Jewelcrafting-> Prospect All
        Inscription  -> Mill All
     (hidden for every other profession).

  2) Expose CoffingQuest_Prof so the Loom Hub's "Professions" view can list the
     player's crafting professions and the same "X All" actions.

  Transport (unchanged): an addon-language WHISPER to self, body "CQPROF1\t<cmd>",
  intercepted server-side by mod-loom-loot (LoomCraftServerScript). Commands:
  DEALL  MILLALL  PROSPECTALL  PING
]]

local PREFIX   = "CQPROF1"
local CMD_DE   = "DEALL"
local CMD_MILL = "MILLALL"
local CMD_PROS = "PROSPECTALL"
local CMD_PING = "PING"

local function SendCmd(cmd)
    local me = UnitName("player")
    if not me then return end
    SendAddonMessage(PREFIX, cmd, "WHISPER", me)   -- prefix+TAB+payload, read server-side
end

-- ── profession metadata (shared with the Loom Hub) ───────────────────────────
-- Professions that own an "X All" bulk action, keyed by the trade-skill line name
-- that GetTradeSkillLine() reports while the window is open.
local PROF_ACTION = {
    ["Enchanting"]    = { label = "Disenchant All", cmd = CMD_DE   },
    ["Jewelcrafting"] = { label = "Prospect All",   cmd = CMD_PROS },
    ["Inscription"]   = { label = "Mill All",       cmd = CMD_MILL },
}

-- Crafting professions that open a trade-skill window (gathering skills excluded).
local CRAFT_SPELLS = {
    "Enchanting", "Jewelcrafting", "Inscription", "Alchemy", "Blacksmithing",
    "Leatherworking", "Tailoring", "Engineering", "Cooking", "First Aid",
}

-- Public surface the Loom Hub consumes to build its Professions view.
CoffingQuest_Prof = {
    Send        = function(cmd) SendCmd(cmd) end,
    DE          = CMD_DE, MILL = CMD_MILL, PROSPECT = CMD_PROS,
    -- ordered "X All" actions; `name` is the profession the player must know
    actions     = {
        { name = "Enchanting",    label = "Disenchant All", cmd = CMD_DE   },
        { name = "Jewelcrafting", label = "Prospect All",   cmd = CMD_PROS },
        { name = "Inscription",   label = "Mill All",       cmd = CMD_MILL },
    },
    craftSpells = CRAFT_SPELLS,
    -- true when the player knows that profession (its trade spell is in the book)
    Knows       = function(name) return GetSpellInfo(name) ~= nil end,
}

-- ── stock trade-skill window: contextual "X All" button ──────────────────────
local allBtn
local function EnsureAllButton()
    if allBtn then return allBtn end
    if not TradeSkillFrame then return nil end
    allBtn = CreateFrame("Button", "CoffingQuestTradeAllButton", TradeSkillFrame, "UIPanelButtonTemplate")
    allBtn:SetSize(118, 22)
    -- Between the Create/Enchant button and the Close/Exit button.
    if TradeSkillCreateButton then
        allBtn:SetPoint("LEFT", TradeSkillCreateButton, "RIGHT", 6, 0)
    elseif TradeSkillCancelButton then
        allBtn:SetPoint("RIGHT", TradeSkillCancelButton, "LEFT", -6, 0)
    else
        allBtn:SetPoint("BOTTOM", TradeSkillFrame, "BOTTOM", 0, 6)
    end
    allBtn:SetFrameLevel(TradeSkillFrame:GetFrameLevel() + 5)
    allBtn:SetScript("OnClick", function(self) if self.cmd then SendCmd(self.cmd) end end)
    allBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self:GetText() or "", 1, 1, 1)
        GameTooltip:AddLine("Process your whole bag in one click.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    allBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return allBtn
end

local function UpdateAllButton()
    if not (TradeSkillFrame and TradeSkillFrame:IsShown()) then
        if allBtn then allBtn:Hide() end
        return
    end
    EnsureAllButton()
    if not allBtn then return end
    local line = GetTradeSkillLine and GetTradeSkillLine()
    local act  = line and PROF_ACTION[line]
    if act then
        allBtn.cmd = act.cmd
        allBtn:SetText(act.label)
        allBtn:Show()
    else
        allBtn:Hide()
    end
end
CoffingQuest_Prof.UpdateTradeButton = UpdateAllButton

-- ── slash: open the hub's Professions view, or fire a command directly ───────
SLASH_CQPROF1 = "/cqprof"
SlashCmdList["CQPROF"] = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "de" or msg == "disenchant" then SendCmd(CMD_DE)
    elseif msg == "mill" then SendCmd(CMD_MILL)
    elseif msg == "prospect" or msg == "pros" then SendCmd(CMD_PROS)
    elseif msg == "ping" then SendCmd(CMD_PING)
    elseif type(LoomHub_ShowProfessions) == "function" then LoomHub_ShowProfessions()
    elseif type(LoomHub_Toggle) == "function" then LoomHub_Toggle()
    end
end

-- ── events ────────────────────────────────────────────────────────────────────
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("TRADE_SKILL_SHOW")
loader:RegisterEvent("TRADE_SKILL_UPDATE")
loader:RegisterEvent("TRADE_SKILL_CLOSE")
loader:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == "Blizzard_TradeSkillUI" then EnsureAllButton() end
    elseif event == "PLAYER_LOGIN" then
        if RegisterAddonMessagePrefix then RegisterAddonMessagePrefix(PREFIX) end
        DEFAULT_CHAT_FRAME:AddMessage("|cffFFD700CoffingQuest Professions|r ready \226\128\148 open the |cff69CCF0Loom Hub|r (/loom) \226\134\146 Professions.")
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_UPDATE" then
        UpdateAllButton()
    elseif event == "TRADE_SKILL_CLOSE" then
        if allBtn then allBtn:Hide() end
    end
end)
