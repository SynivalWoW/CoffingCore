"""Exercise LoomXPBar's status-bar anchoring with mocked WoW frames."""
from pathlib import Path
import unittest
from lupa.lua51 import LuaRuntime

ADDON = Path(__file__).resolve().parents[1] / "Interface/AddOns/LoomBridge/LoomXPBar.lua"


class Region:
    def __init__(self):
        self.points = []

    def SetAllPoints(self, *_):
        pass

    def SetPoint(self, *point):
        self.points.append(point)

    def SetTexture(self, *_):
        pass

    def SetVertexColor(self, *_):
        pass

    def SetTextColor(self, *_):
        pass

    def SetText(self, text):
        self.text = text


class Frame:
    def __init__(self, name=None, parent=None, width=466):
        self.name = name
        self.parent = parent
        self.width = width
        self.height = 12
        self.shown = True
        self.alpha = 1
        self.top = 35 if name in {"ReputationWatchBar", "DragonUI_RepBar"} else 19
        self.strata = "MEDIUM"
        self.level = 2
        self.points = []
        self.scripts = {}
        self.hooks = {}
        self.registered = set()

    def IsShown(self):
        return self.shown and (self.parent is None or self.parent.IsShown())

    def IsVisible(self):
        return self.IsShown()

    def GetAlpha(self):
        return self.alpha

    def GetWidth(self):
        return self.width

    def GetTop(self):
        return self.top

    def GetFrameStrata(self):
        return self.strata

    def GetFrameLevel(self):
        return self.level

    def SetSize(self, width, height):
        self.width, self.height = width, height
        self._fire("OnSizeChanged")

    def SetWidth(self, width):
        self.width = width
        self._fire("OnSizeChanged")

    def SetFrameStrata(self, strata):
        self.strata = strata

    def SetFrameLevel(self, level):
        self.level = level

    def SetPoint(self, *point):
        self.points.append(point)

    def ClearAllPoints(self):
        self.points = []

    def SetScript(self, event, callback):
        self.scripts[event] = callback

    def HookScript(self, event, callback):
        self.hooks.setdefault(event, []).append(callback)

    def RegisterEvent(self, event):
        self.registered.add(event)

    def Show(self):
        self.shown = True
        self._fire("OnShow")

    def Hide(self):
        self.shown = False
        self._fire("OnHide")

    def _fire(self, event):
        for callback in self.hooks.get(event, []):
            callback(self)

    def CreateTexture(self, *_):
        return Region()

    def CreateFontString(self, *_):
        return Region()

    def SetClampedToScreen(self, *_):
        pass

    def EnableMouse(self, *_):
        pass

    def SetMinMaxValues(self, *_):
        pass

    def SetValue(self, *_):
        pass

    def SetStatusBarTexture(self, *_):
        pass

    def SetStatusBarColor(self, *_):
        pass


