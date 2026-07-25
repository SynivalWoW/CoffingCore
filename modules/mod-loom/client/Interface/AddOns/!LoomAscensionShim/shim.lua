--[[ !LoomAscensionShim/shim.lua

     Project Ascension's custom client exposes dozens of native C_* API
     namespaces and Enum.* tables that a stock 3.3.5 client lacks. Bundled
     Ascension UIs reference them at load time, so without these they error out
     before rendering.

     Strategy (folder starts with "!" so it loads first):
       * A scoped _G metatable auto-creates a stub namespace for ANY missing
         global whose name starts with "C_" — so every C_Foo.Bar() returns nil
         instead of throwing, no matter which namespace, without maintaining a
         hand-list. Non-C_ globals keep normal nil semantics.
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
-- ever save it: it taints the secure path and produces "!LoomAscensionShim has been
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
}) do
    if rawget(_G, n) == nil then rawset(_G, n, makeStubNamespace(n)) end
end

-- ── real implementations for the common namespaces ───────────────────────────
-- (Reading C_X here auto-creates its stub table via the metatable above; we
--  then attach real functions, overriding the auto-stub for those members.)

-- C_CVar: typed wrappers around stock CVars (dot-called).
local function num(v, d) v = tonumber(v); if v == nil then return d end; return v end
C_CVar.GetNumber        = function(k) return num(GetCVar(k), 0) end
C_CVar.GetBool          = function(k) return num(GetCVar(k), 0) ~= 0 end
C_CVar.GetString        = function(k) return GetCVar(k) end
C_CVar.GetDefaultNumber = function(k) return num(GetCVarDefault and GetCVarDefault(k), 0) end
C_CVar.GetDefaultBool   = function(k) return num(GetCVarDefault and GetCVarDefault(k), 0) ~= 0 end
C_CVar.GetMin           = function(k) return GetCVarMin and num(GetCVarMin(k), 0) or 0 end
C_CVar.GetMax           = function(k) return GetCVarMax and num(GetCVarMax(k), 1) or 1 end
C_CVar.Set              = function(k, v) if SetCVar then SetCVar(k, v) end end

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
}) do
    if rawget(Enum, n) == nil then rawset(Enum, n, makeEnum()) end
end

rawset(Enum, "ItemQuality", {
    Poor = 0, Common = 1, Uncommon = 2, Rare = 3,
    Epic = 4, Legendary = 5, Artifact = 6, Heirloom = 7,
})

-- ── shared CoffingQuest palette for bundled Ascension addons ──────────────────
-- Loads first, so any bundled Ascension UI can theme to CoffingQuest via the
-- global `LoomCQ` (mirrors the Loom addon's Loom.Theme so the whole client
-- suite stays consistent). RGB are 0..1; hex* are |cffRRGGBB bodies.
LoomCQ = LoomCQ or {
    font     = "Interface\\AddOns\\!LoomAscensionShim\\assets\\LifeCraft_Font.ttf",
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

dbg("installed C_* / Enum shims + LoomCQ palette.")
