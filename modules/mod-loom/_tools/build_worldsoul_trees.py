#!/usr/bin/env python3
"""
build_worldsoul_trees.py — the ONE unified generator for every CoffingQuest
4th/5th talent tree. From a single run it folds them into the mod-loom skill-tree
graph (server SQL) AND emits the client tree database (Lua). Replaces the old
build_talent_trees.py + build_palrogue_trees.py pair.

Sources:
  - Talent.dbc / TalentTab.dbc (staged)  -> the 14 DBC-defined 4th-trees (FOURTH_TABS)
  - PALROGUE (below, hand-authored)      -> Paladin + Rogue trees (tabs 529-532)

Emits:
  SERVER  mod-loom/data/sql/db-world/base/mod_loom_worldsoul_trees_world.sql
  CLIENT  ProjectEbonhold/modules/skillTree/WorldsoulTreesDatabase.lua

Each node carries optional name/desc (bespoke display, authored independently of
the client Spell.dbc). Empty here -> the client falls back to GetSpellInfo + the
stock-icon pool. Cost = Rune Embers, (row+1)*COST_PER_TIER; class-gated via req_class.
"""
import struct

TALENT    = r"C:\CoffingQuest & Realm of Synival\_CoffingQuest_Assembly\PatchCQ-CoA_staging\DBFilesClient\Talent.dbc"
TALENTTAB = r"C:\CoffingQuest & Realm of Synival\_CoffingQuest_Assembly\PatchCQ-CoA_staging\DBFilesClient\TalentTab.dbc"
SQL_OUT   = r"C:\azc\modules\mod-loom\data\sql\db-world\base\mod_loom_worldsoul_trees_world.sql"
LUA_OUT   = r"C:\azc\modules\mod-loom\client\Interface\AddOns\Loom\modules\skillTree\WorldsoulTreesDatabase.lua"

FOURTH_TABS   = [500,501,502,503,505,520,521,522,523,524,525,526,527,528]

# ── CQ-aesthetic tree display names (R2-7) ────────────────────────────────────
# The DBC Name_Lang for the 14 4th-trees is blank, so without this the Talents
# tab showed an empty tree title. These are bespoke CoffingQuest archetype names
# (same single-word style as the hand-authored Pal/Rogue trees). Systems are
# unchanged — this only sets the displayed tree title. tab -> display name.
# (500/501 align to the named Druid forms Windsaber/Carnage.)
TREE_NAMES = {
    500: "Windsaber",   501: "Carnage",     502: "Wildstalker",
    503: "Vanguard",    505: "Spellweaver", 520: "Warbringer",
    521: "Grovekeeper", 522: "Stormcaller", 523: "Moonshadow",
    524: "Oracle",      525: "Reaper",      526: "Soulrender",
    527: "Earthwarden", 528: "Soulbinder",
}

# ── Bespoke per-node display names (R2-7) ─────────────────────────────────────
# Most nodes resolve their label from the client Spell.dbc (GetSpellInfo); leaving
# name/desc blank is correct for those. The Druid form anchor nodes are the
# exception — they carry a fixed display so the form's title shows on the node.
# node_id -> (name, desc). Empty default keeps the GetSpellInfo behaviour.
NODE_NAMES = {
    9003000: ("Windsaber Form", "Shapeshift into Windsaber Form."),
    9003100: ("Carnage Form",   "Shapeshift into Carnage Form."),
}
def lua_q(s):  # minimal Lua double-quote escaping for generated strings
    return s.replace("\\", "\\\\").replace('"', '\\"')
NS_DBC        = 9_000_000     # node-id namespace for DBC talents (NS + talentId)
NS_PR         = 9_500_000     # node-id namespace for the hand-authored Pal/Rogue trees
COST_PER_TIER = 2000
COL_W, ROW_H  = 90, 84
CLASS = {1:"Warrior",2:"Paladin",4:"Hunter",8:"Rogue",16:"Priest",
         32:"Death Knight",64:"Shaman",128:"Mage",256:"Warlock",1024:"Druid"}

