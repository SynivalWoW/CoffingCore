local Addon = select(2, ...)

-- Wait for BankFrame to be available
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("BANKFRAME_OPENED")
initFrame:SetScript("OnEvent", function(self, event)
    -- if event == "BANKFRAME_OPENED" and not VoidStorageButton then
    --     -- Create Void Storage button on BankFrame
    --     local btn = CreateFrame("Button", "VoidStorageButton", BankFrame, "UIPanelButtonTemplate")
    --     btn:SetWidth(120)
    --     btn:SetHeight(25)
    --     btn:SetPoint("TOPLEFT", BankFrame, "TOPLEFT", 60, -40)
    --     btn:SetText("Void Storage")
    --     btn:SetScript("OnClick", function()
    --         VoidStorageService.SetOpenTab(1)
    --         BankFrame:SetAlpha(0)
    --         local frame = _G["VoidStorageFrame"]
    --         if frame then
    --             -- Request tab 1 data from server
    --             ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_RETRIEVE_ITEMS_FROM_TAB, "1")
    --             frame.loadedTabs[1] = true -- Mark tab 1 as loaded
    --             frame:Show()
    --             DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[Void Storage] Opening...|r")
    --         else
    --             DEFAULT_CHAT_FRAME:AddMessage("|cffff0000[Void Storage] Frame not found!|r")
    --         end
    --     end)
    --     self:UnregisterEvent("BANKFRAME_OPENED")
    -- end
end)

-- Create Void Storage Frame
local VoidStorageFrame = CreateFrame("Frame", "VoidStorageFrame", UIParent)
VoidStorageFrame:SetWidth(380)
VoidStorageFrame:SetHeight(365)
VoidStorageFrame:SetPoint("CENTER")
VoidStorageFrame:SetFrameStrata("HIGH")
VoidStorageFrame:SetToplevel(true)
VoidStorageFrame:EnableMouse(true)
VoidStorageFrame:SetMovable(true)
VoidStorageFrame:RegisterForDrag("LeftButton")
VoidStorageFrame:SetScript("OnDragStart", VoidStorageFrame.StartMoving)
VoidStorageFrame:SetScript("OnDragStop", VoidStorageFrame.StopMovingOrSizing)
VoidStorageFrame:Hide()

-- Allow ESC key to close the frame
table.insert(UISpecialFrames, "VoidStorageFrame")

-- OnHide script to cleanup when frame is closed (via ESC or close button)
VoidStorageFrame:SetScript("OnHide", function()
    BankFrame:SetAlpha(1)
    VoidStorageService.SetOpenTab(0)
end)

-- Background
VoidStorageFrame.bg = VoidStorageFrame:CreateTexture(nil, "BACKGROUND")
VoidStorageFrame.bg:SetTexture("Interface\\AddOns\\Loom\\assets\\UI-Background-Rock")
VoidStorageFrame.bg:SetPoint("TOPLEFT", VoidStorageFrame, "TOPLEFT", 8, -8)
VoidStorageFrame.bg:SetPoint("BOTTOMRIGHT", VoidStorageFrame, "BOTTOMRIGHT", -8, 8)
VoidStorageFrame.bg:SetHorizTile(true)
VoidStorageFrame.bg:SetVertTile(true)

-- Border
VoidStorageFrame:SetBackdrop({
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 }
})

-- Title
VoidStorageFrame.title = VoidStorageFrame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
VoidStorageFrame.title:SetPoint("TOP", 0, 30)
VoidStorageFrame.title:SetText("The Void Storage")

-- Header texture
VoidStorageFrame.header = VoidStorageFrame:CreateTexture(nil, "BACKGROUND")
VoidStorageFrame.header:SetTexture("Interface\\AddOns\\Loom\\assets\\voidstorage.blp")
VoidStorageFrame.header:SetTexCoord(-0.041016, 0.656250, 0.001953, 0.162109)
VoidStorageFrame.header:SetWidth(400)
VoidStorageFrame.header:SetHeight(80)
VoidStorageFrame.header:SetPoint("CENTER", VoidStorageFrame, "TOP", -10, 35)

