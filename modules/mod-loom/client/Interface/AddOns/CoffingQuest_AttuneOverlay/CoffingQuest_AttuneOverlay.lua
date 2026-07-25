--[[ CoffingQuest — Item Attunement Progress Overlay  (Synastria-style)

     Draws a tiny progress bar (+ % badge) at the bottom of every attunable item
     icon in the bags, bank, and character paper-doll. Reads per-item attunement
     progress (item ENTRY -> percent, 0..100) that the server pushes account-wide
     over SS 116.

     DATA PATH (see CoffingQuest_Attunement.lua):
       LoomNet.on is last-wins (one handler per opcode), so this addon does NOT
       re-register SS 116. Instead CoffingQuest_Attunement publishes the parsed
       table as the global CoffingQuest_AttuneProgress and exposes
       CoffingQuest_AttuneSubscribe(fn) for change notifications. We read the
       cache and redraw on those notifications. Absent entry => 0% (not yet accrued).

     CRASH GATE (3.3.5): never blind-GetItemInfo a server-only id — gate on
     GetItemIcon first (same rule as CoffingQuest_Attunement.lua:68-76). We only
     need the entry id (from the item link) plus its cached progress, so we avoid
     GetItemInfo entirely for the gating math and use GetContainerItemQuality /
     the equip-slot link where possible.

     NON-TAINTING: pure hooksecurefunc post-hooks on Blizzard button updaters
     (mirrors CoffingQuest_Inspect.lua) — never replaces a secure function.
]]

if not LoomNet then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Attune Overlay|r requires !LoomShim.") end
    return
end

local CS_STATE, SS_STATE = 70, 116  -- request/receive (we only SEND 70; SS 116 is owned by CoffingQuest_Attunement)

-- ── attunability gate (mirrors server IsAttunable: armor/weapon, real equip slot, quality >= 2) ──
-- We approximate from client item info: equip slot non-empty + not INVTYPE_BAG + quality >= 2.
local function ItemIsAttunable(entry)
    if not entry then return false end
    -- CRASH GATE: never deref GetItemInfo on an id GetItemIcon can't resolve.
    if not (GetItemIcon and GetItemIcon(entry)) then return false end
    local _, _, quality, _, _, _, _, _, equipSlot = GetItemInfo(entry)
    if not equipSlot then return false end           -- info not loaded yet -> treat as not-yet-attunable
    if equipSlot == "" or equipSlot == "INVTYPE_BAG" then return false end
    return (quality or 0) >= 2
end

local function ProgressFor(entry)
    local t = CoffingQuest_AttuneProgress
    if not (entry and t) then return nil end
    return t[entry]
end

-- ── overlay widget: one StatusBar + % FontString attached to a button ──
local OVERLAY = {}  -- button -> { bar, pct }

local function GetOverlay(button)
    local o = OVERLAY[button]
    if o then return o end
    local bar = CreateFrame("StatusBar", nil, button)
    bar:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 1, 1)
    bar:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
    bar:SetHeight(3)
    bar:SetMinMaxValues(0, 100)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetFrameLevel((button:GetFrameLevel() or 0) + 5)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(bar)
    bg:SetTexture(0, 0, 0, 0.55)
    local pct = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    pct:SetPoint("TOPRIGHT", button, "TOPRIGHT", -1, -1)
    pct:SetTextColor(1, 0.82, 0.29)  -- gold
    o = { bar = bar, pct = pct }
    OVERLAY[button] = o
    return o
end

local function HideOverlay(button)
    local o = OVERLAY[button]
    if o then o.bar:Hide(); o.pct:Hide() end
end

-- Apply the overlay for a given button + item entry (entry nil/absent => hide).
local function ApplyOverlay(button, entry)
    if not (button and entry and ItemIsAttunable(entry)) then HideOverlay(button); return end
    local p = ProgressFor(entry) or 0   -- absent-but-attunable = 0
    local o = GetOverlay(button)
    o.bar:SetValue(p)
    if p >= 100 then
        o.bar:SetStatusBarColor(0.2, 1, 0.6)   -- green: fully attuned
        o.pct:SetText("A")                      -- compact "attuned" badge
    else
        o.bar:SetStatusBarColor(1, 0.82, 0.29)  -- gold: in progress
        o.pct:SetText(p .. "")
    end
    o.bar:Show(); o.pct:Show()
end

-- ── entry extraction helpers (link -> item id) ──
local function EntryFromLink(link)
    if not link then return nil end
    return tonumber(link:match("item:(%d+)"))
