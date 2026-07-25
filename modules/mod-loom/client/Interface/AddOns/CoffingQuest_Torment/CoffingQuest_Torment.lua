--[[ CoffingQuest — Torment (Hardmode) panel
     A stock-UI tier selector over the loom AAM0x9 transport. Server: mod-torment.
       CS 300 REQUEST_HARDMODE_DATA
       CS 301 REQUEST_HARDMODE_SET_DIFFICULTY  body "<tier>"  (1-5)
       SS 500 SEND_HARDMODE_DATA               body "<tier>;<prestigeRank>;<grantedTier>"
       SS 501 SEND_HARDMODE_SET_RESULT         body "OK,<tier>" | "FAIL,<reason>"

     REFINED two-pane layout (Loom Hub journal host):
       LEFT  optionsPane (dark) : vertical stack of difficulty BUTTONS + current/status line.
       RIGHT detailPane (parchment) : the SELECTED (or hovered) tier's multipliers / affixes /
                                      enemy-HP / damage-taken info, descriptive.
     The spinning/transitioning CoffingQuest logo background has been REMOVED.
     Difficulty-set functionality (opcodes/handlers) is unchanged.
]]

local PREFIX = "AAM0x9"
local CS_DATA, CS_SET     = 300, 301
local SS_DATA, SS_RESULT  = 500, 501

local function Send(op, body)
    SendAddonMessage(PREFIX, tostring(op) .. "\t" .. (body or ""), "WHISPER", UnitName("player"))
end

-- Per-tier design, imported from the original Project Ebonhold Hardcore/Torment
-- tables (ProjectEbonhold/modules/torment/hardmode.lua TIER_DATA + affixDescs).
-- Server tier 1 = Normal; tiers 2-5 = Torment I-IV. The `req` field is the default
-- prestige threshold (server is the real authority on unlock).
-- NOTE: XP / Gold / Damage-taken are enforced server-side (mod-torment g_mods).
-- Rune-Ember %, Reagent %, drop-chance, extra-loot and the corruption affixes are
-- the original tier DESIGN shown here; their server hooks are progressively wired.
local G = "|cffffd700"   -- gold (reward)
local R = "|cffff8080"   -- red (penalty)
local A = "|cff8888ff"   -- affix blue
local x = "|r"
-- The right (parchment) pane reads better with dark ink than bright gold; the
-- LEFT dark pane keeps the bright reward/penalty colors for the button labels.
local TIERS = {
    [1] = {
        name = "Normal", req = 0,
        tagline = "Baseline rewards and difficulty.",
        rewards = {},
        penalties = {},
        affix = "No corruption affixes.",
        note = "No corruption, no penalties. Standard XP, gold and loot.",
    },
    [2] = {
        name = "Torment I", req = 2,
        tagline = "First step into corruption.",
        rewards = { "Reagents +25%", "Quest XP / Gold +25%", "Kill XP +15%", "Extra loot +1", "Drop chance +5%", "Rare dungeon drops in the open world" },
        penalties = { "Enemy HP x2.7", "Enemy Melee/Spell x3.5", "Damage taken x1.25" },
        affix = "Gear can drop corrupted with a random modifier — extract to learn, then apply to clean items. (Tier 1 affixes)",
    },
    [3] = {
        name = "Torment II", req = 5,
        tagline = "Corruption deepens.",
        rewards = { "Reagents +50%", "Quest XP / Gold +50%", "Kill XP +30%", "Extra loot +2", "Drop chance +10%", "Rare + epic dungeon/raid drops in the open world" },
        penalties = { "Enemy HP x4.1", "Enemy Melee/Spell x6.25", "Damage taken x1.5" },
        affix = "Increased corruption chance; more corruption types unlocked. (Tier 2 affixes)",
    },
    [4] = {
        name = "Torment III", req = 7,
        tagline = "A serious test.",
        rewards = { "Reagents +75%", "Quest XP / Gold +100%", "Kill XP +75%", "Extra loot +3", "Drop chance +15%", "Rare + epic dungeon/raid drops in the open world" },
        penalties = { "Enemy HP x6.7", "Enemy Melee/Spell x8.0", "Damage taken x2.0" },
        affix = "High corruption chance with powerful modifiers; all types at max probability. (Tier 3 affixes)",
    },
    [5] = {
        name = "Torment IV", req = 10,
        tagline = "The deepest torment.",
        rewards = { "Reagents +100%", "Quest XP / Gold +150%", "Kill XP +100%", "Extra loot +4", "Drop chance +20%", "Rare + epic dungeon/raid drops in the open world" },
        penalties = { "Enemy HP x7.0", "Enemy Melee/Spell x8.5", "Damage taken x2.75" },
        affix = "Tier-4 affixes drop from raid gear; lower tiers still drop. All types at max. (Tier 4 affixes)",
    },
}

