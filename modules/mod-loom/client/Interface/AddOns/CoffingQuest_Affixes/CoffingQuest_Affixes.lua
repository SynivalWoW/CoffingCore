--[[ CoffingQuest — Affix Collection panel (native)

     A clean CoffingQuest-styled front-end for the account-wide affix unlock store
     (mod-loom-loot). Unlocking an affix is a one-time account-wide GOLD purchase;
     once owned, APPLYING that affix to a piece of gear is FREE, up to the item's
     tier cap. You choose exactly which affix you place — no more random rolls.

     Speaks the shim's LoomNet transport (which reassembles the chunked catalog)
     over the clean 2600 opcode block:
       CS 2600 REQUEST_AFFIX_COLLECTION        ""                    (ask for catalog + owned)
       CS 2601 REQUEST_AFFIX_UNLOCK            "<affixId>"           (buy/unlock — gold)
       CS 2602 REQUEST_AFFIX_COLLECTION_APPLY  "<affixId>,<bag>,<slot>" (apply — free)
       CS 2603 REQUEST_AFFIX_GRANT_ALL         ""                    (GM only)
       SS 2600 SEND_AFFIX_COLLECTION              "<ownedCsv>|<id>,<tier>,<gold>,<stat>,<name>;..."
       SS 2601 SEND_AFFIX_UNLOCK_RESULT           "1,<affixId>" | "0,<reason>"
       SS 2602 SEND_AFFIX_COLLECTION_APPLY_RESULT "1,<affixName>" | "0,<reason>"
       SS 2603 SEND_AFFIX_GRANT_ALL_RESULT        "1,<count>" | "0,<reason>"

     This is a NEW addon — it does NOT reuse CoffingQuest_ItemAffixes (tooltip-only,
     raw SendAddonMessage on SS 515). The single SEND_AFFIX_COLLECTION handler here
     never collides with that affix-LABEL channel.

     A GM-ONLY "Grant All Affixes" button sits at the bottom. It is shown only for
     confirmed GMs — using the SAME dev-status signal the CQAdmin soft-gate uses
     (ProjectEbonhold.IsDevAccount, pushed by the server over SS.SEND_DEV_STATUS and
     cached by the Loom addon; utils.IsDevRealm() wraps it), with UnitIsGM() as a
     belt-and-suspenders fallback. The button fires CS.REQUEST_AFFIX_GRANT_ALL,
     which is itself GM-gated server-side, so this is purely a visibility convenience.

     Embeds in the Loom Hub via the shared LoomHub_GenericEmbed helper.

     3.3.5 rules: no SetShown / C_Timer / retail-only APIs; OnUpdate-driven only.
]]

if not LoomNet then return end   -- needs the shim's transport
local CS, SS = LoomNet.CS, LoomNet.SS

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- ── tier + stat decoders ─────────────────────────────────────────────────────
-- DATA-DRIVEN: tier index (1-based) -> label + colour + gradient + attunement bonus.
-- These tables are POPULATED at runtime from the tier-meta header in
-- SEND_AFFIX_COLLECTION (see the handler below), so the panel supports any number of
-- server-defined forged tiers without a code change. The literals here are only a
-- fallback used before the first push (and if an older server omits the tier-meta
-- header) — they mirror the current 8 forged tiers (Titanforged..Sylestrial) from
-- mod_loom_loot LOOM_TIER_NAMES/COLORS/GRADIENT + the LoomAttunement dividend ladder.
--   TIER_HEX  = representative single colour (chat/tooltip; no gradient possible)
--   TIER_GRAD = { startHex, endHex } 2-stop gradient endpoints (rendered in the panel)
--   TIER_BONUS= attunement stat-dividend percent for that tier (5..25)
local TIER_LABEL = { [1] = "Titanforged", [2] = "Lightforged", [3] = "Warforged", [4] = "Doomforged",
                     [5] = "Loomforged",  [6] = "Synforged",   [7] = "Ramforged", [8] = "Sylestrial" }
local TIER_HEX   = { [1] = "a335ee", [2] = "ffd700", [3] = "cd7f32", [4] = "8b2fd6",
                     [5] = "d4af37", [6] = "ff2d2d", [7] = "c77dd6", [8] = "ff8c1a" }
local TIER_GRAD  = { [1] = { "ffffff", "a335ee" }, [2] = { "ffffff", "ffd700" },
                     [3] = { "8c5a2b", "e6a85c" }, [4] = { "151515", "a335ee" },
                     [5] = { "151515", "ffd700" }, [6] = { "151515", "ff2d2d" },
                     [7] = { "a335ee", "ffd700" }, [8] = { "ff2d2d", "ffd700" } }
local TIER_BONUS = { [1] = 7, [2] = 9, [3] = 11, [4] = 13, [5] = 15, [6] = 20, [7] = 22.5, [8] = 25 }
-- Number of forged tiers the server advertised (defaults to the fallback size).
local tierCount = 8

-- stat type ids -> short label (3=Agi 4=Str 5=Int 6=Spi 7=Sta 38=AP)
local STAT_LABEL = { [3] = "Agi", [4] = "Str", [5] = "Int", [6] = "Spi", [7] = "Sta", [38] = "AP" }
local function StatName(s) return STAT_LABEL[tonumber(s) or 0] or "?" end

