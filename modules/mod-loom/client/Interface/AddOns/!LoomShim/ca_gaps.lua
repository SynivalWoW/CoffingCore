--[[ !LoomShim/ca_gaps.lua
     Small gap-fillers the real Ascension Character Advancement layer needs that
     aren't worth pulling whole SharedXML/FrameXML files for. Loads AFTER the
     Scroll framework + fw_* + advancement.lua and BEFORE CharacterAdvancementUtil.lua
     / ClassInfoUtil.lua (which read IsDefaultClass/C_Player at file scope) and the
     Ascension_CharacterAdvancement addon.

     KEY DECISION (CoffingQuest): the CA window runs in HERO / CLASSLESS layout — the
     full class-tab strip (Death Knight … Warrior), every class's BASE tree browsable,
     matching the Project Ascension reference shot. So IsDefaultClass() = false:
       * SetupClassButtons builds the full CHARACTER_ADVANCEMENT_CLASS_ORDER strip
         (not the collapsed single-class button).
       * CharacterAdvancementUtil's ClassConversions "Reborn" remap (gated on
         IsDefaultClass()) is skipped, so GetClassDBCByFile("MAGE") == "Mage" — the
         CamelCase value mod_loom_advancement_entries.class actually streams.
       * InitializeFilter uses the all-classes filter branch.
     The real IsDefaultClass() (SharedConstants) needs UnitClassMask/Enum.ClassMask
     (Ascension engine APIs CoffingQuest.exe lacks) anyway, so we must override it.
]]

-- ── class / player identity (hero layout) ────────────────────────────────────
function IsDefaultClass() return false end
if type(IsHeroClass) ~= "function" then function IsHeroClass() return false end end
-- Global IsCustomClass() — Ascension_Collections\Collections.lua SetupTabSystem calls
-- the BARE global (not C_Player:IsCustomClass) at ~L8/33/73; it's undefined on the
-- CoffingQuest client, so the whole tab-strip build threw and NO bottom tabs appeared.
-- CoffingQuest chars are normal classes (not Conquest-of-Azeroth custom classes) -> false.
function IsCustomClass() return false end

-- Outline font objects the CA UI passes to Set*FontObject are undefined on CoffingQuest.exe
-- (a nil arg raises a "Usage" error that aborts the enclosing OnLoad/SetClass). CAClassButton
-- uses the base Highlight/Normal Outline at OnLoad AND the *OutlineSmall* variants in SetClass
-- for long class names ("Death Knight" wraps -> GetStringHeight>12). Alias every *Outline*
-- variant to its valid non-outline base font.
do
    local OUTLINE_FONT_ALIASES = {
        GameFontNormalOutline         = "GameFontNormal",
        GameFontHighlightOutline      = "GameFontHighlight",
        GameFontNormalOutlineSmall    = "GameFontNormalSmall",
        GameFontHighlightOutlineSmall = "GameFontHighlightSmall",
        GameFontNormalOutlineLarge    = "GameFontNormalLarge",
        GameFontHighlightOutlineLarge = "GameFontHighlightLarge",
        GameFontDisableOutline        = "GameFontDisable",
        GameFontDisableOutlineSmall   = "GameFontDisableSmall",
    }
    for outline, base in pairs(OUTLINE_FONT_ALIASES) do
        if not _G[outline] and _G[base] then _G[outline] = _G[base] end
    end
end

-- RAID_CLASS_COLORS entries -> full ColorMixin (via metatable) so
-- ClassInfoUtil.GetColoredClassName's color:WrapText(name) works. WrapText ->
-- WrapTextInColorCode -> GenerateHexColorMarkup, so the entry needs the WHOLE mixin, not
-- cherry-picked methods (a half-upgrade aborted CharacterAdvancementBrowser.lua at file
-- load -> CABrowserMixin/CASpellTagFrameMixin never defined). Runs here (not ca_widgets.lua)
-- because ColorMixin is defined in fw_appearance_compat, loaded just before ca_gaps.
if RAID_CLASS_COLORS and ColorMixin then
    for _, c in pairs(RAID_CLASS_COLORS) do
        if type(c) == "table" and not c.WrapText then
            setmetatable(c, { __index = ColorMixin })
        end
    end