local state = { tier = 1, prestige = 0, granted = 0 }
local viewTier = 1   -- which tier the RIGHT detail pane is currently showing

local function TierUnlocked(t)
    if t == 1 then return true end
    if state.granted >= t then return true end            -- GM grant
    if t <= 5 then return state.prestige >= (TIERS[t].req or 999) end
    return false                                          -- tiers beyond 5 not defined
end

-- ── panel ────────────────────────────────────────────────────────────────────
local FRAME_W, FRAME_H = 560, 460
local f = CreateFrame("Frame", "CoffingQuestTormentFrame", UIParent)
f:SetSize(FRAME_W, FRAME_H)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()

local STD_BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
if f.SetBackdrop then f:SetBackdrop(STD_BACKDROP) end

-- ── chrome (hidden when embedded in the Hub) ──────────────────────────────────
local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", 18, -16)
title:SetText("Torment")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- ── two content panes (reparented into the Hub's optionsPane/detailPane) ──────
-- LEFT  = difficulty buttons + current/status.   RIGHT = selected tier info.
local listPane = CreateFrame("Frame", "CoffingQuestTormentList", f)
local detail   = CreateFrame("Frame", "CoffingQuestTormentDetail", f)

local function AnchorStandalone()
    listPane:ClearAllPoints()
    listPane:SetParent(f)
    listPane:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -48)
    listPane:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 16)
    listPane:SetWidth(FRAME_W * 0.40)
    detail:ClearAllPoints()
    detail:SetParent(f)
    detail:SetPoint("TOPLEFT", listPane, "TOPRIGHT", 14, 0)
    detail:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 16)
end
AnchorStandalone()

-- ── LEFT pane: current line + difficulty button stack + status ────────────────
local curFS = listPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
curFS:SetPoint("TOPLEFT", listPane, "TOPLEFT", 6, -4)
curFS:SetPoint("RIGHT", listPane, "RIGHT", -6, 0)
curFS:SetJustifyH("LEFT")

local Refresh   -- forward (button OnEnter/OnClick call it)
local RefreshDetail

local function ShowTier(t)
    viewTier = t
    if RefreshDetail then RefreshDetail() end
end

local BTN_H, BTN_GAP = 30, 8
local btns = {}
for t = 1, 5 do
    local b = CreateFrame("Button", nil, listPane, "UIPanelButtonTemplate")
    b:SetHeight(BTN_H)
    b:SetPoint("TOPLEFT", listPane, "TOPLEFT", 6, -22 - (t - 1) * (BTN_H + BTN_GAP))
    b:SetPoint("RIGHT", listPane, "RIGHT", -6, 0)
    b:SetScript("OnClick", function()
        ShowTier(t)                       -- left-click shows that tier on the right
        if TierUnlocked(t) then Send(CS_SET, tostring(t)) end
    end)
    b:SetScript("OnEnter", function() ShowTier(t) end)   -- hover previews on the right
    btns[t] = b
end

local statusFS = listPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOMLEFT", listPane, "BOTTOMLEFT", 6, 6)
statusFS:SetPoint("RIGHT", listPane, "RIGHT", -6, 0)
statusFS:SetJustifyH("LEFT")
statusFS:SetWordWrap(true)

local hintFS = listPane:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hintFS:SetPoint("BOTTOMLEFT", statusFS, "TOPLEFT", 0, 6)
hintFS:SetPoint("RIGHT", listPane, "RIGHT", -6, 0)
hintFS:SetJustifyH("LEFT")
hintFS:SetWordWrap(true)
hintFS:SetText("Click a tier to activate it. Tiers unlock with account Prestige.")

