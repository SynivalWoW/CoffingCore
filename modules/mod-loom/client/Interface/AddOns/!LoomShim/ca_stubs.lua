--[[ !LoomShim/ca_stubs.lua
     Plain-global functions, font-object aliases, and widget mixins the real Ascension
     Character Advancement UI references that a stock 3.3.5 client (CoffingQuest.exe) lacks
     and that the shim didn't already provide. Verified missing (grep) as of the CA
     dependency-closure pass. Loads after ca_gaps.lua. These are NON-blocking helpers that
     fire as the CA panel opens/populates; each is a safe no-op or minimal-functional impl.
     (The C_CharacterAdvancement DATA methods are NOT here — advancement.lua implements them
     for real; stubbing them would clobber the real node data.)
]]

-- ── font-object aliases (referenced via inherits= in CA XMLs -> must exist before parse) ──
for alias, base in pairs({
    GameFontNormalSmall2     = "GameFontNormalSmall",
    GameFontHighlightSmall2  = "GameFontHighlightSmall",
    GameFontDisableSmall2    = "GameFontDisableSmall",
    SystemFont_Shadow_Large2 = "SystemFont_Shadow_Large",   -- falls through to GameFontNormalLarge below
    -- "Medium" size family is a later-expansion addition; stock 3.3.5 has no *Medium fonts, so a
    -- FontString inherits="GameFont*Medium" throws "couldn't find inherited node". Map to base size.
    GameFontHighlightMedium  = "GameFontHighlight",
    GameFontNormalMedium     = "GameFontNormal",
    GameFontDisableMedium    = "GameFontDisable",
}) do
    if not _G[alias] then _G[alias] = _G[base] or GameFontNormalLarge or GameFontNormal end
end

-- ── plain-global functions (fire on open/populate; not C_* so not auto-stubbed) ──
if type(dprint) ~= "function" then function dprint() end end
if type(MApprox) ~= "function" then function MApprox(a, b, eps) return math.abs((a or 0) - (b or 0)) <= (eps or 0.5) end end
if type(Internal_CopyToClipboard) ~= "function" then function Internal_CopyToClipboard() end end
if type(ShowForcedPrimaryStat) ~= "function" then function ShowForcedPrimaryStat() return false end end
if type(PortraitFrame_SetClassIcon) ~= "function" then
    function PortraitFrame_SetClassIcon(self, class)
        local portrait = self and (self.portrait or (self.PortraitFrame and self.PortraitFrame.portrait))
        local c = class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
        if portrait and c then
            portrait:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
            portrait:SetTexCoord(unpack(c))
        elseif portrait then
            portrait:SetTexture("Interface\\ICONS\\INV_Misc_QuestionMark")
        end
    end
