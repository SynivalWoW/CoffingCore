import argparse
import hashlib
import json
import math
import struct
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_MANIFEST = ROOT / "apps/coa-dbc/loom_constellation.json"
CPP = ROOT / "modules/mod-loom-dualclass/src/LoomConstellationData.h"
LUA = ROOT / "modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomConstellationData.lua"
CLASSES = (1, 2, 3, 4, 5, 6, 7, 8, 9, 11)
CENTRAL_SOURCES = {0: 1, 1: 8, 2: 11}
NODE_RADIUS = 15.0
SPACING = 36.0
HUB_RING = 1450.0
CLASS_NAMES = {
    1: "Warrior", 2: "Paladin", 3: "Hunter", 4: "Rogue", 5: "Priest",
    6: "Death Knight", 7: "Shaman", 8: "Mage", 9: "Warlock", 11: "Druid",
}
CLASS_TOKENS = {
    1: "WARRIOR", 2: "PALADIN", 3: "HUNTER", 4: "ROGUE", 5: "PRIEST",
    6: "DEATHKNIGHT", 7: "SHAMAN", 8: "MAGE", 9: "WARLOCK", 11: "DRUID",
}
LEVEL_XP = [0, 1000, 2500, 4500, 7000, 10000, 13500, 17500, 22000, 27000,
            32500, 38500, 45000, 52000, 59500, 67500, 76000, 85000, 94500, 104500,
            115000, 126000, 137500, 149500, 162000, 175000, 188500, 202500, 217000, 232000]


class DBC:
    def __init__(self, path):
        self.path = Path(path)
        self.data = self.path.read_bytes()
        magic, rows, fields, record_size, string_size = struct.unpack_from("<4sIIII", self.data)
        if magic != b"WDBC" or rows == 0 or not fields or 20 + rows * record_size + string_size > len(self.data):
            raise ValueError(f"invalid WDBC header: {self.path}")
        self.rows, self.fields, self.record_size = rows, fields, record_size
        self.string_start = 20 + rows * record_size
        self.string_size = string_size

    def u32(self, row, field):
        if field >= self.fields:
            raise IndexError((self.path.name, field))
        return struct.unpack_from("<I", self.data, 20 + row * self.record_size + field * 4)[0]

    def string(self, row, field):
        offset = self.u32(row, field)
        if not offset:
            return ""
        if offset >= self.string_size:
            raise ValueError(f"string offset outside {self.path.name}")
        start = self.string_start + offset
        end = self.data.find(b"\0", start)
        if end < 0:
            raise ValueError(f"unterminated string in {self.path.name}")
        return self.data[start:end].decode("utf-8", "replace")


def clean(value, limit=240):
    text = " ".join(str(value).replace("\r", " ").replace("\n", " ").replace("\t", " ").split())
    return text[:limit]


def escape_lua(value):
    return json.dumps(str(value), ensure_ascii=False)


