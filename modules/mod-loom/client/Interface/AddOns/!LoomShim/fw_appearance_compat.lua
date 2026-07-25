--[[ !LoomShim/fw_appearance_compat.lua  (SLICE 4 — "compat")

     STRINGS + POPUPS + HOST + ENGINE STUBS for the bundled Ascension
     Ascension_AppearanceUI addon, retargeted to a stock 3.3.5a (WotLK 12340)
     Lua 5.1 client.

     Everything in here is GUARDED so a real client global (or an earlier slice's
     definition) always wins:  `X = X or default`  for values, and
     `if not rawget(_G, "X") then ... end` for things we only create when absent.

     Source of truth for what must exist = what the AppearanceUI *.xml + *.lua
     actually reference (grepped):
       - Ascension_AppearanceUI/AppearanceTemplates.xml
       - Ascension_AppearanceUI/AppearanceUI.xml
       - Ascension_AppearanceUI/Appearance*Mixin.lua  +  AppearanceUI.lua

     What this slice does NOT own (provided by other slices / collections.lua):
       AppearanceUtil.*, ItemQueryListener, Item:CreateFromID, ModelMixin,
       SetParentArray, GetInventoryItemTrueID, TextureUtil, HelpTip, the
       C_Appearance / C_AppearanceCollection / C_AppearanceOutfit data backend,
       and the heavy XML stand-in templates (RaisedPortraitFrame, SearchBox, etc.).
]]

local _G = _G

-- ===========================================================================
-- 1) ColorMixin  — a ColorMixin-like object with :GetRGB()/:GetRGBA()/
--    :WrapTextInColorCode()/:WrapText()/:GenerateHexColor().
--    The AppearanceUI calls these methods on LINK_COLOR, the *_FONT_COLOR
--    globals, the TRANSMOG_* color globals and on every ITEM_QUALITY_COLORS[*]
--    entry. Stock 3.3.5 ships those as plain {r,g,b} tables with NO methods, so
--    we (re)wrap them below.
-- ===========================================================================

if not _G.ColorMixin then
    _G.ColorMixin = {}
end
local ColorMixin = _G.ColorMixin

function ColorMixin:OnLoad(r, g, b, a)
    self:SetRGBA(r, g, b, a)
end

function ColorMixin:SetRGBA(r, g, b, a)
    self.r = r
    self.g = g
    self.b = b
    self.a = a
end

function ColorMixin:SetRGB(r, g, b)
    self:SetRGBA(r, g, b, nil)
end

function ColorMixin:GetRGB()
    return self.r, self.g, self.b
end

function ColorMixin:GetRGBA()
    return self.r, self.g, self.b, self.a
end

-- 0-255 integer form (some retail callers expect it; harmless extra)
function ColorMixin:GetRGBAAsBytes()
    local function b255(v) return math.floor(((v or 0) * 255) + 0.5) end
    return b255(self.r), b255(self.g), b255(self.b), b255(self.a ~= nil and self.a or 1)
end

function ColorMixin:GenerateHexColor()
    local r, g, b, a = self:GetRGBAAsBytes()
    return string.format("%02x%02x%02x%02x", a, r, g, b)
end

function ColorMixin:GenerateHexColorMarkup()
    return "|c" .. self:GenerateHexColor()
end

function ColorMixin:WrapTextInColorCode(text)
    return self:GenerateHexColorMarkup() .. tostring(text) .. "|r"
end

-- The slot-button tooltip uses :WrapText(); alias it onto the same impl.
function ColorMixin:WrapText(text)
    return self:WrapTextInColorCode(text)
end

function ColorMixin:IsEqualTo(other)
    return other ~= nil
        and self.r == other.r and self.g == other.g
        and self.b == other.b and self.a == other.a
end

if not _G.CreateColor then
    function _G.CreateColor(r, g, b, a)
        local c = setmetatable({}, { __index = ColorMixin })
        c:OnLoad(r, g, b, a)
        return c
    end