end

-- CASpecTab three-slice methods. CASpecTabMixin = CreateFromMixins(TabSystemTabMixin) and
-- its UpdateButton path calls self:GetButtonState()/GetLeftAtlasName()/.../UpdateScale(),
-- none of which fw_tabsystem's TabSystemTabMixin defines. Add benign impls here (ca_gaps
-- loads after fw_tabsystem and BEFORE the CA addon's CreateFromMixins, so CASpecTabMixin
-- inherits them). Atlas names return "" -> SetAtlas("") no-ops -> tabs render as text labels.
if TabSystemTabMixin then
    local T = TabSystemTabMixin
    T.GetButtonState = T.GetButtonState or function(self)
        if self.GetChecked and self:GetChecked() then return "PUSHED" end
        if self.IsEnabled and self:IsEnabled() == 0 then return "DISABLED" end
        return "NORMAL"
    end
    T.GetLeftAtlasName   = T.GetLeftAtlasName   or function() return "" end
    T.GetCenterAtlasName = T.GetCenterAtlasName or function() return "" end
    T.GetRightAtlasName  = T.GetRightAtlasName  or function() return "" end
    T.UpdateScale        = T.UpdateScale        or function() end
end

-- DraftUtil (Ascension_Draft): CharacterAdvancement Refresh (FullUpdate path, L1285) does
-- self.Navigation.DraftButton:SetShown(DraftUtil.HasAnyPicks()). Draft mode isn't used on
-- CoffingQuest -> stub HasAnyPicks() -> false so FullUpdate (the node-grid population) runs.
DraftUtil = DraftUtil or {}
DraftUtil.HasAnyPicks = DraftUtil.HasAnyPicks or function() return false end

if C_Player then
    -- classFile token, e.g. "MAGE","DEATHKNIGHT" (== select(2, UnitClass("player"))).
    -- UNCONDITIONAL (not `or`): C_Player is a makeStubNamespace, so `C_Player.GetClass` auto-vivifies
    -- a TRUTHY nil-returning stub that would defeat `X = X or fn` (the stub wins -> GetClass()=nil ->
    -- the FullUpdate classFile concat crashes). Same reason IsDefaultClass below is unconditional.
    C_Player.GetClass = function() return (select(2, UnitClass("player"))) end
    -- Hero layout: treat as non-default so the full CA class strip renders.
    C_Player.IsDefaultClass = function() return false end
    C_Player.IsCustomClass  = function() return false end
    -- shim.lua already sets C_Player.IsHero -> false; leave it (other systems read it).
end

-- ── CA class→spec taxonomy (verbatim from Ascension FrameXML/Constants.lua) ───
-- Keyed by UPPERCASE classFile. Values are spec tokens (GetSpecDBCByFile passes them
-- through; C_ClassInfo.GetSpecInfo turns each into a display name for the spec tabs).
CHARACTER_ADVANCEMENT_CLASS_SPEC_ORDER = CHARACTER_ADVANCEMENT_CLASS_SPEC_ORDER or {
    ["DEATHKNIGHT"] = { "BLOOD", "FROST", "UNHOLY" },
    ["DRUID"]       = { "BALANCE", "FERAL", "RESTORATION" },
    ["HUNTER"]      = { "BEASTMASTERY", "MARKSMANSHIP", "SURVIVAL" },
    ["MAGE"]        = { "ARCANE", "FIRE", "FROST" },
    ["PALADIN"]     = { "HOLY", "PROTECTION", "RETRIBUTION" },
    ["PRIEST"]      = { "DISCIPLINE", "HOLY", "SHADOW" },
    ["ROGUE"]       = { "ASSASSINATION", "COMBAT", "SUBTLETY" },
    ["SHAMAN"]      = { "ELEMENTAL", "ENHANCEMENT", "RESTORATION" },
    ["WARLOCK"]     = { "AFFLICTION", "DEMONOLOGY", "DESTRUCTION" },
    ["WARRIOR"]     = { "ARMS", "FURY", "PROTECTION" },
}