end
-- SearchBox handlers (the shim's SearchBoxTemplate OnTextChanged/OnLoad call these globals).
if type(SearchBoxTemplate_OnLoad) ~= "function" then
    function SearchBoxTemplate_OnLoad(self)
        if self and self.Instructions then self.Instructions:Show() end
    end
end
if type(SearchBoxTemplate_OnTextChanged) ~= "function" then
    function SearchBoxTemplate_OnTextChanged(self)
        if not self then return end
        local empty = (self:GetText() or "") == ""
        if self.Instructions then self.Instructions:SetShown(empty) end
        if self.clearButton then self.clearButton:SetShown(not empty) end
    end
end

-- ── util tables the CA UI dereferences (SpecializationUtil/TokenUtil) ──
SpecializationUtil = SpecializationUtil or {}
SpecializationUtil.GetNumSpecializations   = SpecializationUtil.GetNumSpecializations   or function() return 1 end
SpecializationUtil.GetActiveSpecialization = SpecializationUtil.GetActiveSpecialization or function() return 1 end
SpecializationUtil.GetSpecializations      = SpecializationUtil.GetSpecializations      or function() return {} end

-- TokenUtil (rarity bar). Return an inert token object (never nil) so AddToken can't nil-index.
local INERT_TOKEN = { GetName = function() return "" end, GetIcon = function() return nil end, GetCount = function() return 0 end }
TokenUtil = TokenUtil or {}
TokenUtil.GetScrollOfFortuneForSpec        = TokenUtil.GetScrollOfFortuneForSpec        or function() return INERT_TOKEN end
TokenUtil.GetScrollOfFortuneTalentsForSpec = TokenUtil.GetScrollOfFortuneTalentsForSpec or function() return INERT_TOKEN end

-- ── IgnoreLayoutIndexHorizontalLayoutMixin (real one = retail HorizontalLayoutMixin) ──
IgnoreLayoutIndexHorizontalLayoutMixin = IgnoreLayoutIndexHorizontalLayoutMixin or {}

-- ── CurrencyBarMixin no-ops. The CA footer SpellCurrencyBar/TalentCurrencyBar +
--    RarityCurrencyBar (CurrencyBarClassicTemplate) call :ClearCurrencies()/:AddCurrency()/
--    etc. The real CurrencyBar.lua drives an item-button pool (CurrencyBarItemTemplate +
--    live GetItemCount); on CoffingQuest the essence counts already show in the header
--    tooltips, so the footer bars can render empty. Provide inert methods so FullUpdate's
--    Refresh doesn't nil-error. ──
CurrencyBarMixin = CurrencyBarMixin or {}
do
    local C = CurrencyBarMixin
    for _, m in ipairs({
        "OnLoad", "OnShow", "OnHide", "Update", "CURRENCY_DISPLAY_UPDATE", "BAG_UPDATE",
        "UseDynamicWidth", "SetMinMaxWidth", "SetJustify", "AddCurrency", "RemoveCurrency",
        "ClearCurrencies", "AddQuality", "AddToken", "RemoveQuality", "PlayCountAnimation",
        "StopCountAnimation",
    }) do
        if type(C[m]) ~= "function" then C[m] = function() end end
    end
end

-- ── SpellListItemMixin: minimal row mixin for the SideBar "My Spells" ScrollList
--    (SetTemplate("SpellListItemTemplate")). MUST derive from ScrollListItemBaseMixin: 3.3.5a does
--    NOT chain <OnLoad> scripts, so SpellListItemTemplate's own OnLoad (MixinAndLoadScripts
--    "SpellListItemMixin") REPLACES the base template's Mixin(self, ScrollListItemBaseMixin) — so
--    without deriving here the rows had no SetIndex (ScrollList.lua:303 nil-crashed in the Summary
--    tab). Same proven pattern as OldSpecializationButtonMixin (ca_enchant_closure.lua:34). ──
SpellListItemMixin = SpellListItemMixin or CreateFromMixins(ScrollListItemBaseMixin)
do
    local S = SpellListItemMixin
    -- base ScrollListItemBaseMixin:Update() errors ("must be set by template") and SetIndex() calls it
    -- every row, so force a benign no-op Update for the sparse stand-in rows (NOT via the guarded loop
    -- below — the base Update IS a function, so the guard would leave the erroring one in place).
    S.Update = function() end
    -- fill only the render/lifecycle methods the base mixin does NOT provide (keep base Init/SetIndex/OnClick).
    for _, m in ipairs({ "OnLoad", "SetEntry", "SetData", "Reset", "SetSelected", "RefreshVisual" }) do
        if type(S[m]) ~= "function" then S[m] = function() end end
    end
end

