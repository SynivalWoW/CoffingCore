--[[ CoffingQuest Hub Launcher
     A small movable panel with one icon+label button per Loom Hub top-level
     category (Progression / Trials / Collections / Account). Clicking a button
     opens the Loom Hub straight to that category's first system. Drag the panel
     to reposition; the position is saved account-wide. Works with or without
     DragonUI (it's a standalone movable frame, no DragonUI dependency).

     Toggle with /hublauncher (or /loomlauncher). A header close button hides it;
     the slash re-shows it.
]]

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }

-- Gold (ffc94a) for labels.
local GOLD_R, GOLD_G, GOLD_B = 1.0, 0.788, 0.290

-- One entry per Loom Hub category, in CATEGORY_ORDER. Icons are stock 3.3.5.
local CATEGORIES = {
    { cat = "Progression", icon = "Interface\\Icons\\INV_Enchant_EssenceMagicLarge",
      tip = "Worldsoul, Talents, Ascendance, Advancement" },
    { cat = "Trials",      icon = "Interface\\Icons\\Spell_Fire_FelFlameStrike",
      tip = "Torment, Tower of Souls, Ser Coffington's Realm, Mythic+, Challenges, Objectives" },
    { cat = "Collections", icon = "Interface\\Icons\\INV_Misc_Gem_Diamond_02",
      tip = "Wardrobe, Enchants, Mounts" },
    { cat = "Account",     icon = "Interface\\Icons\\INV_Misc_Coin_01",
      tip = "Prestige, Professions, Build Creator, Void Storage, Resource Bank" },
}

local BTN_W, BTN_H, GAP, HEADER_H, MARGIN = 168, 30, 6, 24, 8
local frame

-- ── AD-21: per-category dropdowns ─────────────────────────────────────────────
-- Each category button drops a menu of that category's systems, read live from
-- the Loom Hub SYSTEMS registry (LoomHub_GetSystems) — filtered by cat, skipping
-- 'soon' stubs — so the registry is never duplicated here. Picking an entry opens
-- that system directly via LoomHub_Show(label). Uses EasyMenu (UIDropDownMenu
-- under the hood), which is 3.3.5-safe.
local dropdown   -- shared hidden UIDropDownMenu host (created lazily)

local function BuildCategoryMenu(cat)
    local menu = {
        { text = cat, isTitle = true, notCheckable = true },
    }
    local systems = type(LoomHub_GetSystems) == "function" and LoomHub_GetSystems() or nil
    if type(systems) == "table" then
        for _, s in ipairs(systems) do
            if s.cat == cat and not s.soon then
                local label = s.label
                menu[#menu + 1] = {
                    text = label,
                    notCheckable = true,
                    func = function()
                        if type(LoomHub_Show) == "function" then
                            LoomHub_Show(label)               -- open hub + jump to system
                        elseif type(LoomHub_ShowCategory) == "function" then
                            LoomHub_ShowCategory(cat)
                        end
                    end,
                }
            end
        end
    end
    if #menu == 1 then
        -- Registry not loaded (LoomHub absent) — degrade to a single "open" entry.
        menu[#menu + 1] = {
            text = "Open " .. cat,
            notCheckable = true,
            func = function()
                if type(LoomHub_ShowCategory) == "function" then LoomHub_ShowCategory(cat)
                elseif type(LoomHub_Toggle) == "function" then LoomHub_Toggle() end
            end,
        }
    end
    return menu
end

local function ToggleCategoryDropdown(button, cat)
    if not dropdown then
        dropdown = CreateFrame("Frame", "CoffingQuestHubLauncherDropDown", UIParent, "UIDropDownMenuTemplate")
    end
    -- Re-open on the same button closes it (toggle behaviour).
    if UIDROPDOWNMENU_OPEN_MENU == dropdown and DropDownList1 and DropDownList1:IsShown()
       and dropdown._openButton == button then
        if type(CloseDropDownMenus) == "function" then CloseDropDownMenus() end
        dropdown._openButton = nil
        return
    end
    dropdown._openButton = button
    EasyMenu(BuildCategoryMenu(cat), dropdown, button, 0, 0, "MENU")
end

-- ── position persistence (account-wide) ──────────────────────────────────────
local function SavePosition()
    if not frame then return end
    local point, _, relPoint, x, y = frame:GetPoint(1)
    CoffingQuestHubLauncherDB = CoffingQuestHubLauncherDB or {}
    local db = CoffingQuestHubLauncherDB
    db.point, db.relPoint, db.x, db.y = point, relPoint, x, y
end

local function RestorePosition()
    if not frame then return end
    local db = CoffingQuestHubLauncherDB
    frame:ClearAllPoints()
    if db and db.point then
        frame:SetPoint(db.point, UIParent, db.relPoint or db.point, db.x or 0, db.y or 0)
    else
        frame:SetPoint("RIGHT", UIParent, "RIGHT", -24, 80)   -- sensible default
    end
