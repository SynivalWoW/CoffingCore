--[[ !LoomShim/shim.lua

     Project Ascension's custom client exposes dozens of native C_* API
     namespaces and Enum.* tables that a stock 3.3.5 client lacks. Bundled
     Ascension UIs reference them at load time, so without these they error out
     before rendering.

     Strategy (folder starts with "!" so it loads first):
       * A finite, hand-maintained list of C_* namespaces is pre-vivified as stub
         tables (see the loop below) so C_Foo.Bar() returns nil instead of
         throwing. We deliberately do NOT use a _G catch-all metatable — it taints
         Blizzard's secure menu path (see the long note at the pre-populate loop).
         A NEW bundled UI that reads more C_* namespaces must ADD them to the list.
       * Real implementations for the namespaces the portable systems actually
         need (C_CVar, C_Config, C_Logger, C_Spell, C_GameMode).
       * Enum.* members auto-assign stable numbers; ItemQuality is canonical.

     Deeper namespaces (C_Manastorm, C_VanityCollection, ...) get real,
     server-backed implementations in their own system modules; until then the
     auto-stub keeps the UI alive. Set LoomShimDebug = true to log unimplemented
     C_ calls (handy when bringing a system online).
]]

LoomShimDebug = LoomShimDebug or false

local function dbg(msg)
    if LoomShimDebug then
        DEFAULT_CHAT_FRAME:AddMessage("|cff8b5cff[LoomShim]|r " .. msg)
    end
end

-- Shared inert nil-returning function handed back to SECURE callers from the
-- stub metatables. Because it is never rawset into any global table, returning
-- it adds no per-key insecure closure to a secure read and keeps the table clean.
local function SECURE_NOOP() return nil end

-- A namespace whose missing members become nil-returning stub functions.
-- TAINT GUARD: this __index fires when ANY code reads a missing member off an
-- already-vivified C_* table (e.g. C_Foo.Bar). Blizzard's secure ESC/menu path
-- can read such tables, and creating+returning an insecure closure on a secure
-- path taints it (blamed on this addon). When the caller is secure, hand back a
-- shared inert closure WITHOUT rawset'ing into the table, so we add no taint and
-- don't poison the table for later insecure reads.
local function makeStubNamespace(nsName)
    return setmetatable({}, {
        __index = function(t, key)
            if issecure() then return SECURE_NOOP end
            local fn = function()
                dbg(nsName .. "." .. tostring(key) .. "() — stub (nil)")
                return nil
            end
            rawset(t, key, fn)
            return fn
        end,
    })
end

-- Pre-create the finite set of C_* API namespaces the bundled Ascension UIs read.
-- We deliberately do NOT install a catch-all __index on _G. That metamethod runs
-- as INSECURE addon code whenever Blizzard's SECURE ESC/GameMenu path reads a
-- missing global (e.g. DragonUI's gamemenu reads _G.EscapeMenu / _G.EscapeMenuButton1
-- on the secure GameMenu show). issecure() returns FALSE *inside* the metamethod —
-- the metamethod is itself insecure addon code — so no `if issecure()` guard can
-- ever save it: it taints the secure path and produces "!LoomShim has been
-- blocked from an action only available to the Blizzard UI." A finite pre-populate
-- leaves _G metatable-free, so the secure path never dispatches our code at all.
-- Each namespace is a stub table whose OWN per-table __index only fires when that
-- specific (custom) namespace is read — which only the insecure Ascension UI does.
for _, n in ipairs({
    -- namespaces that get real implementations attached just below
    "C_CVar", "C_Config", "C_Logger", "C_Spell", "C_GameMode", "C_Player",
    "C_PrimaryStat", "C_ClassInfo", "C_NamePlateManager",
    -- pure stub namespaces the bundled Ascension UIs dereference
    "C_AccountInfo", "C_Appearance", "C_AppearanceCollection", "C_AppearanceOutfit",
    "C_BuildCreator", "C_BuildDraft", "C_BuildEditor", "C_CallboardCache", "C_Challenge",
    "C_CharacterAdvancement", "C_CustomStore", "C_DraftRewards", "C_Gossip", "C_Hook",
    "C_Instance", "C_Item", "C_ItemSet", "C_Keystones", "C_Manastorm", "C_MysticEnchant",
    "C_MysticEnchantPreset", "C_MythicPlus", "C_PetJournal", "C_PopupQueue", "C_PvP",
    "C_Quest", "C_Realm", "C_Serialize", "C_SkillCard", "C_SkillCardCollection",
    "C_TemporalContracts", "C_Texture", "C_Timer", "C_TrialCreator", "C_Tutorial",
    "C_UICamera", "C_Ulduar", "C_VanityCollection", "C_Wildcard", "C_WildcardRewards",
    "C_WorldMap",
    -- Narcissus retroport (CoffingQuest): C_* the paperdoll studio + its kept modules
    -- read. Nil-stubs here just stop "index nil" load crashes; the paperdoll-critical
    -- ones (C_Item / C_Container / C_PaperDollInfo / C_EquipmentSet / C_TooltipInfo /
    -- C_UnitAuras / C_TransmogCollection) get REAL WotLK mappings in
    -- API\APITransition_WOTLK.lua (Phase 1). The Tier-C namespaces (C_Traits /
    -- C_Soulbinds / C_Azerite* / C_ClassTalents / ...) are harmless extras — their
    -- Narcissus modules are commented out of Narcissus.toc.
    "C_AchievementInfo", "C_AddOns", "C_AreaPoiInfo", "C_ArtifactUI", "C_AzeriteEmpoweredItem",
    "C_AzeriteEssence", "C_AzeriteItem", "C_BattleNet", "C_Calendar", "C_ChallengeMode",
    "C_ChatInfo", "C_ClassColor", "C_ClassTalents", "C_ColorUtil", "C_Container",
    "C_CovenantSanctumUI", "C_Covenants", "C_CreatureInfo", "C_CurrencyInfo", "C_DateAndTime",
    "C_EncounterJournal", "C_EquipmentSet", "C_FriendList", "C_GamePad", "C_GossipInfo",
    "C_KeyBindings", "C_LFGInfo", "C_LegendaryCrafting", "C_LootJournal", "C_MajorFactions",
    "C_Map", "C_MapExplorationInfo", "C_Minimap", "C_ModelInfo", "C_MountJournal",
    "C_PaperDollInfo", "C_PerksActivities", "C_PerksProgram", "C_PetBattles", "C_PlayerInfo",
    "C_PlayerInteractionManager", "C_QuestLog", "C_RaidLocks", "C_RemixArtifactUI",
    "C_Reputation", "C_Secrets", "C_Soulbinds", "C_SpecializationInfo", "C_SpellBook",
    "C_StableInfo", "C_StringUtil", "C_SuperTrack", "C_TooltipInfo", "C_ToyBox",
    "C_TradeSkillUI", "C_Traits", "C_Transmog", "C_TransmogCollection", "C_TransmogOutfitInfo",
    "C_TransmogSets", "C_UI", "C_UnitAuras",
}) do
    if rawget(_G, n) == nil then rawset(_G, n, makeStubNamespace(n)) end
