import argparse
import re
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_DBC = ROOT / "modules/mod-loom/client/DBFilesClient/Spell.dbc"
DEFAULT_PATCHED = ROOT / "Build/loom-pair-buffs/DBFilesClient/Spell.dbc"
DEFAULT_SQL = ROOT / "data/sql/updates/pending_db_world/rev_20261204_04_loom_pair_buffs.sql"
SCHEMA = ROOT / "data/sql/base/db_world/spell_dbc.sql"
FIRST_SPELL = 129247
MASK_COUNT = 31
HEADER = struct.Struct("<4s4I")
STATS = ("Strength", "Agility", "Stamina", "Intellect", "Spirit")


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


def read_dbc(path):
    data = path.read_bytes()
    magic, count, fields, size, strings = HEADER.unpack_from(data)
    if magic != b"WDBC" or fields != len(columns()):
        raise SystemExit(f"{path}: unexpected WDBC header")
    string_start = HEADER.size + count * size
    block = data[string_start:string_start + strings]
    records = [data[HEADER.size + i * size:HEADER.size + (i + 1) * size] for i in range(count)]
    return count, fields, size, block, records


def quote(text):
    return "'" + text.replace("\\", "\\\\").replace("'", "''") + "'"


def description(mask):
    names = [STATS[i] for i in range(5) if mask & (1 << i)]
    if len(names) == 5:
        return "Increases all primary stats by 5%."
    if len(names) == 1:
        return f"Increases {names[0]} by 5%."
    if len(names) == 2:
        return f"Increases {names[0]} and {names[1]} by 5%."
    return "Increases " + ", ".join(names[:-1]) + " and " + names[-1] + " by 5%."


def string_offsets(block):
    offsets = {}
    position = 0
    while position < len(block):
        end = block.find(b"\0", position)
        if end < 0:
            break
        offsets.setdefault(bytes(block[position:end]), position)
        position = end + 1
    return offsets


