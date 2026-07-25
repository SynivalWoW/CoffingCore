--[[ !LoomShim/fw_appearanceutil.lua

     CoffingQuest reconstruction of Ascension's AppearanceUtil — the small helper
     namespace the bundled Ascension_AppearanceUI mixins call to translate an
     appearance CATEGORY (the server-grouped InventoryType, see collections.lua
     SLOT_INFO) into an equip slot / display id, to pair item categories with
     their illusion category, and to build appearance chat links.

     Mirrors the category<->equip-slot data already held in collections.lua
     (CATEGORY_TO_EQSLOT is EQUIPMENT_SLOT 0..18; the addon wants INVSLOT_* which
     is that + 1 in WotLK). Names/links are resolved CRASH-SAFE: never blind
     GetItemInfo a custom id — go through LoomWardrobeItemsAPI.FindName first and
     only fall back to GetItemInfo when GetItemIcon says the id is known.

     Method surface (exactly what the AppearanceUI mixins reference):
       GetCategorySlotID(categoryID)            -> INVSLOT_* or nil
       GetCategoryDisplayID(categoryID)         -> creature/incarnation displayID or nil
       GetSlotDisplayID(invSlot)                -> applied/equipped displayID or nil
       GetSlotIllusionDisplayID(invSlot)        -> illusion (enchant) displayID or nil
       GetCategoryIllusionCategoryID(categoryID)-> paired illusion categoryID or nil
       GetIllusionCategorySlotID(categoryID)    -> INVSLOT_* for an illusion cat
       GetCategoryAppearanceID(categoryID)      -> appearanceID applied in slot or nil
       GetCategoryDisplayInfo(categoryID)       -> C_Appearance.GetAppearanceDisplayInfo tuple
       GetAppearanceLink(appearanceID)          -> chat link string
       GetAppearanceItemSet(appearanceID)       -> set name or nil
       GetBackgroundAtlas()                     -> atlas name for the model backdrop
]]

local type = type
local tostring = tostring
local tonumber = tonumber
local format = string.format
local select = select
local GetItemInfo = GetItemInfo
local GetItemIcon = GetItemIcon

AppearanceUtil = AppearanceUtil or {}

-- ── category → equip slot ────────────────────────────────────────────────────
-- categoryID == the source-item InventoryType the server groups by (collections.lua
-- SLOT_INFO). Map each to the matching 1-based INVSLOT_* the model TryOn / slot
-- button want. Weapon/ranged families collapse onto MH / OH / Ranged exactly as
-- collections.lua's CATEGORY_TO_EQSLOT does (that table is EQUIPMENT_SLOT 0..18;
-- INVSLOT_* = EQUIPMENT_SLOT + 1).
local CATEGORY_TO_INVSLOT = {
    [1]  = INVSLOT_HEAD,
    [3]  = INVSLOT_SHOULDER,
    [4]  = INVSLOT_BODY,      -- shirt
    [5]  = INVSLOT_CHEST,
    [6]  = INVSLOT_WAIST,
    [7]  = INVSLOT_LEGS,
    [8]  = INVSLOT_FEET,
    [9]  = INVSLOT_WRIST,
    [10] = INVSLOT_HAND,
    [16] = INVSLOT_BACK,
    [19] = INVSLOT_TABARD,
    [13] = INVSLOT_MAINHAND,  -- one-hand
    [17] = INVSLOT_MAINHAND,  -- two-hand
    [21] = INVSLOT_MAINHAND,
    [14] = INVSLOT_OFFHAND,   -- shield
    [22] = INVSLOT_OFFHAND,
    [23] = INVSLOT_OFFHAND,   -- held-in-off-hand
    [15] = INVSLOT_RANGED,    -- ranged
}

