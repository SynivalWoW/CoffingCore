import argparse
import re
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_DBC = ROOT / "modules/mod-loom/client/DBFilesClient/Spell.dbc"
SCHEMA = ROOT / "data/sql/base/db_world/spell_dbc.sql"
SPELLS = {
    129245: 0x1562,
    129246: 0xA091,
}
HEADER = struct.Struct("<4s4I")


def columns():
    text = SCHEMA.read_text(encoding="utf-8")
    body = text[text.index("CREATE TABLE `spell_dbc` ("):]
    body = body[:body.index(") ENGINE")]
    rows = []
    for line in body.splitlines()[1:]:
        match = re.match(r"\s*`([^`]+)`\s+([a-zA-Z]+)(.*)", line)
        if not match:
            continue
        name, kind, rest = match.group(1), match.group(2).lower(), match.group(3)
        rows.append((name, kind, "unsigned" in rest))
    return rows


def read_spells(path, wanted):
    data = path.read_bytes()
    magic, count, fields, size, strings = HEADER.unpack_from(data)
    if magic != b"WDBC":
        raise SystemExit(f"{path}: not a WDBC file")
    string_start = HEADER.size + count * size
    block = data[string_start:string_start + strings]
    found = {}
    for row in range(count):
        start = HEADER.size + row * size
        identifier = struct.unpack_from("<I", data, start)[0]
        if identifier in wanted:
            found[identifier] = data[start:start + size]
    missing = set(wanted) - set(found)
    if missing:
        raise SystemExit(f"missing spell ids: {sorted(missing)}")
    return fields, block, found


def quote(text):
    return "'" + text.replace("\\", "\\\\").replace("'", "''") + "'"


def value(kind, unsigned, raw, block):
    if kind in ("text", "varchar", "char"):
        offset = struct.unpack("<I", raw)[0]
        if offset >= len(block):
            return "NULL"
        end = block.find(b"\0", offset)
        return quote(block[offset:end if end >= 0 else len(block)].decode("utf-8", "replace"))
    if kind in ("float", "double"):
        return repr(struct.unpack("<f", raw)[0])
    if kind == "bigint":
        return str(struct.unpack("<I", raw)[0])
    return str(struct.unpack("<I" if unsigned else "<i", raw)[0])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dbc", type=Path, default=DEFAULT_DBC)
    parser.add_argument("--output", type=Path,
                        default=ROOT / "data/sql/updates/pending_db_world/rev_20261204_03_loom_duality_contract.sql")
    args = parser.parse_args()

    names = columns()
    fields, block, found = read_spells(args.dbc, SPELLS)
    if len(names) != fields:
        raise SystemExit(f"schema has {len(names)} columns, DBC has {fields}")

    lookup = {name: index for index, (name, _, _) in enumerate(names)}
    for required in ("EquippedItemClass", "EquippedItemSubclass", "EquippedItemInvTypes"):
        if required not in lookup:
            raise SystemExit(f"schema lacks {required}")

    output = [
        "-- Duality projection contract: full rows, generated from the shipped client Spell.dbc.",
        "-- Deterministic: regenerating from the same Spell.dbc yields identical bytes.",
        "-- 129245/129246 must require a two-handed weapon class and the reviewed subclass masks.",
    ]
    column_list = ",".join(f"`{name}`" for name, _, _ in names)
    for spell, mask in sorted(SPELLS.items()):
        raw = found[spell]
        values = [value(kind, unsigned, raw[index * 4:index * 4 + 4], block)
                  for index, (_, kind, unsigned) in enumerate(names)]
        values[lookup["EquippedItemClass"]] = "2"
        values[lookup["EquippedItemSubclass"]] = str(mask)
        values[lookup["EquippedItemInvTypes"]] = "0"
        output.append(f"REPLACE INTO `spell_dbc` ({column_list}) VALUES ({','.join(values)});")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(output) + "\n", encoding="utf-8")
    print(f"wrote {args.output} ({len(SPELLS)} full rows)")


if __name__ == "__main__":
    main()