-- ── RIGHT pane (parchment): selected tier descriptive info ────────────────────
-- Borderless: an icon blended into the parchment, then the tier name, tagline,
-- rewards, penalties and affix description. Dark ink reads well on parchment.
local DARK   = "|cff241a10"   -- ink (titles)
local GOOD   = "|cff1a6b1a"   -- green reward ink
local BAD    = "|cff8b1a1a"   -- red penalty ink
local AFFIX  = "|cff3a3a8b"   -- blue affix ink
local MUTED  = "|cff5a4a32"   -- muted brown

local dIcon = detail:CreateTexture(nil, "ARTWORK")
dIcon:SetSize(44, 44)
dIcon:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -12)
dIcon:SetTexture("Interface\\Icons\\Spell_Shadow_ShadowfiendVampiric")
dIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)   -- trim the stock border -> borderless

local dTitle = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
dTitle:SetPoint("LEFT", dIcon, "RIGHT", 10, 6)
dTitle:SetPoint("RIGHT", detail, "RIGHT", -12, 0)
dTitle:SetJustifyH("LEFT")
dTitle:SetWordWrap(true)

local dTagline = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dTagline:SetPoint("LEFT", dIcon, "RIGHT", 10, -12)
dTagline:SetPoint("RIGHT", detail, "RIGHT", -12, 0)
dTagline:SetJustifyH("LEFT")
dTagline:SetWordWrap(true)

-- Scrollable body so the FULL tier description (rewards + danger + affixes + note)
-- is never truncated: it wraps to as many lines as needed and scrolls if it
-- exceeds the parchment height.
local dScroll = CreateFrame("ScrollFrame", "CoffingQuestTormentBodyScroll", detail, "UIPanelScrollFrameTemplate")
dScroll:SetPoint("TOPLEFT", dIcon, "BOTTOMLEFT", 0, -12)
dScroll:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", -28, 12)

local dBodyHolder = CreateFrame("Frame", nil, dScroll)
dBodyHolder:SetWidth(1); dBodyHolder:SetHeight(1)
dScroll:SetScrollChild(dBodyHolder)

local dBody = dBodyHolder:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
dBody:SetPoint("TOPLEFT", dBodyHolder, "TOPLEFT", 0, 0)
dBody:SetJustifyH("LEFT")
dBody:SetJustifyV("TOP")
dBody:SetWordWrap(true)
dBody:SetSpacing(3)

-- Keep the wrap width + scroll-child size synced to the (re-parented) scroll frame
-- so the text wraps to the parchment width and the scroll range covers the full text.
local function SyncBodyWidth()
    local w = dScroll:GetWidth()
    if w and w > 0 then
        dBody:SetWidth(w)
        dBodyHolder:SetWidth(w)
        dBodyHolder:SetHeight(math.max(1, dBody:GetStringHeight() + 4))
    end
end
dScroll:SetScript("OnSizeChanged", SyncBodyWidth)

-- ════ Render ═══════════════════════════════════════════════════════════════════
function Refresh()
    local cur = TIERS[state.tier] or TIERS[1]
    curFS:SetText("Active: |cff00ff00" .. cur.name .. "|r")
    for t = 1, 5 do
        local info = TIERS[t]
        local label = info.name
        if t == state.tier then
            label = "|cff00ff00" .. label .. "|r"
        elseif not TierUnlocked(t) then
            if t == 5 then
                label = "|cff999999" .. label .. " (locked)|r"
            else
                label = "|cff999999" .. label .. "|r"
            end
        end
        btns[t]:SetText(label)
    end
    if RefreshDetail then RefreshDetail() end
end

