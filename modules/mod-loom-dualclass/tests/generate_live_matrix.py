#!/usr/bin/env python3
"""Generate the ordered dual-class live verification matrix.

The pair table is the source of truth: this script parses the same motif table
and overrides that LoomPairNames.cpp exposes to the server and the client, plus
the class ids and titles from SharedDefines.h. It emits one CSV row per ordered
pair (32 classes, primary != secondary = 992 rows).

Usage:
    python generate_live_matrix.py [output.csv]
    python generate_live_matrix.py --check-doc

The default output is docs/superpowers/plans/2026-12-07-dual-class-live-verification-matrix.csv.
The --check-doc form validates the roster, override and ring tables in the
live-verification document against the source and the generated rows; it writes
nothing.
"""

import csv
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PAIR_NAMES = ROOT / "modules/mod-loom-dualclass/src/LoomPairNames.cpp"
SHARED_DEFINES = ROOT / "src/server/shared/SharedDefines.h"
DEFAULT_OUTPUT = ROOT / "docs/superpowers/plans/2026-12-07-dual-class-live-verification-matrix.csv"
DOC = ROOT / "docs/superpowers/plans/2026-12-07-dual-class-live-verification.md"

CLASS_COUNT = 32
COLUMNS = [
    "pair_id",
    "primary_id",
    "primary_class",
    "primary_motif",
    "secondary_id",
    "secondary_class",
    "secondary_motif",
    "expected_pair_name",
    "ring",
    "hero",
    "override",
    "select_ok",
    "name_ok",
    "aura_ok",
    "stat_ok",
    "relog_ok",
    "cast_ok",
    "clear_ok",
    "result",
    "notes",
]


def pair_table():
    text = PAIR_NAMES.read_text(encoding="utf-8")
    block = re.search(r"Motifs\{\{(.*?)\n\}\};", text, re.S).group(1)
    motifs = re.findall(r'\{"([^"]*)", "([^"]*)"\}', block)
    if len(motifs) != CLASS_COUNT + 1:
        raise SystemExit(f"LoomPairNames.cpp motifs: {len(motifs)} (needs {CLASS_COUNT + 1})")
    if any(not first or not second for first, second in motifs[1:]):
        raise SystemExit("LoomPairNames.cpp has an empty motif")
    overrides = {
        (int(primary), int(secondary)): name
        for primary, secondary, name in re.findall(
            r'primary == (\d+) && secondary == (\d+)\) return "([^"]+)"', text
        )
    }
    return motifs[1:], overrides


def class_titles():
    text = SHARED_DEFINES.read_text(encoding="utf-8")
    block = re.search(r"enum Classes\s*\{(.*?)\};", text, re.S).group(1)
    titles = {
        int(class_id): title.strip()
        for class_id, title in re.findall(
            r"CLASS_[A-Z0-9_]+\s*=\s*(\d+),?\s*//\s*TITLE\s+([^\n]+)", block
        )
    }
    missing = [class_id for class_id in range(1, CLASS_COUNT + 1) if class_id not in titles]
    if missing:
        raise SystemExit(f"SharedDefines.h is missing class titles for {missing}")
    return titles


def pair_name(motifs, overrides, primary, secondary):
    return overrides.get((primary, secondary)) or (
        f"{motifs[secondary - 1][0]} {motifs[primary - 1][1]}"
    )


def matrix_rows(motifs, overrides, titles):
    rows = []
    names = {}
    for primary in range(1, CLASS_COUNT + 1):
        for secondary in range(1, CLASS_COUNT + 1):
            if primary == secondary:
                continue
            name = pair_name(motifs, overrides, primary, secondary)
            if not name or "  " in name:
                raise SystemExit(f"empty pair name for {(primary, secondary)}")
            if name in names:
                raise SystemExit(f"duplicate pair name {name!r}: {names[name]} and {(primary, secondary)}")
            names[name] = (primary, secondary)
            rows.append(
                {
                    "pair_id": f"{primary:02d}-{secondary:02d}",
                    "primary_id": primary,
                    "primary_class": titles[primary],
                    "primary_motif": motifs[primary - 1][1],
                    "secondary_id": secondary,
                    "secondary_class": titles[secondary],
                    "secondary_motif": motifs[secondary - 1][0],
                    "expected_pair_name": name,
                    "ring": "yes" if secondary == primary % CLASS_COUNT + 1 else "",
                    "hero": "yes" if primary == 10 or secondary == 10 else "",
                    "override": "yes" if (primary, secondary) in overrides else "",
                }
            )

    if len(rows) != CLASS_COUNT * (CLASS_COUNT - 1):
        raise SystemExit(f"generated {len(rows)} rows, expected {CLASS_COUNT * (CLASS_COUNT - 1)}")
    return rows, names


