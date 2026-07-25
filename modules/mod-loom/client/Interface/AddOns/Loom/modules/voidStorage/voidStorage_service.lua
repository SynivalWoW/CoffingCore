local addonName, addon = ...

VoidStorageService = VoidStorageService or {}
VoidStorageService.debug = false -- set true to re-enable load/request chat prints
VoidStorageService.isUsingVoidStorage = false
VoidStorageService.voidStorageItems = {}
VoidStorageService.currentOpenTab = 0

-- R2-15 Realm Bank split: the UI shows 10 display tabs. Display tabs 1..5 are
-- PERSONAL (per-character void storage; CS 50-52 / SS 100). Display tabs 6..10
-- are REALM (account-wide realm bank; CS 53-55 / SS 105). The Realm Bank server
-- only knows 5 tabs (1..5), so a display tab 6..10 maps to realm tab 1..5.
VoidStorageService.PERSONAL_TABS = 5  -- display tabs 1..5 = Personal
VoidStorageService.REALM_TABS    = 5  -- display tabs 6..10 = Realm

-- True if the given DISPLAY tab routes to the account-wide Realm Bank.
function VoidStorageService.IsRealmTab(displayTab)
    return displayTab and displayTab > VoidStorageService.PERSONAL_TABS
end

-- DISPLAY tab (6..10) -> server-side REALM tab index (1..5).
function VoidStorageService.ToRealmTab(displayTab)
    return displayTab - VoidStorageService.PERSONAL_TABS
end

-- server-side REALM tab index (1..5) -> DISPLAY tab (6..10).
function VoidStorageService.FromRealmTab(realmTab)
    return realmTab + VoidStorageService.PERSONAL_TABS
end

-- Set/clear the currently open tab, routing the using/open opcode to the right
-- subsystem. displayTab 0 = closed: clear whichever subsystem is open. The
-- server resolves later CS 51/54 retrievals against this per-session flag, so
-- the close notification must go to the matching subsystem.
function VoidStorageService.SetOpenTab(displayTab)
    local prev = VoidStorageService.currentOpenTab
    VoidStorageService.currentOpenTab = displayTab
    VoidStorageService.isUsingVoidStorage = (displayTab > 0)

    if displayTab == 0 then
        -- Close: notify whichever subsystem the previously open tab belonged to.
        if VoidStorageService.IsRealmTab(prev) then
            ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_SET_USING_REALM_BANK_TAB, 0)
        else
            ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_SET_USING_VOID_STORAGE, 0)
        end
        return
    end

    if VoidStorageService.IsRealmTab(displayTab) then
        ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_SET_USING_REALM_BANK_TAB,
            VoidStorageService.ToRealmTab(displayTab))
    else
        ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_SET_USING_VOID_STORAGE, displayTab)
    end
end

-- Request the contents of a DISPLAY tab from the correct subsystem.
function VoidStorageService.RequestTab(displayTab)
    if VoidStorageService.IsRealmTab(displayTab) then
        ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_RETRIEVE_REALM_BANK_TAB,
            tostring(VoidStorageService.ToRealmTab(displayTab)))
    else
        ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_RETRIEVE_ITEMS_FROM_TAB,
            tostring(displayTab))
    end
end

-- Retrieve the item at 0-based list position `slotIndex` in the open DISPLAY tab.
function VoidStorageService.RetrieveItem(displayTab, slotIndex)
    if VoidStorageService.IsRealmTab(displayTab) then
        ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_RETRIEVE_REALM_BANK_ITEM, slotIndex)
    else
        ProjectEbonhold.sendToServer(ProjectEbonhold.CS.REQUEST_RETRIEVE_VOID_STORAGE_ITEM, slotIndex)
    end
end