-- R2-5: per-affix catalog icon, keyed by the affix's stat type (ITEM_MOD_*). Canonical
-- buff icons that all exist in stock 3.3.5a (no missing-texture squares); ? fallback otherwise.
local STAT_ICON = {
    [3]  = "Interface\\Icons\\Ability_Hunter_AnimalHandler",  -- Agility
    [4]  = "Interface\\Icons\\Spell_Nature_Strength",          -- Strength
    [5]  = "Interface\\Icons\\Spell_Holy_MagicalSentry",       -- Intellect
    [6]  = "Interface\\Icons\\Spell_Holy_PrayerofSpirit",      -- Spirit
    [7]  = "Interface\\Icons\\Spell_Holy_WordFortitude",       -- Stamina
    [38] = "Interface\\Icons\\Ability_Warrior_BattleShout",    -- Attack Power
}
local function StatIcon(s) return STAT_ICON[tonumber(s) or 0] or "Interface\\Icons\\INV_Misc_QuestionMark" end
local function HexRGB(hex)
    return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

-- Paint a texture as a left->right 2-stop gradient from gradPair[1] to gradPair[2] (hex strings),
-- at a soft alpha so the header label stays readable on top. 3.3.5a: Texture:SetGradientAlpha.
local function PaintGradient(tex, gradPair, alpha)
    if not (tex and gradPair) then return end
    alpha = alpha or 0.55
    local r1, g1, b1 = HexRGB(gradPair[1] or "ffffff")
    local r2, g2, b2 = HexRGB(gradPair[2] or gradPair[1] or "ffffff")
    tex:SetTexture("Interface\\Buttons\\WHITE8X8")
    tex:SetVertexColor(1, 1, 1, 1)
    if tex.SetGradientAlpha then
        tex:SetGradientAlpha("HORIZONTAL", r1, g1, b1, alpha, r2, g2, b2, alpha)
    else
        -- very old client fallback: flat tint to the END (representative-ish) colour
        tex:SetVertexColor(r2, g2, b2, alpha)
    end
    tex:Show()
end

-- Format a dividend percent for display: whole numbers without ".0" (7 -> "7"), halves kept ("22.5").
local function BonusText(pct)
    if not pct then return nil end
    if pct == math.floor(pct) then return string.format("%d", pct) end
    return string.format("%.1f", pct)
end

-- ── state (filled by SEND_AFFIX_COLLECTION) ──────────────────────────────────
local catalog = {}      -- [affixId] = { affixId, tier, gold, stat, name }
local owned   = {}      -- [affixId] = true
local tiers   = {}      -- [tierIdx] = sorted array of affixId in that tier
local collapsed = {}    -- [tierIdx] = true if group collapsed

local selectedAffixId = nil
local target = nil      -- { serverBag, serverSlot, link, texture } or nil

local ROW_H   = 18

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestAffixesFrame", UIParent)
f:SetSize(560, 460)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()
if f.SetBackdrop then
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
end

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(36, 36); icon:SetPoint("TOPLEFT", 16, -14)
icon:SetTexture("Interface\\Icons\\INV_Enchant_EssenceMagicLarge")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Affix Collection")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local goldFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
goldFS:SetPoint("TOPRIGHT", -30, -20)
goldFS:SetJustifyH("RIGHT")

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 40)
statusFS:SetWidth(520); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

-- column headers
local function ColumnHeader(text, x)
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetPoint("TOPLEFT", x, -56)
    h:SetText(text)
    return h
end
-- Captured so the embed code can reparent them into the two hub panes (declared as
-- file-locals below, near the embed block; forward-declared here).
local catalogHeader = ColumnHeader(Color(P.hexGold, "Catalog"), 18)
local applyHeader   = ColumnHeader(Color(P.hexFrost, "Apply"), 372)

-- ════ Catalog (left): scroll of tier groups + rows ════════════════════════════
local LIST_X, LIST_Y0 = 16, -76
local LIST_W, VISIBLE = 340, 17

local scrollOffset = 0          -- top index into the flattened display list
local displayList = {}          -- array of { kind="group"|"row", ... }

local rows = {}
for i = 1, VISIBLE do
    local b = CreateFrame("Button", nil, f)
    b:SetSize(LIST_W, ROW_H)
    b:SetPoint("TOPLEFT", LIST_X, LIST_Y0 - (i - 1) * ROW_H)

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.30)

    local sel = b:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints(b); sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    sel:SetBlendMode("ADD"); sel:SetVertexColor(1, 0.82, 0); sel:SetAlpha(0); b.sel = sel

    -- Tier GRADIENT bar (group headers only): a flat white texture tinted with a horizontal
    -- 2-stop SetGradientAlpha so the tier's start->end colours read as a left->right ribbon
    -- behind the header label. 3.3.5 supports Texture:SetGradientAlpha("HORIZONTAL", r1,g1,b1,a1, r2,g2,b2,a2).
    local grad = b:CreateTexture(nil, "BORDER")
    grad:SetAllPoints(b)
    grad:SetTexture("Interface\\Buttons\\WHITE8X8")
    grad:Hide()
    b.grad = grad

    -- R2-5: affix stat icon with a tier-colored border ring, left of the label.
    local iconBorder = b:CreateTexture(nil, "BORDER")
    iconBorder:SetSize(18, 18); iconBorder:SetPoint("LEFT", 4, 0)
    iconBorder:SetTexture("Interface\\Buttons\\WHITE8X8")
    iconBorder:Hide()
    local iconTex = b:CreateTexture(nil, "ARTWORK")
    iconTex:SetSize(14, 14); iconTex:SetPoint("CENTER", iconBorder, "CENTER", 0, 0)
    iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    iconTex:Hide()
    b.iconTex = iconTex; b.iconBorder = iconBorder

    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", 26, 0); fs:SetPoint("RIGHT", -86, 0); fs:SetJustifyH("LEFT"); b.fs = fs

    -- right-aligned action button (Unlock) / status text
    local act = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
    act:SetSize(78, 16); act:SetPoint("RIGHT", -2, 0)
    b.act = act

    local stateFS = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    stateFS:SetPoint("RIGHT", -4, 0); stateFS:SetJustifyH("RIGHT"); b.stateFS = stateFS

    b:SetScript("OnClick", function(self)
        local d = self.data
        if not d then return end
        if d.kind == "group" then
            collapsed[d.tier] = not collapsed[d.tier]
            f.Refresh()
        elseif d.kind == "row" then
            if owned[d.affixId] then
                selectedAffixId = d.affixId
                statusFS:SetText(Color("33ff99", "Selected ") .. Color(P.hexGold, catalog[d.affixId].name)
                    .. Color("33ff99", ". Pick a target item, then Apply."))
                f.Refresh()
            else
                statusFS:SetText(Color(P.hexMuted, "Unlock this affix first (it is locked)."))
            end
        end
    end)
    rows[i] = b
