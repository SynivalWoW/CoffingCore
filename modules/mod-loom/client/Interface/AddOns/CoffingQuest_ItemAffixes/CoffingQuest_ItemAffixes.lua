--[[ CoffingQuest — Item Affixes (tooltip display)
     Shows the server-rolled prefix/suffix + tier on looted gear. mod-loom-loot
     pushes one message per affixed item, keyed by its client tooltip slot.
       CS 316 REQUEST_ITEM_AFFIX_LABELS  (body ignored)
       SS 515 SEND_ITEM_AFFIX_LABELS     body "<slotKey>\t<tier>\t<label>"
     slotKey: "I<n>"     = equipped  (SetInventoryItem("player", n), n = 1..19)
              "<bag>_<n>" = bags      (SetBagItem(bag, n); bag 0 = backpack)
     The label is the full composed item name, already tier-coloured by the server.
]]

local PREFIX = "AAM0x9"
local CS_REQ = 316
local SS_LBL = 515

local labels = {}   -- slotKey -> composed label
local tiers  = {}   -- slotKey -> tier index (1-based wire value)

-- HeroicFlags-style rarity line per custom tier (mirrors mod_loom_loot.cpp
-- LOOM_TIER_NAMES/COLORS; tier 1 "Normal" renders no line). The line replaces
-- the stock green "Heroic" template line when the item has one, else appends.
local TIER_LINES = {
    [2] = "|cff1eff00Heroic|r",
    [3] = "|cffFF4500Mythic|r",
    [4] = "|cffFFD700Ascended|r",
    [5] = "|cffD400FFLuminant|r",
    [6] = "|cffFF4500Ramza's |cffD400FFLuminant|r",
}

local function Request()
    wipe(labels)
    wipe(tiers)
    SendAddonMessage(PREFIX, tostring(CS_REQ) .. "\t", "WHISPER", UnitName("player"))
end

-- ── request coalescing (inventory events fire in bursts) ─────────────────────
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
f:RegisterEvent("CHAT_MSG_ADDON")

local dirty, since = false, 0
f:SetScript("OnUpdate", function(_, elapsed)
    since = since + elapsed
    if dirty and since >= 0.5 then
        dirty, since = false, 0
        Request()
    end
end)

f:SetScript("OnEvent", function(_, event, a1, a2)
    if event == "CHAT_MSG_ADDON" then
        if a1 ~= PREFIX or not a2 then return end
        local op, body = strsplit("\t", a2, 2)
        if tonumber(op) ~= SS_LBL or not body then return end
        local key, tier, label = strsplit("\t", body, 3)
        if key and label and label ~= "" then
            labels[key] = label
            tiers[key] = tonumber(tier)
        end
    else
        dirty = true   -- the throttled OnUpdate issues the actual request
    end
end)

-- ── tooltip hooks: rewrite the name line with the affixed, tier-coloured label
--    + render a rarity ribbon for the custom tier, placed ABOVE the "Soulbound"
--      line (IG-2). The ribbon is inserted just above Soulbound (or, when the
--      item has no bind line, made line 2 directly under the item name — which
--      also sits above Soulbound). Refreshes dedupe instead of double-inserting.
local function IsSoulboundText(txt)
    if not txt then return false end
    -- Match the stock bind line (+ the historical "Souldbound" typo) regardless
    -- of any embedded colour codes.
    txt = txt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return txt == "Soulbound" or txt == "Souldbound"
end

local function ApplyLabel(tooltip, key)
    local label = labels[key]
    if not label then return end
    local name = tooltip:GetName()
    local fs = _G[name .. "TextLeft1"]
    if fs then fs:SetText(label) end

    local tierText = TIER_LINES[tiers[key] or 0]
    if not tierText then
        -- The composed label can be longer than the name the stock layout
        -- measured; re-Show() so the tooltip re-measures width (R2-22).
        tooltip:Show()
        return
    end

    -- Locate the Soulbound line; the ribbon goes immediately above it. With no
    -- bind line, insert at line 2 (right under the name). A "Heroic" stock
    -- template line counts as an already-present ribbon slot we overwrite.
    local n = tooltip:NumLines()
    local soulIdx, heroicIdx
    for i = 2, n do
        local txt = _G[name .. "TextLeft" .. i]
        txt = txt and txt:GetText()
        if not soulIdx and IsSoulboundText(txt) then soulIdx = i end
        if not heroicIdx and txt == "Heroic" then heroicIdx = i end
    end

    -- Dedupe: if the ribbon already sits in its intended slot (refresh), stop.
    local insertAt = soulIdx or 2
    local prevLine = _G[name .. "TextLeft" .. (insertAt - 1)]
    if prevLine and prevLine:GetText() == tierText then
        tooltip:Show(); return
    end
    -- Overwrite a stock "Heroic" template line in place when present (keeps the
    -- line count stable and avoids a duplicate ribbon).
    if heroicIdx then
        local line = _G[name .. "TextLeft" .. heroicIdx]
        if line then line:SetText(tierText); tooltip:Show(); return end
    end

    -- Grow the tooltip by one line, then shift every Left/Right row from the
    -- bottom down to the insert point, freeing `insertAt` for the ribbon. This
    -- renders the tier line ABOVE Soulbound rather than appended at the bottom.
    -- The new line is added WRAP-ENABLED (R2-22): the shifted bottom row is
    -- usually a long green wrapped "Equip:" suffix line, and landing it on a
    -- no-wrap line clipped it at the tooltip edge.
    tooltip:AddLine(" ", 1, 1, 1, true)
    for i = tooltip:NumLines(), insertAt + 1, -1 do
        local dstL, srcL = _G[name .. "TextLeft" .. i], _G[name .. "TextLeft" .. (i - 1)]
        if dstL and srcL then
            dstL:SetText(srcL:GetText())
            local r, g, b = srcL:GetTextColor()
            dstL:SetTextColor(r, g, b)
            -- Carry the wrap flag along with the text so every long line keeps
            -- wrapping after the shift (guarded: API may be absent on 3.3.5).
            if dstL.SetWordWrap then
                local getWrap = srcL.CanWordWrap or srcL.GetWordWrap
                if getWrap then dstL:SetWordWrap(getWrap(srcL) and true or false) end
            end
        end
        local dstR, srcR = _G[name .. "TextRight" .. i], _G[name .. "TextRight" .. (i - 1)]
        if dstR and srcR then
            local rt = srcR:GetText()
            if rt and rt ~= "" then
                dstR:SetText(rt)
                local r, g, b = srcR:GetTextColor()
                dstR:SetTextColor(r, g, b)
                dstR:Show()
            else
                dstR:SetText(""); dstR:Hide()
            end
        end
    end
    local ribbon = _G[name .. "TextLeft" .. insertAt]
    if ribbon then
        ribbon:SetText(tierText)
        ribbon:Show()
        local rR = _G[name .. "TextRight" .. insertAt]
        if rR then rR:SetText(""); rR:Hide() end
    end
    tooltip:Show()
end

hooksecurefunc(GameTooltip, "SetBagItem", function(self, bag, slot)
    ApplyLabel(self, tostring(bag) .. "_" .. tostring(slot))
end)

hooksecurefunc(GameTooltip, "SetInventoryItem", function(self, unit, slot)
    if unit == "player" and slot and slot <= 19 then
        ApplyLabel(self, "I" .. tostring(slot))
    end
end)