-- Close button
VoidStorageFrame.closeButton = CreateFrame("Button", nil, VoidStorageFrame, "UIPanelCloseButton")
VoidStorageFrame.closeButton:SetPoint("TOPRIGHT", -5, -5)
VoidStorageFrame.closeButton:SetScript("OnClick", function()
    VoidStorageFrame:Hide()
end)

-- Tab Management System
VoidStorageFrame.tabs = {}
VoidStorageFrame.currentTab = 1
VoidStorageFrame.maxTabs = 10
VoidStorageFrame.slotsPerTab = 72
VoidStorageFrame.loadedTabs = {} -- Track which tabs have been loaded from server

-- R2-15: display tabs 1..5 are Personal (per-character), 6..10 are Realm
-- (account-wide). The service owns the authoritative split constant; mirror it
-- locally with a safe fallback for load order.
local PERSONAL_TABS = (VoidStorageService and VoidStorageService.PERSONAL_TABS) or 5

local function VoidStorage_IsRealmTab(i)
    return i > PERSONAL_TABS
end

-- Create tab buttons (vertical layout on the right side). A small gap is
-- inserted between the Personal group and the Realm group so the split reads.
for i = 1, VoidStorageFrame.maxTabs do
    local tab = CreateFrame("Button", "VoidStorageTab" .. i, VoidStorageFrame)
    tab:SetWidth(28)
    tab:SetHeight(28)
    local groupGap = VoidStorage_IsRealmTab(i) and 12 or 0
    tab:SetPoint("TOPRIGHT", VoidStorageFrame, "TOPRIGHT", 32, -40 - (i - 1) * 30 - groupGap)

    -- Tab background
    tab.bg = tab:CreateTexture(nil, "BACKGROUND")
    tab.bg:SetAllPoints()
    tab.bg:SetTexture("Interface\\Buttons\\UI-EmptySlot")

    -- Tab icon: Personal tabs use a bag icon; Realm tabs use a guild-bank icon
    -- so the account-wide group is visually distinct.
    tab.icon = tab:CreateTexture(nil, "ARTWORK")
    tab.icon:SetPoint("CENTER")
    tab.icon:SetWidth(24)
    tab.icon:SetHeight(24)
    if VoidStorage_IsRealmTab(i) then
        tab.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    else
        tab.icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_08")
    end
    tab.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    -- Selected border
    tab.selectedBorder = tab:CreateTexture(nil, "OVERLAY")
    tab.selectedBorder:SetAllPoints()
    tab.selectedBorder:SetTexture("Interface\\Buttons\\CheckButtonHilight")
    tab.selectedBorder:SetBlendMode("ADD")
    tab.selectedBorder:Hide()
    tab.tabIndex = i
    tab.isRealm = VoidStorage_IsRealmTab(i)

    tab:SetScript("OnClick", function(self)
        VoidStorageFrame:SwitchTab(self.tabIndex)
    end)

    -- Tooltip clarifies which vault the tab belongs to.
    tab:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        if self.isRealm then
            GameTooltip:SetText("Realm Bank " .. (self.tabIndex - PERSONAL_TABS))
            GameTooltip:AddLine("Account-wide \226\128\148 shared by all your characters.", 1, 1, 1, true)
        else
            GameTooltip:SetText("Void Storage " .. self.tabIndex)
            GameTooltip:AddLine("Personal \226\128\148 this character only.", 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    tab:SetScript("OnLeave", function() GameTooltip:Hide() end)

    VoidStorageFrame.tabs[i] = tab
end

-- Function to switch tabs
function VoidStorageFrame:SwitchTab(tabIndex)
    if tabIndex == self.currentTab then return end

    self.currentTab = tabIndex

    -- Notify backend about tab switch
    VoidStorageService.SetOpenTab(tabIndex)
    
    -- Check if this tab has been loaded before
    if not self.loadedTabs[tabIndex] then
        if VoidStorageService and VoidStorageService.debug then
            print("Requesting tab", tabIndex, "data from server...")
        end
        -- Request tab data from the correct subsystem (Personal vs Realm).
        VoidStorageService.RequestTab(tabIndex)
        -- Mark as loaded (populated when SEND_CONTENT_VOID_STORAGE / _REALM_BANK arrives)
        self.loadedTabs[tabIndex] = true
    end

    -- Update tab visuals
    for i, tab in ipairs(self.tabs) do
        if i == tabIndex then
            tab.selectedBorder:Show()
            tab.icon:SetAlpha(1)
        else
            tab.selectedBorder:Hide()
            tab.icon:SetAlpha(0.5)
        end
    end

    self:UpdateTitle()

    -- Switching vaults invalidates the selected slot for the detail readout.
    self.selectedSlot = nil

    -- Update display
    self:UpdateDisplay()

    -- Refresh the parchment detail (title follows the vault, selection cleared).
    if self._embedded and self.RefreshDetail then self:RefreshDetail() end
end

-- Reflect whether the open tab is a Personal vault or the account-wide Realm
-- Bank in the frame title.
function VoidStorageFrame:UpdateTitle()
    if not self.title then return end
    if VoidStorage_IsRealmTab(self.currentTab or 1) then
        self.title:SetText("The Realm Bank")
    else
        self.title:SetText("The Void Storage")
    end
end

-- Initialize first tab as active
VoidStorageFrame.tabs[1].selectedBorder:Show()
VoidStorageFrame.tabs[1].icon:SetAlpha(1)
for i = 2, VoidStorageFrame.maxTabs do
    VoidStorageFrame.tabs[i].icon:SetAlpha(0.5)
end

-- Void Storage item slots (72 slots = 9x8)
VoidStorageFrame.slots = {}
local SLOTS_PER_ROW = 9
local SLOTS_PER_COLUMN = 8
local SLOT_SIZE = 36
local SLOT_SPACING = 3

for i = 1, 72 do
    local slot = CreateFrame("Button", "VoidStorageSlot" .. i, VoidStorageFrame)
    slot:SetWidth(SLOT_SIZE)
    slot:SetHeight(SLOT_SIZE)

    local row = math.floor((i - 1) / SLOTS_PER_ROW)
    local col = (i - 1) % SLOTS_PER_ROW

    slot:SetPoint("TOPLEFT", VoidStorageFrame, "TOPLEFT",
        15 + col * (SLOT_SIZE + SLOT_SPACING),
        -40 - row * (SLOT_SIZE + SLOT_SPACING))

    -- Slot background
    slot.bg = slot:CreateTexture(nil, "BACKGROUND")
    slot.bg:SetAllPoints()
    slot.bg:SetTexture("Interface\\Buttons\\UI-EmptySlot")

    -- Item icon
    slot.icon = slot:CreateTexture(nil, "ARTWORK")
    slot.icon:SetPoint("TOPLEFT", slot, "TOPLEFT", 3, -3)
    slot.icon:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -3, 3)
    slot.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    slot.icon:Hide()

    -- Item count
    slot.count = slot:CreateFontString(nil, "OVERLAY")
    slot.count:SetPoint("BOTTOMRIGHT", -4, 4)
    slot.count:SetFont("Fonts\\FRIZQT__.TTF", 10, "OUTLINE")
    slot.count:SetTextColor(1, 1, 1, 1) -- White color
    slot.count:Hide()

    -- Hover highlight
    slot.highlight = slot:CreateTexture(nil, "HIGHLIGHT")
    slot.highlight:SetAllPoints()
    slot.highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    slot.highlight:SetBlendMode("ADD")

    slot.slotIndex = i
    slot.itemEntry = nil

    -- Register for clicks
    slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    -- Click handler to retrieve items from void storage
    slot:SetScript("OnClick", function(self, button)
        -- Left-click selects this slot for the parchment detail pane (when embedded
        -- in the Loom Hub). Selection is harmless standalone.
        if button == "LeftButton" then
            VoidStorageFrame.selectedSlot = self.slotIndex
            if VoidStorageFrame._embedded and VoidStorageFrame.RefreshDetail then
                VoidStorageFrame:RefreshDetail()
            end
            return
        end

        if not self.itemEntry then return end
        local tabIndex = VoidStorageFrame.currentTab
        local slotIndex = self.slotIndex - 1 -- Convert from 1-based to 0-based for server

        if button == "RightButton" then
            -- Check if player has bag space
            local hasSpace = false
            for bag = 0, 4 do
                local numFreeSlots = GetContainerNumFreeSlots(bag)
                if numFreeSlots and numFreeSlots > 0 then
                    hasSpace = true
                    break
                end
            end
            
            if not hasSpace then
                DEFAULT_CHAT_FRAME:AddMessage("|cffff0000[Void Storage] No bag space available!|r")
                return
            end
            
            -- Send request to the correct subsystem (Personal vs Realm).
            VoidStorageService.RetrieveItem(tabIndex, slotIndex)

            -- Remove item from local storage (optimistic update)
            if VoidStorageService.voidStorageItems[tabIndex] then
                VoidStorageService.voidStorageItems[tabIndex][self.slotIndex] = nil
                if VoidStorageService.debug then
                    print("Removed item from tab", tabIndex, "slot", slotIndex)
                end

                -- Update display immediately
                if VoidStorageFrame.UpdateDisplay then
                    VoidStorageFrame:UpdateDisplay()
                end
                -- The withdrawn slot is now empty; refresh the detail readout.
                if VoidStorageFrame.selectedSlot == self.slotIndex then
                    VoidStorageFrame.selectedSlot = nil
                end
                if VoidStorageFrame._embedded and VoidStorageFrame.RefreshDetail then
                    VoidStorageFrame:RefreshDetail()
                end
            end
        end
    end)

    -- Tooltip handling
    slot:SetScript("OnEnter", function(self)
        if self.itemEntry then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetHyperlink("item:" .. self.itemEntry .. ":0:0:0:0:0:0:0")
            GameTooltip:Show()
        end
    end)

    slot:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
    end)

    VoidStorageFrame.slots[i] = slot
