--[[ !LoomShim/fw_uiutil.lua  (SLICE 2 — framework)

     Assorted SharedXML utilities the AppearanceUI mixins call that stock 3.3.5a
     and the !LoomShim foundation lack. Grouped here:

       * math.RemapToRange                         (TypeExtensions\math.lua)
       * CreateColor + ColorPrototype:WrapText     (Util\ColorUtil.lua) and the
         *_FONT_COLOR globals TabSystemTabMixin wraps text with
       * Texture:ScaleTexCoord                      (used by NineSlice; modern alias)
       * Frame:SetShown                             (modern; TabSystem panel show/hide)
       * SetPortraitTexture method bridge           (PortraitFrame_SetIcon backing)
       * SetParentArray / SetParentKeyValue         (Util\Util.lua — AppearanceModelMixin)
       * PortraitFrame_SetIcon / PortraitFrame_SetTitle  (SharedPanelTemplates.lua)
       * TextureUtil.ZoomTexCoords / GetCoverTexCoords    (Util\TextureUtil.lua)
       * HelpTip:Show + KeywordTooltip:Create       (safe no-op stubs)

     All guarded (real client/foundation globals win) and load-safe at file scope.
     Lua 5.1.
]]

local format = string.format
local mathmax = math.max

--------------------------------------------------
-- 1) math.RemapToRange  (faithful port; dep of TextureUtil.ZoomTexCoords)
if type(math.RemapToRange) ~= "function" then
    function math.RemapToRange(value, currentMin, currentMax, newMin, newMax)
        if value == currentMin and value == currentMax then
            return newMin
        end
        return (value - currentMin) * (newMax - newMin) / (currentMax - currentMin) + newMin
    end
end

--------------------------------------------------
-- 2) CreateColor + ColorPrototype + *_FONT_COLOR  (faithful port of ColorUtil.lua,
--    enough for :WrapText / :GetRGBA which TabSystemTabMixin and others use)
if type(CreateColor) ~= "function" then
    local function Round(val) return math.floor(val + 0.5) end

    ColorPrototype = ColorPrototype or {}
    local ColorMT = { __index = ColorPrototype }
    _G.ColorMT = ColorMT

    function ColorPrototype:OnLoad(r, g, b, a)
        self:SetRGBA(r, g, b, a)
    end

    function ColorPrototype:Normalize()
        if self.r > 1 or self.g > 1 or self.b > 1 or (self.a and self.a > 1) then
            self.r = self.r / 255
            self.g = self.g / 255
            self.b = self.b / 255
            self.a = self.a / 255
        end
    end

    function ColorPrototype:SetRGBA(r, g, b, a)
        a = a or 1
        self.r, self.g, self.b, self.a = r, g, b, a
        self:Normalize()
        self[1], self[2], self[3], self[4] = self.r, self.g, self.b, self.a
    end

    function ColorPrototype:SetRGB(r, g, b) self:SetRGBA(r, g, b, 1) end
    function ColorPrototype:GetRGB() return self.r, self.g, self.b end
    function ColorPrototype:GetRGBA() return self.r, self.g, self.b, self.a end

    function ColorPrototype:GetRGBABytes()
        return Round(self.r * 255), Round(self.g * 255), Round(self.b * 255), Round((self.a or 1) * 255)
    end

    function ColorPrototype:GetHex()
        local r, g, b, a = self:GetRGBABytes()
        return format("%.2x%.2x%.2x%.2x", a, r, g, b)
    end

    function ColorPrototype:WrapText(text)
        return format("|c%s%s|r", self:GetHex(), text)
    end

    function CreateColor(r, g, b, a)
        local color = setmetatable({}, ColorMT)
        color:OnLoad(r, g, b, a)
        return color
    end
end

-- Font-color globals TabSystemTabMixin (and friends) wrap text with. Guarded so a
-- real client/foundation definition wins.
local function ensureColor(name, r, g, b)
    if type(_G[name]) ~= "table" then
        _G[name] = CreateColor(r, g, b, 1)
    end
end
ensureColor("NORMAL_FONT_COLOR",    1, 0.82, 0)
ensureColor("HIGHLIGHT_FONT_COLOR", 1, 1, 1)
ensureColor("DISABLED_FONT_COLOR",  0.5, 0.5, 0.5)
ensureColor("RED_FONT_COLOR",       1, 0.1, 0.1)
ensureColor("GREEN_FONT_COLOR",     0.1, 1, 0.1)
ensureColor("GRAY_FONT_COLOR",      0.5, 0.5, 0.5)
ensureColor("WHITE_FONT_COLOR",     1, 1, 1)
ensureColor("YELLOW_FONT_COLOR",    1, 1, 0)