end
local CreateColor = _G.CreateColor

-- Re-wrap a plain {r,g,b[,a]} table into a ColorMixin-backed object IN PLACE so
-- existing references keep working AND gain the methods. If the table already
-- responds to :GetRGB (real client object or earlier slice), leave it alone.
local function ensureColor(name, dr, dg, db, da)
    local c = rawget(_G, name)
    if type(c) == "table" and type(c.GetRGB) == "function" then
        return c                                   -- already a proper color object
    end
    if type(c) == "table" then
        -- preserve any pre-existing r/g/b that stock 3.3.5 set
        c.r = c.r or dr
        c.g = c.g or dg
        c.b = c.b or db
        if c.a == nil then c.a = da end
        return setmetatable(c, { __index = ColorMixin })
    end
    c = CreateColor(dr, dg, db, da)
    _G[name] = c
    return c
end

-- Stock 3.3.5 font-color globals (plain tables) → upgraded to color objects.
ensureColor("HIGHLIGHT_FONT_COLOR", 1.0, 1.0, 1.0, 1.0)
ensureColor("NORMAL_FONT_COLOR",    1.0, 0.82, 0.0, 1.0)
ensureColor("GREEN_FONT_COLOR",     0.1, 1.0, 0.1, 1.0)
ensureColor("RED_FONT_COLOR",       1.0, 0.1, 0.1, 1.0)
ensureColor("GRAY_FONT_COLOR",      0.5, 0.5, 0.5, 1.0)

-- Wardrobe-specific color globals the AppearanceUI reads directly.
ensureColor("TRANSMOG_UNLOCK_COLOR",          0.0, 1.0, 0.0, 1.0)
ensureColor("APPEARANCE_NOT_COLLECTED_COLOR", 1.0, 0.0, 0.0, 1.0)

-- LINK_COLOR: a copyable-web-link color (the addon does LINK_COLOR:GetRGB() and
-- LINK_COLOR:WrapTextInColorCode(...)). Bright blue, retail-ish.
if type(rawget(_G, "LINK_COLOR")) ~= "table" or type(LINK_COLOR.GetRGB) ~= "function" then
    _G.LINK_COLOR = ensureColor("LINK_COLOR", 0.4, 0.75, 1.0, 1.0)
end

-- ITEM_QUALITY_COLORS[*]:GetRGB()/:WrapText(). Stock 3.3.5 keys are 0..7 with
-- plain {r,g,b,hex}. We upgrade each present entry in place. Enum.ItemQuality.Vanity
-- (used for non-item displays) may point past index 7 — add a safe fallback there.
do
    local iqc = rawget(_G, "ITEM_QUALITY_COLORS")
    if type(iqc) == "table" then
        for k, v in pairs(iqc) do
            if type(v) == "table" and type(v.GetRGB) ~= "function" then
                setmetatable(v, { __index = ColorMixin })
                if v.a == nil then v.a = 1.0 end
            end
        end
        -- Enum.ItemQuality.Vanity index (if Enum is up) — guarantee a colored entry.
        local vanity = (rawget(_G, "Enum") and Enum.ItemQuality and Enum.ItemQuality.Vanity)
        if vanity ~= nil and iqc[vanity] == nil then
            iqc[vanity] = CreateColor(1.0, 0.5, 1.0, 1.0)   -- pinkish "vanity"
        end
    end
end

-- ===========================================================================
-- 2) Localized STRING constants the AppearanceUI references that are NOT in
--    stock 3.3.5.  Sensible English defaults; guarded so a real GlobalStrings
--    or earlier slice wins.  `S(name, default)` only sets when absent/empty.
-- ===========================================================================

local function S(name, default)
    if _G[name] == nil or _G[name] == "" then
        _G[name] = default
    end
end