end

-- ── real implementations for the common namespaces ───────────────────────────
-- (Reading C_X here auto-creates its stub table via the metatable above; we
--  then attach real functions, overriding the auto-stub for those members.)

-- C_CVar: typed wrappers around stock CVars (dot-called).
local function num(v, d) v = tonumber(v); if v == nil then return d end; return v end
-- In-memory fallback store for custom CVars the stock client rejects (SetCVar errors on an
-- unknown name, which we pcall-swallow). The Ascension CA UI writes caLastClass/caLastSpec/
-- etc. and reads them back to restore the last view; without persistence C_CVar.Get returned
-- nil and CHARACTER_ADVANCEMENT_CLASS_SPEC_ORDER[Get("caLastClass")] nil-indexed. Store the
-- value in Lua and fall back to it when GetCVar has no real CVar of that name.
local cvarStore = {}
local function getcv(k) local v = GetCVar(k); if v ~= nil then return v end; return cvarStore[k] end
local function setcv(k, v) cvarStore[k] = (v ~= nil) and tostring(v) or nil; if SetCVar then pcall(SetCVar, k, v) end end
C_CVar.GetNumber        = function(k) return num(getcv(k), 0) end
C_CVar.GetBool          = function(k) return num(getcv(k), 0) ~= 0 end
C_CVar.GetString        = function(k) return getcv(k) end
C_CVar.Get              = function(k) return getcv(k) end
C_CVar.GetDefaultNumber = function(k) return num(GetCVarDefault and GetCVarDefault(k), 0) end
C_CVar.GetDefaultBool   = function(k) return num(GetCVarDefault and GetCVarDefault(k), 0) ~= 0 end
C_CVar.GetMin           = function(k) return GetCVarMin and num(GetCVarMin(k), 0) or 0 end
C_CVar.GetMax           = function(k) return GetCVarMax and num(GetCVarMax(k), 1) or 1 end
C_CVar.Set              = function(k, v) setcv(k, v) end
-- retail-signature members (Narcissus etc. capture these directly; without
-- them the auto-stub hands back nil-returning functions and camera/shoulder
-- CVar reads silently break):
C_CVar.GetCVar          = function(k) return getcv(k) end
C_CVar.SetCVar          = function(k, v) setcv(k, v) end
C_CVar.GetCVarBool      = function(k) local v = getcv(k); return v ~= nil and v ~= "0" end
C_CVar.GetCVarDefault   = function(k) return GetCVarDefault and GetCVarDefault(k) end
C_CVar.RegisterCVar     = function(k, v) if v ~= nil and cvarStore[k] == nil then cvarStore[k] = tostring(v) end end

-- C_Config: feature flags. Unknown custom features default OFF so optional UI
-- paths stay hidden. Override keys here as systems come online.
local CONFIG_BOOL = {
    -- e.g. CONFIG_MANASTORM_LOADOUTS_ENABLED = true,
}
C_Config.GetBoolConfig = function(key) return CONFIG_BOOL[key] == true end
C_Config.GetConfig     = function(key) return CONFIG_BOOL[key] end
C_Config.GetIntConfig  = function(_key) return 0 end

-- C_Logger: route to debug only.
C_Logger.Error = function(msg) dbg("ERROR: " .. tostring(msg)) end
C_Logger.Warn  = function(msg) dbg("WARN: " .. tostring(msg)) end
C_Logger.Info  = function() end
C_Logger.Debug = function() end

-- C_Spell: cheap truths; everything else auto-stubs.
C_Spell.HasRuneUI = function() return false end

-- C_GameMode: no custom game mode active by default.
C_GameMode.IsGameModeActive = function(_mode) return false end
C_GameMode.GetActiveGameMode = function() return nil end

-- C_Player: Ascension UIs query these (Manastorm gating, etc.) with COLON
-- syntax (C_Player:IsMaxLevel()), so each takes a leading self we ignore.
-- Backed by stock 3.3.5 globals so the answers are real, not inert nil.
local PLAYER_CAP = MAX_PLAYER_LEVEL or 80
C_Player.IsMaxLevel = function() return UnitLevel("player") >= (MAX_PLAYER_LEVEL or PLAYER_CAP) end
C_Player.IsDead     = function() return UnitIsDeadOrGhost("player") and true or false end
C_Player.IsGhost    = function() return UnitIsGhost("player") and true or false end
-- "Hero" is an Ascension game-mode concept with no 3.3.5 analogue → false.
C_Player.IsHero     = function() return false end
C_Player.GetLevel   = function() return UnitLevel("player") end

-- C_PrimaryStat: Ascension hero-mode stat pick; no 3.3.5 analogue. Return nil
-- so callers treat it as "unset" (matches the auto-stub contract, but explicit).
C_PrimaryStat.GetActivePrimaryStat = function() return nil end
C_PrimaryStat.HasActivePrimaryStat = function() return false end