--------------------------------------------------
-- 3) Texture method shims: ScaleTexCoord (used by NineSlice's real piece setup).
--    ScaleTexCoord(l,r,t,b) == SetTexCoord(l,r,t,b) on 3.3.5 (the modern API name).
do
    local probe = UIParent:CreateTexture()
    local mt = getmetatable(probe)
    local Texture = mt and mt.__index
    if type(Texture) == "table" then
        if not Texture.ScaleTexCoord and Texture.SetTexCoord then
            Texture.ScaleTexCoord = Texture.SetTexCoord
        end
        -- SetPortraitTexture as a Texture method: backs PortraitFrame_SetIcon.
        -- 3.3.5 exposes the global SetPortraitTexture(texture, unit); for an icon
        -- path we just SetTexture the icon onto the portrait texture.
        if not Texture.SetPortraitTexture then
            function Texture.SetPortraitTexture(self, icon)
                if type(icon) == "string" then
                    self:SetTexture(icon)
                elseif _G.SetPortraitTexture then
                    -- treat as unit token
                    _G.SetPortraitTexture(self, icon)
                end
            end
        end
        -- Texture portrait-unit helper used by PortraitFrame_SetUnitPortrait.
        if not Texture.SetPortraitUnit then
            function Texture.SetPortraitUnit(self, unit)
                if _G.SetPortraitTexture then
                    _G.SetPortraitTexture(self, unit)
                end
            end
        end
    end
end

--------------------------------------------------
-- 4) Region-level shims: SetShown + ClearAndSetPoint  (modern conveniences the
--    TabSystem layout + panel toggling rely on). Install on both the Frame and
--    Texture metatables (TabSystem positions CheckButton tabs; NineSlice repoints
--    texture pieces), mirroring Ascension's Region:ClearAndSetPoint.
local function installRegionShims(index)
    if type(index) ~= "table" then return end
    if not index.SetShown then
        function index.SetShown(self, shown)
            if shown then self:Show() else self:Hide() end
        end
    end
    if not index.ClearAndSetPoint and index.ClearAllPoints and index.SetPoint then
        function index.ClearAndSetPoint(self, ...)
            self:ClearAllPoints()
            self:SetPoint(...)
        end
    end
end
do
    local frameProbe = CreateFrame("Frame")
    local fmt = getmetatable(frameProbe)
    installRegionShims(fmt and fmt.__index)

    local btnProbe = CreateFrame("Button")
    local bmt = getmetatable(btnProbe)
    installRegionShims(bmt and bmt.__index)

    local checkProbe = CreateFrame("CheckButton")
    local cmt = getmetatable(checkProbe)
    installRegionShims(cmt and cmt.__index)

    local texProbe = UIParent:CreateTexture()
    local tmt = getmetatable(texProbe)
    installRegionShims(tmt and tmt.__index)

    local fsProbe = UIParent:CreateFontString()
    local fsmt = getmetatable(fsProbe)
    installRegionShims(fsmt and fsmt.__index)
end

--------------------------------------------------
-- 5) SetParentArray / SetParentKeyValue  (faithful port from Util\Util.lua)
if type(SetParentArray) ~= "function" then
    function SetParentArray(frame, key, pos)
        if not frame or not frame.GetParent then return end
        local parent = frame:GetParent()
        if not parent then return end
        if not parent[key] then parent[key] = {} end
        if pos then
            table.insert(parent[key], pos, frame)
        else
            table.insert(parent[key], frame)
        end
        return parent[key]
    end
end

if type(SetParentKeyValue) ~= "function" then
    function SetParentKeyValue(frame, key, value)
        if not frame or not frame.GetParent then return end
        local parent = frame:GetParent()
        if not parent then return end
        parent[key] = value
        return parent[key]
    end
end

--------------------------------------------------
-- 6) PortraitFrame_SetIcon / PortraitFrame_SetTitle  (SharedPanelTemplates.lua)
--    These read either self.PortraitFrame.portrait or self.portrait (a texture).
if type(PortraitFrame_SetIcon) ~= "function" then
    function PortraitFrame_SetIcon(self, icon)
        local portrait = (self.PortraitFrame and self.PortraitFrame.portrait) or self.portrait
        if portrait then
            if portrait.SetPortraitTexture then
                portrait:SetPortraitTexture(icon)
            elseif portrait.SetTexture then
                portrait:SetTexture(icon)
            end
        end
    end
