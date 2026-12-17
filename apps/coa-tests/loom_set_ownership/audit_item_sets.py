#!/usr/bin/env python3

from __future__ import annotations

import argparse
import json
from collections import Counter
from pathlib import Path
import re
import struct
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "apps/coa-dbc"))

import client_dbc  # noqa: E402
import inspect_dbc  # noqa: E402

MAX_ITEM_SET_ITEMS = 10
MAX_ITEM_SET_SPELLS = 8
ITEM_SET_RECORD_SIZE = 212
ALL_CLASSES = 0xFFFFFFFF
CLASS_NAMES = {
    1: "Warrior",
    2: "Paladin",
    3: "Hunter",
    4: "Rogue",
    5: "Priest",
    6: "Death Knight",
    7: "Shaman",
    8: "Mage",
    9: "Warlock",
    10: "Hero",
    11: "Druid",
    12: "Spirit Mage",
    13: "Bloodmage",
    14: "Pyromancer",
    15: "Guardian",
    16: "Necromancer",
    17: "Reaper",
    18: "Son of Arugal",
    19: "Tinker",
    20: "Stormbringer",
    21: "Felsworn",
    22: "Warden",
    23: "Witch Doctor",
    24: "Templar",
    25: "Ranger",
    26: "Chronomancer",
    27: "Primalist",
    28: "Necromancer",
    29: "Bloodmage",
    30: "Pyromancer",
    31: "Guardian",
    32: "Tinker",
}
CLASS_MASKS = {1 << (class_id - 1): class_id for class_id in range(1, 33)}


def single_class_from_mask(mask: int) -> int:
    if not mask or mask & (mask - 1):
        return 0
    return CLASS_MASKS.get(mask, 0)


def owner_for_set(item_masks: list[int]) -> int:
    item_owner = 0
    broad_masks: list[int] = []
    for mask in item_masks:
        if not mask or mask == ALL_CLASSES:
            continue
        owner = single_class_from_mask(mask)
        if not owner:
            broad_masks.append(mask)
            continue
        if item_owner and item_owner != owner:
            return 0
        item_owner = owner

    if item_owner:
        if any(not (mask & (1 << (item_owner - 1))) for mask in broad_masks):
            return 0
        return item_owner

    return 0


def split_sql_values(row: str) -> list[str]:
    values: list[str] = []
    current: list[str] = []
    quoted = False
    escaped = False
    for char in row:
        if quoted:
            if escaped:
                current.append(char)
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == "'":
                quoted = False
            else:
                current.append(char)
        elif char == "'":
            quoted = True
        elif char == ",":
            values.append("".join(current))
            current = []
        else:
            current.append(char)
    values.append("".join(current))
    return values


def item_template_columns(text: str) -> list[str]:
    table = text.split("CREATE TABLE `item_template`", 1)
    if len(table) != 2:
        raise ValueError("item_template CREATE TABLE not found")
    body = table[1].split(") ENGINE=", 1)[0]
    return re.findall(r"^\s+`([^`]+)`\s", body, re.M)


def read_item_templates(path: Path) -> tuple[dict[int, dict[str, object]], list[str]]:
    text = path.read_text(encoding="utf-8")
    columns = item_template_columns(text)
    index = {name: position for position, name in enumerate(columns)}
    for required in ("entry", "class", "name", "AllowableClass"):
        if required not in index:
            raise ValueError(f"item_template column missing: {required}")

    items: dict[int, dict[str, object]] = {}
    bad_rows = 0
    for line in text.splitlines():
        if not line.startswith("("):
            continue
        row = line.rstrip().rstrip(",;")
        if not row.endswith(")"):
            bad_rows += 1
            continue
        values = split_sql_values(row[1:-1])
        if len(values) != len(columns):
            bad_rows += 1
            continue
        entry = int(values[index["entry"]])
        items[entry] = {
            "class": int(values[index["class"]]),
            "name": values[index["name"]],
            "allowable_class": int(values[index["AllowableClass"]]) & ALL_CLASSES,
        }
    return items, columns, bad_rows


def dbc_rows(dbc_dir: Path, name: str) -> client_dbc.Table:
    path = dbc_dir / name
    if not path.is_file():
        raise FileNotFoundError(path)
    return client_dbc.Table(name, path.read_bytes())