-- Shared snapshot parser. `displayTab` is the UI tab (1..10) the body belongs to;
-- the body format is identical for SS 100 and SS 105:
--   "<tab>;<itemEntry>;<itemCount>;<itemEntry>;<itemCount>;..."
-- (the leading <tab> token is the SUBSYSTEM-LOCAL tab; the caller has already
-- translated it to a display tab).
local function ApplySnapshot(displayTab, body)
    if not displayTab or displayTab < 1 then
        return
    end

    -- Clear/replace this tab's items.
    VoidStorageService.voidStorageItems[displayTab] = {}

    if body and body ~= "" then
        local parts = {strsplit(";", body)}
        -- parts[1] is the subsystem-local tab token (ignored — we key by displayTab).
        for i = 2, #parts, 2 do
            local itemEntry = tonumber(parts[i])
            local itemCount = tonumber(parts[i + 1])
            if itemEntry and itemCount then
                local slotIndex = ((i - 2) / 2) + 1 -- 1-based list position
                VoidStorageService.voidStorageItems[displayTab][slotIndex] = {
                    entry = itemEntry,
                    count = itemCount
                }
            end
        end
    end

    if VoidStorageFrame and VoidStorageFrame.UpdateDisplay then
        VoidStorageFrame:UpdateDisplay()
    end
end

-- Handle PERSONAL void storage content from the server (SS 100).
-- Body: "<personalTab>;itemEntry;itemCount;..." — personalTab is the display tab.
ProjectEbonhold.onEventReceived(ProjectEbonhold.SS.SEND_CONTENT_VOID_STORAGE, function(body)
    if not body or body == "" then
        -- Empty body: clear the current tab if it is a Personal tab.
        local cur = VoidStorageService.currentOpenTab
        if cur > 0 and not VoidStorageService.IsRealmTab(cur) then
            VoidStorageService.voidStorageItems[cur] = {}
        end
        if VoidStorageFrame and VoidStorageFrame.UpdateDisplay then
            VoidStorageFrame:UpdateDisplay()
        end
        return
    end

    local parts = {strsplit(";", body)}
    local tabIndex = tonumber(parts[1])
    if not tabIndex or tabIndex < 1 then
        if VoidStorageService.debug then print("Invalid void tab index received from server") end
        return
    end
    -- Personal tab token IS the display tab (1..5).
    ApplySnapshot(tabIndex, body)
    if VoidStorageService.debug then
        print("Loaded", ((#parts - 1) / 2), "items for personal tab", tabIndex)
    end
end)

-- Handle REALM bank content from the server (SS 105).
-- Body: "<realmTab>;itemEntry;itemCount;..." — realmTab is 1..5, mapped to
-- display tab 6..10.
ProjectEbonhold.onEventReceived(ProjectEbonhold.SS.SEND_CONTENT_REALM_BANK, function(body)
    if not body or body == "" then
        local cur = VoidStorageService.currentOpenTab
        if cur > 0 and VoidStorageService.IsRealmTab(cur) then
            VoidStorageService.voidStorageItems[cur] = {}
        end
        if VoidStorageFrame and VoidStorageFrame.UpdateDisplay then
            VoidStorageFrame:UpdateDisplay()
        end
        return
    end

    local parts = {strsplit(";", body)}
    local realmTab = tonumber(parts[1])
    if not realmTab or realmTab < 1 then
        if VoidStorageService.debug then print("Invalid realm tab index received from server") end
        return
    end
    ApplySnapshot(VoidStorageService.FromRealmTab(realmTab), body)
    if VoidStorageService.debug then
        print("Loaded", ((#parts - 1) / 2), "items for realm tab", realmTab)
    end
end)

-- Realm bank retrieve result (SS 106): "1" | "0,<reason>" — surface failures.
ProjectEbonhold.onEventReceived(ProjectEbonhold.SS.SEND_REALM_BANK_RETRIEVE_RESULT, function(body)
    if not body then return end
    local ok, reason = strsplit(",", body)
    if ok ~= "1" then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff0000[Realm Bank] " ..
            (reason and reason ~= "" and reason or "Retrieve failed") .. "|r")
    end
end)

-- Realm bank deposit result (SS 107): "1,<entry>,<count>,<tab>,<slot>" |
-- "0,<reason>" — GM-only deposit echo.
ProjectEbonhold.onEventReceived(ProjectEbonhold.SS.SEND_REALM_BANK_DEPOSIT_RESULT, function(body)
    if not body then return end
    local ok, reason = strsplit(",", body)
    if ok ~= "1" then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff0000[Realm Bank] " ..
            (reason and reason ~= "" and reason or "Deposit failed") .. "|r")
    end
end)
