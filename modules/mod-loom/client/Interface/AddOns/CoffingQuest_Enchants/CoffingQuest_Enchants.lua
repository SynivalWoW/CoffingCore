--[[ CoffingQuest — Mystic Enchants panel (native)

     A clean CoffingQuest-styled front-end for the LoomEnchants server (mod-loom),
     replacing the broken Ascension EnchantCollection UI. Speaks the shim's LoomNet
     transport (which reassembles the chunked catalog) over opcodes 2300-2311:
       collect (reforge a scroll -> disenchant to learn) -> apply a known enchant to
       one of your mystic slots. Currencies are real items (97884/97887/97888).

     Embeds in the Loom Hub via the shared LoomHub_GenericEmbed helper.
]]

if not LoomNet then return end   -- needs the shim's transport
local CS, SS = LoomNet.CS, LoomNet.SS

local ITEM_SCROLL, ITEM_EXTRACT, ITEM_MARK = 97884, 97887, 97888

-- ── state (filled by server pushes) ──────────────────────────────────────────
local catalog = {}          -- [spell] = { name, quality(name), icon, maxStack }
local known   = {}          -- [spell] = stacks
local knownOrder = {}       -- sorted spell ids that are known (for paging)
local scrolls = {}          -- array { id=, enchant= }
local slots   = {}          -- [slot] = spell
local info    = { scrolls = 0, progress = 0, level = 1, cost = 50000 }

local NUM_SLOTS   = 12
local COLL_ROWS   = 11
local SCROLL_ROWS = 7
local collPage, scrollPage = 1, 1
local selSpell, selSlot, selScroll = nil, nil, nil

local QUALITY_IDX = { Poor = 0, Common = 1, Uncommon = 2, Rare = 3, Epic = 4,
                      Legendary = 5, Artifact = 6, Heirloom = 7 }

local function QColor(qname)
    local idx = QUALITY_IDX[qname or "Common"] or 1
    local c = ITEM_QUALITY_COLORS[idx]
    if c then return c.r, c.g, c.b end
    return 1, 1, 1
end

local function EnchantName(spell)
    local c = catalog[spell]
    if c and c.name and c.name ~= "" then return c.name end
    local n = GetSpellInfo(spell)
    return n or ("Enchant " .. tostring(spell))
end

-- ── frame ────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestEnchantsFrame", UIParent)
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
icon:SetTexture("Interface\\Icons\\Spell_Holy_GreaterHeal")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
title:SetText("Mystic Enchants")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local curFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
curFS:SetPoint("TOPRIGHT", -30, -20)
curFS:SetJustifyH("RIGHT")

local statusFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusFS:SetPoint("BOTTOM", 0, 14)
statusFS:SetWidth(520); statusFS:SetJustifyH("CENTER"); statusFS:SetWordWrap(true)