# Hand-authored Paladin + Rogue trees. talent = (localId,row,col,[spells],[prereq localIds]).
PALROGUE = [
 dict(tab=529, name="Templar",    cls=2, desc="Paladin 4th specialization - holy spellblade", talents=[
   (1,0,1,[25780],[]),(2,0,2,[20375],[]),(3,1,1,[48819],[1]),(4,1,2,[48817],[2]),
   (5,2,1,[53601],[3]),(6,2,2,[48806],[4]),(7,3,1,[61411],[5]),(8,3,2,[53385],[6]),
   (9,4,1,[54428],[7]),(10,4,2,[20066],[8]),(11,5,1,[31821],[9]),(12,6,1,[31884],[10,11]) ]),
 dict(tab=530, name="Lightsworn", cls=2, desc="Paladin 5th specialization - radiant guardian", talents=[
   (1,0,1,[53563],[]),(2,0,2,[48825],[]),(3,1,1,[48801],[1]),(4,1,2,[20217],[2]),
   (5,2,1,[642],[3]),(6,2,2,[10278],[4]),(7,3,1,[53601],[5]),(8,3,2,[20216],[6]),
   (9,4,1,[54428],[7]),(10,4,2,[48788],[8]),(11,5,1,[31821],[9]),(12,6,1,[31884],[10,11]) ]),
 dict(tab=531, name="Outlaw",     cls=8, desc="Rogue 4th specialization - reckless swashbuckler", talents=[
   (1,0,1,[13750],[]),(2,0,2,[13877],[]),(3,1,1,[51723],[1]),(4,1,2,[6774],[2]),
   (5,2,1,[48674],[3]),(6,2,2,[57934],[4]),(7,3,1,[51690],[5]),(8,3,2,[14185],[6]),
   (9,4,1,[26669],[7]),(10,4,2,[31224],[8]),(11,5,1,[26889],[9]),(12,6,1,[14177],[10,11]) ]),
 dict(tab=532, name="Nightblade", cls=8, desc="Rogue 5th specialization - shadow assassin", talents=[
   (1,0,1,[36554],[]),(2,0,2,[48660],[]),(3,1,1,[51713],[1]),(4,1,2,[48672],[2]),
   (5,2,1,[48691],[3]),(6,2,2,[57993],[4]),(7,3,1,[48666],[5]),(8,3,2,[51662],[6]),
   (9,4,1,[14183],[7]),(10,4,2,[30621],[8]),(11,5,1,[26889],[9]),(12,6,1,[14177],[10,11]) ]),
]

def read_dbc(fp):
    d = open(fp, 'rb').read()
    magic, rc, fc, rs, ss = struct.unpack('<4sIIII', d[:20])
    recs = [struct.unpack_from('<%di' % fc, d, 20 + i * rs) for i in range(rc)]
    sb = d[20 + rc * rs:20 + rc * rs + ss]
    def s(off):
        e = sb.find(b'\x00', off); return sb[off:e].decode('utf-8', 'replace')
    return recs, s

nlines, rlines, llines = [], [], []
trees_meta = []

def add_node(node_id, x, y, is_start, cmask):
    nlines.append("(%d,%d,%d,0,%d,%d)" % (node_id, x, y, is_start, cmask))

# ── DBC-defined 14 trees ──────────────────────────────────────────────────────
tabrecs, tabstr = read_dbc(TALENTTAB)
tabinfo = {}
for r in tabrecs:
    if r[0] in FOURTH_TABS:
        tabinfo[r[0]] = (tabstr(r[4]), r[20])   # field4=Name_Lang[0], field20=ClassMask

talrecs, _ = read_dbc(TALENT)
dbc_trees = {t: [] for t in FOURTH_TABS}
for r in talrecs:
    if r[1] in dbc_trees:
        dbc_trees[r[1]].append(dict(id=r[0], row=r[2], col=r[3],
                                    ranks=[sp for sp in r[4:13] if sp],
                                    prereq=[p for p in r[13:16] if p]))

for tab in FOURTH_TABS:
    name, cmask = tabinfo.get(tab, ("Tree%d" % tab, 0))
    name = TREE_NAMES.get(tab, name)   # R2-7: bespoke CQ archetype title (DBC name is blank)
    cls = CLASS.get(cmask, "Any")
    nodes, links = [], []
    for t in dbc_trees[tab]:
        nid = NS_DBC + t['id']
        x = int((t['col'] - 1.5) * COL_W); y = int(t['row'] * ROW_H + 80)
        is_start = 1 if (t['row'] == 0 and not t['prereq']) else 0
        add_node(nid, x, y, is_start, cmask)
        for ri, sp in enumerate(t['ranks']):
            rlines.append("(%d,%d,%d,%d)" % (nid, ri + 1, sp, (t['row'] + 1) * COST_PER_TIER))
        for p in t['prereq']:
            llines.append("(%d,%d)" % (NS_DBC + p, nid)); links.append((NS_DBC + p, nid))
        spells = "{" + ",".join(str(s) for s in t['ranks']) + "}"
        cost = "{" + ",".join(str((t['row'] + 1) * COST_PER_TIER) for _ in t['ranks']) + "}"
        nodes.append((nid, x, y, spells, cost))
    trees_meta.append(dict(tab=tab, name=name, cls=cmask, desc="%s 4th specialization" % cls, nodes=nodes, links=links))