-- ── BuildCreatorUtil: only IsPickingSpells() is on the CA open path (InitializeFilter).
--    The real 42-method util (FrameXML/Util/BuildCreatorUtil.lua) is a Phase-2 concern.
BuildCreatorUtil = BuildCreatorUtil or {}
local BCU = BuildCreatorUtil
BCU.IsPickingSpells    = BCU.IsPickingSpells    or function() return false end
BCU.GetPendingBuildID  = BCU.GetPendingBuildID  or function() return nil end
BCU.ClearPendingBuildID= BCU.ClearPendingBuildID or function() end

-- ── Const.CharacterAdvancement clear modes (action path; Const is fw_const.lua) ──
if type(Const) == "table" then
    Const.CharacterAdvancement = Const.CharacterAdvancement or { ClearEverything = 0, OnlyClearAllowed = 1 }
end

-- ── colors / strings the CA UI references ────────────────────────────────────
SPELL_DISALLOWED_COLOR = SPELL_DISALLOWED_COLOR or RED_FONT_COLOR or { r = 1, g = 0.13, b = 0.13 }
ABILITY_ESSENCE_TOTAL  = ABILITY_ESSENCE_TOTAL  or "Ability Essence: %d"
TALENT_ESSENCE_TOTAL   = TALENT_ESSENCE_TOTAL   or "Transcendent Essence: %d"

if not string.isNilOrEmpty then
    function string.isNilOrEmpty(s) return s == nil or s == "" end
end

-- ── known-spell helpers (3.3.5a lacks IsSpellKnown; back via CA cache) ────────
if IsSpellKnown == nil then
    function IsSpellKnown(spellID)
        local CA = C_CharacterAdvancement
        if CA and CA.IsKnownSpellID and CA.IsKnownSpellID(spellID) then return true end
        return (IsPlayerSpell and IsPlayerSpell(spellID)) or false
    end
end
if IsSpellIDKnown == nil then function IsSpellIDKnown(spellID) return IsSpellKnown(spellID) end end

-- ── misc no-op-ish utils the CA templates reference ──────────────────────────
AccessibilityUtil = AccessibilityUtil or {}
AccessibilityUtil.GetClassPointsMarkup = AccessibilityUtil.GetClassPointsMarkup or function() return "" end
if AttributesToKeyValues == nil then function AttributesToKeyValues() end end

-- Point-offset method family — REAL Ascension SharedXML\TypeExtensions\Region.lua (lines 96-133)
-- installs Set/Reset/Get/AdjustPointOffset onto every widget metatable, tracked via self.pointOffsets.
-- The shim never ported Region.lua, so only a lossy standalone SetPointOffset existed here and
-- ResetPointsOffset was entirely missing -> Scroll\MinimalScrollListBar.lua:374
-- (MinimalScrollBarStepperScriptsMixin:OnDisable) nil-called self.Texture:ResetPointsOffset()
-- during CA SetupSideBarTabs. Faithful copy (plain {x,y} in place of Vector2D, which the shim lacks).
do
    local Offsets = {}
    function Offsets:GetPointOffset()
        if not self.pointOffsets then return 0, 0 end
        return self.pointOffsets.x, self.pointOffsets.y
    end
    function Offsets:ResetPointsOffset()
        if not self.pointOffsets then return end
        for i = 1, self:GetNumPoints() do
            local point, relativeTo, relativePoint, offsetX, offsetY = self:GetPoint(i)
            self:SetPoint(point, relativeTo, relativePoint,
                offsetX - self.pointOffsets.x, offsetY - self.pointOffsets.y)
        end
        self.pointOffsets.x, self.pointOffsets.y = 0, 0
    end
    function Offsets:SetPointOffset(x, y)
        self:ResetPointsOffset()
        self.pointOffsets = self.pointOffsets or { x = 0, y = 0 }
        self.pointOffsets.x, self.pointOffsets.y = x, y
        for i = 1, self:GetNumPoints() do
            local point, relativeTo, relativePoint, offsetX, offsetY = self:GetPoint(i)
            self:SetPoint(point, relativeTo, relativePoint,
                offsetX + self.pointOffsets.x, offsetY + self.pointOffsets.y)
        end
    end
    function Offsets:AdjustPointOffset(x, y)
        self.pointOffsets = self.pointOffsets or { x = 0, y = 0 }
        self.pointOffsets.x, self.pointOffsets.y = self.pointOffsets.x + x, self.pointOffsets.y + y
        for i = 1, self:GetNumPoints() do
            local point, relativeTo, relativePoint, offsetX, offsetY = self:GetPoint(i)
            self:SetPoint(point, relativeTo, relativePoint,
                offsetX + self.pointOffsets.x, offsetY + self.pointOffsets.y)
        end
    end

    local function install(obj)
        local mt = getmetatable(obj); local idx = mt and mt.__index
        if type(idx) == "table" and idx.GetPoint and idx.SetPoint then
            for name, fn in pairs(Offsets) do idx[name] = fn end  -- overwrite the lossy standalone too
        end
    end
    if UIParent then
        install(UIParent:CreateTexture(nil, "ARTWORK"))    -- Texture metatable (fixes the CA stepper)
        install(UIParent:CreateFontString(nil, "ARTWORK")) -- FontString metatable (TrackerHeader/SharedPanel)
        install(UIParent)                                  -- Frame metatable (DraftCard/Region users)
    end
