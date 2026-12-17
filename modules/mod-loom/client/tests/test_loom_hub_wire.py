"""Run the Loom Hub snapshot wire fixture under a Lua 5.1 runtime."""

import os
from pathlib import Path

from lupa.lua51 import LuaRuntime


ROOT = Path(__file__).resolve().parents[4]
FIXTURE = Path(__file__).with_name("LoomHubWireTest.lua")


def main():
    os.chdir(ROOT)
    LuaRuntime(unpack_returned_tuples=True).execute(FIXTURE.read_text(encoding="utf-8"))


if __name__ == "__main__":
    main()