end

-- Update display function
function VoidStorageFrame:UpdateDisplay()
    -- Each tab has its own indices 1-72
    local currentTab = self.currentTab

    -- Initialize tab table if it doesn't exist
    if not VoidStorageService.voidStorageItems[currentTab] then
        VoidStorageService.voidStorageItems[currentTab] = {}
    end

    for i = 1, 72 do
        local slot = self.slots[i]
        local item = VoidStorageService.voidStorageItems[currentTab][i]

        if item then
            local itemName, itemLink, itemQuality, itemLevel, itemMinLevel, itemType, itemSubType,
            itemStackCount, itemEquipLoc, itemTexture = GetItemInfo(item.entry)

            if itemTexture then
                slot.icon:SetTexture(itemTexture)
                slot.icon:Show()
                slot.itemEntry = item.entry
                slot.globalIndex = itemIndex

                if item.count > 1 then
                    slot.count:SetText(item.count)
                    slot.count:Show()
                else
                    slot.count:Hide()
                end
            else
                slot.icon:Hide()
                slot.count:Hide()
                slot.itemEntry = nil
            end
        else
            slot.icon:Hide()
            slot.count:Hide()
            slot.itemEntry = nil
        end
    end

    -- Server contents may have arrived after the selection was made; repaint the
    -- parchment detail so it reflects the now-populated selected slot.
    if self._embedded and self.RefreshDetail then self:RefreshDetail() end
