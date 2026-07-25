--[[ !LoomShim/retail_widgets.lua  (SLICE — "retail widget methods")

     Retail-only WIDGET METHODS the Narcissus retroport (and future bundled
     retail-styled UIs) call on stock 3.3.5 widgets. Same mechanism atlas.lua
     already proves in-game: every widget TYPE shares one metatable whose
     __index is a plain method table, so extending it via a probe object makes
     the method available on every instance, past and future.

     Every entry is either a REAL 3.3.5 re-implementation (SetShown,
     SetDesaturation, Alpha-anim SetFromAlpha/SetToAlpha) or an explicitly
     safe no-op for engine features 3.3.5 simply lacks (pixel snapping,
     texture masks, child clipping, cooldown swipe art). No silent fakes of
     data reads — getters return honest inert values.

     Loads right after atlas.lua (needs UIParent; extends the same Texture
     metatable atlas.lua touched).
]]

local function methodsOf(obj)
    local mt = getmetatable(obj)
    return mt and mt.__index
end

local probeHost = CreateFrame("Frame")
probeHost:Hide()

-- ── shared Region/Frame helpers, applied per widget-type table ───────────────
local function extendCommon(m)
    if not m then return end
    -- SetShown(bool): REAL (retail sugar for Show/Hide)
    if not m.SetShown then
        function m.SetShown(self, shown)
            if shown then self:Show() else self:Hide() end
        end
    end
    -- parent alpha/scale decoupling doesn't exist on 3.3.5's renderer
    if not m.SetIgnoreParentAlpha then function m.SetIgnoreParentAlpha() end end
    if not m.IsIgnoringParentAlpha then function m.IsIgnoringParentAlpha() return false end end
    if not m.SetIgnoreParentScale then function m.SetIgnoreParentScale() end end
    if not m.IsIgnoringParentScale then function m.IsIgnoringParentScale() return false end end
end

local function extendFrame(m)
    if not m then return end
    extendCommon(m)
    if not m.SetFixedFrameStrata then function m.SetFixedFrameStrata() end end
    if not m.SetFixedFrameLevel then function m.SetFixedFrameLevel() end end
    if not m.SetClipsChildren then function m.SetClipsChildren() end end
    if not m.DoesClipChildren then function m.DoesClipChildren() return false end end
    if not m.SetPropagateKeyboardInput then function m.SetPropagateKeyboardInput() end end
    if not m.SetMouseClickEnabled then
        function m.SetMouseClickEnabled(self, b) self:EnableMouse(b) end
    end
    if not m.SetMouseMotionEnabled then function m.SetMouseMotionEnabled() end end
    if not m.IsMouseClickEnabled then
        function m.IsMouseClickEnabled(self) return self:IsMouseEnabled() end
    end
    if not m.IsMouseMotionEnabled then
        function m.IsMouseMotionEnabled(self) return self:IsMouseEnabled() end
    end
    if not m.SetFlattensRenderLayers then function m.SetFlattensRenderLayers() end end
    if not m.SetIsFrameBuffer then function m.SetIsFrameBuffer() end end
    if not m.SetResizeBounds then
        function m.SetResizeBounds(self, minW, minH, maxW, maxH)
            if self.SetMinResize and minW and minH then self:SetMinResize(minW, minH) end
            if self.SetMaxResize and maxW and maxH then self:SetMaxResize(maxW, maxH) end
        end
    end
    -- RegisterUnitEvent (MoP+): REAL fallback — plain RegisterEvent; 3.3.5
    -- fires unit events for all units, handlers already filter by unit arg.
    if not m.RegisterUnitEvent then
        function m.RegisterUnitEvent(self, event, ...)
            self:RegisterEvent(event)
        end
    end
    -- CreateMaskTexture (8.x): masks don't exist — hand back an inert hidden
    -- texture so parentKey wiring and Add/RemoveMaskTexture chains stay alive.
    if not m.CreateMaskTexture then
        function m.CreateMaskTexture(self, name, layer)
            local t = self:CreateTexture(name, layer or "ARTWORK")
            t:Hide()
            return t
        end
    end
end

-- Frame-family types Narcissus instantiates
local frameProbes = {
    CreateFrame("Frame"), CreateFrame("Button"), CreateFrame("CheckButton"),
    CreateFrame("EditBox"), CreateFrame("Slider"), CreateFrame("ScrollFrame"),
    CreateFrame("StatusBar"), CreateFrame("Cooldown"), CreateFrame("Model"),
    CreateFrame("PlayerModel"), CreateFrame("DressUpModel"),
}
for _, probe in ipairs(frameProbes) do
    probe:Hide()
    extendFrame(methodsOf(probe))
