--
-- ca_enchant_closure.lua
--
-- CoffingQuest Phase 3 (2026-07-14): minimal, faithful closure so Ascension_EnchantCollection's
-- `EnchantCollectionManagerListItem` (which `inherits="OldSpecializationButtonTemplate"`) resolves
-- on CoffingQuest.exe. Extracted VERBATIM from Ascension's real Interface\FrameXML\SpecListItem.lua
-- (the OldSpecializationButtonMixin block only).
--
-- We deliberately do NOT install the full real SpecListItem.xml/.lua: its SpecListItemMixin drags
-- the CA spec-sidebar editing-transaction surface (CommitNameChange / C_CharacterAdvancement.IsPending
-- / StartEditing) that the Mystic Enchant tab does not need and that would add unverified surface.
--
-- Loaded BEFORE ca_enchant_closure.xml in the toc so the mixin table + the font alias below exist
-- when the closure XML parses its templates.

-- SimplePopupButtonTemplate's label inherits GameFontHighlightSmallOutline (Small-THEN-Outline).
-- That name is undefined on CoffingQuest.exe and is NOT covered by ca_gaps's *OutlineSmall aliases
-- (Outline-THEN-Small). Alias it (and the Normal sibling) to a defined base BEFORE the closure XML
-- parses, or the <FontString inherits=...> silently aborts the whole template chain.
do
    local FONT_ALIASES = {
        GameFontHighlightSmallOutline = "GameFontHighlightSmall",
        GameFontNormalSmallOutline    = "GameFontNormalSmall",
    }
    for outline, base in pairs(FONT_ALIASES) do
        if not _G[outline] and _G[base] then _G[outline] = _G[base] end
    end
end

-- Verbatim OldSpecializationButtonMixin from Ascension FrameXML\SpecListItem.lua.
-- Deps all present in !LoomShim: ScrollListItemBaseMixin (Scroll\ScrollListItemBase.lua),
-- CreateFromMixins (fw_mixin), Const.TextureKit (fw_const), Texture:SetAtlas no-op shim,
-- ACTIVE/AVAILABLE (stock GlobalStrings), GameFontHighlight/GameFontNormal (stock fonts).
OldSpecializationButtonMixin = CreateFromMixins(ScrollListItemBaseMixin)

function OldSpecializationButtonMixin:OnLoad()
    self:Layout()
end

function OldSpecializationButtonMixin:SetActive()
    self.Text:SetFontObject(GameFontHighlight)
    self.Text_Add:SetText(ACTIVE)
    self.SpecIcon.KnownBorder:Show()
    self.Selected:Show()
    self.isActive = true
end

function OldSpecializationButtonMixin:SetEnabled()
    self:Enable()
    self.Text:SetFontObject(GameFontNormal)
    self.Text_Add:SetText("|cff00FF00"..AVAILABLE.."|r")
    self.SpecIcon.KnownBorder:Hide()
    self.Selected:Hide()
    self.isActive = false
end

function OldSpecializationButtonMixin:OnMouseDown()
    if self:IsEnabled() ~= 1 then return end
    local point, relativeTo, relativePoint, x, y = self.Text:GetPoint()
    self.Text:SetPoint(point, relativeTo, relativePoint, x+1, y-2)
end

function OldSpecializationButtonMixin:OnMouseUp()
    if self:IsEnabled() ~= 1 then return end
    local point, relativeTo, relativePoint, x, y = self.Text:GetPoint()
    self.Text:SetPoint(point, relativeTo, relativePoint, x-1, y+2)
end

function OldSpecializationButtonMixin:SetText(...)
    self.Text:SetText(...)
end

function OldSpecializationButtonMixin:GetText()
   return self.Text:GetText()
end

function OldSpecializationButtonMixin:Layout()
    self.Border:SetAtlas("pvpqueue-button-casual-up", Const.TextureKit.IgnoreAtlasSize)
    self.H:SetAtlas("pvpqueue-button-casual-highlight", Const.TextureKit.IgnoreAtlasSize)
    self.Selected:SetAtlas("pvpqueue-button-casual-selected", Const.TextureKit.IgnoreAtlasSize)
    self:SetHighlightTexture(self.H)
    self.Text:SetPoint("LEFT", self.SpecIcon, "RIGHT", 10, 8)
end

-- ── SpecListItemMixin (CA sidebar "My Specs" list) ──────────────────────────────────────────
-- CharacterAdvancement.lua:1122 does self.SideBar.SpecList:SetTemplate("SpecListItemTemplate").
-- We deliberately do NOT install Ascension's real SpecListItemMixin (FrameXML\SpecListItem.lua): its
-- editing-transaction surface (CommitNameChange/ActivateSpec/EditEquipmentSet/ToggleLocked) fires only
-- from Settings/Lock/Activate child buttons this minimal template omits, and its real Update calls
-- SpecializationUtil.GetSpecializationInfo/IsSpecializationUnlocked which are NOT stubbed on
-- CoffingQuest -> would error on tab-open. Install only what the render path needs: OnLoad(=Layout,
-- inherited from OldSpecializationButtonMixin) + a safe Update built only on stubbed calls.
SpecListItemMixin = CreateFromMixins(OldSpecializationButtonMixin)

function SpecListItemMixin:Update()
    local label = _G.SPECIALIZATION_LABEL or "Specialization"
    self:SetText(label .. " " .. tostring(self.index or 1))
    if SpecializationUtil.GetActiveSpecialization() == self.index then
        self:SetActive()   -- OldSpecializationButtonMixin.SetActive (no-arg): active styling
    else
        self:SetEnabled()  -- OldSpecializationButtonMixin.SetEnabled (no-arg): available styling
    end
end