end

-- ── BAGS: hooksecurefunc ContainerFrame_Update ──
local function UpdateContainerButton(frame, button)
    local bag = frame:GetID()
    local slotNo = button:GetID()
    local entry = EntryFromLink(GetContainerItemLink(bag, slotNo))
    ApplyOverlay(button, entry)
end

hooksecurefunc("ContainerFrame_Update", function(frame)
    local name = frame:GetName()
    if not name then return end
    local size = frame.size or 0
    for i = 1, size do
        local button = _G[name .. "Item" .. i]
        if button then UpdateContainerButton(frame, button) end
    end
end)

-- ── BANK: hooksecurefunc BankFrameItemButton_Update ──
-- Bank item buttons are BankFrameItem<i> (bag = container id from the button).
hooksecurefunc("BankFrameItemButton_Update", function(button)
    if not button then return end
    -- Bag-slot buttons (button.isBag) hold bags, not attunable gear -> never overlay them.
    if button.isBag then HideOverlay(button); return end
    -- Main-bank item slots live in container BANK_CONTAINER (-1); slot = button id.
    local link = GetContainerItemLink(BANK_CONTAINER or -1, button:GetID())
    ApplyOverlay(button, EntryFromLink(link))
end)

-- ── CHARACTER PAPER-DOLL: hooksecurefunc PaperDollItemSlotButton_Update ──
hooksecurefunc("PaperDollItemSlotButton_Update", function(button)
    if not (button and button.GetID) then return end
    local slotId = button:GetID()
    local link = slotId and GetInventoryItemLink("player", slotId)
    ApplyOverlay(button, EntryFromLink(link))
end)

-- ── refresh: redraw every currently-shown attunable button ──
local function RefreshAll()
    -- Bags
    for bagFrameIdx = 1, NUM_CONTAINER_FRAMES or 13 do
        local frame = _G["ContainerFrame" .. bagFrameIdx]
        if frame and frame:IsShown() then
            local name = frame:GetName()
            local size = frame.size or 0
            for i = 1, size do
                local button = _G[name .. "Item" .. i]
                if button then UpdateContainerButton(frame, button) end
            end
        end
    end
    -- Character sheet
    if PaperDollFrame and PaperDollFrame:IsShown() then
        local slots = {
            "CharacterHeadSlot","CharacterNeckSlot","CharacterShoulderSlot","CharacterBackSlot",
            "CharacterChestSlot","CharacterShirtSlot","CharacterTabardSlot","CharacterWristSlot",
            "CharacterHandsSlot","CharacterWaistSlot","CharacterLegsSlot","CharacterFeetSlot",
            "CharacterFinger0Slot","CharacterFinger1Slot","CharacterTrinket0Slot","CharacterTrinket1Slot",
            "CharacterMainHandSlot","CharacterSecondaryHandSlot","CharacterRangedSlot",
        }
        for _, sn in ipairs(slots) do
            local b = _G[sn]
            if b then ApplyOverlay(b, EntryFromLink(GetInventoryItemLink("player", b:GetID()))) end
        end
    end
    -- Bank
    if BankFrame and BankFrame:IsShown() and BankFrameItemButton_Update then
        for i = 1, 28 do
            local b = _G["BankFrameItem" .. i]
            if b then
                local link = GetContainerItemLink(BANK_CONTAINER or -1, b:GetID())
                ApplyOverlay(b, EntryFromLink(link))
            end
        end
    end
end