end

-- ── Texture ──────────────────────────────────────────────────────────────────
do
    local m = methodsOf(probeHost:CreateTexture())
    extendCommon(m)
    if m then
        -- pixel-grid snapping is a retail renderer feature: cosmetic no-op
        if not m.SetSnapToPixelGrid then function m.SetSnapToPixelGrid() end end
        if not m.SetTexelSnappingBias then function m.SetTexelSnappingBias() end end
        -- SetDesaturation(amount 0..1): REAL via the boolean 3.3.5 API
        if not m.SetDesaturation then
            function m.SetDesaturation(self, amount)
                self:SetDesaturated((tonumber(amount) or 0) > 0.5)
            end
        end
        if not m.GetDesaturation then
            function m.GetDesaturation(self) return self:IsDesaturated() and 1 or 0 end
        end
        -- texture masks don't exist on 3.3.5 (7.x): art shows unmasked
        if not m.AddMaskTexture then function m.AddMaskTexture() end end
        if not m.RemoveMaskTexture then function m.RemoveMaskTexture() end end
        if not m.SetMask then function m.SetMask() end end
        if not m.GetNumMaskTextures then function m.GetNumMaskTextures() return 0 end end
        -- Line regions were transpiled into plain (hidden) textures
        if not m.SetStartPoint then function m.SetStartPoint() end end
        if not m.SetEndPoint then function m.SetEndPoint() end end
        if not m.SetThickness then function m.SetThickness() end end
        -- retail rotation API (3.3.5 rotates only via animation): no-op
        if not m.SetRotation then function m.SetRotation() end end
        if not m.GetRotation then function m.GetRotation() return 0 end end
        if not m.SetTextureSliceMargins then function m.SetTextureSliceMargins() end end
        if not m.SetTextureSliceMode then function m.SetTextureSliceMode() end end
        if not m.SetHorizTile then function m.SetHorizTile() end end
        if not m.SetVertTile then function m.SetVertTile() end end
    end
end

-- ── FontString ───────────────────────────────────────────────────────────────
do
    local m = methodsOf(probeHost:CreateFontString())
    extendCommon(m)
    if m then
        if not m.SetMaxLines then function m.SetMaxLines() end end
        if not m.GetMaxLines then function m.GetMaxLines() return 0 end end
        if not m.IsTruncated then function m.IsTruncated() return false end end
        if not m.GetWrappedWidth then
            function m.GetWrappedWidth(self) return self:GetStringWidth() end
        end
        if not m.GetUnboundedStringWidth then
            function m.GetUnboundedStringWidth(self) return self:GetStringWidth() end
        end
        if not m.SetTextScale then function m.SetTextScale() end end
        if not m.GetTextScale then function m.GetTextScale() return 1 end end
        if not m.GetNumLines then function m.GetNumLines() return 1 end end
        if not m.SetWordWrap then function m.SetWordWrap() end end
        if not m.CanWordWrap then function m.CanWordWrap() return false end end
    end
end

-- ── Cooldown ─────────────────────────────────────────────────────────────────
do
    local m = methodsOf(CreateFrame("Cooldown", nil, probeHost))
    if m then
        if not m.SetSwipeColor then function m.SetSwipeColor() end end
        if not m.SetSwipeTexture then function m.SetSwipeTexture() end end
        if not m.SetEdgeTexture then function m.SetEdgeTexture() end end
        if not m.SetBlingTexture then function m.SetBlingTexture() end end
        if not m.SetDrawEdge then function m.SetDrawEdge() end end
        if not m.SetDrawBling then function m.SetDrawBling() end end
        if not m.SetDrawSwipe then function m.SetDrawSwipe() end end
        if not m.SetHideCountdownNumbers then function m.SetHideCountdownNumbers() end end
        if not m.SetCountdownFont then function m.SetCountdownFont() end end
        if not m.Clear then
            function m.Clear(self) self:SetCooldown(0, 0) end
        end
        if not m.Pause then function m.Pause() end end
        if not m.Resume then function m.Resume() end end
        if not m.SetCooldownDuration then
            function m.SetCooldownDuration(self, duration) self:SetCooldown(GetTime(), duration or 0) end
        end
    end