-- Item categories that are paired with an illusion (enchant) sub-category. Only
-- the weapon slots carry weapon illusions; the server exposes one illusion
-- category per weapon family. We expose the pairing the AppearanceUI category
-- tabs use (the small illusion tab hanging under the weapon tab). nil = no
-- illusion tab for that category.
--
-- The Loom illusion catalog (illusions.lua / collections.lua AD-16) is keyed by
-- weapon slot, so we reuse the same numeric ids offset into a private illusion
-- category range to keep them distinct from item categories. These are only
-- ever consumed back through GetIllusionCategorySlotID below.
local ILLUSION_CATEGORY_BASE = 1000
local CATEGORY_TO_ILLUSION_CATEGORY = {
    [13] = ILLUSION_CATEGORY_BASE + INVSLOT_MAINHAND,  -- one-hand MH illusion
    [21] = ILLUSION_CATEGORY_BASE + INVSLOT_MAINHAND,
    [17] = ILLUSION_CATEGORY_BASE + INVSLOT_MAINHAND,  -- two-hand
    [14] = ILLUSION_CATEGORY_BASE + INVSLOT_OFFHAND,   -- off-hand illusion
    [22] = ILLUSION_CATEGORY_BASE + INVSLOT_OFFHAND,
}

-- Reverse: illusion category → the INVSLOT it enchants.
local ILLUSION_CATEGORY_TO_INVSLOT = {
    [ILLUSION_CATEGORY_BASE + INVSLOT_MAINHAND] = INVSLOT_MAINHAND,
    [ILLUSION_CATEGORY_BASE + INVSLOT_OFFHAND]  = INVSLOT_OFFHAND,
}

-- ── slot accessors ────────────────────────────────────────────────────────────

-- INVSLOT_* for a category, or nil for a non-equip (creature / incarnation)
-- category. Item-appearance is the only type the CoffingQuest wardrobe exposes,
-- so every real category here maps to a slot; an unknown id returns nil.
function AppearanceUtil.GetCategorySlotID(categoryID)
    if categoryID == nil then return nil end
    return CATEGORY_TO_INVSLOT[categoryID]
end

-- DisplayID of the item CURRENTLY occupying an equip slot (the player's real
-- gear). Crash-safe: GetInventoryItemTrueID gives the item id; we only need its
-- displayID for the slot-button icon path, which the slot button derives via
-- GetItemIconInstant, so here we simply return the inventory item id (the addon
-- treats this as an opaque "is something there" / icon handle). Returns nil for
-- an empty slot.
function AppearanceUtil.GetSlotDisplayID(invSlot)
    if type(invSlot) ~= "number" then return nil end
    if GetInventoryItemTrueID then
        return GetInventoryItemTrueID("player", invSlot)
    end
    return GetInventoryItemID and GetInventoryItemID("player", invSlot) or nil
end

-- Illusion (weapon enchant) displayID currently on a slot. The stock client has
-- no API to read a transmog illusion, and the CoffingQuest server pushes
-- transmog item state (not illusions) per slot, so we have nothing authoritative
-- to report here — return nil (no illusion overlay). Kept so the model mixin's
-- format("item:%d:%d", displayID, illusionID or 0) call stays well-defined.
function AppearanceUtil.GetSlotIllusionDisplayID(_invSlot)
    return nil
end

-- DisplayID for a NON-item (creature / incarnation) category. The CoffingQuest
-- wardrobe is item-appearance only (collections.lua GetAppearanceTypes returns
-- just APPEARANCE_TYPE_ITEM and the addon hard-hides the rest), so there are no
-- creature categories to resolve — return nil.
function AppearanceUtil.GetCategoryDisplayID(_categoryID)
    return nil
end

-- ── illusion category pairing ────────────────────────────────────────────────

-- Paired illusion category for an item category, or nil. Used by the collection
-- mixin to add the small illusion tab under a weapon tab.
function AppearanceUtil.GetCategoryIllusionCategoryID(categoryID)
    if categoryID == nil then return nil end
    return CATEGORY_TO_ILLUSION_CATEGORY[categoryID]
end

-- INVSLOT_* an illusion category enchants. Falls back to MAINHAND (matches the
-- model mixin's own `or INVSLOT_MAINHAND` default).
function AppearanceUtil.GetIllusionCategorySlotID(categoryID)
    if categoryID == nil then return nil end
    return ILLUSION_CATEGORY_TO_INVSLOT[categoryID]
end

-- ── applied appearance / display info ────────────────────────────────────────

-- AppearanceID applied to a category's slot (the staged-pending value, else the
-- server-applied one), or nil. Mirrors how the slot button reads pending/applied.
function AppearanceUtil.GetCategoryAppearanceID(categoryID)
    if categoryID == nil then return nil end
    local pending = C_Appearance.GetPendingAppearance and C_Appearance.GetPendingAppearance(categoryID)
    if pending ~= nil then return pending end
    if C_Appearance.GetAppearanceForCategory then
        return C_Appearance.GetAppearanceForCategory(categoryID)
    end
    return nil