local function JoinLines(prefix, list)
    if not list or #list == 0 then return nil end
    local out = {}
    for _, s in ipairs(list) do out[#out + 1] = prefix .. " " .. s .. x end
    return table.concat(out, "\n")
end

function RefreshDetail()
    local info = TIERS[viewTier] or TIERS[1]
    -- title gets the active/locked status appended
    local statusTag = ""
    if viewTier == state.tier then
        statusTag = "  |cff00ff00(active)|r"
    elseif not TierUnlocked(viewTier) then
        if viewTier == 5 then
            statusTag = "  |cffff4444(clear Torment III dungeons)|r"
        else
            statusTag = "  |cffff4444(" .. tostring(info.req or "?") .. " prestiges)|r"
        end
    end
    dTitle:SetText(DARK .. info.name .. x .. statusTag)
    dTagline:SetText(MUTED .. (info.tagline or "") .. x)

    local sections = {}
    local rew = JoinLines(GOOD .. "+", info.rewards)
    if rew then
        sections[#sections + 1] = DARK .. "Rewards" .. x .. "\n" .. rew
    end
    local pen = JoinLines(BAD .. "\226\128\162", info.penalties)
    if pen then
        sections[#sections + 1] = DARK .. "Danger" .. x .. "\n" .. pen
    end
    if info.affix then
        sections[#sections + 1] = DARK .. "Affixes" .. x .. "\n" .. AFFIX .. info.affix .. x
    end
    if info.note then
        sections[#sections + 1] = MUTED .. info.note .. x
    end
    dBody:SetText(table.concat(sections, "\n\n"))
    SyncBodyWidth()
end

-- ── transport ────────────────────────────────────────────────────────────────
f:RegisterEvent("CHAT_MSG_ADDON")
f:SetScript("OnEvent", function(_, event, prefix, message)
    if event ~= "CHAT_MSG_ADDON" or prefix ~= PREFIX or not message then return end
    local op, body = strsplit("\t", message, 2)
    op = tonumber(op)
    if op == SS_DATA and body and body ~= "" then
        local tier, prestige, granted = strsplit(";", body)
        state.tier     = tonumber(tier) or 1
        state.prestige = tonumber(prestige) or 0
        state.granted  = tonumber(granted) or 0
        viewTier = state.tier
        Refresh()
    elseif op == SS_RESULT and body and body ~= "" then
        local st, payload = body:match("^(%a+),(.+)$")
        if st == "OK" then
            state.tier = tonumber(payload) or state.tier
            viewTier = state.tier
            local cur = TIERS[state.tier] or TIERS[1]
            statusFS:SetText("|cff00ff00Difficulty set to " .. cur.name .. ".|r")
            Refresh()
        else
            statusFS:SetText("|cffff4444" .. tostring(payload) .. "|r")
        end
    end
end)

f:SetScript("OnShow", function() statusFS:SetText(""); Refresh(); Send(CS_DATA, "") end)

-- ── Loom Hub embedding (two-pane: buttons LEFT, info RIGHT) ───────────────────
function f:LoomEmbed(host)
    if self.SetBackdrop then self:SetBackdrop(nil) end   -- borderless; Hub draws the frame
    title:Hide(); close:Hide()
    self:SetMovable(false)
    self:SetParent(host)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    self:SetFrameStrata(host:GetFrameStrata())

    local left  = host.optionsPane
    local right = host.detailPane
    if left and right then
        -- Two-pane host: render borderless into the named regions.
        listPane:ClearAllPoints()
        listPane:SetParent(left)
        listPane:SetPoint("TOPLEFT", left, "TOPLEFT", 8, -8)
        listPane:SetPoint("BOTTOMRIGHT", left, "BOTTOMRIGHT", -8, 8)
        detail:ClearAllPoints()
        detail:SetParent(right)
        detail:SetPoint("TOPLEFT", right, "TOPLEFT", 8, -8)
        detail:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT", -8, 8)
    else
        AnchorStandalone()
    end
    listPane:Show(); detail:Show()
    self:Show()
    statusFS:SetText(""); Refresh(); Send(CS_DATA, "")
end

function f:LoomRestore()
    title:Show(); close:Show()
    self:SetParent(UIParent)
    self:ClearAllPoints()
    self:SetPoint("CENTER")
    self:SetWidth(FRAME_W); self:SetHeight(FRAME_H)
    self:SetFrameStrata("HIGH")
    self:SetMovable(true)
    if self.SetBackdrop then self:SetBackdrop(STD_BACKDROP) end
    AnchorStandalone()
    listPane:Show(); detail:Show()
    self:Hide()
end

-- ── public toggle + slash (so a hub button can call it) ──────────────────────
function CoffingQuest_ToggleTorment()
    if f:IsShown() then f:Hide() else f:Show() end
end

SLASH_COFFTORMENT1 = "/torment"
SLASH_COFFTORMENT2 = "/hardmode"
SlashCmdList["COFFTORMENT"] = CoffingQuest_ToggleTorment

-- initial paint (empty until first state reply)
Refresh()
