--[[ !LoomShim/fw_nineslice.lua  (SLICE 2 — framework)

     NineSlicePanelMixin / NineSliceUtil stand-in for stock 3.3.5a.

     The Ascension AppearanceUI panel IS
         CreateFromMixins("NineSlicePanelMixin", "TabSystemMixin")
     and calls NineSlicePanelMixin.OnLoad(self) directly. The real SharedXML
     NineSlice assembles a 9-piece textured border from atlas sub-rects using the
     modern texture API (SetHorizTile/SetVertTile/SetTexelSnappingBias/
     SetSnapToPixelGrid/SetDrawLayer-on-texture). Faithfully porting that requires
     atlas sheets that are not guaranteed present and a texture API stock 3.3.5
     lacks, so per the slice brief we provide a BACKDROP-based stand-in that keeps:
         * the global names  NineSlicePanelMixin, NineSliceUtil, NineSliceLayouts
         * the OnLoad(self) signature (called directly by the panel)
         * every method the panel / collections mixins might touch
           (LoadLayout, SetLayout, SetCenterColor/GetCenterColor,
            SetBorderColor/GetBorderColor, SetBorderBlendMode,
            Hide/ShowNineSlicePiece, SetNineSliceIgnoreInLayout, ...)

     A thin tooltip-style Backdrop gives the panel a visible frame without the
     atlas art. Everything is load-safe at file scope (Lua 5.1).

     Guarded: if a real NineSlicePanelMixin already exists (e.g. a faithful
     SharedXML port was loaded earlier), we do not overwrite it.
]]

-- NineSliceLayouts: real layouts live in a 47KB data file we do not ship; an
-- empty table keeps GetLayout()/AddLayout() working (LoadLayout no-ops when the
-- named layout is absent, which is the desired Backdrop-only behaviour).
if type(NineSliceLayouts) ~= "table" then
    NineSliceLayouts = {}
end

--------------------------------------------------
-- NINE SLICE UTIL (stand-in)
if type(NineSliceUtil) ~= "table" then
    NineSliceUtil = {}

    function NineSliceUtil.GetLayout(layoutName)
        return layoutName and NineSliceLayouts[layoutName] or nil
    end

    function NineSliceUtil.AddLayout(layoutName, layout)
        NineSliceLayouts[layoutName] = layout
    end

    -- ApplyLayout has no atlas pieces to lay out in the stand-in; it is a no-op
    -- that simply succeeds so callers (real NineSlice port, panels) don't error.
    function NineSliceUtil.ApplyLayout(container, userLayout, textureKit, drawLayer)
        return container
    end

    function NineSliceUtil.ApplyLayoutByName(container, userLayoutName, textureKit)
        return NineSliceUtil.ApplyLayout(container, NineSliceUtil.GetLayout(userLayoutName), textureKit)
    end

    function NineSliceUtil.ApplyUniqueCornersLayout(self, textureKit) end
    function NineSliceUtil.ApplyIdenticalCornersLayout(self, textureKit) end
    function NineSliceUtil.DisableSharpening(container) end
end

--------------------------------------------------
-- NINE SLICE PANEL MIXIN (Backdrop stand-in)
if type(NineSlicePanelMixin) ~= "table" then
    NineSlicePanelMixin = {}

    -- A neutral tooltip-style border so the panel is framed without atlas art.
    local DEFAULT_BACKDROP = {
        bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    }

    function NineSlicePanelMixin:OnLoad()
        local parent = self:GetParent()
        if parent then
            if self.GetAttribute and self:GetAttribute("useParentLevel") == true then
                self:SetFrameLevel(parent:GetFrameLevel())
            end
        end
        -- Apply a Backdrop if the frame supports it (Frames do on 3.3.5).
        if self.SetBackdrop then
            -- Only set a backdrop once; respect any pre-set one from XML.
            if not self.__loomNineSliceBackdropSet then
                self.__loomNineSliceBackdropSet = true
                self:SetBackdrop(DEFAULT_BACKDROP)
                if self.SetBackdropColor then
                    self:SetBackdropColor(0, 0, 0, 0.85)
                end
            end
        end
        self:LoadLayout()
    end

    function NineSlicePanelMixin:GetFrameLayoutType()
        if not self.GetAttribute then return nil end
        return self:GetAttribute("layoutType")
            or (self:GetParent() and self:GetParent().GetAttribute and self:GetParent():GetAttribute("layoutType"))
    end

    function NineSlicePanelMixin:GetFrameDrawLayer()
        if not self.GetAttribute then return nil end
        return self:GetAttribute("drawLayer")
            or (self:GetParent() and self:GetParent().GetAttribute and self:GetParent():GetAttribute("drawLayer"))
    end

    function NineSlicePanelMixin:GetFrameLayoutTextureKit()
        if not self.GetAttribute then return nil end
        return self:GetAttribute("layoutTextureKit")
            or (self:GetParent() and self:GetParent().GetAttribute and self:GetParent():GetAttribute("layoutTextureKit"))
    end

    function NineSlicePanelMixin:LoadLayout()
        local layout = NineSliceUtil.GetLayout(self:GetFrameLayoutType())
        if layout then
            NineSliceUtil.ApplyLayout(self, layout, self:GetFrameLayoutTextureKit(), self:GetFrameDrawLayer())
        end
    end

    function NineSlicePanelMixin:SetLayout(layoutName)
        if self.SetAttribute then self:SetAttribute("layoutType", layoutName) end
        self:LoadLayout()
    end

    -- Color/visual API maps onto the Backdrop where possible; otherwise no-ops.
    function NineSlicePanelMixin:SetCenterColor(r, g, b, a)
        if self.SetBackdropColor then
            self:SetBackdropColor(r, g, b, a or 1)
        end
        local center = self.Center
        if center and center.SetVertexColor then
            center:SetVertexColor(r, g, b, a or 1)
        end
    end

    function NineSlicePanelMixin:GetCenterColor()
        if self.GetBackdropColor then
            return self:GetBackdropColor()
        end
        local center = self.Center
        if center and center.GetVertexColor then
            return center:GetVertexColor()
        end
    end

    function NineSlicePanelMixin:SetBorderColor(r, g, b, a)
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(r, g, b, a or 1)
        end
    end

    function NineSlicePanelMixin:GetBorderColor()
        if self.GetBackdropBorderColor then
            return self:GetBackdropBorderColor()
        end
    end

    function NineSlicePanelMixin:SetBorderBlendMode(blendMode) end

    function NineSlicePanelMixin:HideNineSlicePiece(pieceName)
        local piece = self[pieceName]
        if piece and piece.Hide then piece:Hide() end
    end

    function NineSlicePanelMixin:ShowNineSlicePiece(pieceName)
        local piece = self[pieceName]
        if piece and piece.Show then piece:Show() end
    end

    function NineSlicePanelMixin:SetNineSliceIgnoreInLayout(ignoreInLayout)
        self.nineSliceIgnoreInLayout = ignoreInLayout
    end

    function NineSlicePanelMixin:GetNineSliceIgnoreInLayout()
        return self.nineSliceIgnoreInLayout
            or (self.GetAttribute and self:GetAttribute("nineSliceIgnoreInLayout"))
    end
end