# ── hand-authored Pal/Rogue trees ─────────────────────────────────────────────
def prnid(ti, lid): return NS_PR + ti * 1000 + lid
for ti, t in enumerate(PALROGUE):
    nodes, links = [], []
    for (lid, row, col, spells, prereq) in t["talents"]:
        nid = prnid(ti, lid)
        x = int((col - 1.5) * COL_W); y = int(row * ROW_H + 80)
        is_start = 1 if (row == 0 and not prereq) else 0
        add_node(nid, x, y, is_start, t["cls"])
        for ri, sp in enumerate(spells):
            rlines.append("(%d,%d,%d,%d)" % (nid, ri + 1, sp, (row + 1) * COST_PER_TIER))
        for p in prereq:
            llines.append("(%d,%d)" % (prnid(ti, p), nid)); links.append((prnid(ti, p), nid))
        sp_s = "{" + ",".join(map(str, spells)) + "}"
        co_s = "{" + ",".join(str((row + 1) * COST_PER_TIER) for _ in spells) + "}"
        nodes.append((nid, x, y, sp_s, co_s))
    trees_meta.append(dict(tab=t["tab"], name=t["name"], cls=t["cls"], desc=t["desc"], nodes=nodes, links=links))

# ── emit SERVER SQL ───────────────────────────────────────────────────────────
with open(SQL_OUT, 'w', encoding='utf-8') as f:
    f.write("-- mod-loom — ALL Worldsoul 4th/5th talent trees (unified generator).\n")
    f.write("-- GENERATED by _tools/build_worldsoul_trees.py — do not hand-edit.\n")
    f.write("-- %d trees. Namespaced node_id (>= %d). Cost = Rune Embers. Class-gated via req_class.\n\n" % (len(trees_meta), NS_DBC))
    f.write("SET @c := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE()\n"
            "           AND TABLE_NAME='mod_loom_skilltree_nodes' AND COLUMN_NAME='req_class');\n")
    f.write("SET @d := IF(@c=0,'ALTER TABLE `mod_loom_skilltree_nodes` ADD COLUMN `req_class` INT UNSIGNED NOT NULL DEFAULT 0','DO 0');\n")
    f.write("PREPARE _s FROM @d; EXECUTE _s; DEALLOCATE PREPARE _s;\n\n")
    f.write("DELETE FROM `mod_loom_skilltree_nodes`      WHERE `node_id` >= %d;\n" % NS_DBC)
    f.write("DELETE FROM `mod_loom_skilltree_node_ranks` WHERE `node_id` >= %d;\n" % NS_DBC)
    f.write("DELETE FROM `mod_loom_skilltree_links`      WHERE `a` >= %d OR `b` >= %d;\n\n" % (NS_DBC, NS_DBC))
    f.write("INSERT INTO `mod_loom_skilltree_nodes` (node_id,x,y,permanent,is_start,req_class) VALUES\n" + ",\n".join(nlines) + ";\n\n")
    f.write("INSERT INTO `mod_loom_skilltree_node_ranks` (node_id,`rank`,spell_id,cost) VALUES\n" + ",\n".join(rlines) + ";\n\n")
    if llines:
        f.write("INSERT INTO `mod_loom_skilltree_links` (a,b) VALUES\n" + ",\n".join(llines) + ";\n")

# ── emit CLIENT Lua ───────────────────────────────────────────────────────────
with open(LUA_OUT, 'w', encoding='utf-8') as f:
    f.write("-- CoffingQuest — ALL Worldsoul 4th/5th trees for the 'Talents' tab (unified).\n")
    f.write("-- GENERATED by mod-loom/_tools/build_worldsoul_trees.py. Load AFTER TalentDatabase.lua.\n")
    f.write("TalentDatabase = TalentDatabase or {}\n")
    f.write("CoffingQuest_TalentTreeByClass = CoffingQuest_TalentTreeByClass or {}\n")
    f.write("CoffingQuest_TalentTreesByClass = CoffingQuest_TalentTreesByClass or {}\n\n")
    for tm in trees_meta:
        f.write("TalentDatabase[%d] = {\n" % tm['tab'])
        f.write('    name = "%s", treeId = %d, description = "%s",\n' % (tm['name'], tm['tab'], tm['desc']))
        f.write("    nodes = {\n")
        for (nid, x, y, spells, cost) in tm['nodes']:
            nm, ds = NODE_NAMES.get(nid, ("", ""))
            f.write('        { id=%d, x=%d, y=%d, spells=%s, soulPointsCosts=%s, name="%s", desc="%s" },\n'
                    % (nid, x, y, spells, cost, lua_q(nm), lua_q(ds)))
        f.write("    },\n    links = {\n")
        for (a, b) in tm['links']:
            f.write("        { %d, %d },\n" % (a, b))
        f.write("    },\n}\n")
        cmask = tm['cls']
        f.write("CoffingQuest_TalentTreeByClass[%d] = CoffingQuest_TalentTreeByClass[%d] or %d\n" % (cmask, cmask, tm['tab']))
        f.write("CoffingQuest_TalentTreesByClass[%d] = CoffingQuest_TalentTreesByClass[%d] or {}\n" % (cmask, cmask))
        f.write("table.insert(CoffingQuest_TalentTreesByClass[%d], %d)\n\n" % (cmask, tm['tab']))

print("trees:", len(trees_meta), " nodes:", len(nlines), " ranks:", len(rlines), " links:", len(llines))
print("SQL ->", SQL_OUT)
print("LUA ->", LUA_OUT)