-- C_ClassInfo.GetSpecInfo(class, spec): the Inspect build panel reads .Name off
-- the result. 3.3.5 has no spec metadata, so return a non-nil table with a
-- best-effort name instead of nil (which would error on field access).
C_ClassInfo.GetSpecInfo = function(_class, spec)
    return { Name = spec and ("Spec " .. tostring(spec)) or "Spec", ID = spec or 0, Icon = "Interface\\Icons\\INV_Misc_QuestionMark" }
end

-- C_NamePlateManager: Ascension's nameplate driver expects UNIT-ASSOCIATED
-- nameplates (frame._unit, per-unit add/remove) — a client-engine feature that
-- stock 3.3.5 lacks (its nameplates are anonymous WorldFrame children). So we
-- make it LOAD-SAFE and honour size requests; the empty plate iterator means
-- the custom per-unit restyling is a no-op (stock nameplates remain). Full
-- functionality would require the custom client EXE, which is out of scope for
-- a server-side module.
do
    local npW, npH = 110, 45
    C_NamePlateManager.GetNamePlateSize = function() return npW, npH end
    C_NamePlateManager.SetNamePlateSize = function(w, h)
        npW = tonumber(w) or npW
        npH = tonumber(h) or npH
        if SetCVar then
            pcall(SetCVar, "nameplateWidth", npW)
            pcall(SetCVar, "nameplateHeight", npH)
        end
    end
    C_NamePlateManager.RefreshNamePlateSize = function() end
    C_NamePlateManager.SetEnableResizeNamePlates = function() end
    C_NamePlateManager.DisableBlizzPlate = function() end
    C_NamePlateManager.ApplyFPSIncrease = function() end
    C_NamePlateManager.IsNamePlateMoving = function() return false end
    -- Iterator form: `for f in C_NamePlateManager.EnumerateActiveNamePlates()`.
    local function noPlates() return nil end
    C_NamePlateManager.EnumerateActiveNamePlates = function() return noPlates end
end

-- ── Enum.* ───────────────────────────────────────────────────────────────────
-- Members auto-assign stable distinct numbers per namespace; sub-namespaces are
-- created on demand. ItemQuality uses canonical WoW values.
local function makeEnum()
    local n = -1
    return setmetatable({}, {
        __index = function(t, key)
            -- TAINT GUARD: secure code (the ESC/menu path can read Enum.*) must
            -- not trigger an insecure rawset; return a stable 0 without mutating.
            if issecure() then return 0 end
            n = n + 1
            rawset(t, key, n)
            return n
        end,
    })
end

-- Pre-populate the finite set of Enum.* sub-namespaces the bundled Ascension UIs
-- read. As with _G above, we do NOT install a catch-all __index on the global Enum
-- table: stock 3.3.5 FrameXML has no Enum, but other addons can read Enum.* on a
-- secure path, and our insecure __index would taint it (same blame/mechanism as the
-- _G case). Each sub-enum keeps its own makeEnum() __index, which fires only for the
-- insecure UI that names it.
Enum = Enum or {}
for _, n in ipairs({
    "ArmorSIDSubClass", "ArmorSubClassSID", "BuildCategory", "BuildCreateCategory",
    "BuildDifficulty", "BuildFilter", "BuildSort", "BuildSpellFlags", "CALearnResult",
    "CAUnlearnResult", "ChallengeDifficulty", "ChallengeFilter", "ChallengeResponse",
    "ChallengeStopResponse", "CharacterAdvancementFlag", "ClassArmorType", "ClassFile",
    "ClassRole", "CustomStores", "ECCollectionTabs", "ECFilters", "ECRarityFilters",
    "ECSlotBorderStylesKnown", "ECSlotBorderStylesUnKnown", "ECSlotQualityJewelStyles",
    "ECSlotStates", "ECSlotTabs", "EnchantQualityEnum", "GameMode", "ItemClass",
    "PrimaryStat", "SkillCardFilters", "SkillCardPurchaseCardTypes", "SkillCardQuality",
    "SkillCardTabs", "SkillCardType", "SpellQuality", "TraitNodeEntryType",
    "TrialActivateResponse", "TrialDeactivateResponse", "TrialSaveResponse", "UnlearnCost",
    "VanityCategory", "VanityCurrency", "VanityFlags", "WeaponSIDSubClass", "WeaponSubClassSID",
    -- Narcissus retroport: Enum sub-namespaces its kept modules dereference.
    "TooltipDataLineType", "TooltipDataType", "TransmogType", "TransmogSource", "TransmogModification",
    "TransmogOutfitSlot", "TransmogOutfitSlotOption", "TransmogOutfitDisplayType",
    "PlayerInteractionType", "UITextureSliceMode", "SpellBookSpellBank",
    "SoulbindNodeState", "SoulbindConduitType", "ModelBlendOperation",
}) do
    if rawget(Enum, n) == nil then rawset(Enum, n, makeEnum()) end
end

rawset(Enum, "ItemQuality", {
    Poor = 0, Common = 1, Uncommon = 2, Rare = 3,
    Epic = 4, Legendary = 5, Artifact = 6, Heirloom = 7,
    WoWToken = 8, Vanity = 9,
})

-- ── shared CoffingQuest palette for bundled Ascension addons ──────────────────
-- Loads first, so any bundled Ascension UI can theme to CoffingQuest via the
-- global `LoomCQ` (mirrors the Loom addon's Loom.Theme so the whole client
-- suite stays consistent). RGB are 0..1; hex* are |cffRRGGBB bodies.
LoomCQ = LoomCQ or {
    font     = "Interface\\AddOns\\!LoomShim\\assets\\LifeCraft_Font.ttf",
    stone950 = { 0.055, 0.051, 0.071 },
    stone800 = { 0.122, 0.110, 0.145 },
    stone400 = { 0.478, 0.447, 0.502 },
    gold300  = { 1.000, 0.788, 0.290 },
    gold500  = { 0.839, 0.659, 0.220 },
    gold700  = { 0.522, 0.373, 0.090 },
    frost400 = { 0.298, 0.761, 1.000 },
    arcane400 = { 0.639, 0.208, 0.933 },
    fg1      = { 0.910, 0.890, 0.929 },
    hexGold  = "ffc94a", hexFrost = "4cc2ff", hexFg = "e8e3ed", hexMuted = "7a7280",
}