def add_string(block, offsets, text):
    encoded = text.encode("utf-8")
    found = offsets.get(encoded)
    if found is not None:
        return found
    offset = len(block)
    block.extend(encoded + b"\0")
    offsets[encoded] = offset
    return offset


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dbc", type=Path, default=DEFAULT_DBC)
    parser.add_argument("--dbc-output", type=Path, default=DEFAULT_PATCHED)
    parser.add_argument("--sql-output", type=Path, default=DEFAULT_SQL)
    args = parser.parse_args()

    names = columns()
    lookup = {name: index for index, (name, _, _) in enumerate(names)}
    if len(lookup) != 234:
        raise SystemExit(f"schema has {len(lookup)} columns, want 234")

    count, fields, size, block, records = read_dbc(args.dbc)

    block = bytearray(block)
    offsets = string_offsets(block)
    records = list(records)
    by_id = {struct.unpack_from("<I", row)[0]: index for index, row in enumerate(records)}
    if len(by_id) != len(records):
        raise SystemExit(f"{args.dbc}: duplicate spell ids in input")
    generated = []
    for mask in range(1, MASK_COUNT + 1):
        spell = FIRST_SPELL + mask - 1
        row = bytearray(size)

        def u(name, value):
            struct.pack_into("<I", row, lookup[name] * 4, value & 0xFFFFFFFF)

        def i(name, value):
            struct.pack_into("<i", row, lookup[name] * 4, value)

        def f(name, value):
            struct.pack_into("<f", row, lookup[name] * 4, value)

        u("ID", spell)
        u("Attributes", 0x00050010)
        u("CastingTimeIndex", 1)
        u("DurationIndex", 21)
        u("CumulativeAura", 1)
        i("EquippedItemClass", -1)
        u("Effect_1", 6)
        u("EffectDieSides_1", 1)
        i("EffectBasePoints_1", 4)
        i("EffectBasePoints_2", -1)
        i("EffectBasePoints_3", -1)
        u("ImplicitTargetA_1", 1)
        u("EffectAura_1", 137)
        i("EffectMiscValue_1", mask)
        f("EffectChainAmplitude_1", 1.0)
        f("EffectChainAmplitude_2", 1.0)
        f("EffectChainAmplitude_3", 1.0)
        f("EffectBonusMultiplier_1", 1.0)
        f("EffectBonusMultiplier_2", 1.0)
        f("EffectBonusMultiplier_3", 1.0)
        u("SchoolMask", 2)
        u("SpellIconID", 1800)

        name = "Duality of the Pair"
        text = description(mask)
        u("Name_Lang_enUS", add_string(block, offsets, name))
        u("Name_Lang_Mask", 1)
        u("Description_Lang_enUS", add_string(block, offsets, text))
        u("Description_Lang_Mask", 1)
        u("AuraDescription_Lang_enUS", add_string(block, offsets, text))
        u("AuraDescription_Lang_Mask", 1)
        generated.append((spell, bytes(row), name, text))
        if spell in by_id:
            records[by_id[spell]] = bytes(row)
        else:
            by_id[spell] = len(records)
            records.append(bytes(row))

    records.sort(key=lambda row: struct.unpack_from("<I", row)[0])
    output_count = len(records)
    if len({struct.unpack_from("<I", row)[0] for row in records}) != output_count:
        raise SystemExit("patched DBC has duplicate spell ids")

    if len(block) >= 0xFFFFFFFF:
        raise SystemExit("string block exceeds DBC limit")
    out = bytearray(HEADER.pack(b"WDBC", output_count, fields, size, len(block)))
    for row in records:
        out.extend(row)
    out.extend(block)
    args.dbc_output.parent.mkdir(parents=True, exist_ok=True)
    args.dbc_output.write_bytes(out)

    check = args.dbc_output.read_bytes()
    magic, rows, check_fields, check_size, check_strings = HEADER.unpack_from(check)
    if magic != b"WDBC" or rows != output_count or check_fields != fields or check_size != size:
        raise SystemExit("patched DBC header verification failed")
    check_start = HEADER.size + rows * check_size
    if check_strings != len(check) - check_start:
        raise SystemExit("patched DBC string-block verification failed")
    ids = [struct.unpack_from("<I", check, HEADER.size + j * check_size)[0] for j in range(rows)]
    if ids != sorted(ids):
        raise SystemExit("patched DBC id column is not sorted")
    if not all(FIRST_SPELL + mask - 1 in ids for mask in range(1, MASK_COUNT + 1)):
        raise SystemExit("patched DBC is missing a generated spell")

    column_list = ",".join(f"`{name}`" for name, _, _ in names)
    sql = [
        "-- Pair stat buffs: full rows generated from the shipped client Spell.dbc.",
        "-- EffectMiscValue carries the five-stat mask; the server applies one 5% aura to each set bit.",
        "START TRANSACTION;",
        "DELETE FROM `spell_dbc` WHERE `ID` BETWEEN 129247 AND 129277;",
    ]
    for spell, row, name, text in generated:
        values = []
        for column, kind, unsigned in names:
            if kind in ("text", "varchar", "char"):
                if column in ("Name_Lang_Mask", "Description_Lang_Mask", "AuraDescription_Lang_Mask"):
                    values.append("1")
                elif column == "Name_Lang_enUS":
                    values.append(quote(name))
                elif column in ("Description_Lang_enUS", "AuraDescription_Lang_enUS"):
                    values.append(quote(text))
                else:
                    values.append("NULL")
            elif kind in ("float", "double"):
                values.append(repr(struct.unpack_from("<f", row, lookup[column] * 4)[0]))
            elif kind == "bigint":
                values.append(str(struct.unpack_from("<I", row, lookup[column] * 4)[0]))
            else:
                values.append(str(struct.unpack_from("<I" if unsigned else "<i", row, lookup[column] * 4)[0]))
        sql.append(f"INSERT INTO `spell_dbc` ({column_list}) VALUES ({','.join(values)});")
    args.sql_output.parent.mkdir(parents=True, exist_ok=True)
    sql.append("COMMIT;")
    args.sql_output.write_text("\n".join(sql) + "\n", encoding="utf-8")
    print(f"wrote {args.dbc_output} ({MASK_COUNT} rows) and {args.sql_output}")


if __name__ == "__main__":
    main()