def check_doc(titles, motifs, overrides, rows):
    if not DOC.exists():
        raise SystemExit(f"document not found: {DOC}")

    text = DOC.read_text(encoding="utf-8")
    errors = []

    roster_block = text.split("## 1. Class roster", 1)[1].split("Four names bypass", 1)[0]
    roster = re.findall(
        r"^\| (\d+) \| ([^|]+?) \| ([^|]+?) \| ([^|]+?) \| [^|]*\|$", roster_block, re.M
    )
    if len(roster) != CLASS_COUNT:
        errors.append(f"roster rows: {len(roster)} (needs {CLASS_COUNT})")
    for class_id, title, first, second in roster:
        class_id = int(class_id)
        if titles.get(class_id) != title.strip():
            errors.append(f"roster title {class_id}: {title.strip()!r} != {titles.get(class_id)!r}")
        expected_first, expected_second = motifs[class_id - 1]
        if first.strip() != expected_first or second.strip() != expected_second:
            errors.append(
                f"roster motifs {class_id}: {first.strip()!r}/{second.strip()!r} != "
                f"{expected_first!r}/{expected_second!r}"
            )

    override_block = text.split("Four names bypass", 1)[1].split("`LoomPairNames`", 1)[0]
    override_rows = re.findall(r"^\| (\d+) \| (\d+) \| ([^|]+?) \|$", override_block, re.M)
    if len(override_rows) != len(overrides):
        errors.append(f"override rows: {len(override_rows)} (needs {len(overrides)})")
    for primary, secondary, name in override_rows:
        key = (int(primary), int(secondary))
        if overrides.get(key) != name.strip():
            errors.append(f"override {key}: {name.strip()!r} != {overrides.get(key)!r}")

    ring_block = text.split("## 5. Tier 2", 1)[1].split("For each ring pair:", 1)[0]
    ring_rows = re.findall(r"^\| (\d+) \| (\d+)→(\d+) \| ([^|]+?) \|$", ring_block, re.M)
    if len(ring_rows) != CLASS_COUNT:
        errors.append(f"ring rows: {len(ring_rows)} (needs {CLASS_COUNT})")
    by_pair = {
        (int(row["primary_id"]), int(row["secondary_id"])): row["expected_pair_name"]
        for row in rows
    }
    for index, primary, secondary, name in ring_rows:
        key = (int(primary), int(secondary))
        if int(index) != key[0]:
            errors.append(f"ring row {index}: primary {key[0]} does not match the row number")
        if by_pair.get(key) != name.strip():
            errors.append(f"ring name {key}: {name.strip()!r} != {by_pair.get(key)!r}")

    if errors:
        raise SystemExit("doc check failed:\n  " + "\n  ".join(errors))
    print(f"doc roster/override/ring tables match: {len(roster)}/{len(override_rows)}/{len(ring_rows)}")


def main():
    motifs, overrides = pair_table()
    titles = class_titles()
    rows, names = matrix_rows(motifs, overrides, titles)

    if len(sys.argv) > 1 and sys.argv[1] == "--check-doc":
        check_doc(titles, motifs, overrides, rows)
        return

    output = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_OUTPUT
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=COLUMNS)
        writer.writeheader()
        writer.writerows(rows)

    ring = sum(1 for row in rows if row["ring"])
    hero = sum(1 for row in rows if row["hero"])
    print(f"{output}: {len(rows)} ordered pairs, {len(names)} unique names")
    print(f"ring={ring} hero={hero} overrides={len(overrides)}")


if __name__ == "__main__":
    main()