-- description region (shows the selected enchant's name + description), sits
-- just above the status/"Apply succeeded" toast.
local descFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
descFS:SetPoint("BOTTOM", statusFS, "TOP", 0, 6)
descFS:SetWidth(520); descFS:SetJustifyH("CENTER"); descFS:SetJustifyV("BOTTOM")
descFS:SetWordWrap(true)

local function ColumnHeader(text, x)
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetPoint("TOPLEFT", x, -56)
    h:SetText(text)
    return h
end
ColumnHeader("|cffc94aFFCollection|r", 18)
ColumnHeader("|cffc94aFFSlots|r", 210)
ColumnHeader("|cff4cc2ffAltar|r", 392)

-- generic selectable row button
local function MakeRow(width)
    local b = CreateFrame("Button", nil, f)
    b:SetSize(width, 18)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD"); hl:SetAlpha(0.35)
    local sel = b:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints(b); sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    sel:SetBlendMode("ADD"); sel:SetVertexColor(1, 0.82, 0); sel:SetAlpha(0); b.sel = sel
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", 4, 0); fs:SetPoint("RIGHT", -4, 0); fs:SetJustifyH("LEFT"); b.fs = fs
    return b
end

-- ── Collection column ────────────────────────────────────────────────────────
local collRows = {}
for i = 1, COLL_ROWS do
    local b = MakeRow(180)
    b:SetPoint("TOPLEFT", 16, -74 - (i - 1) * 18)
    b:SetScript("OnClick", function(self)
        if self.spell then selSpell = self.spell; f.Refresh() end
    end)
    collRows[i] = b
end
local collPrev = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
collPrev:SetSize(28, 18); collPrev:SetPoint("TOPLEFT", 16, -74 - COLL_ROWS * 18 - 2)
collPrev:SetText("<")
collPrev:SetScript("OnClick", function() collPage = math.max(1, collPage - 1); f.Refresh() end)
local collNext = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
collNext:SetSize(28, 18); collNext:SetPoint("LEFT", collPrev, "RIGHT", 4, 0)
collNext:SetText(">")
collNext:SetScript("OnClick", function() collPage = collPage + 1; f.Refresh() end)
local collPageFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
collPageFS:SetPoint("LEFT", collNext, "RIGHT", 6, 0)

local applyBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
applyBtn:SetSize(88, 20); applyBtn:SetPoint("TOPLEFT", 16, -74 - COLL_ROWS * 18 - 26)
applyBtn:SetText("Apply \226\134\146")
applyBtn:SetScript("OnClick", function()
    if not selSpell then statusFS:SetText("|cffff8080Select a known enchant first.|r"); return end
    if not selSlot then statusFS:SetText("|cffff8080Select a slot to enchant.|r"); return end
    LoomNet.send(CS.REQUEST_APPLY_MYSTIC_ENCHANTS, selSlot .. ":C:" .. selSpell)
end)
local rerollBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
rerollBtn:SetSize(88, 20); rerollBtn:SetPoint("LEFT", applyBtn, "RIGHT", 4, 0)
rerollBtn:SetText("Reroll (Mark)")
rerollBtn:SetScript("OnClick", function()
    if not selSpell then statusFS:SetText("|cffff8080Select a known enchant to reroll.|r"); return end
    LoomNet.send(CS.REQUEST_COLLECTION_REFORGE_MYSTIC, "0," .. selSpell)
end)

-- ── Slots column ─────────────────────────────────────────────────────────────
local slotRows = {}
for i = 1, NUM_SLOTS do
    local b = MakeRow(170)
    b:SetPoint("TOPLEFT", 210, -74 - (i - 1) * 18)
    b:SetScript("OnClick", function(self) selSlot = self.slot; f.Refresh() end)
    slotRows[i] = b
end
local clearBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
clearBtn:SetSize(170, 20); clearBtn:SetPoint("TOPLEFT", 210, -74 - NUM_SLOTS * 18 - 2)
clearBtn:SetText("Clear Slot")
clearBtn:SetScript("OnClick", function()
    if not selSlot then statusFS:SetText("|cffff8080Select a slot to clear.|r"); return end
    LoomNet.send(CS.REQUEST_DESTROY_MYSTIC_ENCHANT, tostring(selSlot))
end)

-- ── Altar / scrolls column ───────────────────────────────────────────────────
local scrollRows = {}
for i = 1, SCROLL_ROWS do
    local b = MakeRow(150)
    b:SetPoint("TOPLEFT", 392, -74 - (i - 1) * 18)
    b:SetScript("OnClick", function(self) if self.sid then selScroll = self.sid; f.Refresh() end end)
    scrollRows[i] = b
end
local scrollPrev = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
scrollPrev:SetSize(28, 18); scrollPrev:SetPoint("TOPLEFT", 392, -74 - SCROLL_ROWS * 18 - 2)
scrollPrev:SetText("<")
scrollPrev:SetScript("OnClick", function() scrollPage = math.max(1, scrollPage - 1); f.Refresh() end)
local scrollNext = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
scrollNext:SetSize(28, 18); scrollNext:SetPoint("LEFT", scrollPrev, "RIGHT", 4, 0)
scrollNext:SetText(">")
scrollNext:SetScript("OnClick", function() scrollPage = scrollPage + 1; f.Refresh() end)

local function AltarBtn(label, y, onClick)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(150, 20); b:SetPoint("TOPLEFT", 392, y)
    b:SetText(label); b:SetScript("OnClick", onClick)
    return b
end
local yBase = -74 - SCROLL_ROWS * 18 - 24
local buyScrollBtn = AltarBtn("Buy Scroll", yBase, function()
    LoomNet.send(CS.REQUEST_PURCHASE_MYSTIC_SCROLL, "")
end)
AltarBtn("Reforge Scroll", yBase - 22, function()
    LoomNet.send(CS.REQUEST_REFORGE_MYSTIC_ITEM, "")
end)
AltarBtn("Extract \226\134\146 Learn", yBase - 44, function()
    if not selScroll then statusFS:SetText("|cffff8080Select a revealed scroll to extract.|r"); return end
    LoomNet.send(CS.REQUEST_DISENCHANT_MYSTIC_ITEM, selScroll .. ",1")
end)
AltarBtn("Buy Extract", yBase - 66, function()
    LoomNet.send(CS.REQUEST_BUY_MYSTIC_EXTRACT, "")
end)

-- ── refresh ──────────────────────────────────────────────────────────────────
local function RebuildKnownOrder()
    knownOrder = {}
    for spell in pairs(known) do table.insert(knownOrder, spell) end
    table.sort(knownOrder, function(a, b) return EnchantName(a) < EnchantName(b) end)
end

-- which enchant the description region should describe: prefer the selected
-- collection enchant, else the enchant sitting in the selected slot.
local function SelectedDescSpell()
    if selSpell then return selSpell end
    if selSlot and slots[selSlot] and slots[selSlot] ~= 0 then return slots[selSlot] end
    return nil
end

local function RefreshDescription()
    local spell = SelectedDescSpell()
    if not spell then
        descFS:SetText("|cff888888Select an enchant to view its description.|r")
        return
    end
    local c = catalog[spell]
    local desc = c and c.description
    if desc and desc ~= "" then
        descFS:SetText("|cffc94aFF" .. EnchantName(spell) .. "|r\n|cffffffff" .. desc .. "|r")
    else
        descFS:SetText("|cffc94aFF" .. EnchantName(spell) .. "|r\n|cff888888No description available.|r")
    end
end

function f.Refresh()
    -- currency bar
    curFS:SetText(string.format(
        "Scrolls |cffffffff%d|r   Extract |cffffffff%d|r   Marks |cffffffff%d|r",
        GetItemCount(ITEM_SCROLL), GetItemCount(ITEM_EXTRACT), GetItemCount(ITEM_MARK)))

    -- collection page
    local total = #knownOrder
    local maxPage = math.max(1, math.ceil(total / COLL_ROWS))
    if collPage > maxPage then collPage = maxPage end
    collPageFS:SetText(collPage .. "/" .. maxPage)
    for i = 1, COLL_ROWS do
        local b = collRows[i]
        local spell = knownOrder[(collPage - 1) * COLL_ROWS + i]
        if spell then
            local r, g, bl = QColor(catalog[spell] and catalog[spell].quality)
            local stacks = known[spell] or 1
            b.fs:SetText(EnchantName(spell) .. (stacks > 1 and ("  |cffaaaaaax" .. stacks .. "|r") or ""))
            b.fs:SetTextColor(r, g, bl)
            b.spell = spell
            b.sel:SetAlpha(spell == selSpell and 0.5 or 0)
            b:Show()
        else
            b:Hide(); b.spell = nil
        end
    end

    -- slots
    for i = 1, NUM_SLOTS do
        local b = slotRows[i]
        local spell = slots[i]
        if spell and spell ~= 0 then
            local r, g, bl = QColor(catalog[spell] and catalog[spell].quality)
            b.fs:SetText(i .. ".  " .. EnchantName(spell))
            b.fs:SetTextColor(r, g, bl)
        else
            b.fs:SetText(i .. ".  |cff777777empty|r")
            b.fs:SetTextColor(0.7, 0.7, 0.7)
        end
        b.slot = i
        b.sel:SetAlpha(i == selSlot and 0.5 or 0)
    end

    -- scrolls
    local stotal = #scrolls
    local smaxPage = math.max(1, math.ceil(stotal / SCROLL_ROWS))
    if scrollPage > smaxPage then scrollPage = smaxPage end
    for i = 1, SCROLL_ROWS do
        local b = scrollRows[i]
        local s = scrolls[(scrollPage - 1) * SCROLL_ROWS + i]
        if s then
            if s.enchant and s.enchant ~= 0 then
                local r, g, bl = QColor(catalog[s.enchant] and catalog[s.enchant].quality)
                b.fs:SetText(EnchantName(s.enchant)); b.fs:SetTextColor(r, g, bl)
            else
                b.fs:SetText("|cff777777unrevealed|r"); b.fs:SetTextColor(0.7, 0.7, 0.7)
            end
            b.sid = s.id
            b.sel:SetAlpha(s.id == selScroll and 0.5 or 0)
            b:Show()
        else
            b:Hide(); b.sid = nil
        end
    end

    buyScrollBtn:SetText("Buy Scroll (" .. GetCoinTextureString(info.cost or 0) .. ")")

    RefreshDescription()
end

-- ── server pushes ────────────────────────────────────────────────────────────
-- Catalog: deliberately NOT LoomNet.on(SS.SEND_ENCHANT_CATALOG) here.
-- LoomNet.on is last-wins (one handler per opcode) and !LoomShim/enchants.lua
-- owns 2300 for the C_MysticEnchant reconstruction — re-registering it here
-- would steal the push from the shim. We mirror the shim's parsed catalog
-- (mapping its capitalized record fields onto this panel's lowercase ones)
-- whenever the shim reports a catalog arrival.
local function PullCatalogFromShim()
    catalog = {}
    local shimCatalog = LoomEnchants_GetCatalog and LoomEnchants_GetCatalog()
    for spell, c in pairs(shimCatalog or {}) do
        catalog[spell] = { name = c.Name, quality = c.Quality,
            description = c.Description, maxStack = c.MaxStack or 1, icon = c.Icon }
    end
end
if LoomEnchants_OnCatalogUpdate then
    LoomEnchants_OnCatalogUpdate(function() PullCatalogFromShim(); f.Refresh() end)
end

LoomNet.on(SS.SEND_ENCHANT_KNOWN, function(body)
    local head, list = (body or ""):match("^([^|]*)|(.*)$")
    if head then
        local s, p, l, c = head:match("(%d+),(%d+),(%d+),(%d+)")
        info = { scrolls = tonumber(s) or 0, progress = tonumber(p) or 0,
                 level = tonumber(l) or 1, cost = tonumber(c) or info.cost }
    end
    known = {}
    for rec in string.gmatch(list or "", "([^;]+)") do
        local spell, stacks = rec:match("(%d+):(%d+)")
        if spell then known[tonumber(spell)] = tonumber(stacks) end
    end
    if selSpell and not known[selSpell] then selSpell = nil end
    RebuildKnownOrder()
    f.Refresh()
end)

LoomNet.on(SS.SEND_MYSTIC_SLOTS, function(body)
    slots = {}
    for rec in string.gmatch(body or "", "([^;]+)") do
        local slot, spell = rec:match("(%d+):(%d+)")
        if slot then slots[tonumber(slot)] = tonumber(spell) end
    end
    f.Refresh()
end)

LoomNet.on(SS.SEND_MYSTIC_SCROLLS, function(body)
    scrolls = {}
    for rec in string.gmatch(body or "", "([^;]+)") do
        local id, enchant = rec:match("(%d+):(%d+)")
        if id then table.insert(scrolls, { id = tonumber(id), enchant = tonumber(enchant) }) end
    end
    if selScroll then
        local still = false
        for _, s in ipairs(scrolls) do if s.id == selScroll then still = true end end
        if not still then selScroll = nil end
    end
    f.Refresh()
end)

-- result toasts (state refresh follows from the server's push)
local function Toast(label, body)
    local token = (body or ""):match("^([^,]+)") or body or ""
    if token:find("_OK$") then
        statusFS:SetText("|cff33ff99" .. label .. " succeeded.|r")
    else
        statusFS:SetText("|cffff8080" .. label .. ": " .. token .. "|r")
    end
end
LoomNet.on(SS.SEND_MYSTIC_ENCHANT_APPLY_RESULT,             function(b) Toast("Apply", b) end)
LoomNet.on(SS.SEND_MYSTIC_ENCHANT_REFORGE_RESULT,          function(b) Toast("Reforge", b) end)
LoomNet.on(SS.SEND_MYSTIC_ENCHANT_DISENCHANT_RESULT,       function(b) Toast("Extract", b) end)
LoomNet.on(SS.SEND_MYSTIC_ENCHANT_PURCHASE_RESULT,         function(b) Toast("Purchase", b) end)
LoomNet.on(SS.SEND_MYSTIC_ENCHANT_COLLECTION_REFORGE_RESULT, function(b) Toast("Reroll", b) end)
LoomNet.on(SS.SEND_MYSTIC_ENCHANT_DESTROY_RESULT,          function(b) Toast("Clear", b) end)
LoomNet.on(SS.SEND_MYSTIC_RESULT, function(body)
    local ok = (body or ""):match("^(%d+)")
    statusFS:SetText(ok == "1" and "|cff33ff99Mystic Extract purchased.|r"
                                 or "|cffff8080Not enough currency.|r")
end)

-- bag changes update the currency bar
f:RegisterEvent("BAG_UPDATE")
f:SetScript("OnEvent", function(_, e) if e == "BAG_UPDATE" and f:IsShown() then f.Refresh() end end)

local function RequestState()
    LoomNet.send(CS.REQUEST_ENCHANT_CATALOG, "")
    LoomNet.send(CS.REQUEST_ENCHANT_KNOWN, "")   -- server PushAll = known + slots + scrolls
end

f:SetScript("OnShow", function() statusFS:SetText(""); RequestState(); f.Refresh() end)

-- ── Loom Hub embedding ───────────────────────────────────────────────────────
function f:LoomEmbed(host)
    if LoomHub_GenericEmbed then LoomHub_GenericEmbed(self, host, { title = title, close = close }) end
    statusFS:SetText(""); RequestState(); f.Refresh()
end
function f:LoomRestore()
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
end

-- ── public toggle + slash ────────────────────────────────────────────────────
function CoffingQuest_ToggleEnchants()
    if f:IsShown() then f:Hide() else f:Show() end
end
SLASH_COFFENCHANTS1 = "/enchants"
SLASH_COFFENCHANTS2 = "/mysticenchants"
SlashCmdList["COFFENCHANTS"] = CoffingQuest_ToggleEnchants

DEFAULT_CHAT_FRAME:AddMessage("|cffc94aFFCoffingQuest Mystic Enchants|r loaded \226\128\148 /enchants")
