local addon, ns = ...

-- Self-contained name/icon resolver for the CoffingQuest wardrobe. Lives HERE (in
-- Ascension_AppearanceUI, which is CONFIRMED-loading per the crash-log addon list)
-- rather than in the LoomWardrobe addon, which was observed NOT loading in-game
-- (absent from that list) even though it is default-enabled and all its files
-- compile fine. The wardrobe must not depend on that addon loading at all.
--
-- ns.namesCQ / ns.iconsCQ are populated by NamesDB_CQ.lua / IconsDB_CQ.lua, loaded
-- immediately before this file in the .toc (string-parsed data -> compile-safe).

local function findName(itemId)
    local t = ns.ensureNames and ns.ensureNames() or ns.namesCQ
    return t and t[itemId] or nil
end
local function findIcon(displayID)
    local t = ns.ensureIcons and ns.ensureIcons() or ns.iconsCQ
    local ic = t and t[displayID]
    if ic and ic ~= "" then return "Interface\\Icons\\" .. ic end
    return nil
end

LoomWardrobeItemsAPI = LoomWardrobeItemsAPI or {}
LoomWardrobeItemsAPI.FindName = findName
LoomWardrobeItemsAPI.FindIcon = findIcon