-- ── shared 3-logo crossfade watermark/splash ─────────────────────────────────
-- LoomCQ.InstallLogoCrossfade(frame, opts) — installs the CoffingQuest logo
-- crossfade (logo2 -> logo -> logo3, looping) onto `frame`, driven by the
-- frame's own OnUpdate (HookScript, so it composes with existing handlers). The
-- two textures STRETCH to fill the frame (anchored to its edges with an optional
-- inset) so the art fits whatever panel hosts it, instead of a fixed square.
-- 3.3.5-safe: no C_Timer, no SetShown — pure OnUpdate + Show/Hide/SetAlpha.
--
-- opts (all optional):
--   logos   = { tex1, tex2, tex3 }  texture paths (default = Torment's logos)
--   alpha   = base alpha (default 0.32; HubLauncher uses ~0.20 watermark)
--   hold    = seconds each logo is held   (default 5.0)
--   fade    = crossfade seconds           (default 1.0)
--   layer   = draw layer (default "BORDER" — above backdrop, below content)
--   inset   = edge inset in px (default 0; stretches edge-to-edge)
-- Returns the two textures (bgA, bgB) for callers that want to tweak them.
function LoomCQ.InstallLogoCrossfade(frame, opts)
    if not frame or not frame.CreateTexture then return end
    opts = opts or {}
    local LOGOS = opts.logos or {
        "Interface\\AddOns\\CoffingQuest_Torment\\assets\\logo2",
        "Interface\\AddOns\\CoffingQuest_Torment\\assets\\logo",
        "Interface\\AddOns\\CoffingQuest_Torment\\assets\\logo3",
    }
    local BASE_A = opts.alpha or 0.32
    local HOLD   = opts.hold  or 5.0
    local FADE   = opts.fade  or 1.0
    local LAYER  = opts.layer or "BORDER"
    local INSET  = opts.inset or 0

    local bgA = frame:CreateTexture(nil, LAYER)
    bgA:SetPoint("TOPLEFT", frame, "TOPLEFT", INSET, -INSET)
    bgA:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -INSET, INSET)
    bgA:SetTexture(LOGOS[1]); bgA:SetAlpha(BASE_A)

    local bgB = frame:CreateTexture(nil, LAYER)
    bgB:SetPoint("TOPLEFT", frame, "TOPLEFT", INSET, -INSET)
    bgB:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -INSET, INSET)
    bgB:SetAlpha(0)

    local idx, t, fading, pending = 1, 0, false, 2
    frame:HookScript("OnUpdate", function(self, elapsed)
        if not self:IsShown() then return end
        t = t + (elapsed or 0)
        if not fading then
            if t >= HOLD then
                t = 0; fading = true
                pending = (idx % #LOGOS) + 1
                bgB:SetTexture(LOGOS[pending]); bgB:SetAlpha(0)
            end
        else
            local p = t / FADE
            if p >= 1 then
                idx = pending
                bgA:SetTexture(LOGOS[idx]); bgA:SetAlpha(BASE_A)
                bgB:SetAlpha(0)
                fading = false; t = 0
            else
                bgA:SetAlpha(BASE_A * (1 - p))
                bgB:SetAlpha(BASE_A * p)
            end
        end
    end)
    return bgA, bgB
end

-- ── Narcissus retroport: retail globals with real 3.3.5 implementations ─────
-- (paperdoll studio, see Narcissus/API/APITransition_WOTLK.lua for the C_*
--  members; these are the plain-global retail APIs its files capture at load.)
--
--  retail API                     -> 3.3.5 backing
--  ---------------------------------------------------------------
--  LE_UNIT_STAT_*                 -> UnitStat indices (1 Str, 2 Agi, 3 Sta, 4 Int)
--  GetPhysicalScreenSize()        -> GetScreenResolutions()[GetCurrentResolution()]
--  GetItemInfoInstant(item)       -> GetItemIcon probe (crash-safe) + GetItemInfo
--  GetDetailedItemLevelInfo(item) -> select(4, GetItemInfo(...))
--  GetClassColor(classFile)       -> RAID_CLASS_COLORS
--  GetMouseFoci()                 -> { GetMouseFocus() }
--  GetSpecialization()            -> dominant talent tree of the active group
--  GetInventoryItemsForSlot       -> {} (transmog source scan: no 3.3.5 analogue)
--  EJ_* (Encounter Journal)       -> inert stubs (no EJ before 4.2; Tier-C path)
--  ItemUtil / AzeriteUtil         -> minimal stubs (transmog info / azerite = none)

if not LE_UNIT_STAT_STRENGTH then
    LE_UNIT_STAT_STRENGTH, LE_UNIT_STAT_AGILITY, LE_UNIT_STAT_STAMINA, LE_UNIT_STAT_INTELLECT = 1, 2, 3, 4
end
if not LE_MODEL_BLEND_OPERATION_NONE then
    LE_MODEL_BLEND_OPERATION_NONE, LE_MODEL_BLEND_OPERATION_ANIM = 0, 1
end
if not LE_FRAME_TUTORIAL_LINK_TRANSMOG_OUTFIT then
    LE_FRAME_TUTORIAL_LINK_TRANSMOG_OUTFIT, LE_FRAME_TUTORIAL_LINK_TRANSMOG_CUSTOM_SET = 60, 61
end

if not GetPhysicalScreenSize then
    function GetPhysicalScreenSize()
        local resolutions = { GetScreenResolutions() }
        local current = resolutions[GetCurrentResolution() or 0]
        if type(current) == "string" then
            local w, h = current:match("(%d+)%s*x%s*(%d+)")
            if w and h then return tonumber(w), tonumber(h) end
        end
        return math.floor(GetScreenWidth() + 0.5), math.floor(GetScreenHeight() + 0.5)
    end
end

-- CRASH-SAFE CONTRACT (see fw_itemloader.lua): never GetItemInfo an id whose
-- record the client DB lacks — GetItemIcon is the safe "is it known?" probe.
if not GetItemInfoInstant then
    function GetItemInfoInstant(item)
        if item == nil then return end
        local icon = GetItemIcon(item)
        if not icon then return end
        local _, link, _, _, _, itemType, itemSubType, _, itemEquipLoc = GetItemInfo(item)
        local itemID = tonumber(type(item) == "number" and item
            or (type(item) == "string" and (item:match("item:(%d+)") or (link and link:match("item:(%d+)")))))
        -- 3.3.5 GetItemInfo has no numeric class/subclass ids; callers here key
        -- off equipLoc/icon, so 0,0 is a safe tail.
        return itemID or 0, itemType, itemSubType, itemEquipLoc, icon, 0, 0
    end
end

if not GetDetailedItemLevelInfo then
    function GetDetailedItemLevelInfo(item)
        if item == nil or not GetItemIcon(item) then return end
        local ilvl = select(4, GetItemInfo(item))
        return ilvl, false, ilvl   -- effective, isPreview, base
    end
end

if not GetClassColor then
    function GetClassColor(classFile)
        local c = RAID_CLASS_COLORS and classFile and RAID_CLASS_COLORS[classFile]
        if c then return c.r, c.g, c.b, c.colorStr or "ffffffff" end
        return 1, 1, 1, "ffffffff"
    end
end

if not GetMouseFoci then
    function GetMouseFoci()
        local f = GetMouseFocus and GetMouseFocus()
        return f and { f } or {}
    end
end

if not GetMaxLevelForExpansionLevel then
    function GetMaxLevelForExpansionLevel(expansion)
        local caps = { [0] = 60, [1] = 70, [2] = 80 }
        return caps[expansion] or (MAX_PLAYER_LEVEL or 80)
    end
end
if not GetMaxLevelForPlayerExpansion then
    function GetMaxLevelForPlayerExpansion()
        return MAX_PLAYER_LEVEL or 80
    end
end

if not GetHaste then
    -- retail GetHaste() = melee haste %; back it with the 3.3.5 rating bonus.
    function GetHaste()
        return (GetCombatRatingBonus and GetCombatRatingBonus(CR_HASTE_MELEE or 18)) or 0
    end
end

-- Mastery is a Cata+ stat: honest zeros. bonusCoeff 0 zeroes out every
-- "rating * coeff" formula, and CR_MASTERY aliases a VALID 3.3.5 rating index
-- (25 = armor pen) so GetCombatRatingBonus(CR_MASTERY) can never go out of
-- range on the real client — its result is always multiplied by the 0 coeff.
if not GetMasteryEffect then
    function GetMasteryEffect() return 0, 0 end
end
if not CR_MASTERY then CR_MASTERY = 25 end

if not GetRealmID then
    function GetRealmID() return 1 end   -- 3.3.5 exposes no realm id
end

if not IsPlayerMoving then
    -- real 3.3.5 backing: unit speed
    function IsPlayerMoving()
        return (GetUnitSpeed and (GetUnitSpeed("player") or 0) > 0) or false
    end
end

if not IsSubmerged then
    -- real 3.3.5 backing: swimming state
    function IsSubmerged()
        return (IsSwimming and IsSwimming()) or false
    end
end

-- 3.3.5 GetUnitSpeed returns only currentSpeed; retail adds runSpeed,
-- flightSpeed, swimSpeed. Extend with the 3.3.5 base speeds (7 yd/s ground
-- =100%, 4.72 swim) so movement-speed math gets numbers, not nils.
do
    local origGetUnitSpeed = GetUnitSpeed
    if origGetUnitSpeed then
        -- only wrap the single-return 3.3.5 form
        if select("#", origGetUnitSpeed("player")) == 1 then
            function GetUnitSpeed(unit)
                local cur = origGetUnitSpeed(unit)
                return cur, 7, 7, 4.72
            end
        end
    end
end

-- Versatility (WoD+): honest zeros, valid-index alias like CR_MASTERY above.
if not GetVersatilityBonus then
    function GetVersatilityBonus() return 0 end
end
if not GetVersatilityBonusFromCombatRating then
    function GetVersatilityBonusFromCombatRating() return 0 end
end
if not GetCombatRatingBonusForCombatRatingValue then
    function GetCombatRatingBonusForCombatRatingValue() return 0 end
end
if not CR_VERSATILITY_DAMAGE_DONE then CR_VERSATILITY_DAMAGE_DONE = 25 end
if not CR_VERSATILITY_DAMAGE_TAKEN then CR_VERSATILITY_DAMAGE_TAKEN = 25 end

-- PvP stat templates (Legion+): stock rules on 3.3.5.
if not GetPVPGearStatRules then function GetPVPGearStatRules() return false end end

-- WoD+ tertiary stat getters: honest zeros; the dodge/parry-from-attribute
-- pair maps to the real 3.3.5 chances.
if not GetLifesteal then function GetLifesteal() return 0 end end
if not GetAvoidance then function GetAvoidance() return 0 end end
if not GetSpeed then function GetSpeed() return 0 end end
if not GetDodgeChanceFromAttribute then
    function GetDodgeChanceFromAttribute() return GetDodgeChance and GetDodgeChance() or 0 end
end
if not GetParryChanceFromAttribute then
    function GetParryChanceFromAttribute() return GetParryChance and GetParryChance() or 0 end
end
if not UnitEffectiveLevel then
    function UnitEffectiveLevel(unit) return UnitLevel(unit) end
end
-- DK crit->parry conversion (Cata+): never on 3.3.5.
if not GetCritChanceProvidesParryEffect then
    function GetCritChanceProvidesParryEffect() return 0 end
end
-- retail shows the Mastery row from this level; 3.3.5 has no mastery — park it
-- above the level cap so mastery UI never activates.
if not SHOW_MASTERY_LEVEL then SHOW_MASTERY_LEVEL = 999 end

-- BreakUpLargeNumbers (retail FrameXML): real implementation.
if not BreakUpLargeNumbers then
    function BreakUpLargeNumbers(value)
        if type(value) ~= "number" then return tostring(value) end
        local isNegative = value < 0
        local intPart = math.floor(math.abs(value))
        local fracPart = math.abs(value) - intPart
        local s = tostring(intPart)
        local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        if fracPart > 0 then
            formatted = formatted .. string.format("%.2f", fracPart):sub(2)
        end
        return (isNegative and "-" or "") .. formatted
    end
end

-- Sound-file muting is an 8.x API; no 3.3.5 analogue — explicit no-op.
if not MuteSoundFile then function MuteSoundFile() end end
if not UnmuteSoundFile then function UnmuteSoundFile() end end

-- TWW "secret values" API: nothing is secret on 3.3.5.
if not canaccessvalue then function canaccessvalue() return true end end
if not cansendvalue then function cansendvalue() return true end end
if not issecretvalue then function issecretvalue() return false end end

if not GetSpecialization then
    -- 3.3.5 has talent groups, not specs: report the dominant tree (1..3) of
    -- the active group so spec-keyed UI picks a sane branch, or nil at level 9-.
    function GetSpecialization()
        if not GetNumTalentTabs then return nil end
        local best, bestPoints = nil, 0
        for tab = 1, (GetNumTalentTabs() or 3) do
            local pointsSpent = select(3, GetTalentTabInfo(tab))
            if type(pointsSpent) == "number" and pointsSpent > bestPoints then
                best, bestPoints = tab, pointsSpent
            end
        end
        return best
    end
end

if not GetInventoryItemsForSlot then
    function GetInventoryItemsForSlot(slot, returnTable)
        return returnTable or {}
    end
end

if not GetSpecializationInfo then
    -- Companion of the GetSpecialization() shim above: describe the talent tab.
    -- Retail tuple: id, name, description, icon, role, primaryStat — Narcissus
    -- reads the 6th (primaryStat: 1 Str / 2 Agi / 4 Int) for its stat sheet.
    local CLASS_PRIMARY = {
        WARRIOR = 1, PALADIN = 1, DEATHKNIGHT = 1,
        HUNTER = 2, ROGUE = 2,
        MAGE = 4, WARLOCK = 4, PRIEST = 4,
    }
    local function primaryStatFor(specIndex)
        local _, classFile = UnitClass("player")
        local fixed = classFile and CLASS_PRIMARY[classFile]
        if fixed then return fixed end
        -- hybrids by dominant tree: Shaman (enh=2 agi), Druid (feral=2 agi)
        if classFile == "SHAMAN" then return (specIndex == 2) and 2 or 4 end
        if classFile == "DRUID" then return (specIndex == 2) and 2 or 4 end
        return 1
    end
    function GetSpecializationInfo(specIndex)
        if not (specIndex and GetTalentTabInfo) then return nil end
        local name, texture = GetTalentTabInfo(specIndex)
        return specIndex, name or ("Spec " .. specIndex), "",
               texture or "Interface\\Icons\\INV_Misc_QuestionMark",
               "DAMAGER", primaryStatFor(specIndex)
    end
end
if not GetSpecializationRole then
    function GetSpecializationRole(_specIndex) return "DAMAGER" end
end

-- EventUtil (retail FrameXML helper): real 3.3.5 implementation.
if not EventUtil then
    EventUtil = {}
    function EventUtil.ContinueOnAddOnLoaded(addOnName, callback)
        if IsAddOnLoaded and IsAddOnLoaded(addOnName) then
            callback()
            return
        end
        local f = CreateFrame("Frame")
        f:RegisterEvent("ADDON_LOADED")
        f:SetScript("OnEvent", function(self, event, name)
            if name == addOnName then
                self:UnregisterEvent("ADDON_LOADED")
                self:SetScript("OnEvent", nil)
                callback()
            end
        end)
    end
    function EventUtil.RegisterOnceFrameEventAndCallback(event, callback)
        local f = CreateFrame("Frame")
        f:RegisterEvent(event)
        f:SetScript("OnEvent", function(self, ...)
            self:UnregisterEvent(event)
            self:SetScript("OnEvent", nil)
            callback(...)
        end)
    end
end

-- Encounter Journal (4.2+): inert, the consuming Narcissus paths are Tier-C.
if not EJ_GetNumTiers then
    EJ_GetNumTiers = function() return 0 end
    EJ_SelectTier = function() end
    EJ_SelectInstance = function() end
    EJ_GetInstanceByIndex = function() return nil end
    EJ_GetInstanceInfo = function() return nil end
    EJ_GetEncounterInfo = function() return nil end
    EJ_GetEncounterInfoByIndex = function() return nil end
    EJ_SetSearch = function() end
    EJ_IsSearchFinished = function() return true end
    EJ_GetNumSearchResults = function() return 0 end
    EJ_GetSearchResult = function() return nil end
    EJ_SetLootFilter = function() end
    EJ_SetDifficulty = function() end
    EJ_GetNumLoot = function() return 0 end
end

-- ItemUtil.CreateItemTransmogInfo: minimal ItemTransmogInfoMixin-alike.
if not ItemUtil then ItemUtil = {} end
if not ItemUtil.CreateItemTransmogInfo then
    local ItemTransmogInfoMixin = {}
    function ItemTransmogInfoMixin:IsEqualTo(other)
        return other and self.appearanceID == other.appearanceID
            and self.secondaryAppearanceID == other.secondaryAppearanceID
            and self.illusionID == other.illusionID
    end
    function ItemTransmogInfoMixin:Clear()
        self.appearanceID, self.secondaryAppearanceID, self.illusionID = 0, 0, 0
    end
    function ItemUtil.CreateItemTransmogInfo(appearanceID, secondaryAppearanceID, illusionID)
        local info = setmetatable({}, { __index = ItemTransmogInfoMixin })
        info.appearanceID = appearanceID or 0
        info.secondaryAppearanceID = secondaryAppearanceID or 0
        info.illusionID = illusionID or 0
        return info
    end
end

-- AzeriteUtil: BfA system, absent here — every probe answers "not azerite".
if not AzeriteUtil then
    AzeriteUtil = {
        IsAzeriteItemLocationBankBag = function() return false end,
        IsAzeriteItemLocationBankTab = function() return false end,
    }
end

-- ── retail UI-object mixins Narcissus derives from at file scope ─────────────
-- BackdropTemplateMixin: on 3.3.5 SetBackdrop is NATIVE on every frame, so the
-- mixin only needs the retail-side helpers as thin wrappers.
if not BackdropTemplateMixin then
    BackdropTemplateMixin = {}
    function BackdropTemplateMixin:OnBackdropLoaded() end
    function BackdropTemplateMixin:OnBackdropSizeChanged() end
    function BackdropTemplateMixin:ApplyBackdrop()
        if self.backdropInfo and self.SetBackdrop then self:SetBackdrop(self.backdropInfo) end
    end
    function BackdropTemplateMixin:ClearBackdrop()
        if self.SetBackdrop then self:SetBackdrop(nil) end
    end
    function BackdropTemplateMixin:SetBackdropColorAlpha() end
    function BackdropTemplateMixin:GetEdgeSize()
        local b = self.GetBackdrop and self:GetBackdrop()
        return (b and b.edgeSize) or 0
    end
end

-- TransmogLocationMixin / ItemLocation: retail location objects. Real enough
-- shapes: APITransition_WOTLK reads .equipmentSlotIndex off ItemLocation objects.
if not TransmogLocationMixin then
    TransmogLocationMixin = {}
    function TransmogLocationMixin:Set(slotID, transmogType, modification)
        self.slotID, self.type, self.modification = slotID, transmogType or 0, modification or 0
        return self
    end
    function TransmogLocationMixin:GetSlotID() return self.slotID end
    function TransmogLocationMixin:IsAppearance() return true end
    function TransmogLocationMixin:IsIllusion() return false end
    function TransmogLocationMixin:IsMainHand() return self.slotID == 16 end
    function TransmogLocationMixin:IsOffHand() return self.slotID == 17 end
    function TransmogLocationMixin:IsEitherHand() return self.slotID == 16 or self.slotID == 17 end
    function TransmogLocationMixin:IsSecondary() return false end
end
if not ItemLocation then
    local ItemLocationMixin = {}
    function ItemLocationMixin:IsValid()
        if self.equipmentSlotIndex then
            return GetInventoryItemLink("player", self.equipmentSlotIndex) ~= nil
        end
        return false
    end
    function ItemLocationMixin:HasAnyLocation() return self.equipmentSlotIndex ~= nil end
    function ItemLocationMixin:IsEquipmentSlot() return self.equipmentSlotIndex ~= nil end
    function ItemLocationMixin:GetEquipmentSlot() return self.equipmentSlotIndex end
    function ItemLocationMixin:IsBagAndSlot() return false end
    ItemLocation = {}
    function ItemLocation:CreateFromEquipmentSlot(slotID)
        local loc = setmetatable({}, { __index = ItemLocationMixin })
        loc.equipmentSlotIndex = slotID
        return loc
    end
    function ItemLocation:CreateFromBagAndSlot(bagID, slotIndex)
        local loc = setmetatable({}, { __index = ItemLocationMixin })
        loc.bagID, loc.slotIndex = bagID, slotIndex
        return loc
    end
    function ItemLocation:CreateEmpty()
        return setmetatable({}, { __index = ItemLocationMixin })
    end
end

-- Pure-stub retail mixins (their features are Tier-B/C on this client; the
-- derived Narci* mixins only need a table to extend).
if not ModelSceneActorMixin then ModelSceneActorMixin = {} end
if not TooltipDataHandlerMixin then TooltipDataHandlerMixin = {} end
if not InteractableWidgetSharedMixin then InteractableWidgetSharedMixin = {} end

-- ── retail GlobalStrings the Narcissus locale layer concatenates at load ─────
-- Guarded: a real client global (if 3.3.5 provides one) always wins.
local RETAIL_STRINGS = {
    STAT_AVERAGE_ITEM_LEVEL = "Item Level",
    STAT_AVERAGE_ITEM_LEVEL_TOOLTIP = "The average item level of your equipped gear.",
    ITEM_LEVEL = "Item Level %d",
    ITEM_LEVEL_ABBR = "iLvl",
    STAT_CRITICAL_STRIKE = "Critical Strike",
    STAT_HASTE = "Haste",
    STAT_MASTERY = "Mastery",
    STAT_VERSATILITY = "Versatility",
    ITEM_MOD_MASTERY_RATING_SHORT = "Mastery",
    ITEM_MOD_VERSATILITY = "Versatility",
    ITEM_MOD_CR_LIFESTEAL_SHORT = "Leech",
    ITEM_MOD_CR_SPEED_SHORT = "Speed",
    SPEC_FRAME_PRIMARY_STAT_STRENGTH = "Strength",
    SPEC_FRAME_PRIMARY_STAT_AGILITY = "Agility",
    SPEC_FRAME_PRIMARY_STAT_INTELLECT = "Intellect",
    COMMUNITIES_CHAT_FRAME_TODAY_NOTIFICATION = "Today",
    COMMUNITIES_CHAT_FRAME_YESTERDAY_NOTIFICATION = "Yesterday",
    COVENANT_PREVIEW_SOULBINDS = "Soulbinds",
    CLUB_FINDER_APPLICANT_LIST_NO_MATCHING_SPECS = "No Matching Specs",
    FOLLOWERLIST_LABEL_UNCOLLECTED = "Uncollected",
    LFG_LIST_SELECT = "Select",
    SOCIAL_SHARE_TEXT = "Share",
    AZERITE_ESSENCE_RANK = "Rank %d",
    PERKS_PROGRAM_ACTIVITIES_UNEARNED = "Unearned",
    PERKS_PROGRAM_UNCOLLECTED_TENDER = "Uncollected Tender",
    PROFESSIONS_MODIFIED_CRAFTING_REAGENT_BASIC = "Basic Reagent",
    TALENT_FRAME_DROP_DOWN_NEW_LOADOUT = "New Loadout",
    TALENT_FRAME_DROP_DOWN_NEW_LOADOUT_PROMPT = "Enter a name:",
    GAME_VERSION_LABEL = "Version",
    ITEM_UPGRADE_TOOLTIP_FORMAT = "Upgrade Level: %d/%d",
    PROFESSIONS_CRAFTING_QUALITY = "Quality: %s",
    CREATED = "Created",
    SETTINGS = "Settings",
    MAIL_LABEL = "Mail",
    PRISMATIC_GEM = "Prismatic",
    TUTORIAL_TITLE35 = "Movement",
    CHARACTER_INFO = "Character Info",
    TRANSMOG_SET_PVE = "PvE",
    BATTLE_PET_SOURCE_7 = "World Event",
    STAT_DPS_SHORT = "DPS",
    ITEM_UPGRADE = "Item Upgrade",
    ENCHANTED_TOOLTIP_LINE = "Enchanted: %s",
    -- paperdoll stats panel (Attributes.lua) — retail stat-sheet strings
    STAT_FORMAT = "%s:",
    STAT_ARMOR = "Armor",
    STAT_ARMOR_TOOLTIP = "Reduces physical damage taken by %.2f%%",
    STAT_ARMOR_TARGET_TOOLTIP = "%.2f%% against your target",
    STAT_ATTACK_SPEED_BASE_TOOLTIP = "Base haste: %s%%",
    STAT_DODGE = "Dodge",
    STAT_PARRY = "Parry",
    STAT_BLOCK = "Block",
    STAT_BLOCK_TARGET_TOOLTIP = "%.2f%% against your target",
    STAT_AVOIDANCE = "Avoidance",
    STAT_LIFESTEAL = "Leech",
    STAT_SPEED = "Speed",
    STAT_MOVEMENT_SPEED = "Movement Speed",
    STAT_MOVEMENT_GROUND_TOOLTIP = "Ground: %d%%",
    STAT_MOVEMENT_FLIGHT_TOOLTIP = "Flight: %d%%",
    STAT_MOVEMENT_SWIM_TOOLTIP = "Swim: %d%%",
    STAT_HASTE_TOOLTIP = "Increases attack, casting, and regeneration speed.",
    STAT_HASTE_BASE_TOOLTIP = "Base haste: %s%%",
    STAT_MASTERY_TOOLTIP = "Mastery improves your specialization bonus.",
    STAT_MASTERY_TOOLTIP_NO_TALENT_SPEC = "No specialization selected.",
    STAT_NO_BENEFIT_TOOLTIP = "Your class gains no benefit from this stat.",
    STAT_HEALTH_TOOLTIP = "Increases maximum health.",
    STAT_HEALTH_PET_TOOLTIP = "Increases pet health.",
    STAT_ENERGY_REGEN = "Energy Regen",
    STAT_ENERGY_REGEN_TOOLTIP = "Energy regenerated per second.",
    STAT_FOCUS_REGEN = "Focus Regen",
    STAT_FOCUS_REGEN_TOOLTIP = "Focus regenerated per second.",
    STAT_RUNE_REGEN = "Rune Regen",
    STAT_RUNE_REGEN_FORMAT = "%.2fs",
    STAT_RUNE_REGEN_TOOLTIP = "Time to recharge one rune.",
    STAT_AVERAGE_PVP_ITEM_LEVEL = "PvP Item Level %d",
    STAT_TOOLTIP_BONUS_AP = "Increases attack power by %s.",
    STAT_TOOLTIP_BONUS_AP_SP = "Increases attack power and spell power by %s.",
    STAT_TOOLTIP_SP_AP_DRUID = "Increases attack power and spell power by %s.",
    CR_CRIT_TOOLTIP = "Increases your critical strike chance by %.2f%%.",
    CR_CRIT_PARRY_RATING_TOOLTIP = "Also grants parry from critical strike rating.",
    CR_DODGE_TOOLTIP = "Increases your dodge chance by %.2f%%.",
    CR_DODGE_BASE_STAT_TOOLTIP = "Base dodge from agility: %.2f%%",
    CR_PARRY_TOOLTIP = "Increases your parry chance by %.2f%%.",
    CR_PARRY_BASE_STAT_TOOLTIP = "Base parry: %.2f%%",
    CR_BLOCK_TOOLTIP = "Increases your block chance by %.2f%%.",
    CR_AVOIDANCE_TOOLTIP = "Reduces area damage taken by %.2f%%.",
    CR_LIFESTEAL_TOOLTIP = "Heals you for %.2f%% of damage done.",
    CR_SPEED_TOOLTIP = "Increases movement speed by %.2f%%.",
    CR_VERSATILITY_TOOLTIP = "Increases damage/healing by %.2f%% and reduces damage taken by %.2f%%.",
    VERSATILITY_TOOLTIP_FORMAT = "%s / %s",
    ATTACK_SPEED_SECONDS = "%.2f sec",
    BLOCK_CHANCE = "Block Chance",
    DODGE_CHANCE = "Dodge Chance",
    PARRY_CHANCE = "Parry Chance",
    MANA_REGEN_COMBAT = "In Combat",
    BASE_MOVEMENT_SPEED = 7,   -- retail numeric constant (yd/s at 100%)
    COMBAT_RATING_NAME10 = "Expertise",
    COMBAT_TEXT_SHOW_RESISTANCES_TEXT = "Resistances",
    INVTYPE_WEAPONMAINHAND_PET = "Main Attack",
}
for k, v in pairs(RETAIL_STRINGS) do
    if rawget(_G, k) == nil then rawset(_G, k, v) end
end

dbg("installed C_* / Enum shims + LoomCQ palette.")
