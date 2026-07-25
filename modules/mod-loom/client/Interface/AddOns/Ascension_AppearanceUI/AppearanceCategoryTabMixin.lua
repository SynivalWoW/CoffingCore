AppearanceCategoryTabMixin = CreateFromMixins("TabSystemTabMixin")
AppearanceCategoryTabMixin.UpdateWidth = nop

function AppearanceCategoryTabMixin:OnLoad()
    self.Highlight:SetAtlas("bags-roundhighlight", Const.TextureKit.IgnoreAtlasSize)
    self:SetCheckedAtlas("transmog-nav-slot-selected", true)
    self.Border:SetAtlas("GarrMission_PortraitRing_Enemy", Const.TextureKit.IgnoreAtlasSize)
    self.NormalTexture:SetDrawLayer("BACKGROUND")
end

function AppearanceCategoryTabMixin:SetCategory(categoryID, icon)
    self.categoryID = categoryID
    self.NormalTexture:SetPortraitTexture("Interface\\Icons\\"..(icon or "INV_Misc_QuestionMark"))
    -- Desaturated by default; OnSelected/OnDeselected below (called by
    -- TabSystemTabMixin:SetTabSelected in !LoomShim/fw_tabsystem.lua) toggle
    -- this on tab switch. Previously this was unconditional with no
    -- un-desaturate anywhere, so every category tab looked permanently dim.
    self.NormalTexture:SetDesaturated(not self.isSelected)
end

function AppearanceCategoryTabMixin:GetCategory()
    return self.categoryID
end

function AppearanceCategoryTabMixin:OnSelected()
    self.NormalTexture:SetDesaturated(false)
end

function AppearanceCategoryTabMixin:OnDeselected()
    self.NormalTexture:SetDesaturated(true)
end