end

-- ── a styled icon+label button ───────────────────────────────────────────────
local function StyledButton(parent, def)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(BTN_W, BTN_H)

    if b.SetBackdrop then
        b:SetBackdrop({
            bgFile   = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12,
            insets   = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        b:SetBackdropColor(0.08, 0.09, 0.12, 0.92)
        b:SetBackdropBorderColor(0.50, 0.42, 0.18, 0.85)
    end

    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(BTN_H - 8, BTN_H - 8)
    icon:SetPoint("LEFT", 5, 0)
    icon:SetTexture(def.icon)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("LEFT", icon, "RIGHT", 8, 0)
    fs:SetPoint("RIGHT", -6, 0)
    fs:SetJustifyH("LEFT")
    fs:SetText(def.cat)
    fs:SetTextColor(GOLD_R, GOLD_G, GOLD_B)

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b)
    hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD")
    hl:SetAlpha(0.45)

    -- Left-click drops the category's system menu (AD-21); right-click is the old
    -- shortcut that opens the category's first system directly.
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, mouseButton)
        if mouseButton == "RightButton" then
            if type(LoomHub_ShowCategory) == "function" then
                LoomHub_ShowCategory(def.cat)
            elseif type(LoomHub_Toggle) == "function" then
                LoomHub_Toggle()   -- fallback: just open the hub
            end
        else
            ToggleCategoryDropdown(self, def.cat)
        end
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(def.cat, GOLD_R, GOLD_G, GOLD_B)
        GameTooltip:AddLine(def.tip, 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("Left-click: list systems  \194\183  Right-click: open", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

-- ── build the panel ───────────────────────────────────────────────────────────
local function Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "CoffingQuestHubLauncher", UIParent)
    local totalH = HEADER_H + #CATEGORIES * (BTN_H + GAP) - GAP + MARGIN
    frame:SetSize(BTN_W + MARGIN * 2, totalH)
    frame:SetFrameStrata("MEDIUM")
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePosition() end)

    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
    end

    -- AD-12: subtle 3-logo crossfade watermark, STRETCHED to fill the mini panel
    -- (drawn on BORDER, above the dialog background but below the title/buttons).
    -- Kept at a low alpha so the category buttons stay perfectly readable. Reuses
    -- the Torment logo assets (always loaded alongside this panel) via the shared
    -- LoomCQ helper in !LoomShim. AD-21's dropdowns are button click behaviour and
    -- live entirely above this layer, so the two features never interfere.
    if LoomCQ and LoomCQ.InstallLogoCrossfade then
        LoomCQ.InstallLogoCrossfade(frame, {
            logos = {
                "Interface\\AddOns\\CoffingQuest_Torment\\assets\\logo2",
                "Interface\\AddOns\\CoffingQuest_Torment\\assets\\logo",
                "Interface\\AddOns\\CoffingQuest_Torment\\assets\\logo3",
            },
            alpha = 0.20, hold = 5.0, fade = 1.0, layer = "BORDER", inset = 6,
        })
    end

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("TOP", 0, -7)
    title:SetText("|cff" .. P.hexGold .. "Loom|r |cff" .. P.hexMuted .. "Hub|r")

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetScale(0.75)
    close:SetPoint("TOPRIGHT", 4, 4)
    close:SetScript("OnClick", function()
        frame:Hide()
        CoffingQuestHubLauncherDB = CoffingQuestHubLauncherDB or {}
        CoffingQuestHubLauncherDB.hidden = true
    end)

    local y = -HEADER_H
    for _, def in ipairs(CATEGORIES) do
        local b = StyledButton(frame, def)
        b:SetPoint("TOP", frame, "TOP", 0, y)
        y = y - (BTN_H + GAP)
    end
    return frame
end

-- ── boot (after SavedVariables load) ──────────────────────────────────────────
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    Build()
    RestorePosition()
    if CoffingQuestHubLauncherDB and CoffingQuestHubLauncherDB.hidden then
        frame:Hide()
    else
        frame:Show()
    end
end)

-- ── public toggle + slash ─────────────────────────────────────────────────────
function CoffingQuest_ToggleHubLauncher()
    Build()
    RestorePosition()
    CoffingQuestHubLauncherDB = CoffingQuestHubLauncherDB or {}
    if frame:IsShown() then
        frame:Hide(); CoffingQuestHubLauncherDB.hidden = true
    else
        frame:Show(); CoffingQuestHubLauncherDB.hidden = false
    end
end
SLASH_HUBLAUNCHER1 = "/hublauncher"
SLASH_HUBLAUNCHER2 = "/loomlauncher"
SlashCmdList["HUBLAUNCHER"] = CoffingQuest_ToggleHubLauncher

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Hub Launcher|r loaded \226\128\148 /hublauncher to toggle")
