-- =====================================================================
--  Coexistence with CoffingQuest_Stronghold (the canonical owner of the
--  guild-stronghold system on this realm).
--
--  CoffingQuest_Stronghold already provides a dedicated minimap button
--  ("CoffingQuestStrongholdButton") that opens the full Stronghold panel
--  (treasury / upgrades / expeditions / perks via the LoomNet protocol).
--  Two minimap buttons for the same system at nearly the same arc
--  (Stronghold defaults to angle 200, this one to 210) overlap and look
--  like a bug.
--
--  Resolution: this Helper NO LONGER creates its own minimap button by
--  default. The Helper remains a lightweight chat-driven companion
--  (quick teleport / AoE-loot toggle / status readout) reachable via
--  /gvillage (or /gvh). Players who specifically want the old standalone
--  Helper button back can opt in with /gvh button.
--
--  GVH_CreateMinimapButton_Impl below is the original button builder,
--  preserved verbatim so the opt-in path still works.
-- =====================================================================

local RADIUS = 82

local function GVH_UpdateMinimapPosition(btn)
    GuildVillageDB.mini = GuildVillageDB.mini or {}
    local angle = GuildVillageDB.mini.angle or 210
    local x = math.cos(math.rad(angle)) * RADIUS
    local y = math.sin(math.rad(angle)) * RADIUS
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function GVH_CreateMinimapButton_Impl()
    if GuildVillageMinimapButton then
        GVH_UpdateMinimapPosition(GuildVillageMinimapButton)
        GuildVillageMinimapButton:Show()
        return
    end

    local btn = CreateFrame("Button", "GuildVillageMinimapButton", Minimap)
    btn:SetSize(32, 32)
    btn:SetFrameStrata("LOW")
    btn:SetFrameLevel(8)
    btn:EnableMouse(true)

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\AddOns\\GuildVillageHelper\\Textures\\border")
    border:SetSize(32, 32)
    border:SetPoint("CENTER")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("CENTER", 0, -1)
    icon:SetSize(20, 20)
    icon:SetTexture("Interface\\AddOns\\GuildVillageHelper\\Textures\\gv_icon")

    -- Tooltip (cs/en)
    local function GVH_Minimap_L(cs, en)
        local lang = "cs"
        if GuildVillageDB and (GuildVillageDB.language == "cs" or GuildVillageDB.language == "en") then
            lang = GuildVillageDB.language
        end
        if lang == "en" then return en else return cs end
    end

    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(GVH_Minimap_L("Guild Village Helper", "Guild Village Helper"), 1, 1, 1)
        GameTooltip:AddLine(GVH_Minimap_L("Levý klik: otevřít/zavřít panel", "Left click: open/close panel"), 0.8, 0.8, 0.8)
        GameTooltip:AddLine(GVH_Minimap_L("Pravý klik: teleport do vesnice", "Right click: teleport to village"), 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Kliky
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
        SendChatMessage(".v tp", "SAY")
    else
        if GuildVillageFrame:IsShown() then
            GuildVillageFrame:Hide()
        else
            GuildVillageFrame:Show()

            if GuildVillage_RequestStatus then
                GuildVillage_RequestStatus()
            end
        end
    end
end)


    btn:RegisterForDrag("LeftButton")
    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function(self)
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = UIParent:GetEffectiveScale()
            cx, cy = cx/scale, cy/scale
            local angle = math.deg(math.atan2(cy - my, cx - mx))
            if angle < 0 then angle = angle + 360 end
            GuildVillageDB.mini = GuildVillageDB.mini or {}
            GuildVillageDB.mini.angle = angle
            GVH_UpdateMinimapPosition(self)
        end)
    end)
    btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

    GVH_UpdateMinimapPosition(btn)
end

-- Public, idempotent wrapper kept under the original name for backward
-- compatibility (anything that referenced GuildVillage_CreateMinimapButton
-- still works). It now ONLY builds the button when the player has opted in
-- via GuildVillageDB.showMinimapButton (default: off, because
-- CoffingQuest_Stronghold owns the canonical minimap button on this realm).
function GuildVillage_CreateMinimapButton()
    GVH_CreateMinimapButton_Impl()
end

-- Toggle used by `/gvh button`. Shows or hides the optional Helper button.
function GuildVillage_ToggleMinimapButton()
    GuildVillageDB = GuildVillageDB or {}
    GuildVillageDB.showMinimapButton = not GuildVillageDB.showMinimapButton
    if GuildVillageDB.showMinimapButton then
        GVH_CreateMinimapButton_Impl()
        if GuildVillageMinimapButton then GuildVillageMinimapButton:Show() end
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[GuildVillageHelper]|r minimap button shown (/gvh button to hide).")
    else
        if GuildVillageMinimapButton then GuildVillageMinimapButton:Hide() end
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[GuildVillageHelper]|r minimap button hidden. Use /gvillage, or the Stronghold minimap button.")
    end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(_, _, name)
    if name == "GuildVillageHelper" then
        -- Do NOT auto-create the Helper's own minimap button: the
        -- CoffingQuest_Stronghold addon already provides the canonical
        -- stronghold minimap button, and two buttons at the same arc collide.
        -- Only (re)build it if the player previously opted in.
        if GuildVillageDB and GuildVillageDB.showMinimapButton then
            GVH_CreateMinimapButton_Impl()
        end
    end
end)