-- ── CA_* GlobalStrings the CA UI uses but that are baked into the Ascension client BINARY
--    (grep confirms they're referenced but defined in NO extracted file) → nil on CoffingQuest.exe.
--    The `_S`/`FORMAT` ones are used with :format(...); Lua ignores EXTRA format args, so a value
--    with FEWER %s than the call site passes is safe (never a "no value" error). CA_CANNOT_RESET_
--    BUILD_S was the (x15) blocker aborting Refresh→FullUpdate (the whole node grid). Set only if
--    absent so a real client string (or a future addon locale) still wins. NOT here: CA_GATE_ICON_
--    GLOBAL_AE/TE — those are `local` in CAGate.lua (false positives), leave them alone. ──
for k, v in pairs({
    -- reason format-strings (:format(reason) → 1 %s)
    CA_CANNOT_LEARN_S                        = "Cannot learn: %s",
    CA_CANNOT_UNLEARN_S                      = "Cannot unlearn: %s",
    CA_CANNOT_PURGE_TALENTS_S                = "Cannot purge talents: %s",
    CA_CANNOT_RESET_BUILD_S                  = "Cannot reset build: %s",
    -- dropdown filter option labels
    CA_FILTER_CAN_ADD                        = "Can Add",
    CA_FILTER_CAN_LEARN                      = "Can Learn",
    CA_FILTER_CAN_REMOVE                     = "Can Remove",
    CA_FILTER_CAN_UNLEARN                    = "Can Unlearn",
    CA_FILTER_KNOWN                          = "Known",
    CA_FILTER_KNOWN_IN_BUILD                 = "Known in Build",
    CA_FILTER_UNKNOWN                        = "Unknown",
    CA_FILTER_UNKNOWN_IN_BUILD               = "Unknown in Build",
    CA_FILTER_TYPE_ABILITY                   = "Ability",
    CA_FILTER_TYPE_TALENT                    = "Talent",
    CA_FILTER_TYPE_TRAIT                     = "Trait",
    -- gate tooltip/info format-strings (extra :format args are harmlessly ignored)
    CA_GATE_INFO_GLOBAL_AE                   = "%s",
    CA_GATE_TOOLTIP_FORMAT_ABILITY_ESSENCE   = "Requires %s more Ability Essence",
    CA_GATE_TOOLTIP_FORMAT_CLASS_POINTS      = "Requires %s %s class points",
    -- rapid-rolling (WildCard) labels
    CA_RAPID_ROLLING                         = "Rapid Rolling",
    CA_RAPID_ROLLING_TEXT                    = "Automatically roll for rapid rewards.",
    -- message/callback key (used as an identifier string)
    CA_SPECIALIZATION_ACTIVE_ID_CHANGED      = "CA_SPECIALIZATION_ACTIVE_ID_CHANGED",
    -- spec-tab count hover (CASpecTab:OnSpellCountEnter/OnTalentCountEnter, CASpecTab.lua:49/62) —
    -- D_* GlobalStrings are baked in the Ascension binary, nil on CoffingQuest.exe. S_ABILITIES/
    -- S_TALENTS already in Locales/enUS.lua; only the D_ description pair is missing.
    D_ABILITIES_KNOWN                        = "|cffFFFFFF%d|r abilities known",
    D_TALENTS_KNOWN                          = "|cffFFFFFF%d|r talents known",
}) do
    if _G[k] == nil then _G[k] = v end
end

-- ── LinkUtil (SharedXML/Util/HyperlinkUtil.lua) — never ported. CA node tooltips
--    (CASpellButton:OnEnter -> GameTooltip:SetHyperlink(LinkUtil:GetSpellLink(...))), the chat-link
--    handler (OnClick CHATLINK), and the shim's own CharacterAdvancementUtil learn/swap confirm
--    popups (LinkUtil:GetSpellLinkInternalID / :GetTalentLinkByID) all call it. Undefined global ->
--    "attempt to index global 'LinkUtil' (a nil value)" the moment a node is hovered. Faithful port
--    of the four methods the loaded CA set uses (TOOLTIP_TALENT_RANK is a stock 3.3.5 GlobalString). ──
LinkUtil = LinkUtil or {}
if type(LinkUtil.GetSpellLink) ~= "function" then
    function LinkUtil:GetSpellLink(spellID)
        local name = GetSpellInfo(spellID)
        if not name then return "" end
        return string.format("|cff71d5ff|Hspell:%d|h[%s]|h|r", spellID, name)
    end
end
if type(LinkUtil.GetSpellLinkInternalID) ~= "function" then
    function LinkUtil:GetSpellLinkInternalID(internalID)
        local CA = C_CharacterAdvancement
        local entry = CA and CA.GetEntryByInternalID and CA.GetEntryByInternalID(internalID)
        if not entry or not entry.Spells then return "" end
        return LinkUtil:GetSpellLink(entry.Spells[1])
    end
end
if type(LinkUtil.GetTalentLinkByID) ~= "function" then
    function LinkUtil:GetTalentLinkByID(internalID, rank)
        local CA = C_CharacterAdvancement
        local entry = CA and CA.GetEntryByInternalID and CA.GetEntryByInternalID(internalID)
        if not entry or not rank or not entry.Spells then return end
        local maxRank = #entry.Spells
        local spellID = entry.Spells[rank]
        return string.format("|cff71d5ff|Hspell:%d|h[%s (%s)]|h|r", spellID or 0, entry.Name or "",
            (TOOLTIP_TALENT_RANK or "Rank %d/%d"):format(rank, maxRank))
    end
end
if type(LinkUtil.GetTalentLink) ~= "function" then
    function LinkUtil:GetTalentLink(spellID)
        local CA = C_CharacterAdvancement
        local entry = CA and CA.GetEntryBySpellID and CA.GetEntryBySpellID(spellID)
        if not entry or not entry.Spells then return LinkUtil:GetSpellLink(spellID) end
        local maxRank = #entry.Spells
        local thisRank = 1
        for i, spell in ipairs(entry.Spells) do
            if spell == spellID then thisRank = i break end
        end
        return string.format("|cff71d5ff|Hspell:%d|h[%s (%s)]|h|r", spellID, entry.Name or "",
            (TOOLTIP_TALENT_RANK or "Rank %d/%d"):format(thisRank, maxRank))
    end
end

-- HelpTip:CanShow — the ONE HelpTip method the fw_uiutil stub omitted. CASpellButton:OnEnter
-- (node hover) runs `if HelpTip:CanShow("SPELL_HINT_LEARN_HOTKEYS1") then` as its first line, so a
-- nil CanShow aborts the whole node tooltip on every hover. Return false (tip ineligible) so the
-- Show branch is skipped — the intended no-op on a client that has no HelpTip system.
if type(HelpTip) == "table" and type(HelpTip.CanShow) ~= "function" then
    function HelpTip:CanShow() return false end
end