end

-- ── EditBox ──────────────────────────────────────────────────────────────────
do
    local m = methodsOf(CreateFrame("EditBox", nil, probeHost))
    if m then
        if not m.Disable then
            function m.Disable(self) self:EnableMouse(false) self:ClearFocus() end
        end
        if not m.Enable then
            function m.Enable(self) self:EnableMouse(true) end
        end
        if not m.SetEnabled then
            function m.SetEnabled(self, enabled)
                if enabled then self:Enable() else self:Disable() end
            end
        end
        if not m.SetHighlightColor then function m.SetHighlightColor() end end
        if not m.SetVisibleTextByteLimit then function m.SetVisibleTextByteLimit() end end
        if not m.SetFontObjectsToTry then
            function m.SetFontObjectsToTry(self, first) if first then self:SetFontObject(first) end end
        end
    end
end

-- ── FontString ───────────────────────────────────────────────────────────────
do
    local m = methodsOf(probeHost:CreateFontString())
    if m and not m.SetFontObjectsToTry then
        function m.SetFontObjectsToTry(self, first) if first then self:SetFontObject(first) end end
    end
end

-- ── Slider ───────────────────────────────────────────────────────────────────
do
    local m = methodsOf(CreateFrame("Slider", nil, probeHost))
    if m then
        if not m.SetObeyStepOnDrag then function m.SetObeyStepOnDrag() end end
        if not m.SetStepsPerPage then function m.SetStepsPerPage() end end
        if not m.GetObeyStepOnDrag then function m.GetObeyStepOnDrag() return false end end
    end
end

-- ── SetEnabled sugar (retail) on every Enable/Disable widget ────────────────
for _, kind in ipairs({ "Button", "CheckButton", "Slider" }) do
    local m = methodsOf(CreateFrame(kind, nil, probeHost))
    if m and not m.SetEnabled then
        function m.SetEnabled(self, enabled)
            if enabled then self:Enable() else self:Disable() end
        end
    end
end

-- ── PlayerModel / DressUpModel ───────────────────────────────────────────────
do
    local m = methodsOf(CreateFrame("DressUpModel", nil, probeHost))
    local pm = methodsOf(CreateFrame("PlayerModel", nil, probeHost))
    for _, mm in ipairs({ m, pm }) do
        if mm then
            if not mm.SetCamDistanceScale then function mm.SetCamDistanceScale() end end
            if not mm.SetPortraitZoom then function mm.SetPortraitZoom() end end
            if not mm.SetPaused then function mm.SetPaused() end end
            if not mm.FreezeAnimation then function mm.FreezeAnimation() end end
            if not mm.SetAnimation then function mm.SetAnimation() end end
            if not mm.SetDoBlend then function mm.SetDoBlend() end end
            if not mm.MakeCurrentCameraCustom then function mm.MakeCurrentCameraCustom() end end
            if not mm.SetItemTransmogInfo then function mm.SetItemTransmogInfo() end end
            if not mm.GetItemTransmogInfo then function mm.GetItemTransmogInfo() return nil end end
            if not mm.SetUseTransmogSkin then function mm.SetUseTransmogSkin() end end
            if not mm.SetUseTransmogChoices then function mm.SetUseTransmogChoices() end end
            if not mm.SetObeyHideInTransmogFlag then function mm.SetObeyHideInTransmogFlag() end end
            if not mm.SetKeepModelOnHide then function mm.SetKeepModelOnHide() end end
            if not mm.SetLightDiffuseColor then function mm.SetLightDiffuseColor() end end
            if not mm.SetLightAmbientColor then function mm.SetLightAmbientColor() end end
            if not mm.SetLightPosition then function mm.SetLightPosition() end end
            if not mm.SetLightDirection then function mm.SetLightDirection() end end
            if not mm.SetModelDrawLayer then function mm.SetModelDrawLayer() end end
            if not mm.SetModelAlpha then function mm.SetModelAlpha() end end
            if not mm.GetModelAlpha then function mm.GetModelAlpha() return 1 end end
            if not mm.SetAutoDress then function mm.SetAutoDress() end end
            if not mm.SetSheathed then function mm.SetSheathed() end end
            if not mm.IsGeoReady then function mm.IsGeoReady() return true end end
            if not mm.SetViewInsets then function mm.SetViewInsets() end end
            if not mm.SetTransform then function mm.SetTransform() end end
            if not mm.SetDesaturation then function mm.SetDesaturation() end end
            if not mm.SetParticlesEnabled then function mm.SetParticlesEnabled() end end
            if not mm.PlayAnimKit then function mm.PlayAnimKit() end end
            if not mm.StopAnimKit then function mm.StopAnimKit() end end
        end
    end