end

-- scroll wheel over the list
f:EnableMouseWheel(true)
f:SetScript("OnMouseWheel", function(_, delta)
    local maxOff = math.max(0, #displayList - VISIBLE)
    scrollOffset = math.max(0, math.min(maxOff, scrollOffset - delta))
    f.Refresh()
end)

-- ════ Apply (right): drop-target + Apply button ═══════════════════════════════
local dropLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
dropLabel:SetPoint("TOPLEFT", 372, -76)
dropLabel:SetText(Color(P.hexMuted, "Drag a gear item here:"))

local slot = CreateFrame("Button", "CoffingQuestAffixesTargetSlot", f)
slot:SetSize(48, 48); slot:SetPoint("TOPLEFT", 388, -96)
if slot.SetBackdrop then
    slot:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 12,
        insets   = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    slot:SetBackdropColor(0.08, 0.09, 0.12, 0.92)
    slot:SetBackdropBorderColor(0.40, 0.34, 0.16, 0.75)
end
local slotTex = slot:CreateTexture(nil, "ARTWORK")
slotTex:SetPoint("TOPLEFT", 3, -3); slotTex:SetPoint("BOTTOMRIGHT", -3, 3)
slotTex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
slotTex:SetTexture(nil)

local slotNameFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
slotNameFS:SetPoint("TOPLEFT", 372, -150); slotNameFS:SetWidth(170)
slotNameFS:SetJustifyH("LEFT"); slotNameFS:SetWordWrap(true)

local selFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
selFS:SetPoint("TOPLEFT", 372, -186); selFS:SetWidth(170)
selFS:SetJustifyH("LEFT"); selFS:SetWordWrap(true)

-- B2 — per-item affix RANK state (effect affixes only). Populated by
-- SEND_AFFIX_ITEM_STATE for the currently-targeted item; rendered by RenderItemState
-- (forward-declared here, defined with the upgrade widgets below).
local itemState = {}
local RenderItemState   -- forward

local function SetTarget(serverBag, serverSlot, link, texture)
    target = { serverBag = serverBag, serverSlot = serverSlot, link = link, texture = texture }
    slotTex:SetTexture(texture or "Interface\\Icons\\INV_Misc_QuestionMark")
    f.Refresh()
    -- B2: ask the server which EFFECT affixes (+ ranks + upgrade costs) sit on this item.
    wipe(itemState)
    if RenderItemState then RenderItemState() end
    LoomNet.send(CS.REQUEST_AFFIX_ITEM_STATE, serverBag .. "," .. serverSlot)
end
local function ClearTarget()
    target = nil
    slotTex:SetTexture(nil)
    wipe(itemState)
    if RenderItemState then RenderItemState() end
    f.Refresh()
end

-- Locate a cursor item across bags, validate it, convert to TrinityCore coords.
-- Backpack: bag 0 -> 255, slot 1-based -> 22 + slot.
-- Bags 1-4 : bag N -> 18 + N, slot 1-based -> slot - 1.
local function AcceptCursorItem()
    if not CursorHasItem() then return end
    local infoType, _, itemLink = GetCursorInfo()
    if infoType ~= "item" then ClearCursor(); return end

    local foundBag, foundSlot
    for b = 0, 4 do
        for s = 1, (GetContainerNumSlots(b) or 0) do
            local link = GetContainerItemLink(b, s)
            if link and link == itemLink then foundBag, foundSlot = b, s; break end
        end
        if foundBag then break end
    end
    ClearCursor()

    if not foundBag then
        statusFS:SetText(Color("ff8080", "Could not locate that item in your bags."))
        return
    end

    local _, _, quality, _, _, _, _, _, equipLoc, texture = GetItemInfo(itemLink)
    if not equipLoc or equipLoc == "" or equipLoc == "INVTYPE_NON_EQUIP" then
        statusFS:SetText(Color("ff8080", "Only equippable items can take an affix."))
        return
    end
    if not quality or quality < 2 then
        statusFS:SetText(Color("ff8080", "Only uncommon (green) quality or higher."))
        return
    end

    local serverBag, serverSlot
    if foundBag == 0 then
        serverBag, serverSlot = 255, 22 + foundSlot
    else
        serverBag, serverSlot = 18 + foundBag, foundSlot - 1
    end
    SetTarget(serverBag, serverSlot, itemLink, texture)
    statusFS:SetText(Color("33ff99", "Target set. Select an unlocked affix, then Apply."))
end

slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
slot:SetScript("OnReceiveDrag", AcceptCursorItem)
slot:SetScript("OnClick", function(self, button)
    if button == "RightButton" then ClearTarget(); return end
    if CursorHasItem() then AcceptCursorItem() end
end)
slot:SetScript("OnEnter", function(self)
    if not (target and target.link) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(target.link)
    GameTooltip:AddLine("Right-click to clear.", 0.6, 0.8, 0.6, true)
    GameTooltip:Show()
end)
slot:SetScript("OnLeave", function() GameTooltip:Hide() end)

local applyBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
applyBtn:SetSize(160, 22); applyBtn:SetPoint("TOPLEFT", 372, -218)
applyBtn:SetText("Apply Affix")
applyBtn:SetScript("OnClick", function()
    if not selectedAffixId then
        statusFS:SetText(Color("ff8080", "Select an unlocked affix first.")); return
    end
    if not (target and target.serverBag) then
        statusFS:SetText(Color("ff8080", "Drag a target item into the slot first.")); return
    end
    LoomNet.send(CS.REQUEST_AFFIX_COLLECTION_APPLY,
        selectedAffixId .. "," .. target.serverBag .. "," .. target.serverSlot)
    statusFS:SetText(Color(P.hexMuted, "Applying ") .. Color(P.hexGold,
        catalog[selectedAffixId] and catalog[selectedAffixId].name or selectedAffixId) .. Color(P.hexMuted, "..."))
end)

-- ════ B2 — affix RANK UPGRADE (gold + Emblems of Frost) ═══════════════════════
-- Effect affixes (Double Shot / Spell Effectiveness) carry a rank 1..8. The rows
-- below show each effect affix on the targeted item with an Upgrade (+1) button
-- charging gold + Emblems of Frost. Server enforces cost/cap (opcode 2605).
local upHeader = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
upHeader:SetPoint("TOPLEFT", 372, -252)
upHeader:SetText(Color(P.hexGold, "Affix Ranks"))
upHeader:Hide()

local UP_ROWS = 3
local upRowFS, upBtn = {}, {}
for i = 1, UP_ROWS do
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", 372, -272 - (i - 1) * 44); fs:SetWidth(150)
    fs:SetJustifyH("LEFT"); fs:SetWordWrap(true); fs:Hide()

    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(96, 20); b:SetPoint("LEFT", fs, "RIGHT", 8, 0)
    b:SetText("Upgrade +1"); b:Hide()
    b:SetScript("OnClick", function()
        local r = itemState[i]
        if not (r and target and target.serverBag) then return end
        if r.rank >= 8 then statusFS:SetText(Color(P.hexMuted, "Already max rank.")); return end
        LoomNet.send(CS.REQUEST_AFFIX_UPGRADE,
            target.serverBag .. "," .. target.serverSlot .. "," .. r.slotIdx)
        statusFS:SetText(Color(P.hexMuted, "Upgrading ") .. Color(P.hexGold, r.name) .. Color(P.hexMuted, "..."))
    end)
    upRowFS[i] = fs; upBtn[i] = b
end

-- Defined here (forward-declared above SetTarget). Repaints the rank rows from itemState.
function RenderItemState()
    local any = false
    for i = 1, UP_ROWS do
        local r = itemState[i]
        if r then
            any = true
            local rankTxt = "Rank " .. r.rank .. "/8"
            local costTxt
            if r.rank >= 8 then
                costTxt = Color("33ff99", "MAX RANK")
            else
                local embWord = (r.embNext == 1) and " Emblem" or " Emblems"
                costTxt = Color(P.hexGold, r.goldNext .. "g") .. Color(P.hexMuted, "  +  ") ..
                          Color(P.hexFrost, r.embNext .. embWord)
            end
            upRowFS[i]:SetText(Color(P.hexFg, r.name) .. "   " .. Color(P.hexMuted, rankTxt) .. "\n" .. costTxt)
            upRowFS[i]:Show()
            if r.rank >= 8 then upBtn[i]:Disable() else upBtn[i]:Enable() end
            upBtn[i]:Show()
        else
            upRowFS[i]:Hide(); upBtn[i]:Hide()
        end
    end
    if upHeader then if any then upHeader:Show() else upHeader:Hide() end end
end

-- SS 2606 — "<slotIdx>,<kind>,<affixId>,<rank>,<goldNext>,<embNext>,<name>;..."
LoomNet.on(SS.SEND_AFFIX_ITEM_STATE, function(body)
    wipe(itemState)
    for rec in string.gmatch(body or "", "([^;]+)") do
        local slotIdx, kind, affixId, rank, goldN, embN, name =
            rec:match("(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(.*)")
        if slotIdx then
            itemState[#itemState + 1] = {
                slotIdx = tonumber(slotIdx), kind = tonumber(kind), affixId = tonumber(affixId),
                rank = tonumber(rank) or 1, goldNext = tonumber(goldN) or 0, embNext = tonumber(embN) or 0,
                name = (name and name ~= "") and name or "Affix",
            }
        end
    end
    RenderItemState()
end)

-- SS 2605 — "1,<newRank>,<goldNext>,<embNext>" | "0,<reason>"
LoomNet.on(SS.SEND_AFFIX_UPGRADE_RESULT, function(body)
    local ok, rest = (body or ""):match("^(%d+),?(.*)$")
    if ok == "1" then
        statusFS:SetText(Color("33ff99", "Affix rank increased."))
        -- Re-request the full item state so every row + cost refreshes.
        if target and target.serverBag then
            LoomNet.send(CS.REQUEST_AFFIX_ITEM_STATE, target.serverBag .. "," .. target.serverSlot)
        end
    else
        local reason = rest or ""
        local msg = ({ gold = "Not enough gold.", emblems = "Not enough Emblems of Frost.",
                       max = "Already at max rank.", noeffect = "That affix has no rank to upgrade.",
                       noaffix = "No affix in that slot.", item = "Invalid target item.",
                       disabled = "Affix upgrades are disabled.", bad = "Upgrade failed." })[reason]
                   or ("Upgrade failed: " .. reason)
        statusFS:SetText(Color("ff8080", msg))
    end
end)

-- ════ GM-only "Grant All Affixes" button ══════════════════════════════════════
-- Visible only for confirmed GMs (same dev-status signal CQAdmin's soft-gate uses).
-- The server re-checks SEC_GAMEMASTER before granting, so this is visibility only.
local function IsGM()
    if type(ProjectEbonhold) == "table" and ProjectEbonhold.IsDevAccount == true then
        return true
    end
    if type(utils) == "table" and type(utils.IsDevRealm) == "function" then
        local ok, res = pcall(utils.IsDevRealm)
        if ok and res == true then return true end
    end
    if type(UnitIsGM) == "function" then
        local ok, res = pcall(UnitIsGM, "player")
        if ok and res then return true end
    end
    return false
end

local grantBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
grantBtn:SetSize(150, 22)
grantBtn:SetPoint("BOTTOMRIGHT", -18, 14)
grantBtn:SetText("Grant All Affixes")
grantBtn:SetScript("OnClick", function()
    if not IsGM() then return end
    LoomNet.send(CS.REQUEST_AFFIX_GRANT_ALL, "")
    statusFS:SetText(Color("33ff99", "Granting all affixes \226\128\148 the catalog will repaint shortly."))
end)
grantBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Grant All Affixes", 1, 0.82, 0)
    GameTooltip:AddLine("GM-only. Unlocks every affix in the catalog account-wide for free.", 0.9, 0.9, 0.9, true)
    GameTooltip:Show()
end)
grantBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
grantBtn:Hide()

local function UpdateGMButton()
    if IsGM() then grantBtn:Show() else grantBtn:Hide() end
end

-- ════ display-list build (groups + rows, honouring collapse) ═══════════════════
local function RebuildDisplayList()
    displayList = {}
    for t = 1, tierCount do
        local ids = tiers[t]
        if ids and #ids > 0 then
            table.insert(displayList, { kind = "group", tier = t })
            if not collapsed[t] then
                for _, affixId in ipairs(ids) do
                    table.insert(displayList, { kind = "row", tier = t, affixId = affixId })
                end
            end
        end
    end
end

-- ════ refresh ══════════════════════════════════════════════════════════════════
function f.Refresh()
    UpdateGMButton()

    goldFS:SetText(GetMoney and GetCoinTextureString(GetMoney() or 0) or "")

    RebuildDisplayList()
    local maxOff = math.max(0, #displayList - VISIBLE)
    if scrollOffset > maxOff then scrollOffset = maxOff end

    for i = 1, VISIBLE do
        local b = rows[i]
        local d = displayList[scrollOffset + i]
        b.data = d
        if not d then
            b:Hide()
        elseif d.kind == "group" then
            local n = tiers[d.tier] and #tiers[d.tier] or 0
            local ownedN = 0
            for _, id in ipairs(tiers[d.tier] or {}) do if owned[id] then ownedN = ownedN + 1 end end
            local arrow = collapsed[d.tier] and "+" or "-"
            -- header label: [-] Titanforged   2/8        (attunement bonus shown right-aligned below)
            b.fs:SetText(Color(TIER_HEX[d.tier] or "ffffff",
                "[" .. arrow .. "] " .. (TIER_LABEL[d.tier] or ("Tier " .. d.tier)))
                .. Color(P.hexMuted, string.format("   %d/%d", ownedN, n)))
            -- 2-stop tier gradient ribbon behind the header.
            PaintGradient(b.grad, TIER_GRAD[d.tier] or { TIER_HEX[d.tier] or "ffffff", TIER_HEX[d.tier] or "ffffff" }, 0.50)
            -- attunement stat-dividend for this tier, right-aligned (e.g. "+7% attune").
            local bt = BonusText(TIER_BONUS[d.tier])
            if bt then
                b.stateFS:SetText(Color(TIER_HEX[d.tier] or "ffd700", "+" .. bt .. "%")
                    .. Color(P.hexMuted, " attune"))
            else
                b.stateFS:SetText("")
            end
            b.act:Hide()
            b.sel:SetAlpha(0)
            b.iconTex:Hide(); b.iconBorder:Hide()   -- group headers carry no icon
            b:Show()
        else
            local e = catalog[d.affixId]
            b.grad:Hide()   -- affix rows carry no tier gradient (group headers only)
            -- R2-5: stat icon + tier-colored border for this affix row
            b.iconTex:SetTexture(StatIcon(e.stat)); b.iconTex:Show()
            b.iconBorder:SetVertexColor(HexRGB(TIER_HEX[d.tier] or "ffffff")); b.iconBorder:Show()
            b.fs:SetText((e.name or "?") .. Color(P.hexMuted, "  (" .. StatName(e.stat) .. ")"))
            b.fs:SetTextColor(1, 1, 1)
            if owned[d.affixId] then
                b.act:Hide()
                b.stateFS:SetText(Color("33ff99", "Unlocked"))
                b.sel:SetAlpha(d.affixId == selectedAffixId and 0.5 or 0)
            else
                b.stateFS:SetText("")
                b.act:SetText("Unlock " .. (e.gold or 0) .. "g")
                b.act.affixId = d.affixId
                b.act:SetScript("OnClick", function(self)
                    LoomNet.send(CS.REQUEST_AFFIX_UNLOCK, tostring(self.affixId))
                    statusFS:SetText(Color(P.hexMuted, "Purchasing ") .. Color(P.hexGold, e.name or "") .. Color(P.hexMuted, "..."))
                end)
                b.act:Show()
                b.sel:SetAlpha(0)
            end
            b:Show()
        end
    end

    -- Apply side panel
    if target and target.link then
        slotNameFS:SetText(target.link)
    else
        slotNameFS:SetText(Color(P.hexMuted, "no target item"))
    end
    if selectedAffixId and catalog[selectedAffixId] then
        local e = catalog[selectedAffixId]
        selFS:SetText(Color(P.hexMuted, "Affix: ") .. Color(P.hexGold, e.name) .. " " .. Color(P.hexMuted, "(" .. StatName(e.stat) .. ")"))
    else
        selFS:SetText(Color(P.hexMuted, "no affix selected"))
    end
end

-- ════ server pushes ════════════════════════════════════════════════════════════
-- ONE handler for SEND_AFFIX_COLLECTION (answers REQUEST 2600 and login push). This
-- never collides with the affix-LABEL channel (SS 515) used by CoffingQuest_ItemAffixes.
LoomNet.on(SS.SEND_AFFIX_COLLECTION, function(body)
    body = body or ""

    -- New wire format prepends a tier-meta header separated by '~':
    --   "<count>;<idx>,<label>,<hex>[,<gradStart>,<gradEnd>,<dividendPct>];...~<ownedCsv>|<catalogStr>"
    -- The trailing gradient + dividend fields are optional (added 2026-06-24); older servers send
    -- only "<idx>,<label>,<hex>" and older clients ignore the extra fields. Legacy bodies omit the
    -- whole tier-meta header (no '~') — all three cases are handled here.
    local tierMeta, rest = body:match("^([^~]*)~(.*)$")
    if not tierMeta then
        rest = body            -- legacy body, no tier-meta; keep fallback tables
    else
        -- Rebuild TIER_LABEL/TIER_HEX/TIER_GRAD/TIER_BONUS/tierCount data-driven from the server.
        local newLabel, newHex, newGrad, newBonus, maxIdx, n = {}, {}, {}, {}, 0, nil
        local first = true
        for rec in string.gmatch(tierMeta, "([^;]+)") do
            if first then
                n = tonumber(rec)          -- leading count field
                first = false
            else
                -- Split the record into comma fields (label may be empty but never contains a comma).
                local fields = {}
                for fld in string.gmatch(rec .. ",", "([^,]*),") do fields[#fields + 1] = fld end
                local idx = tonumber(fields[1])
                if idx then
                    local label = fields[2]
                    newLabel[idx] = (label and label ~= "") and label or ("Tier " .. idx)
                    newHex[idx]   = fields[3] or "ffffff"
                    -- optional gradient endpoints (5th/6th fields) — fall back to a flat rep gradient.
                    local gs, ge = fields[4], fields[5]
                    if gs and gs ~= "" and ge and ge ~= "" then
                        newGrad[idx] = { gs, ge }
                    else
                        newGrad[idx] = { newHex[idx], newHex[idx] }
                    end
                    -- optional attunement dividend percent (6th field).
                    newBonus[idx] = tonumber(fields[6])
                    if idx > maxIdx then maxIdx = idx end
                end
            end
        end
        if maxIdx > 0 then
            TIER_LABEL, TIER_HEX, TIER_GRAD = newLabel, newHex, newGrad
            -- Only replace TIER_BONUS if the server actually advertised any dividend value, so an
            -- older 3-field server keeps the sensible literal ladder instead of blanking the column.
            local anyBonus = false
            for _, v in pairs(newBonus) do if v then anyBonus = true break end end
            if anyBonus then TIER_BONUS = newBonus end
            tierCount = n or maxIdx
        end
    end

    local ownedCsv, catalogStr = rest:match("^([^|]*)|(.*)$")
    if not ownedCsv then ownedCsv, catalogStr = "", rest end

    owned = {}
    for id in string.gmatch(ownedCsv or "", "(%d+)") do owned[tonumber(id)] = true end

    catalog = {}
    tiers = {}
    for t = 1, tierCount do tiers[t] = {} end
    for rec in string.gmatch(catalogStr or "", "([^;]+)") do
        -- "<affixId>,<tier>,<gold>,<stat>,<name>"  (name may contain spaces/apostrophe)
        local affixId, tier, gold, stat, name = rec:match("(%d+),(%d+),(%d+),(%d+),(.*)")
        if affixId then
            affixId = tonumber(affixId)
            local t = tonumber(tier) or 1
            catalog[affixId] = {
                affixId = affixId, tier = t,
                gold = tonumber(gold) or 0, stat = tonumber(stat) or 0,
                name = (name and name ~= "") and name or ("Affix " .. affixId),
            }
            if t >= 1 then
                if not tiers[t] then tiers[t] = {}; if t > tierCount then tierCount = t end end
                table.insert(tiers[t], affixId)
            end
        end
    end
    for t = 1, tierCount do
        if tiers[t] then
            table.sort(tiers[t], function(a, b) return (catalog[a].name or "") < (catalog[b].name or "") end)
        end
    end

    if selectedAffixId and not owned[selectedAffixId] then selectedAffixId = nil end
    f.Refresh()
end)

LoomNet.on(SS.SEND_AFFIX_UNLOCK_RESULT, function(body)
    local ok, rest = (body or ""):match("^(%d+),?(.*)$")
    if ok == "1" then
        statusFS:SetText(Color("33ff99", "Affix unlocked."))  -- the follow-up collection push repaints the row
    else
        local reason = rest or ""
        local msg = ({ gold = "Not enough gold.", owned = "You already own that affix.",
                       bad = "Unknown affix." })[reason] or ("Unlock failed: " .. reason)
        statusFS:SetText(Color("ff8080", msg))
    end
end)

LoomNet.on(SS.SEND_AFFIX_COLLECTION_APPLY_RESULT, function(body)
    local ok, rest = (body or ""):match("^(%d+),?(.*)$")
    if ok == "1" then
        statusFS:SetText(Color("33ff99", "Applied ") .. Color(P.hexGold, rest or "") .. Color("33ff99", "."))
        ClearTarget()
    else
        local reason = rest or ""
        local msg = ({ full = "That item is already at its affix cap.",
                       dupe = "That item already has an affix of that stat.",
                       locked = "You have not unlocked that affix.",
                       item = "Invalid target item (must be uncommon+ gear).",
                       bad = "Unknown affix." })[reason] or ("Apply failed: " .. reason)
        statusFS:SetText(Color("ff8080", msg))
    end
end)

LoomNet.on(SS.SEND_AFFIX_GRANT_ALL_RESULT, function(body)
    local ok, rest = (body or ""):match("^(%d+),?(.*)$")
    if ok == "1" then
        statusFS:SetText(Color("33ff99", "Granted all affixes (" .. (rest or "") .. ")."))
    else
        local reason = rest or ""
        local msg = (reason == "perm") and "GM only." or ("Grant failed: " .. reason)
        statusFS:SetText(Color("ff8080", msg))
    end
end)

-- bag/equipment changes don't change the catalog, but keep the gold bar live.
f:RegisterEvent("PLAYER_MONEY")
f:SetScript("OnEvent", function(_, e) if f:IsShown() then f.Refresh() end end)

-- ════ state request ════════════════════════════════════════════════════════════
local function RequestState()
    LoomNet.send(CS.REQUEST_AFFIX_COLLECTION, "")
end

f:SetScript("OnShow", function() statusFS:SetText(""); RequestState(); f.Refresh() end)

-- ════ Loom Hub embedding ═══════════════════════════════════════════════════════
-- DEFINITIVE TWO-PANE CONTRACT (user-confirmed, non-negotiable — 2026-06-24):
--   LEFT optionsPane (dark) = EVERY interactive element: the "Catalog" header, the gold
--     readout, the scrolling tier-grouped catalog (group headers + rows with stat icon,
--     gradient ribbon, inline Unlock buttons / Unlocked state) + mousewheel scroll, AND
--     the Apply controls — the "Drag a gear item here" prompt, the drop-target SLOT button
--     (OnReceiveDrag + right-click-to-clear), the "Apply Affix" action button, and the
--     GM-only "Grant All Affixes" action button.
--   RIGHT detailPane (parchment) = ONLY read-only content: the static "Apply" header label,
--     the slot-name text (slotNameFS), and the selected-affix line (selFS). NO button,
--     dropdown, slider, editbox, or checkbox ever sits on the parchment. Text wraps fully.
-- LoomRestore reparents AND Hide()s every relocated widget so nothing lingers on switch.

-- catalogHeader / applyHeader are file-locals captured at the ColumnHeader() calls above.

-- The COMPLETE set of widgets relocated into the hub panes on embed. LoomRestore MUST
-- reparent AND Hide() every one of them or they linger over the next hub view.
local function relocatedWidgets()
    local t = { catalogHeader, applyHeader, goldFS,
                dropLabel, slot, slotNameFS, selFS, applyBtn, grantBtn, upHeader }
    for i = 1, VISIBLE do t[#t + 1] = rows[i] end
    for i = 1, UP_ROWS do t[#t + 1] = upRowFS[i]; t[#t + 1] = upBtn[i] end
    return t
end

local _saved = nil
local function snapshot()
    if _saved then return end
    _saved = {}
    for _, w in ipairs(relocatedWidgets()) do
        if w then
            local pts = {}
            for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
            _saved[w] = { parent = w:GetParent(), points = pts }
        end
    end
end
local function restoreSaved()
    if not _saved then return end
    for _, w in ipairs(relocatedWidgets()) do
        if w then
            local s = _saved[w]
            w:SetParent((s and s.parent) or f)
            w:ClearAllPoints()
            if s and s.points then for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end end
            w:Hide()
        end
    end
    -- restore parchment-ink labels back to their original (dark-surface) colors
    if dropLabel then dropLabel:SetText(Color(P.hexMuted, "Drag a gear item here:")) end
end

f._embedded = false

-- Lay the catalog list AND every interactive Apply control into optionsPane (LEFT),
-- and put ONLY read-only text (Apply header + slot-name + selected-affix line) onto the
-- parchment detailPane (RIGHT). Borderless, re-anchored to the panes (no hardcoded
-- x=16 / x=372 over f). DEFINITIVE CONTRACT: nothing interactive may sit on the parchment.
local function layoutPanes(opt, det)
    snapshot()

    -- ── LEFT (optionsPane): Catalog header + gold readout + the scrolling row list ──
    if catalogHeader then
        catalogHeader:SetParent(opt); catalogHeader:ClearAllPoints()
        catalogHeader:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, -6)
        catalogHeader:Show()
    end
    goldFS:SetParent(opt); goldFS:ClearAllPoints()
    goldFS:SetPoint("TOPRIGHT", opt, "TOPRIGHT", -8, -6)
    goldFS:SetJustifyH("RIGHT"); goldFS:Show()

    -- the rows: reparent to the options pane and re-anchor the column, full pane width.
    for i = 1, VISIBLE do
        local b = rows[i]
        b:SetParent(opt); b:ClearAllPoints()
        b:SetPoint("TOPLEFT", opt, "TOPLEFT", 6, -26 - (i - 1) * ROW_H)
        b:SetPoint("RIGHT", opt, "RIGHT", -6, 0)
        b:SetHeight(ROW_H)
    end

    -- mousewheel: drive the same scroll while embedded (rows now live under optionsPane).
    opt:EnableMouseWheel(true)
    opt:SetScript("OnMouseWheel", function(_, delta)
        local maxOff = math.max(0, #displayList - VISIBLE)
        scrollOffset = math.max(0, math.min(maxOff, scrollOffset - delta))
        f.Refresh()
    end)

    -- ── LEFT (optionsPane): the Apply CONTROLS, sat below the catalog list ──────────
    -- All interactive Apply widgets live on the dark options pane (NOT the parchment):
    -- the "Drag a gear item here" prompt, the drop-target SLOT button, the "Apply Affix"
    -- action button, and the GM "Grant All Affixes" action button.
    local listBottomY = -26 - VISIBLE * ROW_H        -- y just under the last catalog row

    dropLabel:SetParent(opt); dropLabel:ClearAllPoints()
    dropLabel:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, listBottomY - 8)
    dropLabel:SetText(Color(P.hexMuted, "Drag a gear item here:"))   -- on the dark surface
    dropLabel:Show()

    slot:SetParent(opt); slot:ClearAllPoints()
    slot:SetPoint("TOPLEFT", opt, "TOPLEFT", 12, listBottomY - 26)
    slot:Show()

    applyBtn:SetParent(opt); applyBtn:ClearAllPoints()
    applyBtn:SetPoint("LEFT", slot, "RIGHT", 12, 0)
    applyBtn:Show()

    -- ── LEFT (optionsPane): the affix RANK-UPGRADE rows, below the Apply controls ──
    -- Interactive (Upgrade buttons) => must live on the dark options pane. Visibility is
    -- driven by itemState (RenderItemState); layoutPanes only positions them.
    local upBaseY = listBottomY - 92        -- below the 48px drop slot at listBottomY-26
    upHeader:SetParent(opt); upHeader:ClearAllPoints()
    upHeader:SetPoint("TOPLEFT", opt, "TOPLEFT", 8, upBaseY)
    for i = 1, UP_ROWS do
        upRowFS[i]:SetParent(opt); upRowFS[i]:ClearAllPoints()
        upRowFS[i]:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, upBaseY - 20 - (i - 1) * 44)
        upRowFS[i]:SetPoint("RIGHT", opt, "RIGHT", -112, 0)   -- leave room for the button
        upBtn[i]:SetParent(opt); upBtn[i]:ClearAllPoints()
        upBtn[i]:SetPoint("TOPRIGHT", opt, "TOPRIGHT", -8, upBaseY - 20 - (i - 1) * 44)
    end
    RenderItemState()   -- re-assert visibility under the new parent

    -- GM Grant-All pinned to the options-pane bottom (visibility still gated by IsGM()).
    grantBtn:SetParent(opt); grantBtn:ClearAllPoints()
    grantBtn:SetPoint("BOTTOMRIGHT", opt, "BOTTOMRIGHT", -8, 10)

    -- ── RIGHT (detailPane, parchment): ONLY read-only text — no interactive widgets ──
    if applyHeader then
        applyHeader:SetParent(det); applyHeader:ClearAllPoints()
        applyHeader:SetPoint("TOPLEFT", det, "TOPLEFT", 12, -8)
        applyHeader:Show()
    end

    slotNameFS:SetParent(det); slotNameFS:ClearAllPoints()
    slotNameFS:SetPoint("TOPLEFT", det, "TOPLEFT", 12, -40)
    slotNameFS:SetPoint("RIGHT", det, "RIGHT", -12, 0)
    slotNameFS:SetJustifyH("LEFT"); slotNameFS:SetWordWrap(true); slotNameFS:Show()

    selFS:SetParent(det); selFS:ClearAllPoints()
    selFS:SetPoint("TOPLEFT", slotNameFS, "BOTTOMLEFT", 0, -12)
    selFS:SetPoint("RIGHT", det, "RIGHT", -12, 0)
    selFS:SetJustifyH("LEFT"); selFS:SetWordWrap(true); selFS:Show()
end

function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close, extra = { icon } }) end
    self:SetBackdrop(nil)
    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if opt and det then
        layoutPanes(opt, det)
        self._embedded = true
    end
    statusFS:SetText(""); RequestState(); f.Refresh()
end
function f:LoomRestore()
    if self._embedded then
        -- detach the embedded mousewheel handler from the options pane so it doesn't fire
        -- against a hidden Affixes panel after we switch away.
        local content = _G.LoomHubContent
        local opt = content and content.optionsPane
        if opt then opt:SetScript("OnMouseWheel", nil) end
        restoreSaved()
        self._embedded = false
    end
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
end

-- ════ public toggle + slash ════════════════════════════════════════════════════
function CoffingQuest_ToggleAffixes()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFAFFIXES1 = "/affixes"
SLASH_COFFAFFIXES2 = "/coffaffixes"
SlashCmdList["COFFAFFIXES"] = CoffingQuest_ToggleAffixes

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Affix Collection") .. " loaded \226\128\148 /affixes")