def canonical_manifest(manifest):
    return json.dumps(manifest, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def catalog_hash(manifest):
    return int(hashlib.sha256(canonical_manifest(manifest)).hexdigest()[:8], 16)


def discover(dbc_dir):
    dbc_dir = Path(dbc_dir)
    adv = DBC(dbc_dir / "CharacterAdvancement.dbc")
    class_types = DBC(dbc_dir / "CharacterAdvancementClassTypes.dbc")
    tabs = DBC(dbc_dir / "CharacterAdvancementTabTypes.dbc")
    specs = DBC(dbc_dir / "ChrSpecs.dbc")
    spells = DBC(dbc_dir / "Spell.dbc")
    icons = DBC(dbc_dir / "SpellIcon.dbc")

    class_by_token = {token: class_id for class_id, token in CLASS_TOKENS.items()}
    owner_by_type = {class_types.u32(row, 0): class_types.u32(row, 2) for row in range(class_types.rows)}
    tab_token = {tabs.u32(row, 0): tabs.string(row, 1).upper() for row in range(tabs.rows)}
    spec_by_class_tab = {}
    for row in range(specs.rows):
        owner = class_by_token.get(specs.string(row, 1).upper())
        if owner:
            spec_by_class_tab[(owner, specs.string(row, 2).upper())] = specs.u32(row, 0)

    spell_by_id = {}
    for row in range(spells.rows):
        spell_by_id[spells.u32(row, 0)] = row
    icon_by_id = {icons.u32(row, 0): row for row in range(icons.rows)}

    candidates = defaultdict(list)
    for row in range(adv.rows):
        owner = owner_by_type.get(adv.u32(row, 32))
        if owner not in CLASSES:
            continue
        entry = adv.u32(row, 0)
        kind = adv.string(row, 1)
        ranks = [adv.u32(row, 5 + i) for i in range(5)]
        if kind not in ("Ability", "Talent", "TalentAbility") or not ranks[0]:
            continue
        tab = adv.u32(row, 33)
        token = tab_token.get(tab, "")
        spec = 0 if tab == 87 else spec_by_class_tab.get((owner, token), 0)
        if tab != 87 and not spec:
            continue
        spell = ranks[0]
        srow = spell_by_id.get(spell)
        if srow is None:
            continue
        name = clean(spells.string(srow, 136))
        description = clean(spells.string(srow, 170), 300)
        icon_id = spells.u32(srow, 133)
        if not name:
            continue
        effects = [spells.u32(srow, 71 + i) for i in range(3)]
        attributes = spells.u32(srow, 4)
        attributes_ex = spells.u32(srow, 5)
        if not any(effects):
            continue
        icon_row = icon_by_id.get(icon_id)
        icon = icons.string(icon_row, 1) if icon_row is not None else ""
        if not icon:
            icon = r"Interface\Icons\INV_Misc_QuestionMark"
        candidates[owner].append({
            "source": owner, "entry": entry, "rank": 1, "spell": spell, "tab": tab,
            "spec": spec, "name": name, "description": description, "icon": icon,
            "level": adv.u32(row, 26),
        })

    nodes = []
    used = set()
    hub_order = {class_id: index for index, class_id in enumerate(CLASSES)}
    for class_id in CLASSES:
        rows = candidates[class_id]
        selected = sorted(candidates[class_id], key=lambda item: (item["level"], item["tab"], item["entry"]))[:30]
        if len(selected) != 30:
            raise ValueError(f"class {class_id} has only {len(selected)} usable candidates")
        angle = math.radians(-90 + hub_order[class_id] * 36)
        cx, cy = HUB_RING * math.cos(angle), HUB_RING * math.sin(angle)
        for index, item in enumerate(selected):
            lane, tier = divmod(index, 10)
            key = (item["source"], item["entry"], 1)
            if key in used:
                raise ValueError(f"duplicate catalog rank: {key}")
            used.add(key)
            arm = angle + math.radians((lane - 1) * 120)
            radius = 70 + tier * SPACING
            nodes.append({
                "id": 41000 + hub_order[class_id] * 100 + lane * 10 + tier + 1,
                "hub": class_id, "lane": lane, "tier": tier,
                "x": round(cx + radius * math.cos(arm), 3),
                "y": round(cy + radius * math.sin(arm), 3),
                "parent": 0 if tier == 0 else 41000 + hub_order[class_id] * 100 + lane * 10 + tier,
                "requiredLevel": tier + 1, "cost": 100 + tier * 20,
                **{key: item[key] for key in ("source", "entry", "rank", "spell", "name", "description", "icon")},
            })

    leftover = sorted(
        (item for owner in CLASSES for item in candidates[owner]
         if (item["source"], item["entry"], 1) not in used),
        key=lambda item: (item["level"], item["source"], item["entry"]))
    if len(leftover) < 30:
        raise ValueError(f"only {len(leftover)} central candidates remain")
    central_arms = (90, 210, 330)
    for index, item in enumerate(leftover[:30]):
        lane, tier = divmod(index, 10)
        key = (item["source"], item["entry"], 1)
        used.add(key)
        arm = math.radians(central_arms[lane])
        radius = 80 + tier * SPACING
        nodes.append({
            "id": 40001 + lane * 10 + tier,
            "hub": 0, "lane": lane, "tier": tier,
            "x": round(radius * math.cos(arm), 3),
            "y": round(radius * math.sin(arm), 3),
            "parent": 0 if tier == 0 else 40001 + lane * 10 + tier - 1,
            "requiredLevel": 21 + tier, "cost": 300 + tier * 20,
            **{key: item[key] for key in ("source", "entry", "rank", "spell", "name", "description", "icon")},
        })

    hubs = [{"id": 0, "class": 0, "name": "Hero", "x": 0, "y": 0,
             "icon": "Interface\\Icons\\INV_Misc_Book_09"}]
    for class_id in CLASSES:
        angle = math.radians(-90 + hub_order[class_id] * 36)
        hubs.append({
            "id": class_id, "class": class_id, "name": CLASS_NAMES[class_id],
            "x": round(HUB_RING * math.cos(angle), 3),
            "y": round(HUB_RING * math.sin(angle), 3),
            "icon": f"Interface\\Icons\\ClassIcon_{CLASS_TOKENS[class_id].title().replace('Deathknight', 'DeathKnight')}",
        })

    nodes.sort(key=lambda node: node["id"])
    return {
        "schema": "loom-hero-constellation-v1",
        "version": 1,
        "levelXp": LEVEL_XP,
        "hubs": sorted(hubs, key=lambda hub: hub["id"]),
        "nodes": nodes,
    }


def validate(manifest):
    if manifest.get("schema") != "loom-hero-constellation-v1" or manifest.get("version") != 1:
        raise ValueError("unsupported constellation schema")
    levels = manifest.get("levelXp")
    if not isinstance(levels, list) or len(levels) != 30 or levels[0] != 0 or any(
            not isinstance(value, int) or value < 0 for value in levels) or any(
            left >= right for left, right in zip(levels, levels[1:])):
        raise ValueError("level curve must be 30 strictly increasing non-negative integers from 0")
    hubs = manifest.get("hubs", [])
    nodes = manifest.get("nodes", [])
    if len(hubs) != 11 or sorted(hub["id"] for hub in hubs) != [0, *CLASSES]:
        raise ValueError("expected central hub 0 and ten class hubs")
    if len(nodes) != 330:
        raise ValueError(f"expected 330 nodes, got {len(nodes)}")
    ids, tuples = set(), set()
    by_hub = Counter(node["hub"] for node in nodes)
    if by_hub.get(0) != 30 or any(by_hub.get(class_id) != 30 for class_id in CLASSES):
        raise ValueError("expected 30 nodes for the central tree and every class hub")
    for node in nodes:
        node_id = node["id"]
        if node_id in ids:
            raise ValueError(f"duplicate node id {node_id}")
        ids.add(node_id)
        key = (node["source"], node["entry"], node["rank"])
        if node["source"] not in CLASSES or node["rank"] != 1 or not node["entry"] or key in tuples:
            raise ValueError(f"invalid or duplicate source rank {key}")
        tuples.add(key)
        if not 0 <= node["lane"] < 3 or not 0 <= node["tier"] < 10:
            raise ValueError(f"node {node_id} has invalid lane/tier")
        if node["hub"] == 0:
            if node["requiredLevel"] != 21 + node["tier"]:
                raise ValueError(f"central node {node_id} breaks the level curve")
        else:
            if node["hub"] not in CLASSES or node["requiredLevel"] != node["tier"] + 1:
                raise ValueError(f"class node {node_id} breaks the level curve")
        if node["parent"]:
            parent = next((other for other in nodes if other["id"] == node["parent"]), None)
            if not parent or parent["hub"] != node["hub"] or parent["lane"] != node["lane"] or \
                    parent["tier"] != node["tier"] - 1:
                raise ValueError(f"node {node_id} has a non-chain parent")
        elif node["tier"] != 0:
            raise ValueError(f"node {node_id} is not a lane root")
        if not node["name"] or not node["icon"] or not node["spell"]:
            raise ValueError(f"node {node_id} has no static presentation")
    for hub_class in CLASSES:
        lanes = Counter(node["lane"] for node in nodes if node["hub"] == hub_class)
        if sorted(lanes.values()) != [10, 10, 10]:
            raise ValueError(f"hub {hub_class} does not have 3 x 10 nodes")
    lanes = Counter(node["lane"] for node in nodes if node["hub"] == 0)
    if sorted(lanes.values()) != [10, 10, 10]:
        raise ValueError("central tree does not have 3 x 10 nodes")
    for index, left in enumerate(nodes):
        for right in nodes[index + 1:]:
            if math.hypot(left["x"] - right["x"], left["y"] - right["y"]) < SPACING - 0.001:
                raise ValueError(f"nodes {left['id']} and {right['id']} overlap at 1.0 zoom")
    return True


def emit_cpp(manifest, digest):
    nodes = sorted(manifest["nodes"], key=lambda node: node["id"])
    rows = ",\n".join(
        "    {%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d}" % (
            node["id"], node["hub"], node["lane"], node["tier"], node["requiredLevel"],
            node["source"], node["entry"], node["rank"], node["spell"], node["cost"], node["parent"])
        for node in nodes)
    return f"""#pragma once

// Generated by apps/coa-dbc/generate_loom_constellation.py. Do not edit.
// The layout, titles and icons live in LoomConstellationData.lua; this header
// carries only the server's immutable validation table.

#include <array>
#include <cstdint>

namespace Loom::Constellation
{{
constexpr std::uint32_t Version = 1;
constexpr std::uint32_t CatalogHash = {digest}u;
constexpr std::uint32_t NodeCount = {len(nodes)}u;
constexpr std::uint32_t CentralHub = 0;

struct LevelStep
{{
    std::uint64_t Xp;
    std::uint8_t Level;
}};
inline constexpr std::array<LevelStep, 30> LevelCurve{{{{
{', '.join('    {%du, %du}' % (xp, level) for level, xp in enumerate(manifest['levelXp'], 1))}
}}}};

struct Node
{{
    std::uint32_t Id;
    std::uint32_t Hub;
    std::uint32_t Lane;
    std::uint32_t Tier;
    std::uint32_t RequiredLevel;
    std::uint32_t Source;
    std::uint32_t Entry;
    std::uint32_t Rank;
    std::uint32_t Spell;
    std::uint32_t Cost;
    std::uint32_t Parent;
}};
inline constexpr std::array<Node, {len(nodes)}> Nodes{{{{
{rows}
}}}};

struct Hub
{{
    std::uint32_t Id;
    std::uint32_t ClassId;
}};
inline constexpr std::array<Hub, 11> Hubs{{{{{{0,0}},{{1,1}},{{2,2}},{{3,3}},{{4,4}},{{5,5}},{{6,6}},{{7,7}},{{8,8}},{{9,9}},{{11,11}}}}}};
}}
"""


def emit_lua(manifest, digest):
    nodes = sorted(manifest["nodes"], key=lambda node: node["id"])
    tuples = {
        "id": "id", "hub": "hub", "lane": "lane", "tier": "tier", "x": "x", "y": "y",
        "parent": "parent", "requiredLevel": "requiredLevel", "cost": "cost",
        "source": "source", "entry": "entry", "rank": "rank", "spell": "spell",
        "name": "name", "description": "description", "icon": "icon",
    }
    lines = []
    for node in nodes:
        fields = []
        for source, target in tuples.items():
            value = node[source]
            fields.append(f"{target}={escape_lua(value) if isinstance(value, str) else value}")
        lines.append("    [" + str(node["id"]) + "]={" + ",".join(fields) + "},")
    hubs = []
    for hub in sorted(manifest["hubs"], key=lambda hub: hub["id"]):
        hubs.append("    [%d]={id=%d,class=%d,name=%s,x=%.3f,y=%.3f,icon=%s}," % (
            hub["id"], hub["id"], hub["class"], escape_lua(hub["name"]), hub["x"], hub["y"],
            escape_lua(hub["icon"])))
    links = ["    {%d,%d}," % (node["parent"], node["id"]) for node in nodes if node["parent"]]
    return f"""-- Generated by apps/coa-dbc/generate_loom_constellation.py. Do not edit.
LoomConstellation = {{
    version = 1,
    catalogHash = "{digest}",
    nodeCount = {len(nodes)},
    levelXp = {{{",".join(str(value) for value in manifest['levelXp'])}}},
    hubs = {{
{chr(10).join(hubs)}
    }},
    nodes = {{
{chr(10).join(lines)}
    }},
    links = {{
{chr(10).join(links)}
    }},
}}
"""


def generate(manifest, cpp=CPP, lua=LUA):
    validate(manifest)
    digest = catalog_hash(manifest)
    Path(cpp).write_text(emit_cpp(manifest, digest), encoding="utf-8", newline="\n")
    Path(lua).write_text(emit_lua(manifest, digest), encoding="utf-8", newline="\n")
    return digest


def main():
    parser = argparse.ArgumentParser(description="Build and validate the static Loom Hero constellation manifest.")
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST)
    parser.add_argument("--dbc-dir", type=Path)
    parser.add_argument("--discover", action="store_true", help="replace the manifest from real DBC rows")
    parser.add_argument("--check", action="store_true", help="validate without writing generated files")
    args = parser.parse_args()
    if args.discover:
        if not args.dbc_dir:
            parser.error("--discover requires --dbc-dir")
        manifest = discover(args.dbc_dir)
        validate(manifest)
        args.manifest.write_text(json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
                                 encoding="utf-8", newline="\n")
    else:
        manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    validate(manifest)
    digest = catalog_hash(manifest)
    if not args.check:
        generate(manifest)
    print(f"Loom constellation: {len(manifest['nodes'])} nodes, hash {digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