end

-- Hook into container item clicks
-- local originalContainerFrameItemButton_OnClick = ContainerFrameItemButton_OnClick

-- function ContainerFrameItemButton_OnClick(self, button)
--     if VoidStorageService.isUsingVoidStorage and VoidStorageFrame and VoidStorageFrame:IsShown() then
--         if button == "RightButton" then
--             local bagID = self:GetParent():GetID()
--             local slotID = self:GetID()
--             print("Storing item from bag:", bagID, "slot:", slotID)
--             local itemID = GetContainerItemID(bagID, slotID)
--             local _, itemCount = GetContainerItemInfo(bagID, slotID)
--             if itemID then
--                 local currentTab = VoidStorageFrame.currentTab
--                 if not VoidStorageService.voidStorageItems[currentTab] then
--                     VoidStorageService.voidStorageItems[currentTab] = {}
--                 end
--                 local emptySlot = nil
--                 for i = 1, VoidStorageFrame.slotsPerTab do
--                     if not VoidStorageService.voidStorageItems[currentTab][i] then
--                         emptySlot = i
--                         break
--                     end
--                 end

--                 if emptySlot then
--                     VoidStorageService.voidStorageItems[currentTab][emptySlot] = {
--                         entry = itemID,
--                         count = itemCount or 1
--                     }
--                     local relativeSlot = emptySlot - 1
--                     -- Update display immediately
--                     if VoidStorageFrame.UpdateDisplay then
--                         VoidStorageFrame:UpdateDisplay()
--                     end
--                 else
--                     print("Current tab is full!")
--                 end
--             end
--             UseContainerItem(bagID, slotID)
--             return;
--         end
--     end
--     originalContainerFrameItemButton_OnClick(self, button)
-- end