class LoomXPBarAnchorTest(unittest.TestCase):
    def load(self, *, dragon_rep=True, native_rep=False, dragon_xp=True, native_xp=True):
        lua = LuaRuntime()
        root = Frame("UIParent", None, 1920)
        lua.globals().UIParent = root
        frames = {}
        created = []

        def create_frame(_kind, name=None, parent=None):
            frame = Frame(name, parent or root)
            created.append(frame)
            if name:
                frames[name] = frame
                lua.globals()[name] = frame
            return frame

        lua.globals().CreateFrame = create_frame
        lua.globals().GameTooltip = Frame("GameTooltip")
        lua.globals().MainMenuBar = Frame("MainMenuBar")
        if native_rep:
            lua.globals().ReputationWatchBar = Frame("ReputationWatchBar")
        if native_xp:
            lua.globals().MainMenuExpBar = Frame("MainMenuExpBar")
        if dragon_rep:
            lua.globals().DragonUI_RepBar = Frame("DragonUI_RepBar")
        if dragon_xp:
            lua.globals().DragonUI_XPBar = Frame("DragonUI_XPBar")
        lua.execute("""
            handlers = {}
            LoomBridge = {
                on = function(opcode, handler) handlers[opcode] = handler end,
                send = function() end,
            }
        """)
        lua.execute(ADDON.read_text(encoding="utf-8"))
        return lua, created

    @staticmethod
    def show_secondary(lua, maximum=80, level=79):
        body = f"1\t6\t{level}\t100\t200\t{maximum}"
        lua.globals().handlers[2968](body)

    def test_dragonui_reputation_is_above_the_xp_bar(self):
        lua, _ = self.load()
        self.show_secondary(lua)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().DragonUI_RepBar)
        self.assertEqual(bar.width, 466)
        self.assertEqual(bar.label.text, "Secondary Death Knight  |  Level 79  |  100/200")

    def test_moved_xp_bar_wins_when_it_is_actually_above_reputation(self):
        lua, _ = self.load()
        lua.globals().DragonUI_RepBar.top = 19
        lua.globals().DragonUI_XPBar.top = 35
        self.show_secondary(lua)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().DragonUI_XPBar)

    def test_max_level_dragonui_reputation_replaces_the_hidden_xp_bar(self):
        lua, _ = self.load()
        lua.globals().DragonUI_XPBar.Hide()
        self.show_secondary(lua, maximum=80, level=80)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().DragonUI_RepBar)
        self.assertEqual(bar.label.text, "Secondary Death Knight  |  Level 80 (max)")

    def test_base_ui_uses_the_active_reputation_bar(self):
        lua, _ = self.load(dragon_rep=False, dragon_xp=False, native_rep=True)
        self.show_secondary(lua)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().ReputationWatchBar)

    def test_nil_top_on_the_higher_candidate_defers_to_a_positioned_bar(self):
        lua, _ = self.load()
        lua.globals().DragonUI_RepBar.top = None
        self.show_secondary(lua)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().DragonUI_XPBar)

    def test_base_ui_max_level_without_reputation_uses_the_main_menu_bar(self):
        lua, _ = self.load(dragon_rep=False, dragon_xp=False, native_rep=False, native_xp=False)
        self.show_secondary(lua, maximum=80, level=80)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().MainMenuBar)
        self.assertEqual(bar.width, 220)

    def test_dragonui_wins_over_transparent_native_bars(self):
        lua, _ = self.load(dragon_rep=True, dragon_xp=True, native_rep=True, native_xp=True)
        lua.globals().ReputationWatchBar.alpha = 0
        lua.globals().MainMenuExpBar.alpha = 0
        self.show_secondary(lua)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().DragonUI_RepBar)

    def test_base_ui_max_level_with_hidden_native_bars_uses_the_main_menu_bar(self):
        lua, _ = self.load(dragon_rep=False, dragon_xp=False, native_rep=True, native_xp=True)
        lua.globals().ReputationWatchBar.Hide()
        lua.globals().MainMenuExpBar.Hide()
        self.show_secondary(lua, maximum=80, level=80)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().MainMenuBar)
        self.assertEqual(bar.width, 220)

    def test_hiding_reputation_reanchors_to_the_xp_bar_and_tracks_width(self):
        lua, _ = self.load(dragon_rep=False, dragon_xp=False, native_rep=True)
        self.show_secondary(lua)
        bar = lua.globals().LoomSecondaryXPBar
        lua.globals().ReputationWatchBar.Hide()
        self.assertIs(bar.points[-1][1], lua.globals().MainMenuExpBar)
        lua.globals().MainMenuExpBar.SetWidth(300)
        self.assertEqual(bar.width, 300)

    def test_dragonui_frames_created_after_load_are_hooked(self):
        lua, created = self.load(dragon_rep=False, dragon_xp=False, native_rep=False)
        events = next(frame for frame in created if "ADDON_LOADED" in frame.registered)
        lua.globals().DragonUI_RepBar = Frame("DragonUI_RepBar")
        events.scripts["OnEvent"](events, "ADDON_LOADED", "DragonUI")
        self.show_secondary(lua)
        bar = lua.globals().LoomSecondaryXPBar
        self.assertIs(bar.points[-1][1], lua.globals().DragonUI_RepBar)
        self.assertIn("OnSizeChanged", lua.globals().DragonUI_RepBar.hooks)


if __name__ == "__main__":
    unittest.main()