-- ── TOOLTIP: non-tainting attunement lines on attunable items ──
-- Pure hooksecurefunc / HookScript post-hooks (never replaces a secure fn). For an
-- attunable item we append "Attuned XP: N%" and "Attunes for: X%" (remaining-to-100;
-- 100% when fully attuned). Guard double-append per tooltip+link (Set* fires, then
-- OnTooltipSetItem also fires for the same item -> we'd otherwise append twice).
local function TooltipEntry(tt)
    if not (tt and tt.GetItem) then return nil end
    local _, link = tt:GetItem()
    return EntryFromLink(link), link
end

local function AppendAttuneLines(tt, entry, link)
    if not (tt and entry) then return end
    if not ItemIsAttunable(entry) then return end
    -- per-tooltip de-dupe keyed on the normalized ENTRY id (link string form can vary
    -- between Set*Item and OnTooltipSetItem for the same item). Whichever hook fires
    -- first decorates; the rest no-op until the tooltip is cleared/hidden.
    if tt.cqAttuneDone and tt.cqAttuneEntry == entry then return end
    tt.cqAttuneEntry = entry
    tt.cqAttuneDone = true

    local p = ProgressFor(entry) or 0
    if p > 100 then p = 100 end
    local remain = 100 - p
    tt:AddLine("Attuned XP: " .. p .. "%", 0.30, 0.76, 1.0)         -- frost blue
    if p >= 100 then
        tt:AddLine("Attunes for: 100% (fully attuned)", 0.2, 1, 0.6) -- green
    else
        tt:AddLine("Attunes for: " .. remain .. "%", 1, 0.82, 0.29)  -- gold
    end
    tt:Show()
end

-- Reset the de-dupe guard whenever the tooltip is cleared/hidden so the next item re-decorates.
GameTooltip:HookScript("OnHide", function(self) self.cqAttuneEntry = nil; self.cqAttuneDone = nil end)
GameTooltip:HookScript("OnTooltipCleared", function(self) self.cqAttuneEntry = nil; self.cqAttuneDone = nil end)

-- Primary path: OnTooltipSetItem fires for every Set*Item once the item is resolved.
GameTooltip:HookScript("OnTooltipSetItem", function(self)
    local entry, link = TooltipEntry(self)
    if entry then AppendAttuneLines(self, entry, link) end
end)

-- Secondary paths: bag/inventory/hyperlink setters. These run BEFORE OnTooltipSetItem,
-- so they prime the guard; OnTooltipSetItem's guard then prevents a duplicate append.
hooksecurefunc(GameTooltip, "SetBagItem", function(self, bag, slot)
    local entry = EntryFromLink(GetContainerItemLink(bag, slot))
    if entry then AppendAttuneLines(self, entry, GetContainerItemLink(bag, slot)) end
end)
hooksecurefunc(GameTooltip, "SetInventoryItem", function(self, unit, slot)
    local entry = EntryFromLink(GetInventoryItemLink(unit, slot))
    if entry then AppendAttuneLines(self, entry, GetInventoryItemLink(unit, slot)) end
end)
hooksecurefunc(GameTooltip, "SetHyperlink", function(self, link)
    local entry = EntryFromLink(link)
    if entry then AppendAttuneLines(self, entry, link) end
end)

-- ── server poll throttle (without a server delta-push the overlay only refreshes
--    on a CS-70 re-poll; throttle to avoid spamming the addon channel) ──
local lastPoll = 0
local function PollState()
    local now = GetTime()
    if now - lastPoll < 5 then return end
    lastPoll = now
    LoomNet.send(CS_STATE, "")  -- server replies on SS 116, parsed by CoffingQuest_Attunement -> our subscriber
end

-- ── subscribe to the shared progress cache (published by CoffingQuest_Attunement) ──
local subscribed = false
local function TrySubscribe()
    if subscribed then return end
    if type(CoffingQuest_AttuneSubscribe) == "function" then
        CoffingQuest_AttuneSubscribe(RefreshAll)
        subscribed = true
    end
end

-- ── events ──
local f = CreateFrame("Frame", "CoffingQuest_AttuneOverlayFrame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("BAG_UPDATE")
f:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
f:RegisterEvent("UNIT_INVENTORY_CHANGED")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:RegisterEvent("BANKFRAME_OPENED")
f:SetScript("OnEvent", function(_, e, arg1)
    if e == "PLAYER_LOGIN" then
        TrySubscribe()
        PollState()
    elseif e == "PLAYER_ENTERING_WORLD" then
        TrySubscribe()
        PollState()
        RefreshAll()
    elseif e == "UNIT_INVENTORY_CHANGED" then
        if arg1 == "player" then RefreshAll() end
    elseif e == "BANKFRAME_OPENED" then
        PollState(); RefreshAll()
    else  -- BAG_UPDATE / PLAYERBANKSLOTS_CHANGED / GET_ITEM_INFO_RECEIVED
        RefreshAll()
    end
end)

-- Late-load safety: if CoffingQuest_Attunement loaded after us, hook its subscribe later.
local poller = CreateFrame("Frame")
local elapsedAcc = 0
poller:SetScript("OnUpdate", function(self, dt)
    if subscribed then self:SetScript("OnUpdate", nil); return end
    elapsedAcc = elapsedAcc + dt
    if elapsedAcc >= 1 then
        elapsedAcc = 0
        TrySubscribe()
    end
end)

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Attune Overlay|r loaded \226\128\148 item icons now show attunement progress.")