-- == Loom Hub embedding (TWO-PANE JOURNAL CONTRACT) ==========================
-- "Spellloom Storage" is a slot-grid collection panel, so it converts to the
-- standard two-pane format used by the Perks panel (perks2.lua, the reference):
--   LEFT  optionsPane (dark, ~38%)  = the controls the player manipulates —
--         the vault tab column + the 72-slot storage grid (deposit/withdraw is
--         right-click on a slot, preserved verbatim).
--   RIGHT detailPane (parchment, ~62%) = the LEFT-CLICKED slot's item detail
--         plus the vault's capacity / help info, FULL wrapped text (no
--         truncation) in a scrolling container so long item names never clip.
-- The grid is fixed-size (72 slots), so the LEFT pane is scaled to fit the dark
-- pane while every tab + slot stays inside it. LoomRestore reparents AND Hide()s
-- every relocated widget so nothing lingers when switching panels.

-- Parchment ink colors (dark-ink / deep-gold), matching perks2's detail pane.
local VS_INK      = { 0.16, 0.10, 0.04 }   -- dark brown ink
local VS_INK_GOLD = { 0.50, 0.30, 0.05 }   -- deep gold for headings

-- A scaling carrier that holds the tab column + slot grid inside optionsPane.
-- The grid keeps its native pixel geometry; we scale the carrier so the whole
-- 9x8 grid (plus the off-edge tab column) fits the narrow dark pane.
VoidStorageFrame.embedCarrier = nil
-- The parchment detail widgets (built lazily on first embed).
VoidStorageFrame.detailWidgets = nil
-- The currently selected slot index (for the detail readout).
VoidStorageFrame.selectedSlot = nil