def item_sets(dbc_dir: Path) -> tuple[list[dict[str, object]], client_dbc.Table]:
    table = dbc_rows(dbc_dir, "ItemSet.dbc")
    if table.record_size != ITEM_SET_RECORD_SIZE or table.fields != 53:
        raise ValueError(
            f"ItemSet.dbc layout changed: fields={table.fields} record_size={table.record_size}"
        )
    sets: list[dict[str, object]] = []
    for row in range(table.rows):
        record = table.record(row)
        set_id = struct.unpack_from("<I", record, 0)[0]
        name = ""
        for offset in range(4, 68, 4):
            string_offset = struct.unpack_from("<I", record, offset)[0]
            if string_offset >= table.string_size:
                continue
            start = table.string_start + string_offset
            end = table.data.find(b"\0", start)
            decoded = table.data[start:end].decode("utf-8", "replace")
            if decoded:
                name = decoded
                break
        item_ids = list(struct.unpack_from(f"<{MAX_ITEM_SET_ITEMS}I", record, 72))
        spells = list(struct.unpack_from(f"<{MAX_ITEM_SET_SPELLS}I", record, 140))
        sets.append({"id": set_id, "name": name, "items": item_ids, "spells": spells})
    return sets, table


def spell_families(dbc_dir: Path, spell_ids: set[int]) -> tuple[dict[int, int], list[int]]:
    data = inspect_dbc.DataSet(dbc_dir)
    families: dict[int, int] = {}
    missing: list[int] = []
    for spell_id in sorted(spell_ids):
        if not spell_id:
            continue
        try:
            record = data.record("Spell", spell_id)
        except ValueError:
            missing.append(spell_id)
            continue
        field = next((field for field in record["fields"] if field["name"] == "SpellFamilyName"), None)
        families[spell_id] = int(field["value"]) if field and field["value"] is not None else 0
    return families, missing


