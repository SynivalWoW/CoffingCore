"""Validate the static Hero constellation and its compact 2978 state wire."""

import importlib.util
import json
import math
from pathlib import Path

import lupa

ROOT = Path(__file__).resolve().parents[3]
MANIFEST = ROOT / "apps/coa-dbc/loom_constellation.json"
CPP = ROOT / "modules/mod-loom-dualclass/src/LoomConstellationData.h"
LUA_DATA = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomConstellationData.lua"
WIRE = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomConstellationWire.lua"
TOC = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomBridge.toc"
PATCH = ROOT / "modules/mod-loom/client/build_loom_patch.py"


def generator():
    spec = importlib.util.spec_from_file_location("loom_constellation_generator",
        ROOT / "apps/coa-dbc/generate_loom_constellation.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    gen = generator()
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    assert gen.validate(manifest)
    digest = gen.catalog_hash(manifest)
    assert digest == 2174074887
    assert gen.emit_cpp(manifest, digest) == CPP.read_text(encoding="utf-8")
    assert gen.emit_lua(manifest, digest) == LUA_DATA.read_text(encoding="utf-8")
    nodes = {node["id"]: node for node in manifest["nodes"]}
    assert len(nodes) == 330
    assert sum(node["hub"] == 0 for node in nodes.values()) == 30
    for hub in (1, 2, 3, 4, 5, 6, 7, 8, 9, 11):
        assert sum(node["hub"] == hub for node in nodes.values()) == 30
    assert all(node["parent"] == 0 or node["parent"] in nodes for node in nodes.values())
    minimum = min(math.hypot(left["x"] - right["x"], left["y"] - right["y"])
        for index, left in enumerate(nodes.values()) for right in list(nodes.values())[index + 1:])
    assert minimum * 0.85 >= 30, minimum
    hub = (ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomHub.lua").read_text()
    assert "constellationZoom, constellationPanX, constellationPanY = 0.6" in hub
    assert "CONSTELLATION_FIT_ZOOM = 0.1" in hub and "CONSTELLATION_SCALE = 0.85" in hub
    assert "constellationOwner" in hub and "UnitGUID" in hub
    assert "Hero Threads" in hub
    server = (ROOT / "modules/mod-loom-dualclass/src/LoomConstellation.cpp").read_text(encoding="utf-8")
    assert "ReadHeroTotals" in server and "TryDebitHero" in server and "HeroPurchasePurpose" in server
    sql_header = (ROOT / "modules/mod-loom-dualclass/src/LoomSecondaryPurchaseSQL.h").read_text(encoding="utf-8")
    assert 'HeroPurchasePurpose = "hero.purchase"' in sql_header
    progression = (ROOT / "modules/mod-loom/src/LoomProgression.cpp").read_text(encoding="utf-8")
    assert "ReadHeroTotals" in progression and "CHAR_INS_LOOM_HERO_AWARD" in progression

    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(LUA_DATA.read_text(encoding="utf-8"))
    lua.execute(WIRE.read_text(encoding="utf-8"))
    assert lua.eval("LoomConstellation.catalogHash") == str(digest)
    assert lua.eval("LoomConstellation.nodeCount") == 330
    decode = lua.eval("LoomConstellationWire.Decode")

    rows = "\n".join(f"{node['id']}\t0\tready\t{node['cost']}" for node in manifest["nodes"])
    header = f"1\t{digest}\t9\t30\t232000\t23200\t330\t77"
    data, reason = decode(header + "\n" + rows)
    assert data is not None, reason
    assert data["revision"] == 9
    assert data["heroLevel"] == 30
    assert data["rows"][40001]["cost"] == nodes[40001]["cost"]

    cases = {
        "empty": "",
        "version": "2\t" + header.split("\t", 1)[1] + "\n" + rows,
        "hash": "1\t1\t9\t30\t232000\t23200\t330\t77\n" + rows,
        "count": "1\t%d\t9\t30\t232000\t23200\t329\t77\n" % digest + "\n".join(rows.splitlines()[:329]),
        "level": "1\t%d\t9\t31\t232000\t23200\t330\t77\n" % digest + rows,
        "duplicate": "1\t%d\t9\t30\t232000\t23200\t330\t77\n" % digest
                     + rows + "\n" + rows.splitlines()[0],
        "unknown": "1\t%d\t9\t30\t232000\t23200\t330\t77\n" % digest + "999999\t0\tready\t1",
        "state": header + "\n" + "40001\t0\tOwned!\t300" + "\n" + "\n".join(rows.splitlines()[1:]),
        "unknown-state": header + "\n" + "40001\t0\tbogus\t300" + "\n" + "\n".join(rows.splitlines()[1:]),
        "fields": header + "\n" + "40001\t0\tready\t300\textra" + "\n" + "\n".join(rows.splitlines()[1:]),
    }
    for name, body in cases.items():
        result, why = decode(body)
        assert result is None and why, name

    toc = TOC.read_text(encoding="utf-8")
    assert toc.index("LoomConstellationData.lua") < toc.index("LoomConstellationWire.lua") < toc.index("LoomHub.lua")
    patch = PATCH.read_text(encoding="utf-8")
    assert "LoomConstellationData.lua" in patch and "LoomConstellationWire.lua" in patch
    print("Loom constellation: 330 static nodes, hash check, 1 valid and 10 malformed 2978 snapshots")


if __name__ == "__main__":
    main()