-- Build (once) the right parchment detail readout: a header, a scrolling body
-- with the selected item's name/details, and a static capacity + help block.
local function VS_BuildDetail(self, det)
    if self.detailWidgets then return self.detailWidgets end
    local d = {}

    local PAD = 14
    local title = det:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", det, "TOPLEFT", PAD, -PAD)
    title:SetPoint("RIGHT", det, "RIGHT", -PAD, 0)
    title:SetJustifyH("LEFT"); title:SetWordWrap(true)
    title:SetTextColor(unpack(VS_INK_GOLD))
    d.title = title

    -- Scroll body holds the selected item's full (wrapped) detail text.
    local scroll = CreateFrame("ScrollFrame", "VoidStorageDetailScroll", det, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    scroll:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -PAD - 22, PAD)
    d.scroll = scroll
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)
    d.content = content

    local function bodyWidth()
        local w = content:GetWidth()
        if not w or w < 1 then w = scroll:GetWidth() or 300 end
        return math.max(w, 1)
    end
    d.bodyWidth = bodyWidth

    -- Selected-item icon + name header inside the scroll body.
    local icon = content:CreateTexture(nil, "ARTWORK")
    icon:SetWidth(40); icon:SetHeight(40)
    icon:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    icon:Hide()
    d.icon = icon

    local name = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -2)
    name:SetJustifyH("LEFT"); name:SetWordWrap(true)
    name:SetTextColor(unpack(VS_INK_GOLD))
    d.name = name

    -- Full item details (type, count, etc.) — wraps, no truncation.
    local body = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    body:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -52)
    body:SetJustifyH("LEFT"); body:SetWordWrap(true)
    body:SetTextColor(unpack(VS_INK))
    d.body = body

    -- Static capacity + help block under the item details.
    local helpLbl = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    helpLbl:SetPoint("TOPLEFT", body, "BOTTOMLEFT", 0, -16)
    helpLbl:SetText("Vault & Controls"); helpLbl:SetJustifyH("LEFT")
    helpLbl:SetTextColor(unpack(VS_INK_GOLD))
    d.helpLbl = helpLbl

    local help = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    help:SetPoint("TOPLEFT", helpLbl, "BOTTOMLEFT", 0, -4)
    help:SetJustifyH("LEFT"); help:SetWordWrap(true)
    help:SetTextColor(unpack(VS_INK))
    d.help = help

    -- Resize the wrapping FontStrings + scroll child to the live parchment width.
    local function sizeText()
        local w = bodyWidth()
        name:SetWidth(math.max(w - 48, 1))
        body:SetWidth(w); help:SetWidth(w); helpLbl:SetWidth(w)
    end
    d.sizeText = sizeText
    scroll:SetScript("OnSizeChanged", function(_, w)
        if w and w > 1 then content:SetWidth(w) end
        sizeText()
        if self.RefreshDetail then self:RefreshDetail() end
    end)
    if scroll:GetWidth() and scroll:GetWidth() > 1 then content:SetWidth(scroll:GetWidth()) end

    self.detailWidgets = d
    return d
end