end

if type(PortraitFrame_SetUnitPortrait) ~= "function" then
    function PortraitFrame_SetUnitPortrait(self, unit)
        local portrait = (self.PortraitFrame and self.PortraitFrame.portrait) or self.portrait
        if portrait and portrait.SetPortraitUnit then
            portrait:SetPortraitUnit(unit)
        end
    end
end

if type(PortraitFrame_SetTitle) ~= "function" then
    function PortraitFrame_SetTitle(self, title)
        -- BasicFrame_SetTitle equivalent: set the frame's title FontString.
        local fs = (self.TitleContainer and self.TitleContainer.TitleText)
            or self.TitleText or self.Title or (self.PortraitFrame and self.PortraitFrame.TitleText)
        if fs and fs.SetText then
            fs:SetText(title)
        end
    end
end

--------------------------------------------------
-- 7) TextureUtil.ZoomTexCoords / GetCoverTexCoords  (faithful port; TextureUtil.lua)
TextureUtil = rawget(_G, "TextureUtil") or {}
_G.TextureUtil = TextureUtil

if type(TextureUtil.GetCoverTexCoords) ~= "function" then
    function TextureUtil.GetCoverTexCoords(width, height)
        local maxValue = mathmax(width, height)
        if not maxValue or maxValue == 0 then return 0, 1, 0, 1 end
        local wDiff = maxValue - width
        local hDiff = maxValue - height
        local left = (wDiff / maxValue) / 2
        local right = 1 - left
        local top = (hDiff / maxValue) / 2
        local bottom = 1 - top
        return left, right, top, bottom
    end
end

if type(TextureUtil.ZoomTexCoords) ~= "function" then
    function TextureUtil.ZoomTexCoords(zoomPercent, left, right, top, bottom)
        left, right, top, bottom = left or 0, right or 1, top or 0, bottom or 1
        local oneMinus = 1 - zoomPercent
        local newLeft   = math.RemapToRange(zoomPercent, 0, 1, left, right)
        local newRight  = math.RemapToRange(oneMinus, 0, 1, left, right)
        local newTop    = math.RemapToRange(zoomPercent, 0, 1, top, bottom)
        local newBottom = math.RemapToRange(oneMinus, 0, 1, top, bottom)
        return newLeft, newRight, newTop, newBottom
    end
end

--------------------------------------------------
-- 8) HelpTip / KeywordTooltip  (safe no-op stubs — these drive cosmetic
--    onboarding tips that have no stock-client equivalent; the AppearanceUI calls
--    HelpTip:Show(owner, tipTable) / HelpTip:Show("STRING") and
--    KeywordTooltip:Create(keyword, type, level). No-ops keep them from erroring.)
if type(HelpTip) ~= "table" then
    HelpTip = {
        Point = {
            TopEdgeCenter = 1, BottomEdgeCenter = 2,
            LeftEdgeCenter = 3, RightEdgeCenter = 4,
            TopEdgeLeft = 5, TopEdgeRight = 6,
            BottomEdgeLeft = 7, BottomEdgeRight = 8,
        },
        ButtonStyle = { None = 0, Close = 1, Okay = 2, GotIt = 3, Next = 4 },
        Alignment = { Left = 0, Center = 1, Right = 2 },
        Relation = { None = 0 },
    }
    function HelpTip:Show(owner, tip, relativeRegion) return false end
    function HelpTip:Hide(owner, text) end
    function HelpTip:HideAll(owner) end
    function HelpTip:HideAllSystem(system) end
    function HelpTip:Acknowledge(owner, text) end
    function HelpTip:IsShowing() return false end
    function HelpTip:SetHelpTipsEnabled(system, enabled) end
end

-- HelpTips table (cvar-bit registry the AppearanceUI indexes for HelpTips.Bits.*).
if type(HelpTips) ~= "table" then
    HelpTips = setmetatable({ Bits = setmetatable({}, {
        __index = function() return 0 end,
    }) }, { __index = function() return nil end })
end

if type(KeywordTooltip) ~= "table" then
    KeywordTooltip = {
        TooltipType = { Default = 0, Movable = 1, Static = 2 },
    }
    function KeywordTooltip:Create(keyword, tooltipType, frameLevel) return nil end
    function KeywordTooltip:Hide() end
end
