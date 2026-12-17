"""Wire-level checks for the Loom secondary board snapshot decoder."""

from pathlib import Path

import lupa

ROOT = Path(__file__).resolve().parents[3]
WIRE = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomBoardWire.lua"
HUB = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomHub.lua"
TOC = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomBridge.toc"


def decode():
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WIRE.read_text(encoding="utf-8"))
    return lua.eval("LoomBoardWire.DecodeSecondaryBoard")


def row(entry, lane, branch=2, parents=(0, 0, 0), x=10, y=20, rank=1, max_rank=3,
        cost=100, state="owned", name="Node", description="Desc",
        icon="Interface\\Icons\\Ability_Warrior"):
    fields = [entry, lane, branch, *parents, x, y, rank, max_rank, cost, state, name, description, icon]
    return "\t".join(str(value) for value in fields)


def main():
    decode_board = decode()
    body = "\n".join((
        "1\t7\t1\t1\t3\t4\t500\t2\t12345",
        row(1001, 0),
        row(1002, 1, branch=3, parents=(1001, 0, 0), x=30, y=40, rank=0, max_rank=5,
            cost=50, state="locked", name="Node B"),
    ))
    data, reason = decode_board(body)
    assert data is not None, reason
    assert data["revision"] == "7"
    assert data["secondary"] == 1
    assert data["source"] == 1
    assert data["balance"] == "500"
    assert data["nonce"] == "12345"
    assert len(data["lanes"][1]) + len(data["lanes"][2]) == 2
    assert len(data["lanes"][1]) == 1
    assert len(data["lanes"][2]) == 1
    assert data["nodes"][1002]["parents"][1] == 1001
    assert data["nodes"][1002]["state"] == "locked"

    empty_lane = "\n".join(("1\t8\t2\t2\t0\t0\t0\t1\t99", row(2001, 0, name="Only")))
    data, reason = decode_board(empty_lane)
    assert data is not None, reason
    assert len(data["lanes"][1]) == 1
    assert len(data["lanes"][2]) == 0

    large_balance = "\n".join(("1\t9\t3\t3\t1\t1\t4294967296\t1\t7", row(3001, 0)))
    data, reason = decode_board(large_balance)
    assert data is not None, reason
    assert data["balance"] == "4294967296"

    cases = {
        "empty": "",
        "header": "2\t7\t1\t1\t3\t4\t500\t2\t12345",
        "count": "\n".join(("1\t7\t1\t1\t3\t4\t500\t1\t12345", row(1001, 0), row(1002, 1))),
        "duplicate": "\n".join(("1\t7\t1\t1\t3\t4\t500\t2\t12345", row(1001, 0), row(1001, 1))),
        "state": "\n".join(("1\t7\t1\t1\t3\t4\t500\t1\t12345", row(1001, 0, state="Owned!"))),
        "fields": "\n".join(("1\t7\t1\t1\t3\t4\t500\t1\t12345", row(1001, 0) + "\textra")),
        "rank": "\n".join(("1\t7\t1\t1\t3\t4\t500\t1\t12345", row(1001, 0, rank=4, max_rank=3))),
        "lane": "\n".join(("1\t7\t1\t1\t3\t4\t500\t1\t12345", row(1001, 2))),
    }
    for name, value in cases.items():
        data, reason = decode_board(value)
        assert data is None and reason, name
    assert "LoomBoardWire.DecodeSecondaryBoard" in HUB.read_text(encoding="utf-8")
    toc = TOC.read_text(encoding="utf-8")
    assert toc.index("LoomBoardWire.lua") < toc.index("LoomHub.lua")
    print("Loom board wire decoder: 3 valid and 8 malformed cases")


if __name__ == "__main__":
    main()
