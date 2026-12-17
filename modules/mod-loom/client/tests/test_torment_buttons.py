"""Execute the Hub's Torment controls with Lua 5.1 and capture their wire requests."""
from pathlib import Path
import unittest
from lupa.lua51 import LuaRuntime


class TormentControls(unittest.TestCase):
    def test_each_button_sends_its_own_wire_id(self):
        hub = (Path(__file__).resolve().parents[1] /
               "Interface/AddOns/LoomBridge/LoomHub.lua").read_text(encoding="utf-8")
        block = hub.split('if key == "torment" then', 1)[1].split(
            '\n            else', 1)[0]
        lua = LuaRuntime()
        lua.execute("""
            view = {}; notice = {SetText=function() end}; labels = {}; clicks = {}
            function buttonAt(_, label, x, y, w, click)
                table.insert(labels, label); table.insert(clicks, click)
            end
            LoomBridge = {send=function(op,id) assert(op == 2970); sent=id end}
        """)
        lua.execute(block)
        labels = ["Normal"] + ["Torment " + n for n in "I II III IV V VI VII VIII IX X".split()]
        self.assertEqual(list(lua.globals().labels.values()), labels)
        for i in range(1, 12):
            lua.globals().clicks[i]()
            self.assertEqual(lua.globals().sent, str(i))


if __name__ == "__main__":
    unittest.main()
