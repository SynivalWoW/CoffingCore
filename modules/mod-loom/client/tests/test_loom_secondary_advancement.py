"""Run the Loom Secondary Advancement Lua fixture under a Lua 5.1 runtime."""

import os
from pathlib import Path

from lupa.lua51 import LuaRuntime


ROOT = Path(__file__).resolve().parents[4]
FIXTURE = Path(__file__).with_name("LoomSecondaryAdvancementTest.lua")

WOW_API = r"""
UIDropDownMenu_SetWidth = function() end
UIDropDownMenu_SetText = function() end
UIDropDownMenu_GetText = function() return "" end
UIDropDownMenu_CreateInfo = function() return {} end
UIDropDownMenu_Initialize = function(frame, initFunc, displayMode)
    if initFunc then initFunc(frame, displayMode or 1) end
end
UIDropDownMenu_AddButton = function(info, level)
    local button = CreateFrame("Button", nil, UIParent)
    button.text = info.text
    button:SetScript("OnClick", info.func)
    return button
end
UIDropDownMenu_AddSeparator = function() end
CloseDropDownMenus = function() end
ToggleDropDownMenu = function() end
GetTime = function() return 0 end
GetCursorPosition = function() return 0, 0 end
IsMouseButtonDown = function() return false end
UnitClass = function() return "Templar", "TEMPLAR", 19 end
UnitName = function() return "Loril" end
UnitLevel = function() return 35 end
GetSpellTexture = function() return "Interface\\Icons\\INV_Misc_QuestionMark" end
GameTooltip = { HookScript = function() end, IsShown = function() return false end,
    SetOwner = function() end, AddLine = function() end, Show = function() end, Hide = function() end }
"""


def main():
    os.chdir(ROOT)
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_API)
    lua.execute(FIXTURE.read_text(encoding="utf-8"))


if __name__ == "__main__":
    main()