-- outfit / item-set buttons & tooltips
S("DELETE_OUTFIT",        "Delete Outfit")
S("OVERWRITE_OUTFIT",     "Overwrite Outfit")
S("NEW_OUTFIT",           "New Outfit")
S("SAVE_OUTFIT",          "Save Outfit")
S("VIEW_ITEM_SET",        "View Item Set")
S("TIP_VIEW_FULL_ITEM_SET", "View the full item set this appearance belongs to.")

-- store / bazaar
S("ON_SALE",              "On Sale")
S("OPEN_WEB_STORE",       "Open Web Store")
S("CLICK_TO_OPEN_STORE",  "Click to open the web store.")
S("TRANSMOG_AVAILABLE_ON_BAZAAR", "Available on the Ethereal Bazaar")
S("TRANSMOG_AVAILABLE_ON_WEB",    "Available in the Web Store")
S("TIP_APPEARANCE_AVAILABLE_ON_WEB_STORE", "This appearance is available in the Web Store.")
S("TIP_APPEARANCE_AVAILABLE_ON_BAZAAR",    "This appearance is available on the Ethereal Bazaar.")

-- wardrobe frame title + transmog toggle buttons/tooltips
S("APPEARANCE_WARDROBE",  "Wardrobe")
S("DISABLE_TRANSMOG",     "Disable Transmog")
S("ENABLE_TRANSMOG",      "Enable Transmog")
S("DISABLE_TRANSMOG_TOOLTIP", "Hide other players' item transmogrifications.")
S("ENABLE_TRANSMOG_TOOLTIP",  "Show other players' item transmogrifications.")
S("DISABLE_SPELLVISUAL_TRANSMOG", "Disable Spell Visuals")
S("ENABLE_SPELLVISUAL_TRANSMOG",  "Enable Spell Visuals")
S("DISABLE_SPELLVISUAL_TRANSMOG_TOOLTIP", "Hide other players' spell-visual transmogrifications.")
S("ENABLE_SPELLVISUAL_TRANSMOG_TOOLTIP",  "Show other players' spell-visual transmogrifications.")

-- collected / progress / appearance tooltips
S("TRANSMOG_COLLECTED",      "Collected")
S("TRANSMOG_NOT_COLLECTED",  "Not Collected")
S("TRANSMOGRIFY_TOOLTIP_APPEARANCE_KNOWN",   "You have collected this appearance.")
S("TRANSMOGRIFY_TOOLTIP_APPEARANCE_UNKNOWN", "You have not collected this appearance.")
S("TRANSMOG_SHARES_APPEARANCE_TOOLTIP",      "The following items share this appearance:")
S("TRANSMOGRIFIED_HEADER",   "Transmogrified to: %s")

-- buttons in the player-model column
S("CLEAR_INVALID_APPEARANCES", "Clear Invalid")
S("SUMMON_PET",  "Summon Pet")

-- filter / sort dropdown labels
S("BUILD_ORDER",  "Sort")
S("ORDER_BY_RECENT_COLLECTION",  "Most Recently Collected")
S("ORDER_BY_OLDEST_COLLECTION",  "Oldest Collected")
S("ORDER_BY_ALPHABETICAL_AZ",    "Name (A-Z)")
S("ORDER_BY_ALPHABETICAL_ZA",    "Name (Z-A)")
S("ORDER_BY_APPEARANCE_ID_ASC",  "Appearance ID (Ascending)")
S("ORDER_BY_APPEARANCE_ID_DESC", "Appearance ID (Descending)")
S("QUALITY",  rawget(_G, "QUALITY") or "Quality")

-- "New" glow tag (some 3.3.5 locales lack NEW_CAPS)
S("NEW_CAPS",  (rawget(_G, "NEW") and tostring(_G.NEW):upper()) or "NEW")

-- ===========================================================================
-- 3) StaticPopupDialogs the AppearanceUI shows.  StaticPopupDialogs /
--    StaticPopup_Show are NATIVE in 3.3.5; we just register our entries
--    (only if not already present — earlier slice / real client wins).
-- ===========================================================================

