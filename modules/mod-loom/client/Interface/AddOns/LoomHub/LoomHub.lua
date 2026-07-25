--[[ Loom Hub — ONE window for every CoffingQuest custom system.

     REBUILT 2026-07-04 (v3). History:
       v1 = TheJournal book-art chrome + Encounter-Journal tile grid + two-pane
            reparent embed. User: "looks broken and unusable."
       v2 = nested TabSystemMixin + LoomHub_SimpleEmbed. This THREW AWAY the panel
            embed contract every system was built for (frame:LoomEmbed(host) +
            optionsPane/detailPane), so panels rendered broken (Resource Bank names
            jumbled, etc.) and the tab art rendered as green blocks. Wrong call.
       v3 (this file) = restore the PROVEN embed machinery from v1 (which actually
            worked — the v1 complaint was the CHROME + NAV, not the embedding) but
            with a clean fleshed-out BACKGROUND and proper BUTTON navigation instead
            of book art + tile grid.

     Every system panel implements  frame:LoomEmbed(host) / frame:LoomRestore()
     (using the shared LoomHub_GenericEmbed/Restore helpers below, or their own),
     and relocates its widgets into the content host's two named panes:
       host.optionsPane (LEFT ~38%, dark)   — lists / buttons / options
       host.detailPane  (RIGHT ~62%, parch) — descriptions / detail
     ShowSystem embeds ONE system at a time; UndockCurrent restores the previous
     before embedding the next (no widget bleed-through).

     NAV: a row of 4 CATEGORY buttons (top). Selecting one lays out that category's
     SYSTEM buttons in a wrapping grid below it. Clicking a system button embeds it.
     BACKGROUND: a real layered dark panel (base tint + inner content panel + gold-
     edged border), not book art.

     Open with /loom.  Add a system = one row in SYSTEMS (unchanged format).
]]

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

local GOLD  = { 1.0, 0.843, 0.0 }
local INFO  = { 0.40, 0.76, 1.0 }
local MUTED = { 0.62, 0.60, 0.66 }

-- A guaranteed-present flat white texture (shipped in !LoomShim, used by other panels)
-- we tint for the background layers. Falls back gracefully if the asset is ever missing.
local WHITE8 = "Interface\\AddOns\\!LoomShim\\assets\\synastria\\white8x8"

local STD_BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}

-- ════ Two-pane embed target resolver ══════════════════════════════════════════
-- LoomHubContent is split into host.optionsPane (LEFT, dark, ~38%) and
-- host.detailPane (RIGHT, parchment, ~62%). Embedded panels anchor their own list
-- widgets into optionsPane and their detail widgets into detailPane. Exposed so
-- panel addons can reach the panes without re-deriving them.
function LoomHub_GetContentPanes()
    local host = _G.LoomHubContent
    if not host then return nil, nil end
    return host.optionsPane, host.detailPane
end