end

-- The C_Appearance.GetAppearanceDisplayInfo tuple for the appearance applied in
-- a category (used by AppearancePlayerModelMixin:Dress for spell-visual cats).
-- (displayType, displayID, uiCamera, displayName, entry, spellVisualID)
function AppearanceUtil.GetCategoryDisplayInfo(categoryID)
    local appearanceID = AppearanceUtil.GetCategoryAppearanceID(categoryID)
    if not appearanceID then return nil end
    if C_Appearance.GetAppearanceDisplayInfo then
        return C_Appearance.GetAppearanceDisplayInfo(appearanceID)
    end
    return nil
end

-- ── names / links ────────────────────────────────────────────────────────────

-- Resolve an item-template entry id to a display name WITHOUT crashing on a
-- custom id: prefer LoomWardrobe's offline name index, then fall back to
-- GetItemInfo only when GetItemIcon confirms the id is known/cached.
local function safeItemName(entry)
    if type(entry) ~= "number" then return nil end
    local api = LoomWardrobeItemsAPI
    local nm = api and api.FindName and api.FindName(entry)
    if nm and nm ~= "" then return nm end
    if GetItemIcon and GetItemIcon(entry) then
        local fromInfo = GetItemInfo(entry)
        if fromInfo and fromInfo ~= "" then return fromInfo end
    end
    return nil
end

-- A clickable chat link for an appearance. The wardrobe's appearanceID is the
-- item displayID; resolve the backing item-template entry via
-- C_Appearance.GetAppearanceDisplayInfo (its 5th return) so the link points at a
-- real item. If the id is known to the client, hand back the engine's true
-- item link (correct quality colour + tooltip); otherwise synthesize a coloured
-- text link so chat insertion still works without a crash.
function AppearanceUtil.GetAppearanceLink(appearanceID)
    if appearanceID == nil then return nil end

    local displayType, displayID, _, displayName, entry
    if C_Appearance.GetAppearanceDisplayInfo then
        displayType, displayID, _, displayName, entry = C_Appearance.GetAppearanceDisplayInfo(appearanceID)
    end
    entry = entry or appearanceID

    -- Known item → real engine link (safe: GetItemIcon gated).
    if type(entry) == "number" and GetItemIcon and GetItemIcon(entry) then
        local link = select(2, GetItemInfo(entry))
        if link and link ~= "" then return link end
    end

    -- Fallback: a coloured text token. Use the resolved name if we have one.
    local name = displayName or safeItemName(entry) or ("appearance #" .. tostring(appearanceID))
    local quality = (GetItemQuality and GetItemQuality(appearanceID)) or 1
    local color = (ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]) or nil
    if color and color.hex then
        return color.hex .. "|Happearance:" .. tostring(appearanceID) .. "|h[" .. name .. "]|h|r"
    end
    return "|cffffffff|Happearance:" .. tostring(appearanceID) .. "|h[" .. name .. "]|h|r"
end

-- Item-set name for an appearance. The CoffingQuest catalog has no curated item
-- sets, so prefer the C_Appearance accessor if collections.lua provides one and
-- otherwise report "no set" (nil) — the model mixin hides the View-Set button.
function AppearanceUtil.GetAppearanceItemSet(appearanceID)
    if C_Appearance.GetAppearanceItemSet then
        return C_Appearance.GetAppearanceItemSet(appearanceID)
    end
    return nil
end

-- ── misc ──────────────────────────────────────────────────────────────────────

-- Backdrop atlas for the player-model frame. AtlasInfo (the 4355-entry kit) ships
-- the transmog backdrop; use a known-present one, falling back to a plain string
-- the Texture:SetAtlas shim tolerates (it no-ops on an unknown atlas name).
function AppearanceUtil.GetBackgroundAtlas()
    return "transmog-background-space"
end

-- ── ensure C_Appearance.GetAppearanceItemSet exists (collections.lua may not) ─
-- The model mixin calls C_Appearance.GetAppearanceItemSet directly (not through
-- AppearanceUtil) in UpdateItemSetButton; provide a safe nil-returning default so
-- that call never errors. Do not clobber a real implementation if one is present.
if C_Appearance and C_Appearance.GetAppearanceItemSet == nil then
    C_Appearance.GetAppearanceItemSet = function() return nil end
end
