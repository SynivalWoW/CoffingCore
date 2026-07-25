-- =====================================================================
-- CoffingQuest_FormBar
-- ---------------------------------------------------------------------
-- Stance-UI parity for CoffingQuest custom shapeshift forms.
--
-- The 3.3.5a client only auto-highlights the stance bar and auto-pages
-- the action bar for the STOCK form range (the form->bonusbar map inside
-- WoW.exe is hardcoded). Our custom forms (100-111) get a stance-bar
-- icon (the client still enumerates them via GetShapeshiftFormInfo), but
-- the engine never marks them "active" and never reports a bonus-bar
-- offset, so:
--   * the active form is not highlighted on the stance bar, and
--   * the action bar never pages to a form-specific layout.
--
-- This addon implements the part that is achievable purely client-side
-- (no exe patch):
--   1. Drives the active-form HIGHLIGHT on the stance bar ourselves from
--      UPDATE_SHAPESHIFT_FORM + GetShapeshiftForm() (the form INDEX),
--      which is reliable for any enumerated form, custom or stock.
--   2. Surfaces a small FORM BAR overlay with the active form's signature
--      abilities for quick access (independent of action-bar paging).
--   3. OPTIONALLY pages the player's main action bar to a per-form page
--      when leaving/entering a custom form, OUT OF COMBAT only
--      (ChangeActionBarPage is protected in combat). In-combat auto-paging
--      for custom forms is NOT possible without an exe byte-patch — see the
--      banner note in DEV docs.
--
-- Everything here is insecure/cosmetic + an out-of-combat page nudge, so a
-- /reload is sufficient; no server change and no exe patch is required for
-- what this addon does.
-- =====================================================================

local ADDON = ...
local _G = getfenv(0)

-- ---------------------------------------------------------------------
-- Custom-form registry.
-- formIndex is resolved at runtime (it is the position in the player's
-- shapeshift bar, which varies); we key everything off the server FORM id
-- (the value GetShapeshiftForm() returns for these custom forms) and match
-- the stance-bar slot by the form spell's name via GetShapeshiftFormInfo.
--
-- formId      : value reported by GetShapeshiftForm() (PLAYER_BYTES2 form byte)
-- name        : display name (matches the apex spell name in Spell.dbc)
-- apexSpell   : the shapeshift apex spell id (cast to enter the form)
-- page        : action-bar page to switch to OUT OF COMBAT (7-10 mirror the
--               stock druid bonus pages so they reuse spellPlacement layouts;
--               nil = do not page)
-- abilities   : signature ability spell ids surfaced on the form bar overlay
-- ---------------------------------------------------------------------
local FORMS = {
    [100] = { name = "Windsaber Form",  apexSpell = 240001, page = 7,
              abilities = { 1822, 1823, 9830, 33745, 5221, 22568 } },          -- feral cat kit (shared via form-ability overrides)
    [101] = { name = "Carnage Form",    apexSpell = 241001, page = 8,
              abilities = { 241002, 241005, 241006, 6807, 779, 33745 } },      -- carnage bleed/frenzy kit
    [102] = { name = "Dire Carnage Form", apexSpell = nil,  page = 9,
              abilities = { 6807, 779, 33745, 5229, 99 } },                    -- bear-derived kit
    [103] = { name = "Gronn Form",      apexSpell = 233010, page = 10,
              abilities = { 233002, 233005, 233007, 233009, 233006 } },        -- gronnwalker kit
    [110] = { name = "Oracle Form",     apexSpell = 224010, page = nil,
              abilities = { } },                                               -- arrakoa healer (uses caster page)
    [111] = { name = "Shade Form",      apexSpell = 235005, page = nil,
              abilities = { } },                                               -- arrakoa shade (uses caster page)
}

-- Set of custom form ids for fast membership tests.
local IS_CUSTOM = {}
for id in pairs(FORMS) do
    if type(id) == "number" and id == math.floor(id) then
        IS_CUSTOM[id] = true
    end
end

local NUM_SHAPESHIFT_SLOTS = 10
local PAGEABLE_LAST = 6  -- pages above this are bonus/stance pages we own out of combat

