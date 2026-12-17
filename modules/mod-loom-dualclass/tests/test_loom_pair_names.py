"""Parity check: LoomPairNames.cpp must mirror LoomPairNames.lua exactly."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
LUA = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomPairNames.lua"
CPP = ROOT / "modules/mod-loom-dualclass/src/LoomPairNames.cpp"


def lua_pairs():
    text = LUA.read_text(encoding="utf-8")
    block = re.search(r"local motifs = \{(.*?)\n\}", text, re.S).group(1)
    motifs = re.findall(r'\{"([^"]+)", "([^"]+)"\}', block)
    assert len(motifs) == 32, f"Lua motifs: {len(motifs)}"
    overrides = {}
    for primary, entries in re.findall(r"\[(\d+)\] = \{ ([^}]*) \}", text):
        for secondary, name in re.findall(r'\[(\d+)\] = "([^"]+)"', entries):
            overrides[(int(primary), int(secondary))] = name
    return motifs, overrides


def cpp_pairs():
    text = CPP.read_text(encoding="utf-8")
    block = re.search(r"Motifs\{\{(.*?)\n\}\};", text, re.S).group(1)
    motifs = re.findall(r'\{"([^"]*)", "([^"]*)"\}', block)
    assert len(motifs) == 33, f"C++ motifs: {len(motifs)} (needs index 0)"
    overrides = {}
    for primary, secondary, name in re.findall(
            r'primary == (\d+) && secondary == (\d+)\) return "([^"]+)"', text):
        overrides[(int(primary), int(secondary))] = name
    return motifs[1:], overrides


def pair_name(motifs, overrides, primary, secondary):
    return overrides.get((primary, secondary)) or (
        f"{motifs[secondary - 1][0]} {motifs[primary - 1][1]}")


def main():
    lua_motifs, lua_overrides = lua_pairs()
    cpp_motifs, cpp_overrides = cpp_pairs()
    assert lua_motifs == cpp_motifs, "motif table diverged"
    assert lua_overrides == cpp_overrides, f"overrides diverged: {lua_overrides} != {cpp_overrides}"

    # Names are the same composition rule on both sides.
    for primary in range(1, 33):
        for secondary in range(1, 33):
            if primary == secondary:
                continue
            expected = pair_name(lua_motifs, lua_overrides, primary, secondary)
            actual = pair_name(cpp_motifs, cpp_overrides, primary, secondary)
            assert expected == actual, (primary, secondary, expected, actual)

    # Two different pairs sharing a name make the client label and the id-2971
    # inspect line ambiguous, so the map must stay injective.
    names = {}
    for primary in range(1, 33):
        for secondary in range(1, 33):
            if primary == secondary:
                continue
            name = pair_name(cpp_motifs, cpp_overrides, primary, secondary)
            assert name not in names, f"{name} shared by {names[name]} and {(primary, secondary)}"
            names[name] = (primary, secondary)
    assert len(names) == 992, len(names)
    print(f"Loom pair names 1024 combinations match, {len(names)} ordered pairs are uniquely named")


if __name__ == "__main__":
    main()