end

-- ── BorderIconTemplateMixin now comes from ca_widgets.lua (the REAL, verbatim
--    SharedXML\SharedTemplates.lua — full SetBorderTexture/SetBorderOffset/SetOverlay*
--    + SpellIconTemplateMixin.UseQuality). ca_widgets loads BEFORE ca_gaps, so this file
--    must NOT redefine it (a functional stub here would clobber the real methods). ──

-- ── ThreeSliceMixin (functional; real one at SharedPanelTemplates.lua, not SharedTemplates,
--    so ca_widgets doesn't provide it). CASpellCategory
--    does CreateFromMixins(ThreeSliceMixin) at file scope + calls :OnLoad. ──
ThreeSliceMixin = ThreeSliceMixin or {}
function ThreeSliceMixin:OnLoad() end
function ThreeSliceMixin:SetText(t) if self.Text and self.Text.SetText then self.Text:SetText(t) end end
function ThreeSliceMixin:SetAtlas() end
function ThreeSliceMixin:UpdateSize() end

-- ── table/bit extensions the real CharacterAdvancementUtil.lua needs at FILE LOAD ──
-- table.invert(t) -> value->key (stock has tinvert but Ascension uses table.invert).
-- CAUtil line ~961 runs table.invert(ClassConversions.*) at load, so this MUST exist.
if type(table.invert) ~= "function" then
    function table.invert(t) local r = {}; for k, v in pairs(t) do r[v] = k end; return r end
end
-- bit.contains(mask, flag) — Ascension bit extension (flag fully set in mask).
if bit and type(bit.contains) ~= "function" then
    function bit.contains(mask, flag) return bit.band(mask or 0, flag or 0) == flag end
end

-- ── C_CharacterAdvancement methods the real CAUtil / CA addon call that the
--    LoomAdvancement data layer (advancement.lua) doesn't implement. Safe defaults so
--    the OPEN path (spell-tag filter build) and ACTION path (confirm/apply/swap/unlearn)
--    don't nil-error. advancement.lua has already loaded, so C_CharacterAdvancement exists. ──
do
    local CA = C_CharacterAdvancement
    if CA then
        -- C_CharacterAdvancement is a makeStubNamespace (shim.lua): reading an undefined member
        -- auto-vivifies a TRUTHY nil-returning stub, which DEFEATS the `X = X or fn` idiom (the stub
        -- wins, so the real fallback never applies -> GetRootSpellTagTypes() returned nil ->
        -- pairs(nil) in InitializeSpellTagFilter). rawget bypasses the auto-stub __index so `ensure`
        -- only fills members advancement.lua genuinely didn't implement (never clobbering a real one).
        local function ensure(name, fn) if rawget(CA, name) == nil then CA[name] = fn end end
        -- open path: InitializeSpellTagFilter iterates these at CA OnLoad (MUST be tables, not nil).
        ensure("GetRootSpellTagTypes", function() return {} end)
        ensure("GetSpellTagTypes",     function() return {} end)
        ensure("GetTalentRankBySpellID", function(spellID)
            local id = CA.GetInternalID and CA.GetInternalID(spellID)
            return id and CA.GetTalentRankByID(id) or 0
        end)
        -- action path: confirm gates -> no confirmation needed, apply directly.
        ensure("ShouldConfirmLearnID",   function() return false, {} end)
        ensure("ShouldConfirmUnlearnID", function() return false, {} end)
        ensure("ShouldConfirmUnlearnAllTalents", function() return false, {} end)
        ensure("ShouldConfirmUnlearnAllSpells",  function() return false, {} end)
        ensure("UnlearnAllTalents",    function() end)
        ensure("UnlearnAllSpells",     function() end)
        ensure("ClearPendingBuildByTab", function() end)
        ensure("CanSwapEntriesByID",   function() return false end)
        ensure("SwapEntriesByID",      function() end)
        ensure("ExportBuild",          function() return nil end)
        -- CanApplyPendingBuild: CAUtil expects (canApply, reason, traversalError, entryID,
        -- entryRank, marksCost, goldCost) and does `marksCost > 0`; the base shim returned a
        -- lone boolean -> `nil > 0` crash. Return truthy first value + zero costs. rawget so we
        -- wrap the REAL base (if any), not the auto-stub.
        local basePending = rawget(CA, "CanApplyPendingBuild")
        CA.CanApplyPendingBuild = function(...)
            local can = basePending and basePending(...) or true
            return can, nil, nil, nil, nil, 0, 0
        end
    end
end

-- ── Mystic Enchant tab (Collections:OnShow gate) ─────────────────────────────────────────────
-- MysticEnchantUtil is referenced (Ascension_Collections/Collections.lua:144 SetTabEnabled) but
-- DEFINED NOWHERE on CoffingQuest, so OnShow nil-indexed it and crashed the whole Collections
-- window on EVERY open. Define it here (ca_gaps loads at startup, before the on-demand Collections
-- addon builds its tabs). HasUnlockedEnchantTab returns FALSE ON PURPOSE: the real
-- Ascension_EnchantCollection panel is not yet bound to CoffingQuest's LoomMysticEnchants server
-- (CS/SS 2300-2311), and its load path hits several undefined FrameXML utils (EnchantCollectionUtil,
-- MysticEnchantManagerUtil, CreateColorFromCode...), so we keep the tab VISIBLE but DISABLED (greyed)
-- until that binding lands — clean and error-free. Flip to `return true` once the panel is wired.
MysticEnchantUtil = MysticEnchantUtil or {}
MysticEnchantUtil.HasUnlockedEnchantTab  = MysticEnchantUtil.HasUnlockedEnchantTab  or function() return false end
MysticEnchantUtil.GetLegendaryEnchantID  = MysticEnchantUtil.GetLegendaryEnchantID  or function() return nil end
MysticEnchantUtil.NeedsToPurchaseExtract = MysticEnchantUtil.NeedsToPurchaseExtract or function() return false end

-- Enchant-tab GlobalStrings (label/tooltip + the OnShow SetTabEnabled format string). Undefined on
-- CoffingQuest.exe (baked in the Ascension binary); Collections.lua:144 does
-- format(MYSTIC_ENCHANTING_ALTAR_UNLOCK, 60) so a nil there = "bad argument #1 to 'format'".
-- Guarded so a real string still wins. The ALTAR_UNLOCK text is the disabled-tab tooltip.
if MYSTIC_ENCHANT == nil then MYSTIC_ENCHANT = "Mystic Enchanting" end
if MYSTIC_ENCHANT_TOOLTIP == nil then MYSTIC_ENCHANT_TOOLTIP = "Collect and apply Mystic Enchants." end
if MYSTIC_ENCHANTING_ALTAR_UNLOCK == nil then MYSTIC_ENCHANTING_ALTAR_UNLOCK = "Mystic Enchanting is coming soon to CoffingQuest." end