-- ---------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------
local activeFormId        = 0     -- last seen GetShapeshiftForm()
local highlightSlot       = nil   -- which ShapeshiftButton index we last checked
local pendingPage         = nil   -- page to apply once we leave combat
local formBar                     -- the ability overlay frame (created lazily)
local formButtons         = {}    -- overlay buttons

CoffingQuestFormBarDB = CoffingQuestFormBarDB or {}

-- ---------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------

-- Find the registry entry whose name matches a stance-bar slot name.
local function DefByName(name)
    if not name then return nil end
    for id, def in pairs(FORMS) do
        if type(id) == "number" and id == math.floor(id) and def.name == name then
            return def
        end
    end
    return nil
end

-- Return (def, slotIndex) for the currently active CUSTOM form, or (nil, slot).
-- We do NOT trust a single interpretation of GetShapeshiftForm() for custom
-- forms (the 3.3.5 client's return value for out-of-range form bytes is not
-- guaranteed to be a usable 1..n slot index). Instead we resolve robustly:
--   1. If GetShapeshiftForm() yields a valid slot index that names one of our
--      forms, use it.
--   2. Otherwise scan every slot and pick the one GetShapeshiftFormInfo marks
--      isActive==true. This is the canonical engine signal for "active form"
--      and is what reliably tracks the highlight for any enumerated form.
local function GetActiveCustomForm()
    local fid = GetShapeshiftForm()

    -- Path 1: direct index.
    if fid and fid >= 1 and fid <= NUM_SHAPESHIFT_SLOTS then
        local _, name = GetShapeshiftFormInfo(fid)
        local def = DefByName(name)
        if def then
            return def, fid
        end
    end

    -- Path 2: scan for the active slot.
    for i = 1, NUM_SHAPESHIFT_SLOTS do
        local _, name, isActive = GetShapeshiftFormInfo(i)
        if isActive and name then
            local def = DefByName(name)
            if def then
                return def, i
            end
            -- Active form is a STOCK form (or an unregistered one): not ours.
            return nil, i
        end
    end

    return nil, (fid or 0)
end

-- Resolve the stance-bar slot index whose form name matches def.name.
local function FindFormSlot(def)
    if not def then return nil end
    for i = 1, NUM_SHAPESHIFT_SLOTS do
        local _, name = GetShapeshiftFormInfo(i)
        if name == def.name then
            return i
        end
    end
    return nil
end

-- ---------------------------------------------------------------------
-- Stance-bar highlight
-- Drive the checked state on the stock ShapeshiftButtonN ourselves. This
-- is purely cosmetic (SetChecked on an insecure visual is allowed in
-- combat), so it works whether DragonUI owns the bar or not.
-- ---------------------------------------------------------------------
local function UpdateHighlight()
    local def, idx = GetActiveCustomForm()

    -- Clear any previous custom highlight first.
    if highlightSlot then
        local prev = _G["ShapeshiftButton" .. highlightSlot]
        if prev and prev.SetChecked then prev:SetChecked(false) end
        highlightSlot = nil
    end

    if not def then return end

    -- idx from GetActiveCustomForm is already a validated slot for this form;
    -- fall back to a name scan only if it is somehow missing.
    local slot = idx
    if not slot or slot < 1 or select(2, GetShapeshiftFormInfo(slot)) ~= def.name then
        slot = FindFormSlot(def)
    end
    if not slot then return end

    local btn = _G["ShapeshiftButton" .. slot]
    if btn and btn.SetChecked then
        btn:SetChecked(true)
        highlightSlot = slot
        -- Keep DragonUI's internal "lastSelected" in sync so its own update
        -- pass does not immediately un-check us.
        if _G.ShapeshiftBarFrame then
            _G.ShapeshiftBarFrame.lastSelected = btn:GetID()
        end
    end
end