if type(rawget(_G, "StaticPopupDialogs")) == "table" then
    local D = _G.StaticPopupDialogs

    -- Copyable URL popup: StaticPopup_Show("OPEN_ASCENSION_URL", url, nil, url).
    -- arg1/data == the URL. Single highlight-and-copy EditBox.
    if not D["OPEN_ASCENSION_URL"] then
        D["OPEN_ASCENSION_URL"] = {
            text = "Copy the URL below (Ctrl+C), then open it in your browser:",
            button2 = (rawget(_G, "CLOSE") or "Close"),
            hasEditBox = true,
            editBoxWidth = 350,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,   -- harmless on 3.3.5 (avoids UIParent taint on later clients)
            OnShow = function(self, data)
                local eb = self.editBox or (self.EditBox)
                local url = data or self.text.text_arg1
                if eb then
                    eb:SetText(tostring(url or ""))
                    eb:HighlightText()
                    eb:SetFocus()
                end
            end,
            EditBoxOnTextChanged = function(self, data)
                -- keep it read-only: restore the URL if the user edits it
                local url = data or (self:GetParent() and self:GetParent().text and self:GetParent().text.text_arg1)
                if url then
                    self:SetText(tostring(url))
                    self:HighlightText()
                end
            end,
            EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
            EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
        }
    end

    -- Delete a saved outfit: StaticPopup_Show("CONFIRM_DELETE_APPEARANCE_OUTFIT", name, nil, name)
    if not D["CONFIRM_DELETE_APPEARANCE_OUTFIT"] then
        D["CONFIRM_DELETE_APPEARANCE_OUTFIT"] = {
            text = "Are you sure you want to delete the outfit \"%s\"?",
            button1 = (rawget(_G, "YES") or "Yes"),
            button2 = (rawget(_G, "NO") or "No"),
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
            OnAccept = function(self, outfitName)
                outfitName = outfitName or (self.data)
                if C_AppearanceOutfit and C_AppearanceOutfit.GetOutfitIDs then
                    -- resolve name -> id (collections.lua owns ids)
                    for _, id in ipairs(C_AppearanceOutfit.GetOutfitIDs()) do
                        local n = select(1, C_AppearanceOutfit.GetOutfitInfo(id))
                        if n == outfitName then
                            if C_Appearance and C_Appearance.DeleteOutfit then C_Appearance.DeleteOutfit(id) end
                            return
                        end
                    end
                end
                if C_Appearance and C_Appearance.DeleteOutfit then C_Appearance.DeleteOutfit(outfitName) end
            end,
        }
    end

    -- Overwrite an existing outfit with the current pending build.
    if not D["CONFIRM_OVERWRITE_APPEARANCE_OUTFIT"] then
        D["CONFIRM_OVERWRITE_APPEARANCE_OUTFIT"] = {
            text = "Overwrite the outfit \"%s\" with your current appearance?",
            button1 = (rawget(_G, "YES") or "Yes"),
            button2 = (rawget(_G, "NO") or "No"),
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
            OnAccept = function(self, outfitName)
                outfitName = outfitName or (self.data)
                if not (C_Appearance and C_Appearance.SaveOutfit) then return end
                -- build "cat:appId;..." from current pending stage
                local parts = {}
                if C_Appearance.GetPendingAppearances then
                    for cat, appId in pairs(C_Appearance.GetPendingAppearances()) do
                        parts[#parts + 1] = tostring(cat) .. ":" .. tostring(appId)
                    end
                end
                local payload = table.concat(parts, ";")
                -- resolve existing id so we update in place
                local outfitID = 0
                if C_AppearanceOutfit and C_AppearanceOutfit.GetOutfitIDs then
                    for _, id in ipairs(C_AppearanceOutfit.GetOutfitIDs()) do
                        if select(1, C_AppearanceOutfit.GetOutfitInfo(id)) == outfitName then
                            outfitID = id
                            break
                        end
                    end
                end
                C_Appearance.SaveOutfit(outfitID, outfitName, payload)
            end,
        }
    end

    -- Save the current pending build as a NEW outfit (asks for a name).
    if not D["CONFIRM_SAVE_APPEARANCE_OUTFIT"] then
        D["CONFIRM_SAVE_APPEARANCE_OUTFIT"] = {
            text = "Enter a name for the new outfit:",
            button1 = (rawget(_G, "SAVE") or "Save"),
            button2 = (rawget(_G, "CANCEL") or "Cancel"),
            hasEditBox = true,
            editBoxWidth = 240,
            maxLetters = 31,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
            OnShow = function(self)
                local eb = self.editBox or self.EditBox
                if eb then eb:SetText(""); eb:SetFocus() end
            end,
            OnAccept = function(self)
                local eb = self.editBox or self.EditBox
                local name = eb and eb:GetText() or ""
                if name == "" then return end
                if not (C_Appearance and C_Appearance.SaveOutfit) then return end
                local parts = {}
                if C_Appearance.GetPendingAppearances then
                    for cat, appId in pairs(C_Appearance.GetPendingAppearances()) do
                        parts[#parts + 1] = tostring(cat) .. ":" .. tostring(appId)
                    end
                end
                C_Appearance.SaveOutfit(0, name, table.concat(parts, ";"))
            end,
            EditBoxOnEnterPressed = function(self)
                local parent = self:GetParent()
                if parent and StaticPopupDialogs["CONFIRM_SAVE_APPEARANCE_OUTFIT"].OnAccept then
                    StaticPopupDialogs["CONFIRM_SAVE_APPEARANCE_OUTFIT"].OnAccept(parent)
                end
                if parent then parent:Hide() end
            end,
            EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
        }
    end

    -- Cosmetic-pet apply confirmation (PlayerModel APPLY_PENDING_APPEARANCE_RESULT path).
    if not D["CONFIRM_APPLY_COSMETIC_PET"] then
        D["CONFIRM_APPLY_COSMETIC_PET"] = {
            text = "Apply this cosmetic pet appearance?",
            button1 = (rawget(_G, "YES") or "Yes"),
            button2 = (rawget(_G, "NO") or "No"),
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
            OnAccept = function()
                if C_Appearance and C_Appearance.ApplyPendingAppearances then
                    C_Appearance.ApplyPendingAppearances(false)
                end
            end,
        }
    end
end

-- ===========================================================================
-- 4) Collections HOST frame.
--    The AppearanceUI XML uses parent="Collections" and the wardrobe close
--    button does HideUIPanel(Collections).  The addon also expects
--    Collections:GoToTab / Collections.Tabs.  We provide a minimal 3.3.5-native
--    host frame that can embed the wardrobe as its content; the Loom Hub points
--    at it later.  Guarded: only create if nobody (real client / earlier slice)
--    already defined a global "Collections".
-- ===========================================================================

if not rawget(_G, "Collections") then
    local Collections = CreateFrame("Frame", "Collections", UIParent)
    Collections:Hide()
    Collections:SetSize(1140, 660)
    Collections:SetPoint("CENTER")
    Collections:SetFrameStrata("HIGH")
    Collections:EnableMouse(true)        -- swallow clicks behind the panel
    Collections:SetToplevel(true)

    -- Tab registry the AppearanceUI reads/writes (Collections.Tabs + GoToTab).
    Collections.Tabs = {}
    Collections.tabContent = {}          -- [tabKey] = frame
    Collections.currentTab = nil

    -- Register a content frame under a tab key (used by the wardrobe frame, which
    -- is parented to Collections via XML — we register it here when it loads).
    function Collections:RegisterTab(tabKey, contentFrame)
        if not tabKey then return end
        self.Tabs[tabKey] = self.Tabs[tabKey] or { key = tabKey }
        if contentFrame then
            self.tabContent[tabKey] = contentFrame
            contentFrame:SetParent(self)
        end
        return self.Tabs[tabKey]
    end

    -- Show one tab's content, hide the others. Accepts a tab key (string) or the
    -- numeric index the modern Collections journal used.
    function Collections:GoToTab(tab)
        local key = tab
        if type(tab) == "number" then
            -- map index -> registered key in insertion order (best-effort)
            local i = 0
            for k in pairs(self.tabContent) do
                i = i + 1
                if i == tab then key = k; break end
            end
        end
        self.currentTab = key
        for k, frame in pairs(self.tabContent) do
            if frame.SetShown then
                frame:SetShown(k == key)
            elseif k == key then frame:Show() else frame:Hide() end
        end
        self:Show()
        return key
    end

    function Collections:GetCurrentTab()
        return self.currentTab
    end

    -- HideUIPanel/ShowUIPanel are native 3.3.5; the wardrobe close button calls
    -- HideUIPanel(Collections). Make sure plain Show/Hide also work (they do —
    -- it's a Frame). Provide a tiny OnHide that hides all hosted content so a
    -- re-show starts clean and a child wardrobe doesn't linger on screen.
    Collections:SetScript("OnHide", function(self)
        for _, frame in pairs(self.tabContent) do
            if frame.Hide then frame:Hide() end
        end
    end)

    -- The wardrobe frame (AppearanceWardrobeFrame) is created with parent=Collections
    -- in XML but is a *child frame*, not a UIPanel; HideUIPanel(Collections) only
    -- works if Collections is registered as a UIPanel OR is a plain frame the
    -- close button can Hide(). It is a plain frame here, so HideUIPanel falls back
    -- gracefully (3.3.5 HideUIPanel(frame) hides registered panels; for an
    -- unregistered frame it is a safe no-op). To guarantee the close button works,
    -- we also auto-register the wardrobe as our default tab once it exists.
    Collections:SetScript("OnShow", function(self)
        local wf = rawget(_G, "AppearanceWardrobeFrame")
        if wf and not self.tabContent["wardrobe"] then
            self:RegisterTab("wardrobe", wf)
        end
        if wf then wf:Show() end
    end)
end

-- ===========================================================================
-- 5) Engine degrade-stubs.
-- ===========================================================================

-- 5a) C_UICamera.GetItemCameraID -> nil  (no item-camera DBC on 3.3.5).
--     (The auto-stub in shim.lua already returns nil, but make it explicit and
--      idempotent so behaviour is documented and a future real impl is obvious.)
do
    local cam = rawget(_G, "C_UICamera")
    if type(cam) == "table" then
        if rawget(cam, "GetItemCameraID") == nil then
            cam.GetItemCameraID = function() return nil end
        end
    else
        _G.C_UICamera = { GetItemCameraID = function() return nil end }
    end
