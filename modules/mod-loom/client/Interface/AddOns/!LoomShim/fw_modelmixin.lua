--[[ !LoomShim/fw_modelmixin.lua

     Ascension's SharedXML\Util\ModelMixin.lua (drag-rotate / scroll-zoom / drag-move for
     a DressUpModel), ported verbatim for 3.3.5. The Wardrobe addon's
     AppearancePlayerModelMixin does `CreateFromMixins("ModelMixin", "NineSlicePanelMixin")`
     at FILE SCOPE, so ModelMixin MUST exist before the addon loads.

     3.3.5 gap-fills (preamble):
       * MClamp — modern math.Clamp alias the mixin uses.
       * DressUpModel GetFacing/GetPosition — stock 3.3.5 Model has SetFacing/SetPosition
         but not always the getters; we track the set values (read-modify-write rotation
         and zoom in the mixin depend on reading them back).
       * Model_OnUpdate — stock FrameXML legacy-rotation global; guarded if absent.
       * GetScaledCursorPosition / max / min / unpack are stock 3.3.5 globals.
]]

if type(MClamp) ~= "function" then
    function MClamp(v, lo, hi)
        if lo and v < lo then return lo end
        if hi and v > hi then return hi end
        return v
    end
end

-- DressUpModel facing/position getters — ONLY if this client lacks them natively.
-- Stock 3.3.5 (and CoffingQuest's client) HAS native GetFacing/GetPosition — the
-- native LoomWardrobe's DressingRoom relies on them at 60fps — so on this client
-- this block does NOTHING: we must never wrap/replace the native SetFacing/SetPosition
-- on the SHARED metatable (that touches every model, incl. the LoomWardrobe preview).
-- The back-fill below only engages on a hypothetical client without the getters, and
-- is guarded by a sentinel against double-wrap.
do
    local probe = CreateFrame("DressUpModel")
    local mt = getmetatable(probe)
    local M = mt and mt.__index
    if type(M) == "table" and not M.GetFacing and not M.__loomFacingHooked then
        M.__loomFacingHooked = true
        local origSetFacing = M.SetFacing
        M.SetFacing = function(self, f) self.__facing = f; if origSetFacing then return origSetFacing(self, f) end end
        M.GetFacing = function(self) return self.__facing or 0 end
        local origSetPosition = M.SetPosition
        M.SetPosition = function(self, x, y, z)
            self.__px, self.__py, self.__pz = x, y, z
            if origSetPosition then return origSetPosition(self, x, y, z) end
        end
        M.GetPosition = function(self) return self.__px or 0, self.__py or 0, self.__pz or 0 end
    end
end

if type(Model_OnUpdate) ~= "function" then function Model_OnUpdate() end end

-- ==== Ascension SharedXML\Util\ModelMixin.lua (verbatim) ====
ModelMixin = {}

local function OnUpdate(self, elapsed)
    if self.rotation then -- legacy thing
        Model_OnUpdate(self, elapsed)
    elseif self.RotateRightButton and self.RotateLeftButton then
        if self.RotateRightButton:GetButtonState() == "PUSHED" then
            self.facing = self:GetFacing() - 0.02
            self:SetFacing(self.facing)
        elseif self.RotateLeftButton:GetButtonState() == "PUSHED" then
            self.facing = self:GetFacing() + 0.02
            self:SetFacing(self.facing)
        end
    end

    if self.RightX and self.RightY then
        local x, y = GetScaledCursorPosition(self)
        local diffX = (x - self.RightX) * self.dragScale
        local diffY = (y - self.RightY) * self.dragScale

        self.RightX = x
        self.RightY = y

        local x, y, z = self:GetPosition()
        if self.maxPos then
            y = MClamp(y + diffX, -self.maxPos.x, self.maxPos.x)
            z = MClamp(z + diffY, -self.maxPos.y, self.maxPos.y)
        else
            y = y + diffX
            z = z + diffY
        end
        self.position = { x, y, z }
        self:SetPosition(x, y, z)

        if self.PostUpdate then
            self:PostUpdate()
        end
        return
    end

    if self.LeftX then
        local x = GetScaledCursorPosition(self)
        local diff = (x - self.LeftX) * 0.01
        self.LeftX = x
        self.facing = self:GetFacing() + diff
        self:SetFacing(self.facing)
    end

    if self.PostUpdate then
        self:PostUpdate()
    end
end

local function OnMouseDown(self, button)
    if button == "RightButton" and self.dragMove then
        self.RightX, self.RightY = GetScaledCursorPosition(self)
        return
    end

    if self.dragRotation then
        self.LeftX = GetScaledCursorPosition(self)
    end
end

local function OnMouseUp(self)
    self.RightX = nil
    self.RightY = nil
    self.LeftX = nil
end

local function OnMouseWheel(self, delta)
    local distance, y, z = self:GetPosition()

    distance = distance + (delta * 0.05)

    distance = max(distance, self.minDistance or -3)
    distance = min(distance, self.maxDistance or 0)

    self.distance = distance
    self:SetPosition(distance, y, z)
end

function ModelMixin:OnLoad()
    self.defaultDistance = self:GetPosition()
    self.defaultFacing = self:GetFacing()
    self.defaultPosition = { self:GetPosition() }
    self.dragScale = 0.01

    self:ResetValues()
    self:SetScript("OnUpdate", OnUpdate)
    self:EnableMouse(true)
    self:EnableMouseWheel()
end

function ModelMixin:SetMinMaxDistance(minDistance, maxDistance)
    self.minDistance = minDistance
    self.maxDistance = maxDistance
    self.distance = MClamp(self.distance, minDistance, maxDistance)
    local x, y, z = self:GetPosition()

    x = MClamp(self.distance, y, z)
    self:SetPosition(x, y, z)
end

function ModelMixin:SetDragScale(scale)
    self.dragScale = scale
end

function ModelMixin:SetMaxPosOffset(x, y)
    self.maxPos = {
        x = x,
        y = y
    }

    local x, y, z = self:GetPosition()
    if self.maxPos then
        y = MClamp(y, -self.maxPos.x, self.maxPos.x)
        z = MClamp(z, -self.maxPos.y, self.maxPos.y)
    end

    self.position = { x, y, z }
    self:SetPosition(x, y, z)
end

function ModelMixin:RefreshValues()
    self:SetFacing(self.facing)
    self:SetPosition(unpack(self.position))
end

function ModelMixin:ResetValues()
    self.facing = self.defaultFacing
    self.position = self.defaultPosition
    self.distance = self.position[1]

    self:RefreshValues()
end

function ModelMixin:SetEnableDragRotation(enable)
    self.dragRotation = enable
    if enable then
        if self.dragMove then
            return
        end
        self:SetScript("OnMouseDown", OnMouseDown)
        self:SetScript("OnMouseUp", OnMouseUp)
    else
        if self.dragMove then
            return
        end
        self:SetScript("OnMouseDown", nil)
        self:SetScript("OnMouseUp", nil)
    end
end

function ModelMixin:SetEnableDragMove(enable)
    self.dragMove = enable
    if enable then
        if self.dragRotation then
            return
        end
        self:SetScript("OnMouseDown", OnMouseDown)
        self:SetScript("OnMouseUp", OnMouseUp)
    else
        if self.dragRotation then
            return
        end
        self:SetScript("OnMouseDown", nil)
        self:SetScript("OnMouseUp", nil)
    end
end

function ModelMixin:SetEnableScrollZoom(enable)
    self.scrollZoom = enable

    if enable then
        self:SetScript("OnMouseWheel", OnMouseWheel)
    else
        self:SetScript("OnMouseWheel", nil)
    end
end