-- ---------------------------------------------------------------------
-- Highlight re-assert window.
-- Other stance addons (notably DragonUI) also respond to the form-change
-- events and call SetChecked(0) on buttons the ENGINE reports as inactive
-- (which, for our custom forms, is all of them). Event order between
-- addons is not guaranteed, so a single UpdateHighlight() can be undone by
-- their later pass. To win deterministically we re-assert the highlight on
-- OnUpdate for a short window (3.3.5 has no C_Timer). Cheap and self-stops.
-- ---------------------------------------------------------------------
local reassert = CreateFrame("Frame")
local reassertUntil = 0
reassert:Hide()
reassert:SetScript("OnUpdate", function(self, elapsed)
    UpdateHighlight()
    reassertUntil = reassertUntil - elapsed
    if reassertUntil <= 0 then
        self:Hide()  -- window elapsed; stop defending until the next form change
    end
end)

local function KickReassert()
    reassertUntil = 0.6  -- defend the highlight for ~0.6s after a form change
    reassert:Show()
end

-- ---------------------------------------------------------------------
-- Out-of-combat action-bar paging.
-- ChangeActionBarPage() is protected during combat, so we queue the
-- target page and flush it on PLAYER_REGEN_ENABLED. This gives correct
-- paging in the (common) case of shifting out of combat, and a deferred
-- catch-up when combat ends. True in-combat auto-paging for custom forms
-- requires an exe patch and is intentionally NOT attempted here.
-- ---------------------------------------------------------------------
local function ApplyPage(page)
    if InCombatLockdown() then
        pendingPage = page
        return
    end
    if type(ChangeActionBarPage) == "function" then
        -- Only touch the page when it actually differs, to avoid stomping
        -- the user's manual bar selection.
        local cur = GetActionBarPage and GetActionBarPage() or 1
        if cur ~= page then
            ChangeActionBarPage(page)
        end
    end
    pendingPage = nil
end

local function UpdatePaging(def, prevDef)
    if not CoffingQuestFormBarDB.paging then return end  -- opt-in (off by default)

    if def and def.page then
        ApplyPage(def.page)
    elseif prevDef and not def then
        -- Left a custom form -> return to page 1 (or the form the engine
        -- itself now reports, which we leave alone if it is a stock one).
        local engineForm = GetShapeshiftForm()
        if not engineForm or engineForm == 0 then
            ApplyPage(1)
        end
    end
end

-- ---------------------------------------------------------------------
-- Form ability overlay
-- A compact row of secure action buttons surfacing the active form's
-- signature abilities. Buttons are created out of combat; their spell
-- attribute is set out of combat only. The overlay simply hides in
-- combat-locked situations where it cannot be (re)configured.
-- ---------------------------------------------------------------------
local function EnsureFormBar()
    if formBar then return formBar end

    formBar = CreateFrame("Frame", "CoffingQuestFormBar", UIParent)
    formBar:SetSize(10, 36)
    formBar:SetFrameStrata("MEDIUM")
    -- Default anchor: just above the stock stance bar area / bottom-left.
    local pos = CoffingQuestFormBarDB.pos
    if pos then
        formBar:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
    else
        formBar:SetPoint("BOTTOM", UIParent, "BOTTOM", -260, 140)
    end

    formBar:SetMovable(true)
    formBar:EnableMouse(true)
    formBar:RegisterForDrag("LeftButton")
    formBar:SetScript("OnDragStart", function(self)
        if IsShiftKeyDown() then self:StartMoving() end
    end)
    formBar:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        CoffingQuestFormBarDB.pos = { point = point, relPoint = relPoint, x = x, y = y }
    end)

    formBar:Hide()
    return formBar
end

