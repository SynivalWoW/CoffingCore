"""Prove the +5% pair aura resolves for all 992 ordered pairs.

The pair buff adds the primary stats of both classes. Classes 12-32 answer
through their advancement specialization; classes 1-11 are the stock classes,
which own no advancement nodes, so their profile comes from ChrSpecs and their
active tree from the invested talent tab. Hero (10) copies a wildcard build and
has no fixed profile.

Run against the client DBC set the worldserver uses:

    python -B modules/mod-loom-dualclass/tests/test_loom_pair_profiles.py \
        --dbc-dir "C:/CoAC/Build/bin/RelWithDebInfo/Data/dbc"
"""

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "apps" / "coa-dbc"))

from client_dbc import Table  # noqa: E402

ATTRIBUTES = {"Strength", "Agility", "Stamina", "Intellect", "Spirit"}
# ChrSpecs stores ItemTemplate values; the aura mask counts SPELL_AURA_MOD_STAT
# indexes (Strength 0, Agility 1, Stamina 2, Intellect 3, Spirit 4).
ITEM_MOD = {"Strength": 4, "Agility": 3, "Stamina": 7, "Intellect": 5, "Spirit": 6}
STAT_BIT = {4: 0, 3: 1, 7: 2, 5: 3, 6: 4}
STOCK_CLASSES = {1, 2, 3, 4, 5, 6, 7, 8, 9, 11}
HERO = 10


def u32(record, field):
    return int.from_bytes(record[field * 4:field * 4 + 4], "little")


def text(table, offset):
    return table.string(offset).decode("utf-8", "replace")


def mask(stats):
    value = 0
    for stat in stats:
        value |= 1 << STAT_BIT[ITEM_MOD[stat]]
    return value


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dbc-dir", "--data", dest="dbc_dir", required=True,
                        help="client DBC directory")
    args = parser.parse_args()

    data = Path(args.dbc_dir)
    classes = Table.read(data / "ChrClasses.dbc")
    specs = Table.read(data / "ChrSpecs.dbc")
    tabs = Table.read(data / "TalentTab.dbc")

    class_ids = {text(classes, u32(classes.record(i), 55)): u32(classes.record(i), 0)
                 for i in range(classes.rows)}

    # (class id, label) -> talent-tab page. The client spells the Rogue tree
    # "Subtley", so a shared five-character prefix is the fallback.
    tab_pages = {}
    for row in range(tabs.rows):
        record = tabs.record(row)
        name = text(tabs, u32(record, 1))
        page = u32(record, 22)
        class_mask = u32(record, 20)
        if not name or page >= 3:
            continue
        for class_id in range(1, 12):
            if class_mask & (1 << (class_id - 1)):
                tab_pages[(class_id, name)] = page

    def page_for(class_id, label):
        if (class_id, label) in tab_pages:
            return tab_pages[(class_id, label)]
        if len(label) >= 5:
            for (owner, name), page in tab_pages.items():
                if owner == class_id and len(name) >= 5 and name[:5] == label[:5]:
                    return page
        return None

    profiles = {}
    for row in range(specs.rows):
        record = specs.record(row)
        class_id = class_ids.get(text(specs, u32(record, 1)))
        if class_id is None or not 1 <= class_id <= 32:
            continue
        stats = [text(specs, u32(record, 8 + index)) for index in range(3)]
        stats = [stat for stat in stats if stat in ATTRIBUTES]
        profiles.setdefault(class_id, []).append((u32(record, 0), text(specs, u32(record, 29)), stats))

    assert {name: STAT_BIT[value] for name, value in ITEM_MOD.items()} == {
        "Strength": 0, "Agility": 1, "Stamina": 2, "Intellect": 3, "Spirit": 4}, \
        "ItemTemplate values moved; update PairStatMask::StatBit"
    assert sorted(profiles) == list(range(1, 33)), \
        f"classes without a ChrSpecs row: {sorted(set(range(1, 33)) - set(profiles))}"
    for class_id, rows in profiles.items():
        assert all(stats for _, _, stats in rows), \
            f"class {class_id} has a specialization without a primary stat: {rows}"

    expected_tabs = {
        (1, "Arms"): 0, (1, "Fury"): 1, (1, "Protection"): 2,
        (8, "Arcane"): 0, (8, "Fire"): 1, (8, "Frost"): 2,
        (9, "Affliction"): 0, (9, "Demonology"): 1, (9, "Destruction"): 2,
        (4, "Subtlety"): 2,
    }
    for (class_id, label), page in expected_tabs.items():
        actual = page_for(class_id, label)
        assert actual == page, f"class {class_id} {label}: tab page {actual} != {page}"

    def first_profile(class_id):
        return sorted(profiles[class_id])[0][2]

    def tab_profile(class_id, page):
        for _, label, stats in profiles[class_id]:
            if page_for(class_id, label) == page:
                return stats
        raise AssertionError(f"class {class_id} has no profile for tab {page}")

    # GetMostPointsTalentTree() returns 0..2 on a stock class, so every tab a
    # player can actually land on must resolve a stat rather than only tab 0.
    for class_id in sorted(STOCK_CLASSES):
        for page in (0, 1, 2):
            assert mask(tab_profile(class_id, page)), \
                f"class {class_id} talent tab {page} resolves to no primary stat"

    def primary_mask(class_id):
        if class_id == HERO:
            return 0
        if class_id in STOCK_CLASSES:
            return mask(tab_profile(class_id, 0))
        return mask(first_profile(class_id))

    pairs = 0
    zero = []
    for primary in range(1, 33):
        for secondary in range(1, 33):
            if primary == secondary:
                continue
            pairs += 1
            value = primary_mask(primary)
            if secondary != HERO:
                value |= mask(first_profile(secondary))
            if not value:
                zero.append((primary, secondary))

    assert pairs == 992, pairs
    # Hero primary owns no profile by design (PrimaryProfileOptional); the
    # secondary half must still resolve for it.
    assert zero == [], f"pairs without a profile: {zero[:20]}"
    assert mask(tab_profile(8, 0)) | mask(first_profile(1)) == 9, "Spellblade mask"
    assert mask(tab_profile(1, 0)) | mask(first_profile(8)) == 9, "Runebreaker mask"

    print("Loom pair profiles: 992 pairs resolve a non-zero mask, every stock talent tab resolves, "
          "Spellblade/Runebreaker mask 9, %d specializations across 32 classes"
          % sum(len(rows) for rows in profiles.values()))


if __name__ == "__main__":
    main()
