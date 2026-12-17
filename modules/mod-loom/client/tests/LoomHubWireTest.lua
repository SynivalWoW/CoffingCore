local handlers = {}
local function noop() end
LoomBridge = {
    capabilities = { dual_class = true, secondary_catalog = true, secondary_talents = true },
    on = function(opcode, callback) handlers[opcode] = callback end,
    send = function() return true end,
}
SlashCmdList = {}
GameTooltip = { HookScript = noop, IsShown = function() return false end,
    SetOwner = noop, AddLine = noop, Show = noop, Hide = noop }

local methods = {}
for _, m in ipairs({"SetPoint","SetSize","SetWidth","SetHeight","SetAllPoints","SetTexture","SetVertexColor",
    "SetTextColor","SetHighlightTexture","SetBackdrop","SetBackdropColor","SetBackdropBorderColor","SetScale",
    "SetFrameStrata","EnableMouse","SetMovable","SetClampedToScreen","RegisterForDrag","RegisterEvent",
    "SetJustifyH","SetNormalTexture","SetWordWrap","SetFont","SetAlpha","SetAutoFocus","SetShadowOffset",
    "SetShadowColor","SetToplevel","SetID","SetHitRectInsets"}) do methods[m] = noop end
function CreateFrame(_, name, parent)
    return setmetatable({scripts={}, shown=true, enabled=true, parent=parent, name=name}, {__index=methods})
end
function methods:CreateTexture() return CreateFrame("Texture", nil, self) end
methods.CreateFontString = methods.CreateTexture
function methods:SetText(t) self.text = t end
function methods:SetScript(k, f) self.scripts[k] = f end
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:IsShown() return self.shown end
function methods:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
function methods:SetEnabled(on) self.enabled = on end
function methods:HookScript() end
function methods:GetFont() return "Fonts\\FRIZQT__.TTF", 12, "" end
function methods:GetName() return self.name end
function methods:GetParent() return self.parent end

UIParent = CreateFrame("Frame")
LoomPerks = { CreatePanel = noop }
StaticPopupDialogs = {}
StaticPopup_Show = function(key)
    local dialog = StaticPopupDialogs[key]
    if dialog and dialog.OnAccept then dialog.OnAccept() end
end
UnitLevel = function() return 35 end
UnitClass = function() return "Druid", "DRUID", 11 end
UnitName = function() return "Loril" end
GetSpellInfo = function() return nil end
GetSpellTexture = function() return "Interface\\Icons\\INV_Misc_QuestionMark" end
GetTime = function() return 0 end
GetCursorPosition = function() return 0, 0 end
IsMouseButtonDown = function() return false end
UIDropDownMenu_SetWidth = noop
UIDropDownMenu_SetText = noop
UIDropDownMenu_GetText = function() return "" end
UIDropDownMenu_CreateInfo = function() return {} end
UIDropDownMenu_Initialize = function(frame, initFunc, displayMode)
    if initFunc then initFunc(frame, displayMode or 1) end
end
UIDropDownMenu_AddButton = function(info)
    local button = CreateFrame("Button")
    button.text = info.text
    button:SetScript("OnClick", info.func)
    return button
end
UIDropDownMenu_AddSeparator = noop
CloseDropDownMenus = noop
ToggleDropDownMenu = noop

dofile("modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomBoardWire.lua")
dofile("modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomHub.lua")

local function state(opcode, field)
    for i = 1, 16 do
        local name, value = debug.getupvalue(handlers[opcode], i)
        if name == field then return value end
    end
end

handlers[2960]("2\t11\t1\t400\t2\n" ..
    "1101\t1\t1\t0\t10\t10\t1\t1\t0\tcapped\tBear\tHealth\tInterface\\Icons\\INV_Misc_Book_09\n" ..
    "1131\t2\t2\t1101\t20\t20\t0\t5\t100\tready\tGuardian\tDamage\tInterface\\Icons\\INV_Misc_Book_09")
local data = assert(state(2960, "board"))
assert(data.active == 2 and data.balance == "400")
assert(data.groups[1][1][1].name == "Bear")
assert(data.groups[2][2][1].parent == 1101)
handlers[2960]("2\t11\t1\t400\t2\nbad")
assert(not state(2960, "board"))

handlers[2960]("3\t11\t11\t0\t0\t400\t2\t1\t0\t0\n" ..
    "1101\t1\t1\t0\t10\t10\t1\t1\t0\tcapped\tBear\tHealth\tInterface\\Icons\\INV_Misc_Book_09\n" ..
    "1131\t2\t2\t1101\t20\t20\t0\t5\t100\tready\tGuardian\tDamage\tInterface\\Icons\\INV_Misc_Book_09")
data = assert(state(2960, "board"))
assert(data.version == 3 and data.active == 2 and data.balance == "400")
assert(data.groups[2][2][1].parent == 1101)
handlers[2960]("3\t9\t11\t8\t0\t400\t2\t1\t0\t0\nbad")
assert(not state(2960, "board"))

handlers[2963]("1\t11\t8\t4294967297\n8\tMage\n11\tDruid")
data = assert(state(2963, "pairing"))
assert(data.revision == "4294967297" and data.choices[data.secondary] == "Mage")
handlers[2963]("1\t11\t8\t0\n8\tMage\n8\tDruid")
assert(not state(2963, "pairing"))

handlers[2966]("1\t1")
assert(state(2966, "loot") == true)
handlers[2966]("1\t0")
assert(state(2966, "loot") == false)
handlers[2966]("disabled")
assert(state(2966, "loot") == "disabled")
print("Loom Hub wire fixtures passed")