end

-- 5b) C_Player:IsGM() -> false. Called with COLON syntax (leading self).
do
    local cp = rawget(_G, "C_Player")
    if type(cp) ~= "table" then cp = {}; _G.C_Player = cp end
    if rawget(cp, "IsGM") == nil then
        cp.IsGM = function() return false end
    end
end

-- 5c) DressUpModel metatable extensions.
--     The AppearanceUI calls a handful of modern DressUpModel methods that stock
--     3.3.5 lacks. We extend the DressUpModel metatable so EVERY DressUpModel
--     (including the wardrobe's per-cell models) gains best-effort / no-op
--     versions, layered OVER the native ones we keep working:
--        native & kept: TryOn, SetUnit, Undress, SetPosition, SetFacing,
--                       SetCamera, ClearModel, SetCreature, SetLight, ...
--     We never overwrite a method the engine (or an earlier slice) already
--     provides — `if not mt.X then ... end`.
do
    -- Build the extension method table once. Each entry is best-effort over the
    -- native 3.3.5 DressUpModel API (SetCreature / SetCamera / SetSequence / ...).
    local EXT = {}

    -- SetDisplayInfo(displayID, onLoaded): set the creature display, then fire the
    -- callback next frame. Maps onto native SetCreature.
    EXT.SetDisplayInfo = function(self, displayID, onLoaded)
        if displayID and self.SetCreature then
            pcall(self.SetCreature, self, displayID)
        end
        if type(onLoaded) == "function" then
            if _G.RunNextFrame then
                RunNextFrame(function() onLoaded() end)
            elseif _G.C_Timer and C_Timer.After then
                C_Timer.After(0, onLoaded)
            else
                onLoaded()
            end
        end
    end

    -- SetCreatureDisplay alias used by the player-model mixin path.
    EXT.SetCreatureDisplay = function(self, displayID)
        if displayID and self.SetCreature then
            pcall(self.SetCreature, self, displayID)
        end
    end

    -- Spell-visual previews have no 3.3.5 analogue → no-op (model just shows the
    -- dressed character without the spell aura).
    EXT.SetSpellVisual = function() end
    EXT.SetSpell       = function() end

    -- UI-camera framing: stock DressUpModel has SetCamera(index); approximate
    -- ApplyUICamera by selecting the default portrait camera so the model is at
    -- least framed rather than mis-centered.
    EXT.ApplyUICamera = function(self, _uiCameraID, _instant)
        if self.SetCamera then pcall(self.SetCamera, self, 1) end
    end

    -- Sequence control: 3.3.5 DressUpModel has no Freeze/StopSequence. Closest
    -- native is SetSequence(0)/SetSequenceTime; we freeze to a static idle pose.
    EXT.FreezeSequence = function(self)
        if self.SetSequence then pcall(self.SetSequence, self, 0) end
        if self.SetSequenceTime then pcall(self.SetSequenceTime, self, 0, 0) end
    end
    EXT.StopSequence = function(self)
        if self.SetSequence then pcall(self.SetSequence, self, 0) end
    end
    -- PlaySequence(seq, loop): native DressUpModel lacks it; map to SetSequence.
    EXT.PlaySequence = function(self, seq)
        if self.SetSequence then pcall(self.SetSequence, self, seq or 0) end
    end

    -- Interaction toggles: stock 3.3.5 DressUpModel is already drag-rotatable via
    -- its OnUpdate; these become harmless state setters so the mixins' OnLoad
    -- calls don't error.
    EXT.SetEnableDragRotation = function(self, enabled) self.__loomDragRotate = enabled and true or false end
    EXT.SetEnableScrollZoom   = function(self, enabled) self.__loomScrollZoom = enabled and true or false end
    EXT.SetEnableDragMove     = function(self, enabled) self.__loomDragMove = enabled and true or false end
    EXT.SetDragScale          = function(self, scale)   self.__loomDragScale = scale end

    -- Camera offset clamps: no native equivalent; store + no-op.
    EXT.SetMaxPosOffset  = function(self, x, y) self.__loomMaxPosOffset = { x, y } end
    EXT.SetMinMaxDistance = function(self, mn, mx) self.__loomDistance = { mn, mx } end

    -- TryOnTransmogGear(slot): put the player's CURRENTLY EQUIPPED item for `slot`
    -- on the model as a base look, before the caller's own async Item continuation
    -- overlays the specific previewed appearance on top (see
    -- Ascension_AppearanceUI/AppearanceModelMixin.lua:DisplayItem, the only real
    -- caller). No CoffingQuest system tracks a separate "visual override" per slot
    -- independent of what Collections itself is previewing, so the equipped item
    -- IS the right base state to show. TryOn is a real native 3.3.5 DressUpModel
    -- method (unlike this one), so this only needs the equipped-item lookup.
    EXT.TryOnTransmogGear = function(self, slot)
        if not slot or not self.TryOn then return end
        local link = GetInventoryItemLink("player", slot)
        if link then
            pcall(self.TryOn, self, link)
        end
    end

    -- 2026-07-04: installing EXT onto the shared DressUpModel metatable never
    -- actually reaches any instance on this client -- confirmed empirically (a
    -- prior attempt to wrap a FUNCTION __index in a Lua closure hard-crashed the
    -- renderer ~10-20s after the wardrobe opened; the safe table-only branch below
    -- never fires because __index here is that C-dispatch function, not a table).
    -- The real fix is PatchDressUpModel(self), called explicitly by each Ascension
    -- model mixin's OnLoad (AppearanceModelMixin.lua, AppearancePlayerModelMixin.lua)
    -- BEFORE any EXT method is used -- per-instance fields always take priority
    -- over a metatable's __index regardless of whether __index is a function or a
    -- table, so this works either way and never touches the shared dispatch path.
    _G.LoomAppearanceCompat = _G.LoomAppearanceCompat or {}
    function _G.LoomAppearanceCompat.PatchDressUpModel(self)
        if not self then return end
        for name, fn in pairs(EXT) do
            if rawget(self, name) == nil then self[name] = fn end
        end
    end

    -- Still attempt the shared-metatable install too, for any DressUpModel that
    -- ISN'T one of the two Ascension mixins above (harmless no-op on this client
    -- since __index is a function here, but costs nothing and helps if a future
    -- client build's DressUpModel __index really is a table).
    local probe = CreateFrame("DressUpModel")
    local mt = getmetatable(probe)
    local index = mt and mt.__index
    if type(index) == "table" then
        -- STRICTLY ADDITIVE: only fill keys the engine doesn't already provide.
        -- NEVER replace a native method, and NEVER replace mt.__index itself.
        for name, fn in pairs(EXT) do
            if rawget(index, name) == nil then index[name] = fn end
        end
    end
    -- If __index is a function/other shape, do NOTHING to the shared metatable —
    -- never clobber it (see the confirmed crash above). PatchDressUpModel(self)
    -- above is the real fix for that case.
    -- Clean up the probe frame (hide + orphan; 3.3.5 can't truly destroy frames).
    probe:Hide()
    probe:SetParent(nil)
end

-- 5d) AnimateTexCoords — present in later clients, absent in stock 3.3.5.
--     Used by the slot-button "marching ants" OnUpdate. Ported faithfully:
--     cycles a sprite-sheet's TexCoords frame-by-frame on a fixed throttle.
--     Signature: AnimateTexCoords(texture, textureWidth, textureHeight,
--                                 frameWidth, frameHeight, numFrames, elapsed, throttle)
if not rawget(_G, "AnimateTexCoords") then
    function AnimateTexCoords(texture, textureWidth, textureHeight, frameWidth, frameHeight, numFrames, elapsed, throttle)
        if not texture then return end
        if not texture.frame then
            texture.frame = 1
            texture.throttle = throttle
        end

        local framesPerRow = math.floor(textureWidth / frameWidth)
        local rows = math.ceil(numFrames / framesPerRow)

        texture.throttle = (texture.throttle or 0) - (elapsed or 0)
        if texture.throttle <= 0 then
            local frame = texture.frame
            local framePixelWidth  = framesPerRow * frameWidth
            local framePixelHeight = rows * frameHeight

            local l = math.fmod(frame - 1, framesPerRow) * frameWidth / framePixelWidth
            local r = l + (frameWidth / framePixelWidth)
            local row = math.floor((frame - 1) / framesPerRow)
            local t = row * frameHeight / framePixelHeight
            local b = t + (frameHeight / framePixelHeight)

            texture:SetTexCoord(l, r, t, b)

            frame = frame + 1
            if frame > numFrames then frame = 1 end
            texture.frame = frame
            texture.throttle = throttle
        end
    end
end

-- Helper that paired clients ship alongside AnimateTexCoords; harmless to provide.
if not rawget(_G, "ANIMATE_TEXCOORDS_RESET") then
    function ANIMATE_TEXCOORDS_RESET(texture)
        if texture then texture.frame = 1 end
    end
end