-- ════ Generic embed helpers (called by panels' LoomEmbed/LoomRestore) ═════════
-- Reparent a fixed-layout dialog panel into the host, fill it, and hide the panel's
-- own title / close / extra chrome + backdrop so it reads as part of the hub.
function LoomHub_GenericEmbed(f, host, chrome)
    if not (f and host) then return end
    if not f._loomSaved then
        f._loomSaved = {
            parent   = f:GetParent(),
            strata   = f:GetFrameStrata(),
            w = f:GetWidth(), h = f:GetHeight(),
            movable  = f:IsMovable(),
            toplevel = (f.IsToplevel and f:IsToplevel()) or false,
            backdrop = (f.SetBackdrop and f.GetBackdrop and f:GetBackdrop()) or nil,
            points   = {},
        }
        for i = 1, f:GetNumPoints() do f._loomSaved.points[i] = { f:GetPoint(i) } end
    end
    f.loomChrome = chrome
    f:SetParent(host)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    f:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    f:SetMovable(false)
    if f.SetToplevel then f:SetToplevel(false) end
    f:SetFrameStrata(host:GetFrameStrata())
    -- Model/PlayerModel/DressUpModel frames lack SetBackdrop; guard (#132).
    if f.SetBackdrop then f:SetBackdrop(nil) end
    if chrome then
        if chrome.title then chrome.title:Hide() end
        if chrome.close then chrome.close:Hide() end
        if chrome.extra then for _, e in ipairs(chrome.extra) do if e then e:Hide() end end end
    end
    f:Show()
end

function LoomHub_GenericRestore(f)
    if not f then return end
    local s, chrome = f._loomSaved, f.loomChrome
    if chrome then
        if chrome.title then chrome.title:Show() end
        if chrome.close then chrome.close:Show() end
        if chrome.extra then for _, e in ipairs(chrome.extra) do if e then e:Show() end end end
    end
    f:SetParent((s and s.parent) or UIParent)
    f:ClearAllPoints()
    if s and s.points and s.points[1] then
        for _, p in ipairs(s.points) do f:SetPoint(unpack(p)) end
    else
        f:SetPoint("CENTER")
    end
    if s then
        f:SetWidth(s.w); f:SetHeight(s.h)
        f:SetFrameStrata(s.strata or "HIGH")
        f:SetMovable(s.movable)
        if f.SetToplevel then f:SetToplevel(s.toplevel) end
    end
    if f.SetBackdrop and s and s.backdrop then
        if type(s.backdrop) == "table" then f:SetBackdrop(s.backdrop) else f:SetBackdrop(STD_BACKDROP) end
    end
    f:Hide()
end

-- ════ Click-through protection (GENERIC) ══════════════════════════════════════
-- Some panels enable mouse on their OWN top-level frame (so they can be dragged as
-- standalone windows). Embedded, that frame swallows clicks meant for widgets
-- relocated into the panes. Disable its mouse while embedded (recording that we
-- did), and float the panes above it so their child widgets are topmost-clickable.
function LoomHub_ApplyClickThrough(f, host)
    if not f then return end
    if f.IsMouseEnabled and f.EnableMouse and f:IsMouseEnabled() then
        f._loomMouseWas = true
        f:EnableMouse(false)
    end
    if host then
        local base = (f.GetFrameLevel and f:GetFrameLevel())
            or (host.GetFrameLevel and host:GetFrameLevel()) or 0
        local lvl = base + 6
        if host.optionsPane and host.optionsPane.SetFrameLevel then host.optionsPane:SetFrameLevel(lvl) end
        if host.detailPane and host.detailPane.SetFrameLevel then host.detailPane:SetFrameLevel(lvl) end
    end
end

function LoomHub_ClearClickThrough(f)
    if not f then return end
    if f._loomMouseWas then
        if f.EnableMouse then f:EnableMouse(true) end
        f._loomMouseWas = nil
    end
end

-- ════ Dropdown strata hook (GENERIC) ══════════════════════════════════════════
-- Push any UIDropDownMenu list to TOOLTIP strata + Toplevel + Raise while the Hub
-- is open, so an embedded panel's dropdowns don't open behind the Hub.
do
    local function FloatDropDownList(list)
        local hubFrame = _G.LoomHubFrame
        if not (hubFrame and hubFrame:IsShown()) then return end
        if list.SetFrameStrata then list:SetFrameStrata("TOOLTIP") end
        if list.SetToplevel then list:SetToplevel(true) end
        if list.Raise then list:Raise() end
    end
    local hooked = {}
    local function TryHook(name)
        if hooked[name] then return true end
        local list = _G[name]
        if list and list.Show then
            hooksecurefunc(list, "Show", function() FloatDropDownList(list) end)
            hooked[name] = true
            return true
        end
        return false
    end
    if type(ToggleDropDownMenu) == "function" then
        hooksecurefunc("ToggleDropDownMenu", function()
            if TryHook("DropDownList1") then FloatDropDownList(_G.DropDownList1) end
            if TryHook("DropDownList2") then FloatDropDownList(_G.DropDownList2) end
        end)
    end
end

-- ════ Registry ════════════════════════════════════════════════════════════════
-- frame : GLOBAL frame name to embed.   fn : opener that CREATES it when missing.
-- view  : view-switch fn for shared frames.    cmd : SlashCmdList key fallback.
-- special : a hub-native view.   soon : stub.   standalone : launch external + hide hub.
local SYSTEMS = {
    { cat = "Progression", label = "Perks",       tip = "XP-funded perks (Worldsoul successor)", frame = "CoffingQuestPerksFrame", fn = "CoffingQuest_TogglePerks", cmd = "COFFPERKS", icon = "Interface\\Icons\\Spell_Holy_MindSooth" },
    { cat = "Progression", label = "Ascendance",  tip = "Chamber of Ascendance (CoA)", frame = "CoffingQuestCoAFrame", fn = "CoffingQuest_ShowCoA", cmd = "COFFCOA", icon = "Interface\\Icons\\Spell_Arcane_Arcane04" },
    { cat = "Progression", label = "Advancement", tip = "Character Advancement — grab any class's spells & talents", frame = "CoffingQuestAdvancementCAFrame", fn = "CoffingQuest_OpenAdvancement", cmd = "COFFADVCA", icon = "Interface\\Icons\\Achievement_Level_80" },
    { cat = "Progression", label = "Dual-Class",  tip = "Your dual-class combo + proximity buff", frame = "CoffingQuestDualClassFrame", fn = "CoffingQuest_ToggleDualClass", cmd = "COFFDUALCLASS", icon = "Interface\\Icons\\Spell_Holy_TwinFaith" },
    { cat = "Trials",      label = "Torment",      tip = "Difficulty / Hardmode tiers", frame = "CoffingQuestTormentFrame", fn = "CoffingQuest_ToggleTorment", cmd = "COFFTORMENT", icon = "Interface\\Icons\\Spell_Shadow_ShadowfiendVampiric" },
    { cat = "Trials", label = "Last Vigil", vigil = true, tip = "Your guild's Last Vigil event", frame = "CoffingQuestVigilFrame", fn = "CoffingQuest_ToggleVigil", cmd = "COFFVIGIL", icon = "Interface\\Icons\\Achievement_Guildperk_EverybodysFriend" },
    { cat = "Trials",      label = "Mythic+",      tip = "Keystone dungeons",          frame = "CoffingQuestMythicPlusFrame", fn = "CoffingQuest_ToggleMythicPlus", cmd = "COFFMYTHICPLUS", icon = "Interface\\Icons\\INV_Relics_Hourglass" },
    { cat = "Trials",      label = "Objectives",   tip = "Active objectives + rewards", frame = "ObjectivesMainFrame", fn = "CoffingQuest_ShowObjectivesPanel", icon = "Interface\\Icons\\INV_Misc_Note_01" },
    { cat = "Collections", label = "Wardrobe",     tip = "Transmog appearances", standalone = true, fn = "LoomOpenAscensionWardrobe", cmd = "CQWARDROBE", icon = "Interface\\Icons\\INV_Chest_Cloth_17" },
    { cat = "Collections", label = "Vanity",       tip = "Companions, Toys & Mounts collection", fn = "CoffingQuest_ToggleVanity", frame = "CoffingQuestVanityFrame", cmd = "COFFVANITY", icon = "Interface\\Icons\\INV_Box_PetCarrier_01" },
    { cat = "Collections", label = "Companions",  tip = "Companions collection grid", fn = "CoffingQuest_ToggleCompanions", frame = "CoffingQuestCompanionsFrame", cmd = "COFFCOMPANIONS", icon = "Interface\\Icons\\INV_Pet_Achievement_CaptureAWildPet" },
    { cat = "Collections", label = "Emporium",     tip = "Trader Emporium", frame = "CoffingQuestEmporiumFrame", fn = "CoffingQuest_ToggleEmporium", view = "CoffingQuest_ShowEmporium", cmd = "COFFEMPORIUM", icon = "Interface\\Icons\\INV_Misc_Coin_01" },
    { cat = "Collections", label = "Bazaar",       tip = "Rotating cosmetics store", frame = "CoffingQuestEmporiumFrame", fn = "CoffingQuest_ToggleBazaar", view = "CoffingQuest_ShowBazaar", cmd = "COFFBAZAAR", icon = "Interface\\Icons\\INV_Misc_Bag_10_Black" },
    { cat = "Collections", label = "Affixes",      tip = "Item affix collection",     fn = "CoffingQuest_ToggleAffixes", frame = "CoffingQuestAffixesFrame", cmd = "COFFAFFIXES", icon = "Interface\\Icons\\Spell_Holy_BlessingOfStrength" },
    { cat = "Collections", label = "Attunement",   tip = "Item attunement", frame = "LoomAttunementFrame", fn = "CoffingQuest_OpenAttunement", cmd = "COFFATTUNE", icon = "Interface\\Icons\\Spell_Arcane_StudentOfMagic" },
    -- Stronghold now EMBEDS (2026-07-04): the LOOMSTRONGHOLD slash force-builds the
    -- standalone frame CoffingQuestStrongholdStandalone regardless of guild, which we
    -- then GenericEmbed. No more standalone=true (which closed the hub).
    { cat = "Account",     label = "Stronghold",   tip = "Guild stronghold — treasury, upgrades, expeditions, perks", frame = "CoffingQuestStrongholdStandalone", cmd = "LOOMSTRONGHOLD", icon = "Interface\\Icons\\Achievement_Guild_ClassyHorde" },
    { cat = "Account",     label = "Prestige",     tip = "Account prestige rank",      frame = "CoffingQuestPrestigeFrame", fn = "CoffingQuest_TogglePrestige", cmd = "COFFPRESTIGE", icon = "Interface\\Icons\\Achievement_Reputation_08" },
    { cat = "Account",     label = "Professions",  tip = "Crafting menus + Disenchant / Mill / Prospect All", special = "professions", icon = "Interface\\Icons\\Trade_Engineering" },
    { cat = "Account",     label = "Void Storage", tip = "Long-term item storage",     frame = "VoidStorageFrame", icon = "Interface\\Icons\\Spell_Nature_AstralRecalGroup" },
    { cat = "Account",     label = "Resource Bank", tip = "Account-wide material vault", frame = "LoomResourceBankFrame", fn = "CoffingQuest_OpenResourceBank", cmd = "COFFRESOURCEBANK", icon = "Interface\\Icons\\INV_Misc_Chest_03" },
    { cat = "Account",     label = "Warbands",     tip = "Account-wide gold, currency, reputation & XP bonus", frame = "CoffingQuestWarbandsFrame", fn = "CoffingQuest_ToggleWarbands", cmd = "COFFWARBANDS", icon = "Interface\\Icons\\INV_Misc_Coin_17" },
    { cat = "Account",     label = "Loot Filter",  tip = "Auto-loot + filter", frame = "LoomLootFilterFrame", fn = "CoffingQuest_OpenLootFilter", cmd = "COFFLOOTFILTER", icon = "Interface\\Icons\\INV_Misc_Spyglass_03" },
    { cat = "Account",     label = "Loot Database", tip = "Search where any item drops", frame = "LoomLootDBFrame", fn = "CoffingQuest_OpenLootDB", cmd = "COFFLOOTDB", icon = "Interface\\Icons\\INV_Misc_Book_03" },
    { cat = "Account",     label = "Item Tracker", tip = "Wishlist — alert when a tracked item drops", frame = "LoomItemTrackerFrame", fn = "CoffingQuest_OpenItemTracker", cmd = "COFFITEMTRACKER", icon = "Interface\\Icons\\INV_Misc_Map_01" },
    { cat = "Account",     label = "Changelog",    tip = "Latest server updates", frame = "LoomChangelogFrame", fn = "CoffingQuest_OpenChangelog", cmd = "COFFCHANGELOG", icon = "Interface\\Icons\\INV_Misc_Note_02" },
    { cat = "Account",     label = "NPC Creator",  tip = "GM — build mirror-image custom NPCs", frame = "CoffingQuestNpcCreatorFrame", fn = "CoffingQuest_ToggleNpcCreator", cmd = "COFFNPC", icon = "Interface\\Icons\\Achievement_Character_Human_Male" },
    { cat = "Account",     label = "Full Name",    tip = "Set your character's roleplay First / Middle / Last name (shown at character select)", frame = "LoomFullNameFrame", cmd = "COFFFULLNAME", icon = "Interface\\Icons\\INV_Inscription_ScrollOfWisdom_01" },
}

function LoomHub_GetSystems() return SYSTEMS end

function LoomHub_DisplayLabel(sys)
    if sys and sys.vigil then
        local gname = GetGuildInfo("player")
        if gname and gname ~= "" then return gname .. "'s Last Vigil" end
        return "Nameless Vigil"
    end
    return (sys and sys.label) or ""
end

-- Reagent Bank RETIRED redirect stub (kept: any stray opener resolves to Resource Bank).
if type(CoffingQuest_OpenReagentBank) ~= "function" then
    function CoffingQuest_OpenReagentBank()
        if type(CoffingQuest_OpenResourceBank) == "function" then CoffingQuest_OpenResourceBank() end
    end
end

local CATEGORY_ORDER = { "Progression", "Trials", "Collections", "Account" }

local hub, contentHost, contentTitle, infoText
local profView
local dockedFrame            -- the panel currently embedded (nil for native/soon views)
local selectedCategory
local sysButtons = {}        -- pooled system buttons (rebuilt per category)
local catButtons = {}        -- the 4 category buttons
local sysBtnLookup = {}      -- label -> sys (public-API lookup)
local vigilBtn, vigilBtnSys  -- the system button showing the Vigil (for guild-change refresh)
local ShowCategory           -- set in Build()

-- ════ Embed / restore ═════════════════════════════════════════════════════════
local function UndockCurrent()
    if profView then profView:Hide() end
    if contentHost then
        if contentHost.optionsPane then contentHost.optionsPane:Hide() end
        if contentHost.detailPane then contentHost.detailPane:Hide() end
    end
    if infoText then infoText:Hide() end
    if dockedFrame then
        local f = dockedFrame
        dockedFrame = nil
        pcall(LoomHub_ClearClickThrough, f)
        if type(f.LoomRestore) == "function" then pcall(f.LoomRestore, f)
        else pcall(LoomHub_GenericRestore, f) end
    end
end

-- ════ Professions view (hub-native) ═══════════════════════════════════════════
local function RefreshProfessionsView()
    local v = profView
    if not v then return end
    local Prof = CoffingQuest_Prof
    for _, b in ipairs(v.openBtns) do b:Hide() end
    for _, b in ipairs(v.actBtns) do b:Hide() end
    v.empty:Hide()
    if not Prof then
        v.empty:SetText(Color(P.hexMuted, "Professions module not loaded.")); v.empty:Show(); return
    end
    local ay, na = -120, 0
    for _, act in ipairs(Prof.actions) do
        if Prof.Knows(act.name) then
            na = na + 1
            local b = v.actBtns[na]
            if not b then b = CreateFrame("Button", nil, v, "UIPanelButtonTemplate"); b:SetSize(150, 24); v.actBtns[na] = b end
            b:SetText(act.label); b:ClearAllPoints(); b:SetPoint("TOPRIGHT", v, "TOPRIGHT", -40, ay)
            b:SetScript("OnClick", function() Prof.Send(act.cmd) end); b:Show(); ay = ay - 30
        end
    end
    local oy, no = -120, 0
    local combat = InCombatLockdown and InCombatLockdown()
    for _, name in ipairs(Prof.craftSpells) do
        if Prof.Knows(name) then
            no = no + 1
            local b = v.openBtns[no]
            if not b then
                b = CreateFrame("Button", "LoomHubProfOpen" .. no, v, "SecureActionButtonTemplate, UIPanelButtonTemplate")
                b:RegisterForClicks("AnyUp"); v.openBtns[no] = b
            end
            b:SetSize(180, 24); b:ClearAllPoints(); b:SetPoint("TOPLEFT", v, "TOPLEFT", 24, oy); b:SetText("Open " .. name)
            if not combat then b:SetAttribute("type", "spell"); b:SetAttribute("spell", name) end
            b:Show(); oy = oy - 30
        end
    end
    if no == 0 and na == 0 then v.empty:SetText(Color(P.hexMuted, "You have not learned any crafting professions yet.")); v.empty:Show() end
    if combat then v.combatNote:Show() else v.combatNote:Hide() end
end
CoffingQuest_RefreshProfessionsView = RefreshProfessionsView

local function BuildProfessionsView()
    local v = CreateFrame("Frame", "LoomHubProfessions", contentHost)
    v:SetAllPoints(contentHost)
    local note = v:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetPoint("TOP", 0, -34); note:SetWidth(480); note:SetJustifyH("CENTER"); note:SetWordWrap(true)
    note:SetText("Open a crafting profession to bring up its menu. Inside the window, the bulk action " ..
        Color(P.hexGold, "(Disenchant / Prospect / Mill All)") .. " sits between the Create and Close buttons. The same actions are mirrored here.")
    local openLabel = v:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    openLabel:SetPoint("TOPLEFT", 24, -96); openLabel:SetText(Color(P.hexFrost, "OPEN A PROFESSION"))
    local actLabel = v:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    actLabel:SetPoint("TOPRIGHT", -40, -96); actLabel:SetText(Color(P.hexFrost, "BULK ACTIONS"))
    v.combatNote = v:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    v.combatNote:SetPoint("BOTTOM", 0, 14); v.combatNote:SetText("|cffff8888Profession launchers are unavailable in combat.|r"); v.combatNote:Hide()
    v.empty = v:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    v.empty:SetPoint("CENTER", 0, 0); v.empty:Hide()
    v.openBtns, v.actBtns = {}, {}
    return v
end

-- ════ Show a system in the content host ═══════════════════════════════════════
local function ShowSystem(sys)
    UndockCurrent()

    -- Standalone launch (only the Wardrobe now): open its own window + close the Hub.
    if sys.standalone then
        local launched = false
        if sys.fn and type(_G[sys.fn]) == "function" then launched = pcall(_G[sys.fn])
        elseif sys.cmd and SlashCmdList and SlashCmdList[sys.cmd] then launched = pcall(SlashCmdList[sys.cmd], "") end
        if not launched then
            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cffff8888[Loom Hub] " .. tostring(sys.label)
                    .. " can't open — its addon isn't enabled. Enable it in the AddOns list (character select -> AddOns), then /reload.|r")
            end
            return
        end
        hub:Hide()
        return
    end

    contentHost:Show()
    contentTitle:SetText(Color(P.hexGold, LoomHub_DisplayLabel(sys))); contentTitle:Show()

    if sys.special == "professions" then
        if not profView then profView = BuildProfessionsView() end
        profView:Show(); RefreshProfessionsView()
        return
    end
    if sys.soon then
        infoText:SetText(Color(P.hexMuted, sys.label .. " is coming soon.")); infoText:Show()
        return
    end

    local f = sys.frame and _G[sys.frame]
    if not f then
        if sys.fn and type(_G[sys.fn]) == "function" then pcall(_G[sys.fn])
        elseif sys.cmd and SlashCmdList and SlashCmdList[sys.cmd] then pcall(SlashCmdList[sys.cmd], "") end
        f = sys.frame and _G[sys.frame]
    end

    if f and type(f.SetParent) == "function" then
        if contentHost.optionsPane then contentHost.optionsPane:Show() end
        if contentHost.detailPane then contentHost.detailPane:Show() end
        local ok
        if type(f.LoomEmbed) == "function" then ok = pcall(f.LoomEmbed, f, contentHost)
        else ok = pcall(LoomHub_GenericEmbed, f, contentHost, nil) end
        if ok then
            dockedFrame = f
            pcall(LoomHub_ApplyClickThrough, f, contentHost)
            if sys.view and type(_G[sys.view]) == "function" then pcall(_G[sys.view]) end
            return
        else
            if type(f.LoomRestore) == "function" then pcall(f.LoomRestore, f) else pcall(LoomHub_GenericRestore, f) end
        end
    end

    if contentHost.optionsPane then contentHost.optionsPane:Hide() end
    if contentHost.detailPane then contentHost.detailPane:Hide() end
    infoText:SetText(Color(P.hexFrost, sys.label) .. "\n" .. Color(P.hexMuted,
        "could not be opened (its addon may be disabled — enable it in the AddOns list and /reload).")); infoText:Show()
end

-- ════ Build the window ════════════════════════════════════════════════════════
local function Build()
    hub = CreateFrame("Frame", "LoomHubFrame", UIParent)
    hub:SetSize(980, 660)
    hub:SetPoint("CENTER")
    hub:SetFrameStrata("HIGH")
    hub:SetToplevel(true)
    hub:SetMovable(true); hub:EnableMouse(true); hub:RegisterForDrag("LeftButton")
    hub:SetScript("OnDragStart", hub.StartMoving)
    hub:SetScript("OnDragStop", hub.StopMovingOrSizing)
    hub:SetScript("OnHide", UndockCurrent)
    hub:Hide()

    -- ── BACKGROUND (fleshed out): a solid dark base fill + dialog border. Layered so
    --    the window reads as a real panel rather than a transparent frame. ──
    local baseFill = hub:CreateTexture(nil, "BACKGROUND")
    baseFill:SetTexture(WHITE8)
    baseFill:SetAllPoints(hub)
    baseFill:SetVertexColor(0.05, 0.055, 0.08, 0.97)   -- near-opaque deep slate
    -- subtle top-to-bottom gradient sheen for depth
    local sheen = hub:CreateTexture(nil, "BACKGROUND")
    sheen:SetTexture(WHITE8)
    sheen:SetPoint("TOPLEFT", hub, "TOPLEFT", 0, 0)
    sheen:SetPoint("TOPRIGHT", hub, "TOPRIGHT", 0, 0)
    sheen:SetHeight(120)
    sheen:SetVertexColor(0.12, 0.14, 0.20, 0.55)
    -- Ascension atmosphere: overlay the advancement "talents" backdrop art over the slate at low
    -- opacity so the Hub reads as an Ascension panel. Guarded — if the art file is absent the texture
    -- is simply blank and the solid slate base remains (no breakage). Art laid at:
    -- LoomHub\assets\Interface\CharacterAdvancement\ca_talents_bg.blp
    local ascTex = hub:CreateTexture(nil, "BACKGROUND", nil, 1)
    ascTex:SetTexture("Interface\\AddOns\\LoomHub\\assets\\Interface\\CharacterAdvancement\\ca_talents_bg")
    ascTex:SetAllPoints(hub)
    ascTex:SetVertexColor(1, 1, 1, 0.32)
    hub.ascTex = ascTex
    -- the border (dialog edge over the fill)
    hub:SetBackdrop({ edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, edgeSize = 32,
                      insets = { left = 11, right = 12, top = 12, bottom = 11 } })

    -- title
    local banner = hub:CreateTexture(nil, "ARTWORK")
    banner:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    banner:SetSize(340, 64); banner:SetPoint("TOP", hub, "TOP", 0, 12)
    local title = hub:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("CENTER", banner, "CENTER", 0, 2); title:SetWidth(300); title:SetJustifyH("CENTER")
    title:SetText("Loom Hub"); title:SetTextColor(unpack(GOLD))

    local close = CreateFrame("Button", nil, hub, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)

    -- ── CATEGORY button row (top) ──
    local CAT_W, CAT_H, CAT_GAP = 150, 26, 8
    local catRowW = #CATEGORY_ORDER * CAT_W + (#CATEGORY_ORDER - 1) * CAT_GAP
    for i, cat in ipairs(CATEGORY_ORDER) do
        local b = CreateFrame("Button", "LoomHubCatBtn" .. i, hub, "UIPanelButtonTemplate")
        b:SetSize(CAT_W, CAT_H)
        b:SetPoint("TOP", hub, "TOP", -(catRowW / 2) + CAT_W / 2 + (i - 1) * (CAT_W + CAT_GAP), -44)
        b:SetText(cat)
        b:SetScript("OnClick", function() ShowCategory(cat) end)
        catButtons[i] = b
    end

    -- ── SYSTEM button area (wrapping grid, rebuilt per selected category) ──
    local sysArea = CreateFrame("Frame", "LoomHubSysArea", hub)
    sysArea:SetPoint("TOPLEFT", hub, "TOPLEFT", 18, -80)
    sysArea:SetPoint("TOPRIGHT", hub, "TOPRIGHT", -18, -80)
    sysArea:SetHeight(64)   -- two rows of system buttons

    -- ── CONTENT HOST (two-pane) ──
    contentHost = CreateFrame("Frame", "LoomHubContent", hub)
    contentHost:SetPoint("TOPLEFT", sysArea, "BOTTOMLEFT", 0, -6)
    contentHost:SetPoint("BOTTOMRIGHT", hub, "BOTTOMRIGHT", -18, 18)   -- symmetric with the ~18px left margin, clear of the dialog border

    local optionsPane = CreateFrame("Frame", "LoomHubContentOptions", contentHost)
    optionsPane:SetPoint("TOPLEFT", contentHost, "TOPLEFT", 4, -30)   -- leave a title strip for the system name header
    optionsPane:SetPoint("BOTTOMLEFT", contentHost, "BOTTOMLEFT", 4, 4)
    local optBg = optionsPane:CreateTexture(nil, "BACKGROUND")
    optBg:SetTexture(WHITE8); optBg:SetAllPoints(optionsPane); optBg:SetVertexColor(0.04, 0.045, 0.07, 0.9)
    optionsPane:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
                              insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    optionsPane:SetBackdropBorderColor(unpack(GOLD))
    optionsPane:Hide()
    contentHost.optionsPane = optionsPane

    local detailPane = CreateFrame("Frame", "LoomHubContentDetail", contentHost)
    detailPane:SetPoint("TOPLEFT", optionsPane, "TOPRIGHT", 10, 0)
    detailPane:SetPoint("BOTTOMRIGHT", contentHost, "BOTTOMRIGHT", -4, 4)
    local detBg = detailPane:CreateTexture(nil, "BACKGROUND")
    detBg:SetTexture(WHITE8); detBg:SetAllPoints(detailPane); detBg:SetVertexColor(0.93, 0.88, 0.74, 0.94)
    detailPane:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
                             insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    detailPane:SetBackdropBorderColor(0.45, 0.36, 0.20)
    detailPane:Hide()
    contentHost.detailPane = detailPane

    local function LayoutPanes()
        local innerW = (contentHost:GetWidth() or 0) - 8
        if innerW < 1 then return end
        optionsPane:SetWidth(math.floor(0.38 * innerW))
    end
    contentHost:SetScript("OnSizeChanged", LayoutPanes)
    LayoutPanes()

    -- System-name header, centered in the title strip left above the panes. Enlarged + outlined so the
    -- active system (Perks / Ascendance / ...) reads clearly on every panel.
    contentTitle = contentHost:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    contentTitle:SetPoint("TOP", contentHost, "TOP", 0, -6); contentTitle:SetTextColor(unpack(GOLD))
    do local fp, _, fl = contentTitle:GetFont(); contentTitle:SetFont(fp, 19, (fl and fl ~= "" and fl) or "OUTLINE") end

    infoText = contentHost:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    infoText:SetPoint("CENTER", contentHost, "CENTER", 0, 0)
    infoText:SetWidth(460); infoText:SetJustifyH("CENTER"); infoText:SetWordWrap(true)
    infoText:SetTextColor(unpack(INFO)); infoText:Hide()

    -- group systems by category + expose the label->sys lookup
    local byCat = {}
    for _, s in ipairs(SYSTEMS) do
        byCat[s.cat] = byCat[s.cat] or {}
        table.insert(byCat[s.cat], s)
        sysBtnLookup[s.label] = s
    end

    -- ShowCategory: lay out that category's system buttons (pooled) + select nothing yet.
    ShowCategory = function(cat)
        selectedCategory = cat
        UndockCurrent()
        contentTitle:SetText(Color(P.hexGold, cat)); contentTitle:Show()
        infoText:SetText(Color(P.hexMuted, "Choose a " .. cat .. " system above.")); infoText:Show()
        -- category button highlight
        for i, c in ipairs(CATEGORY_ORDER) do
            if c == cat then catButtons[i]:LockHighlight() else catButtons[i]:UnlockHighlight() end
        end
        -- lay out system buttons in a wrapping grid
        for _, b in ipairs(sysButtons) do b:Hide() end
        local list = byCat[cat] or {}
        local BW, BH, GX, GY, PADX = 150, 26, 8, 6, 2
        local perRow = math.max(1, math.floor((sysArea:GetWidth() or 940) / (BW + GX)))
        for i, sys in ipairs(list) do
            local b = sysButtons[i]
            if not b then
                b = CreateFrame("Button", "LoomHubSysBtn" .. i, sysArea, "UIPanelButtonTemplate")
                b:SetSize(BW, BH)
                sysButtons[i] = b
            end
            local col = (i - 1) % perRow
            local row = math.floor((i - 1) / perRow)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", sysArea, "TOPLEFT", PADX + col * (BW + GX), -(row * (BH + GY)))
            b:SetText(LoomHub_DisplayLabel(sys))
            b._sys = sys
            if sys.vigil then vigilBtn, vigilBtnSys = b, sys end
            b:SetScript("OnClick", function() ShowSystem(sys) end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                GameTooltip:SetText(LoomHub_DisplayLabel(sys), unpack(GOLD))
                if sys.tip then GameTooltip:AddLine(sys.tip, 0.9, 0.9, 0.9, true) end
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            b:Show()
        end
        -- Auto-size the system-button area to however many rows THIS category needs, so the content
        -- host (anchored to sysArea's BOTTOM) shifts down instead of the extra rows overlapping the
        -- system-name title. Each category now sizes itself to its button count.
        local rows = math.max(1, math.ceil(#list / perRow))
        sysArea:SetHeight(rows * (BH + GY) + 6)
    end

    ShowCategory(CATEGORY_ORDER[1])

    if UISpecialFrames then table.insert(UISpecialFrames, "LoomHubFrame") end
end

-- ════ Public API (names/signatures UNCHANGED — LoomHub_Preload.lua hooks these) ═
function LoomHub_Toggle()
    if not hub then Build() end
    if hub:IsShown() then hub:Hide() else hub:Show() end
end

function CoffingQuest_ToggleCompanions() LoomHub_Show("Companions") end

function LoomHub_Show(label)
    if not hub then Build() end
    if not hub:IsShown() then hub:Show() end
    local sys = sysBtnLookup[label]
    if not sys then return end
    if selectedCategory ~= sys.cat and ShowCategory then ShowCategory(sys.cat) end
    ShowSystem(sys)
end

function LoomHub_ShowCategory(cat)
    if not hub then Build() end
    if not hub:IsShown() then hub:Show() end
    if ShowCategory then ShowCategory(cat) end
end

function LoomHub_ShowProfessions() LoomHub_Show("Professions") end

SLASH_LOOMHUB1 = "/loom"
SLASH_LOOMHUB2 = "/loomhub"
SlashCmdList["LOOMHUB"] = LoomHub_Toggle

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "Loom Hub") .. " loaded — type " .. Color(P.hexFrost, "/loom") .. " to open.")

-- ════ Game-menu "Loom Hub" button ═════════════════════════════════════════════
do
    local loomMenuButton
    local heightGrown = false
    local function PositionLoomMenuButton()
        local menu = _G.GameMenuFrame
        if not (menu and loomMenuButton) then return end
        loomMenuButton:SetParent(menu)
        loomMenuButton:SetFrameStrata(menu:GetFrameStrata())
        loomMenuButton:SetFrameLevel((menu:GetFrameLevel() or 1) + 20)
        loomMenuButton:ClearAllPoints()
        local anchor = _G.DragonUIGameMenuButton
        if anchor and anchor:IsShown() then
            loomMenuButton:SetPoint("TOP", anchor, "BOTTOM", 0, -1)
        else
            local stock = _G.GameMenuButtonContinue or _G.GameMenuButtonLogout or _G.GameMenuButtonQuit
            if stock then loomMenuButton:SetPoint("TOP", stock, "BOTTOM", 0, -14)
            else loomMenuButton:SetPoint("TOP", menu, "TOP", 0, -200) end
        end
        if not heightGrown then
            heightGrown = true
            menu:SetHeight((menu:GetHeight() or 0) + (loomMenuButton:GetHeight() or 16) + 1)
        end
        local fb, bb = menu:GetBottom(), loomMenuButton:GetBottom()
        if fb and bb and bb < (fb + 8) then menu:SetHeight(menu:GetHeight() + ((fb + 8) - bb) + 2) end
    end
    local function EnsureLoomMenuButton()
        local menu = _G.GameMenuFrame
        if not menu then return end
        if not loomMenuButton then
            loomMenuButton = CreateFrame("Button", "LoomHubGameMenuButton", menu, "GameMenuButtonTemplate")
            loomMenuButton:SetText("Loom Hub")
            loomMenuButton:SetScript("OnClick", function()
                HideUIPanel(_G.GameMenuFrame)
                if type(LoomHub_Toggle) == "function" then LoomHub_Toggle() end
            end)
        end
        loomMenuButton:Show(); PositionLoomMenuButton()
    end
    local fr = CreateFrame("Frame")
    fr:RegisterEvent("PLAYER_LOGIN")
    fr:SetScript("OnEvent", function(self)
        self:UnregisterEvent("PLAYER_LOGIN")
        if not _G.GameMenuFrame then return end
        EnsureLoomMenuButton()
        hooksecurefunc(_G.GameMenuFrame, "Show", function() EnsureLoomMenuButton() end)
        _G.GameMenuFrame:HookScript("OnShow", function() EnsureLoomMenuButton() end)
        if _G.GameMenuFrame_UpdateVisibleButtons then
            hooksecurefunc("GameMenuFrame_UpdateVisibleButtons", function() EnsureLoomMenuButton() end)
        end
    end)
end

-- Keep the Vigil system button's label in sync with guild membership.
do
    local gf = CreateFrame("Frame")
    gf:RegisterEvent("PLAYER_GUILD_UPDATE")
    gf:RegisterEvent("PLAYER_ENTERING_WORLD")
    gf:SetScript("OnEvent", function()
        if vigilBtn and vigilBtnSys and vigilBtn._sys == vigilBtnSys and vigilBtn:IsShown() then
            vigilBtn:SetText(LoomHub_DisplayLabel(vigilBtnSys))
        end
    end)
end

-- ════ "Loom Hub" minimap button ═══════════════════════════════════════════════
do
    local function DB()
        LoomHubDB = LoomHubDB or {}
        if LoomHubDB.minimapPos == nil then LoomHubDB.minimapPos = 165 end
        if LoomHubDB.hideMinimap == nil then LoomHubDB.hideMinimap = false end
        return LoomHubDB
    end
    local mb = CreateFrame("Button", "LoomHubMinimapButton", Minimap)
    mb:SetFrameStrata("MEDIUM"); mb:SetFrameLevel(8); mb:SetSize(31, 31)
    mb:RegisterForClicks("LeftButtonUp", "RightButtonUp"); mb:RegisterForDrag("LeftButton"); mb:SetMovable(true)
    local icon = mb:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20); icon:SetPoint("TOPLEFT", mb, "TOPLEFT", 6, -6)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09"); icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    local overlay = mb:CreateTexture(nil, "OVERLAY")
    overlay:SetSize(53, 53); overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); overlay:SetPoint("TOPLEFT")
    local hl = mb:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"); hl:SetAllPoints(icon)
    local function UpdatePosition()
        local angle = math.rad(DB().minimapPos or 165)
        mb:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * 80, math.sin(angle) * 80)
    end
    local function OnUpdateDrag()
        local mx, my = Minimap:GetCenter()
        local px, py = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale()
        if not (mx and px and scale and scale > 0) then return end
        px, py = px / scale, py / scale
        DB().minimapPos = math.deg(math.atan2(py - my, px - mx)) % 360
        UpdatePosition()
    end
    mb:SetScript("OnDragStart", function(self) self:LockHighlight(); self:SetScript("OnUpdate", OnUpdateDrag); self.isMoving = true; GameTooltip:Hide() end)
    mb:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil); self:UnlockHighlight(); self.isMoving = false; UpdatePosition() end)
    mb:SetScript("OnEnter", function(self)
        if self.isMoving then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("|cffffd700Loom Hub|r")
        GameTooltip:AddLine("Open every CoffingQuest custom system in one window.", 0.9, 0.85, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff7a7280Click to toggle.  Drag to move around the minimap.|r")
        GameTooltip:Show()
    end)
    mb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    mb:SetScript("OnClick", function() if type(LoomHub_Toggle) == "function" then LoomHub_Toggle() end end)
    local boot = CreateFrame("Frame")
    boot:RegisterEvent("PLAYER_LOGIN")
    boot:SetScript("OnEvent", function(self)
        self:UnregisterEvent("PLAYER_LOGIN"); UpdatePosition()
        if DB().hideMinimap then mb:Hide() else mb:Show() end
    end)
    SLASH_LOOMHUBBTN1 = "/loombutton"; SLASH_LOOMHUBBTN2 = "/loombtn"
    SlashCmdList["LOOMHUBBTN"] = function()
        DB().hideMinimap = not DB().hideMinimap
        if DB().hideMinimap then mb:Hide(); DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "Loom Hub") .. " minimap button hidden (/loombutton to show).")
        else mb:Show(); UpdatePosition(); DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "Loom Hub") .. " minimap button shown.") end
    end
end