-- (Re)build the overlay buttons for a given form. Out-of-combat only.
local function BuildFormBar(def)
    EnsureFormBar()

    if InCombatLockdown() then
        -- Cannot reconfigure secure buttons now; defer until regen.
        return
    end

    local abilities = (def and def.abilities) or {}
    local size, gap = 32, 4
    local shown = 0

    for i = 1, #abilities do
        local spellId = abilities[i]
        local btn = formButtons[i]
        if not btn then
            btn = CreateFrame("CheckButton", "CoffingQuestFormBarButton" .. i, formBar,
                "SecureActionButtonTemplate, ActionButtonTemplate")
            btn:SetSize(size, size)
            btn:RegisterForClicks("AnyUp")
            btn:SetAttribute("type", "spell")
            formButtons[i] = btn
        end

        local name = GetSpellInfo(spellId)
        if name then
            btn:SetAttribute("spell", name)
            local _, _, icon = GetSpellInfo(spellId)
            local tex = _G[btn:GetName() .. "Icon"]
            if tex and icon then tex:SetTexture(icon) end
            btn:ClearAllPoints()
            btn:SetPoint("LEFT", formBar, "LEFT", (i - 1) * (size + gap), 0)
            btn:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                -- 3.3.5a: SetSpellByID does not exist; use the spell hyperlink.
                GameTooltip:SetHyperlink("spell:" .. spellId)
                GameTooltip:Show()
            end)
            btn:SetScript("OnLeave", GameTooltip_Hide)
            btn:Show()
            shown = shown + 1
        elseif btn then
            btn:Hide()
        end
    end

    -- Hide any leftover buttons from a previous (larger) form.
    for i = #abilities + 1, #formButtons do
        if formButtons[i] then formButtons[i]:Hide() end
    end

    if shown > 0 then
        formBar:SetWidth(shown * size + (shown - 1) * gap)
        if CoffingQuestFormBarDB.showBar ~= false then
            formBar:Show()
        end
    else
        formBar:Hide()
    end
end

local function HideFormBar()
    if formBar then formBar:Hide() end
end

-- ---------------------------------------------------------------------
-- Central refresh
-- ---------------------------------------------------------------------
local lastDef = nil
local function Refresh()
    local def = GetActiveCustomForm()

    UpdateHighlight()
    KickReassert()          -- defend the highlight against competing stance addons
    UpdatePaging(def, lastDef)

    if def then
        BuildFormBar(def)
    else
        HideFormBar()
    end

    lastDef = def
end

-- ---------------------------------------------------------------------
-- Slash command
-- ---------------------------------------------------------------------
SLASH_CQFORMBAR1 = "/formbar"
SlashCmdList["CQFORMBAR"] = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "paging on" then
        CoffingQuestFormBarDB.paging = true
        print("|cff8cffb9FormBar|r: out-of-combat action-bar paging ENABLED.")
    elseif msg == "paging off" then
        CoffingQuestFormBarDB.paging = false
        print("|cff8cffb9FormBar|r: action-bar paging DISABLED.")
    elseif msg == "bar on" then
        CoffingQuestFormBarDB.showBar = true
        Refresh()
        print("|cff8cffb9FormBar|r: ability bar shown when in a custom form.")
    elseif msg == "bar off" then
        CoffingQuestFormBarDB.showBar = false
        HideFormBar()
        print("|cff8cffb9FormBar|r: ability bar hidden.")
    else
        print("|cff8cffb9CoffingQuest FormBar|r")
        print("  Active custom form is highlighted on the stance bar automatically.")
        print("  /formbar bar on|off       - toggle the form ability overlay")
        print("  /formbar paging on|off    - toggle out-of-combat action-bar paging")
        print("  Shift-drag the ability bar to reposition it.")
        print("  Note: in-combat auto-paging for custom forms needs an exe patch.")
    end
end

-- ---------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("UPDATE_SHAPESHIFT_FORM")    -- active form changed (the key event)
f:RegisterEvent("UPDATE_SHAPESHIFT_FORMS")   -- the set of available forms changed
f:RegisterEvent("UPDATE_SHAPESHIFT_USABLE")
f:RegisterEvent("PLAYER_REGEN_ENABLED")      -- combat ended: flush deferred work
f:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_REGEN_ENABLED" then
        -- Flush a deferred page change and (re)build the secure overlay now
        -- that we are out of combat.
        if pendingPage then
            ApplyPage(pendingPage)
        end
        local def = GetActiveCustomForm()
        if def then BuildFormBar(def) else HideFormBar() end
        UpdateHighlight()
        return
    end
    Refresh()
end)