end

-- ── AnimationGroup + Animation subtypes ──────────────────────────────────────
do
    local group = probeHost:CreateAnimationGroup()
    local gm = methodsOf(group)
    if gm then
        if not gm.SetToFinalAlpha then function gm.SetToFinalAlpha() end end
        if not gm.IsSetToFinalAlpha then function gm.IsSetToFinalAlpha() return false end end
        if not gm.Restart then
            function gm.Restart(self) self:Stop() self:Play() end
        end
    end
    -- 3.3.5 Alpha animations are RELATIVE (SetChange); retail's absolute
    -- SetFromAlpha/SetToAlpha are emulated as best 3.3.5 allows: the change
    -- is (to - from), correct whenever the region starts at `from` (the
    -- dominant Narcissus fade-in/out pattern).
    for _, kind in ipairs({ "Alpha", "Translation", "Scale", "Rotation" }) do
        local ok, anim = pcall(group.CreateAnimation, group, kind)
        if ok and anim then
            local am = methodsOf(anim)
            if am then
                if kind == "Alpha" then
                    if not am.SetFromAlpha then
                        function am.SetFromAlpha(self, from)
                            self.__cqFrom = from
                            if self.__cqTo then self:SetChange(self.__cqTo - from) end
                        end
                    end
                    if not am.SetToAlpha then
                        function am.SetToAlpha(self, to)
                            self.__cqTo = to
                            self:SetChange(to - (self.__cqFrom or 0))
                        end
                    end
                    if not am.GetFromAlpha then
                        function am.GetFromAlpha(self) return self.__cqFrom or 0 end
                    end
                    if not am.GetToAlpha then
                        function am.GetToAlpha(self) return self.__cqTo or 1 end
                    end
                elseif kind == "Scale" then
                    if not am.SetScaleFrom then function am.SetScaleFrom() end end
                    if not am.SetScaleTo then
                        function am.SetScaleTo(self, x, y) if self.SetScale then self:SetScale(x, y) end end
                    end
                    if not am.SetFromScale then function am.SetFromScale() end end
                    if not am.SetToScale then
                        function am.SetToScale(self, x, y) if self.SetScale then self:SetScale(x, y) end end
                    end
                elseif kind == "Translation" then
                    if not am.SetFromOffset then function am.SetFromOffset() end end
                    if not am.SetToOffset then
                        function am.SetToOffset(self, x, y) if self.SetOffset then self:SetOffset(x, y) end end
                    end
                end
                if not am.SetTarget then function am.SetTarget() end end
                if not am.SetTargetKey then function am.SetTargetKey() end end
            end
        end
    end
end

-- ── GameTooltip ──────────────────────────────────────────────────────────────
do
    local m = GameTooltip and methodsOf(GameTooltip)
    if m then
        extendFrame(m)
        -- SetItemByID: REAL via item-link SetHyperlink, guarded by the
        -- GetItemIcon known-item probe (custom-id client crash contract).
        if not m.SetItemByID then
            function m.SetItemByID(self, itemID)
                if itemID and GetItemIcon(itemID) then
                    local _, link = GetItemInfo(itemID)
                    if link then self:SetHyperlink(link) end
                end
            end
        end
        if not m.SetPadding then function m.SetPadding() end end
        if not m.SetCustomLineSpacing then function m.SetCustomLineSpacing() end end
        if not m.GetTooltipData then function m.GetTooltipData() return nil end end
        if not m.SetSpellByID then
            function m.SetSpellByID(self, spellID)
                local link = GetSpellLink and GetSpellLink(spellID)
                if link then self:SetHyperlink(link) end
            end
        end
        -- retail tooltip setters some Narcissus modules hooksecurefunc: they must
        -- EXIST for the hook to install; they never fire content on 3.3.5.
        if not m.SetConduit then function m.SetConduit() end end
        if not m.SetEnhancedConduit then function m.SetEnhancedConduit() end end
        if not m.SetCurrencyByID then function m.SetCurrencyByID() end end
        if not m.SetToyByItemID then function m.SetToyByItemID() end end
        if not m.SetTransmogrifyItem then function m.SetTransmogrifyItem() end end
    end
end