-- Paint the parchment detail for the currently selected slot (or a hint).
function VoidStorageFrame:RefreshDetail()
    local d = self.detailWidgets
    if not d then return end
    d.sizeText()

    local isRealm = VoidStorage_IsRealmTab(self.currentTab or 1)
    d.title:SetText(isRealm and "Realm Bank" or "Spellloom Storage")

    local helpText =
        "Capacity: 72 slots per vault, 10 vaults total.\n" ..
        "Tabs 1-" .. PERSONAL_TABS .. " are Personal (this character only); " ..
        "the rest are Realm vaults shared account-wide by all your characters.\n\n" ..
        "Left-click a slot to view its item here.\n" ..
        "Right-click a stored slot to withdraw the item to your bags.\n" ..
        "Pick a tab on the left to switch vaults."
    d.help:SetText(helpText)

    local slot = self.selectedSlot and self.slots[self.selectedSlot]
    local entry = slot and slot.itemEntry
    if entry then
        local itemName, itemLink, itemQuality, itemLevel, itemMinLevel, itemType,
              itemSubType, itemStackCount, itemEquipLoc, itemTexture = GetItemInfo(entry)
        d.icon:SetTexture(itemTexture or "Interface\\Icons\\INV_Misc_QuestionMark")
        d.icon:Show()
        d.name:SetText(itemName or ("Item #" .. tostring(entry)))
        local lines = {}
        local item = VoidStorageService.voidStorageItems[self.currentTab]
            and VoidStorageService.voidStorageItems[self.currentTab][self.selectedSlot]
        local count = (item and item.count) or 1
        lines[#lines + 1] = "Slot " .. tostring(self.selectedSlot) .. "  |cffffffffx" .. tostring(count) .. "|r"
        if itemType then
            lines[#lines + 1] = "Type: " .. tostring(itemType) ..
                (itemSubType and ("  (" .. tostring(itemSubType) .. ")") or "")
        end
        if itemLevel and itemLevel > 0 then
            lines[#lines + 1] = "Item Level: " .. tostring(itemLevel)
        end
        lines[#lines + 1] = " "
        lines[#lines + 1] = "Right-click this slot in the grid to withdraw it to your bags."
        d.body:SetText(table.concat(lines, "\n"))
    else
        d.icon:Hide()
        d.name:SetText("")
        d.body:SetText("Left-click a stored slot on the left to view its details here.")
    end

    -- Grow the scroll child so the scrollbar can reach the bottom of the help block.
    local top = d.content:GetTop()
    local bottom = d.help:GetBottom()
    if top and bottom then
        d.content:SetHeight(math.max((top - bottom) + 8, 1))
    end
end

function VoidStorageFrame:LoomEmbed(host)
    if LoomHub_GenericEmbed then
        LoomHub_GenericEmbed(self, host, {
            title = self.title,
            close = self.closeButton,
            extra = { self.header, self.bg },
        })
    end
    -- GenericEmbed reparents this frame borderless to fill the host; the hub's
    -- optionsPane/detailPane draw ON TOP of it. Render borderless and clear the
    -- rock background so it doesn't bleed onto the parchment.
    if self.SetBackdrop then self:SetBackdrop(nil) end
    if self.bg then self.bg:Hide() end
    self:SetScale(1)

    local content = _G.LoomHubContent
    local opt = content and content.optionsPane
    local det = content and content.detailPane
    if not (opt and det) then return end

    -- LEFT pane: a scaling carrier holds the tab column + slot grid so the whole
    -- fixed-size grid fits the narrow dark pane. Native grid spans 380x~330 plus a
    -- 32px tab overhang on the right; we reparent the tabs/slots onto the carrier
    -- WITHOUT changing their (already-correct) relative anchors, then scale it.
    local carrier = self.embedCarrier
    if not carrier then
        carrier = CreateFrame("Frame", "VoidStorageEmbedCarrier", opt)
        self.embedCarrier = carrier
    end
    carrier:SetParent(opt)
    carrier:ClearAllPoints()

    local GRID_W, GRID_H = 380, 332   -- 9x8 grid footprint inside the frame
    local TAB_OVERHANG = 34           -- tab column hangs off the right edge
    carrier:SetSize(GRID_W + TAB_OVERHANG, GRID_H)

    -- Reparent the tab buttons + slots onto the carrier, preserving their anchors
    -- relative to VoidStorageFrame by re-pointing them to the carrier with the
    -- same offsets the original loop used.
    for i = 1, self.maxTabs do
        local tab = self.tabs[i]
        tab:SetParent(carrier)
        tab:ClearAllPoints()
        local groupGap = VoidStorage_IsRealmTab(i) and 12 or 0
        tab:SetPoint("TOPRIGHT", carrier, "TOPRIGHT", 0, -(i - 1) * 30 - groupGap)
        tab:Show()
    end
    local SLOT_SIZE, SLOT_SPACING, SLOTS_PER_ROW = 36, 3, 9
    for i = 1, 72 do
        local slot = self.slots[i]
        slot:SetParent(carrier)
        slot:ClearAllPoints()
        local row = math.floor((i - 1) / SLOTS_PER_ROW)
        local col = (i - 1) % SLOTS_PER_ROW
        slot:SetPoint("TOPLEFT", carrier, "TOPLEFT",
            col * (SLOT_SIZE + SLOT_SPACING),
            -row * (SLOT_SIZE + SLOT_SPACING))
        slot:Show()
    end

    -- Scale + center the carrier inside the options pane (below a small inset).
    local INSET = 8
    local optW = opt:GetWidth() or 0
    local optH = opt:GetHeight() or 0
    local scale = 1
    if optW > 0 and optH > 0 then
        scale = math.min((optW - INSET * 2) / (GRID_W + TAB_OVERHANG),
                         (optH - INSET * 2) / GRID_H)
        if scale <= 0 then scale = 1 end
        if scale > 1 then scale = 1 end
    end
    carrier:SetScale(scale)
    carrier:SetPoint("TOP", opt, "TOP", 0, -INSET / scale)
    carrier:Show()

    -- RIGHT pane: build + paint the parchment detail readout.
    local d = VS_BuildDetail(self, det)
    d.title:SetParent(det)
    d.scroll:SetParent(det)

    -- Mirror the normal open path: tell the backend which tab is open and pull
    -- its contents from the server the first time.
    local tab = self.currentTab or 1
    if VoidStorageService and VoidStorageService.SetOpenTab then
        VoidStorageService.SetOpenTab(tab)
    end
    if not self.loadedTabs[tab] and VoidStorageService and VoidStorageService.RequestTab then
        VoidStorageService.RequestTab(tab)
        self.loadedTabs[tab] = true
    end
    self._embedded = true
    if self.UpdateTitle then self:UpdateTitle() end
    if self.UpdateDisplay then self:UpdateDisplay() end
    self:RefreshDetail()
end

function VoidStorageFrame:LoomRestore()
    -- Reparent + Hide() EVERY relocated widget back onto VoidStorageFrame with its
    -- standalone anchors, so nothing lingers over the next hub view. Mirrors the
    -- perks2 restore contract exactly.
    if self._embedded then
        -- Tabs back to their original vertical column on the frame's right edge.
        for i = 1, self.maxTabs do
            local tab = self.tabs[i]
            tab:SetParent(self)
            tab:ClearAllPoints()
            local groupGap = VoidStorage_IsRealmTab(i) and 12 or 0
            tab:SetPoint("TOPRIGHT", self, "TOPRIGHT", 32, -40 - (i - 1) * 30 - groupGap)
            tab:Hide()
        end
        -- Slots back to their original grid on the frame.
        local SLOT_SIZE, SLOT_SPACING, SLOTS_PER_ROW = 36, 3, 9
        for i = 1, 72 do
            local slot = self.slots[i]
            slot:SetParent(self)
            slot:ClearAllPoints()
            local row = math.floor((i - 1) / SLOTS_PER_ROW)
            local col = (i - 1) % SLOTS_PER_ROW
            slot:SetPoint("TOPLEFT", self, "TOPLEFT",
                15 + col * (SLOT_SIZE + SLOT_SPACING),
                -40 - row * (SLOT_SIZE + SLOT_SPACING))
            slot:Hide()
        end
        if self.embedCarrier then
            self.embedCarrier:SetScale(1)
            self.embedCarrier:Hide()
        end
        -- Detail widgets back onto the frame, hidden.
        local d = self.detailWidgets
        if d then
            d.title:SetParent(self); d.title:Hide()
            d.scroll:SetParent(self); d.scroll:Hide()
        end
        if self.bg then self.bg:Show() end
        self.selectedSlot = nil
        self._embedded = false
    end
    self:SetScale(1) -- undo any embed fit-scale before the generic restore
    if LoomHub_GenericRestore then LoomHub_GenericRestore(self) end
end