def audit(dbc_dir: Path, item_template: Path) -> dict[str, object]:
    items, columns, bad_rows = read_item_templates(item_template)
    sets, table = item_sets(dbc_dir)
    families, missing_spells = spell_families(
        dbc_dir, {spell for entry in sets for spell in entry["spells"]}
    )

    masks_by_set = {}
    for entry in sets:
        item_ids = [item_id for item_id in entry["items"] if item_id]
        resolved = [(item_id, items.get(item_id)) for item_id in item_ids]
        masks_by_set[int(entry["id"])] = [int(item["allowable_class"]) for _, item in resolved if item]

    spell_owners = {}
    for entry in sets:
        owner = owner_for_set(masks_by_set[int(entry["id"])])
        for spell in entry["spells"]:
            if not spell:
                continue
            if spell in spell_owners:
                if spell_owners[spell] != owner:
                    spell_owners[spell] = 0
            else:
                spell_owners[spell] = owner

    class_sets = []
    partial_class_sets = []
    shared_spell_class_sets = []
    global_sets = []
    missing = []
    mixed_masks = []
    all_class_with_family = []
    missing_items_with_family = []
    sets_without_items = 0
    for entry in sets:
        item_ids = [item_id for item_id in entry["items"] if item_id]
        if not item_ids:
            sets_without_items += 1
            continue
        resolved = [(item_id, items.get(item_id)) for item_id in item_ids]
        missing_ids = [item_id for item_id, item in resolved if item is None]
        if missing_ids:
            missing.append({"set": entry["id"], "name": entry["name"], "items": missing_ids})
        masks = masks_by_set[int(entry["id"])]
        spell_families_for_set = [families.get(spell, 0) for spell in entry["spells"] if spell]
        owner = owner_for_set(masks)
        restricted_spells = [spell for spell in entry["spells"] if spell and spell_owners.get(spell) == owner]
        evidence = {
            "set": entry["id"],
            "name": entry["name"],
            "owner": owner,
            "class": CLASS_NAMES.get(owner, "global" if not owner else f"class {owner}"),
            "item_masks": sorted({mask for mask in masks if mask}),
            "spell_families": sorted({family for family in spell_families_for_set if family}),
            "items": item_ids,
            "fully_audited": not missing_ids,
            "has_unshared_spell": bool(owner and restricted_spells),
        }
        if owner:
            class_sets.append(evidence)
            if missing_ids:
                partial_class_sets.append(evidence)
            if not restricted_spells:
                shared_spell_class_sets.append(evidence)
        else:
            global_sets.append(evidence)

        distinct_masks = {
            single_class_from_mask(mask)
            for mask in masks
            if mask and mask != ALL_CLASSES and single_class_from_mask(mask)
        }
        if len(distinct_masks) > 1:
            mixed_masks.append(evidence)
        if not any(mask and mask != ALL_CLASSES for mask in masks) and set(spell_families_for_set) - {0}:
            if masks:
                all_class_with_family.append(evidence)
            else:
                missing_items_with_family.append(evidence)

    by_class = Counter(entry["owner"] for entry in class_sets)
    return {
        "item_template": str(item_template),
        "item_template_source": "base item_template.sql, not the live player database",
        "live_item_template": False,
        "static_restriction_note": "statically_restricted_class_sets counts sets with at least one spell no other set shares; shared-spell sets are restricted at runtime from the equipped set",
        "dbc": str(dbc_dir),
        "item_set_rows": table.rows,
        "item_template_rows": len(items),
        "item_template_columns": len(columns),
        "bad_item_template_rows": bad_rows,
        "sets_with_items": len(class_sets) + len(global_sets),
        "sets_without_items": sets_without_items,
        "fully_audited_sets": len(class_sets) + len(global_sets) - len(missing),
        "class_owned_sets": len(class_sets),
        "fully_audited_class_owned_sets": len(class_sets) - len(partial_class_sets),
        "partial_class_owned_sets": len(partial_class_sets),
        "statically_restricted_class_sets": len(class_sets) - len(shared_spell_class_sets),
        "fully_audited_statically_restricted_class_sets": sum(
            1 for entry in class_sets if entry["fully_audited"] and entry["has_unshared_spell"]
        ),
        "partial_statically_restricted_class_sets": sum(
            1 for entry in class_sets if not entry["fully_audited"] and entry["has_unshared_spell"]
        ),
        "runtime_context_required_class_sets": len(shared_spell_class_sets),
        "shared_spell_class_sets": len(shared_spell_class_sets),
        "global_sets": len(global_sets),
        "class_counts": {CLASS_NAMES.get(key, str(key)): value for key, value in sorted(by_class.items())},
        "sets_with_missing_items": len(missing),
        "missing_item_ids": sum(len(entry["items"]) for entry in missing),
        "missing_item_rows": missing,
        "missing_spell_rows": missing_spells,
        "mixed_item_masks": mixed_masks,
        "all_class_items_with_spell_family": all_class_with_family,
        "all_class_sets_with_spell_family_count": len(all_class_with_family),
        "missing_items_with_spell_family": missing_items_with_family,
        "sets_with_missing_items_and_spell_family_count": len(missing_items_with_family),
        "class_sets": class_sets,
        "partial_class_set_sample": partial_class_sets[:20],
        "shared_spell_class_set_sample": shared_spell_class_sets[:20],
        "global_set_sample": global_sets[:20],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Audit ItemSet.dbc ownership against item_template class restrictions")
    parser.add_argument("--dbc", type=Path, required=True, help="directory containing ItemSet.dbc and Spell.dbc")
    parser.add_argument("--item-template", type=Path, required=True, help="item_template SQL dump")
    parser.add_argument("--json", type=Path, help="write the complete report")
    parser.add_argument("--summary", action="store_true", help="print only counts")
    args = parser.parse_args(argv)
    try:
        report = audit(args.dbc, args.item_template)
    except (OSError, ValueError, KeyError, struct.error) as error:
        print(json.dumps({"error": str(error)}), file=sys.stderr)
        return 1
    if args.json:
        args.json.write_text(json.dumps(report, indent=2), encoding="utf-8")
    summary = {key: value for key, value in report.items() if key not in (
        "class_sets", "mixed_item_masks", "all_class_items_with_spell_family",
        "missing_items_with_spell_family", "missing_item_rows", "partial_class_set_sample",
        "shared_spell_class_set_sample")}
    if args.summary:
        print(json.dumps(summary, indent=2))
    else:
        print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
