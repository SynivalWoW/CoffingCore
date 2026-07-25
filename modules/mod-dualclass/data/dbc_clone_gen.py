#!/usr/bin/env python3
r"""mod-dualclass — dbc_clone_gen.py — the REAL DBC/spell clone generation pass.

Implements the 4-phase contract documented in dbc_clone_gen_SCAFFOLD.py (which is
left untouched as the contract reference). Idempotent: safe to re-run end-to-end.

APPROVED DECISIONS (2026-07-02):
  1. Spell ID band 960000-960399, verified collision-free against BOTH the merged
     client Spell.dbc (patch-t.mpq, the effective load-order winner) and every
     server-side `spell_dbc` INSERT (base spell_dbc.sql + all module SQL in both
     C:\Azerothcore\azc\modules and C:\Azerothcore\azc - Playerbots\modules).
       - Grant clones : 960000-960119 (ordered by dualclass_spell_grants id,
                        i.e. data-file insert order)
       - Combo buffs  : 960200-960289 (ordered class_a, class_b, slot)
  2. Clone resource policy: clones cost NOTHING (ManaCost=0, ManaCostPerLevel=0,
     ManaPerSecond*=0, ManaCostPct=0, PowerType=0, RuneCostID=0) so any receiving
     class can cast them. Rate limiter = the donor's ORIGINAL cooldown; if the
     donor has neither RecoveryTime nor CategoryRecoveryTime, RecoveryTime is set
     to a minimum of 6000 ms. All other fields are copied verbatim from the MAX
     RANK of the source spell (resolved by enUS name + "Rank N" subtext + class
     SpellClassSet family from the merged client Spell.dbc, which mirrors the
     server's effective spell_dbc view). ShapeshiftMask/ShapeshiftExclude are
     additionally cleared (a non-druid can never enter Bear Form etc. — form/
     stealth-gated donors would otherwise be permanently uncastable, defeating
     receiver-agnostic castability).
  3. Combo buff aura spells: from-scratch aura-only rows. Instant
     (CastingTimeIndex=1 -> 0 ms), DurationIndex=31 (the exact 8000 ms
     SpellDuration.dbc row — matches the 3000 ms proximity tick + 5 s buffer
     design in DualClassProximity.cpp), RangeIndex=1 (self — buffs are applied
     via AddAura, never cast), no cost, SchoolMask=1, ProcChance=101,
     EquippedItemClass=-1 (custom AddAura auras with EquippedItemClass=0 silently
     die / strip with gear — proven CoffingQuest footgun). Effect1..N = 6
     (SPELL_EFFECT_APPLY_AURA), ImplicitTargetA=1 (TARGET_UNIT_CASTER; AddAura
     applies self-sourced). Archetype -> aura/value map (EffectBasePoints stores
     value-1) — see ARCHETYPES below. SpellIconID copied from a representative
     stock spell per archetype (see ICON_SOURCES; fallback 1).
  4. spell_group / spell_group_stack_rules with group ids 9000-9044,
     stack_rule 2 = SPELL_GROUP_STACK_RULE_EXCLUSIVE_FROM_SAME_CASTER (verified
     against this build's SpellMgr.h enum order). AC schema verified:
     spell_group(id, spell_id) + spell_group_stack_rules(group_id, stack_rule,
     description) — there is NO spell_group_spell table and NO name column on
     this build (the scaffold's sketch was TrinityCore-flavored). 9000-9044
     verified free across all module SQL (> SPELL_GROUP_DB_RANGE_MIN 1000).
  5. CharTitles: base = the effective client CharTitles.dbc (load-order winner
     among stock archives = patch-enus-2, 142 records — byte-compared against
     the server DataDir copy). 45 new rows appended: ID = maxID+1.., bit_index
     (Mask_ID) = maxbit+1.. — MUST stay < 192 (PLAYER_FIELD_KNOWN_TITLES is 192
     bits) or phase 4 aborts. Title text both genders: "%s the <ComboName>".
     Append uses the proven string-intern pattern from out/rebuild_master_idi.py
     including the string-block-offset-0 gotcha (empty strings only map to
     offset 0 when the base block actually starts with NUL).
  6. Dual-target outputs:
       a. data/sql/db-world/base/dualclass_zz_spelldbc_world.sql — spell_dbc
          INSERTs for all 210 spells (DELETE band first, idempotent) + UPDATEs
          for cloned_spell_id / spell_id+pct_value / title_id + spell_group rows.
       b. patch-t.mpq: Spell.dbc +210 rows, CharTitles.dbc (new entry, 142+45
          rows). LOCAL-COPY repack pattern (out/repack_patcht_idi_art.py),
          backup at out/mpq_backups/patch-t.mpq.pre_dualclass, full
          reopen-verify. NO other archive is touched.
       c. Server DataDir/dbc: CharTitles.dbc replaced (backed up first) and the
          new client Spell.dbc dropped in, in BOTH build trees. (Note: AC 3.3.5
          reads spells from the world-DB spell_dbc table, not a Spell.dbc file —
          the SQL in (a) is the real server-side target; the file copy satisfies
          the dbc-dual-target rule for tooling that reads DataDir/dbc.)
  7. This script never touches any database (generation + file/MPQ writes only).

Verification: every artifact is re-opened and re-parsed after writing (record
counts, band spot-decodes, title strings/bits, old-entry preservation in the
MPQ). The script aborts before the MPQ phase if the client or a server binary
is running (PowerShell Get-Process — NOT tasklist).
"""
from __future__ import annotations

import hashlib
import io
import os
import re
import shutil
import struct
import subprocess
import sys

sys.path.insert(0, r"C:/Users/skulb/Coffingquest Module Development/Loom.Forge")
from loomforge.mpq import StormLib, _H  # noqa: E402
import ctypes  # noqa: E402

# ── paths ─────────────────────────────────────────────────────────────────────
MODULE       = r"C:\Azerothcore\azc - Playerbots\modules\mod-dualclass"
GRANTS_SQL   = os.path.join(MODULE, "sql", "world", "dualclass_spell_grants_data.sql")
BUFFS_SQL    = os.path.join(MODULE, "sql", "world", "dualclass_combo_buffs_data.sql")
NAMES_SQL    = os.path.join(MODULE, "sql", "world", "dualclass_combo_names_data.sql")
OUT_SQL      = os.path.join(MODULE, "data", "sql", "db-world", "base",
                            "dualclass_zz_spelldbc_world.sql")
STAGE_DIR    = os.path.join(MODULE, "data", "gen_out")

BASE_SPELL_SQL = r"C:\Azerothcore\azc - Playerbots\data\sql\base\db_world\spell_dbc.sql"
SPELL_RANKS_SQL = r"C:\Azerothcore\azc - Playerbots\data\sql\base\db_world\spell_ranks.sql"
MODULE_TREES   = [r"C:\Azerothcore\azc\modules",
                  r"C:\Azerothcore\azc - Playerbots\modules"]

CLIENT_DATA  = r"C:\CoffingQuest's HD Client\Data"
CLIENT_LOC   = os.path.join(CLIENT_DATA, "enUS")
PATCH_T      = os.path.join(CLIENT_DATA, "patch-t.mpq")
LOCAL_MPQ    = r"C:\Users\skulb\Coffingquest Module Development\out\_patch-t.dualclass.work.mpq"
BACKUP_MPQ   = r"C:\Users\skulb\Coffingquest Module Development\out\mpq_backups\patch-t.mpq.pre_dualclass"

SERVER_DBC_DIRS = [r"C:\Azerothcore\azcBuild\bin\RelWithDebInfo\Data\dbc",
                   r"C:\Azerothcore\azcbuild - Playerbots\bin\RelWithDebInfo\Data\dbc"]

SPELL_INTERNAL  = r"DBFilesClient\Spell.dbc"
TITLES_INTERNAL = r"DBFilesClient\CharTitles.dbc"

# ── allocation ────────────────────────────────────────────────────────────────
BAND_LO, BAND_HI = 960000, 960399
GRANT_BASE, BUFF_BASE = 960000, 960200
GROUP_BASE, GROUP_COUNT = 9000, 45
TITLE_BIT_LIMIT = 192
ENUS_MASK = 16712190

# secondary_class -> SpellClassSet (SpellFamilyName)
FAMILY = {1: 4, 2: 10, 3: 9, 4: 8, 5: 6, 6: 15, 7: 11, 8: 3, 9: 5, 11: 7}

# archetype -> (pct_value, [(EffectAura, EffectMiscValue, real_value)], tooltip)
# EffectBasePoints stored as real_value - 1 (the #1 spell_dbc footgun).
ARCHETYPES = {
    "STAT_PCT":         (5.0,  [(137, -1, 5)],  "All attributes increased by 5%."),
    "AP_PCT":           (5.0,  [(166, 0, 5)],   "Attack power increased by 5%."),
    # Approved decision: aura 13 (SPELL_AURA_MOD_DAMAGE_DONE) misc 126, value 5.
    # NOTE: aura 13 is a FLAT bonus — this grants +5 spell damage/healing, not 5%.
    "SP_PCT":           (5.0,  [(13, 126, 5)],  "Spell damage and healing increased by 5."),
    "HASTE_PCT":        (5.0,  [(138, 0, 5), (216, 0, 5), (140, 0, 5)],
                         "Attack and casting speed increased by 5%."),
    "CRIT_PCT":         (3.0,  [(52, 0, 3), (57, 0, 3)],
                         "Critical strike chance increased by 3%."),
    "ARMOR_PCT":        (10.0, [(101, 1, 10)],  "Armor increased by 10%."),
    "MANA_REGEN_PCT":   (10.0, [(110, 0, 10)],  "Mana regeneration increased by 10%."),
    "MOVESPEED_PCT":    (5.0,  [(31, 0, 5)],    "Movement speed increased by 5%."),
    "DR_PCT":           (-3.0, [(87, 127, -3)], "Damage taken reduced by 3%."),
    "THREAT_PCT":       (-10.0,[(10, 127, -10)],"Threat generated reduced by 10%."),
    "HEAL_RECV_PCT":    (5.0,  [(118, 0, 5)],   "Healing received increased by 5%."),
    "RESOURCE_GEN_PCT": (5.0,  [(110, 0, 5)],   "Mana regeneration increased by 5%."),
}

# archetype -> stock spell whose SpellIconID we borrow (recorded decision)
ICON_SOURCES = {
    "STAT_PCT": 20217,        # Blessing of Kings
    "AP_PCT": 19740,          # Blessing of Might
    "SP_PCT": 1459,           # Arcane Intellect
    "HASTE_PCT": 2825,        # Bloodlust
    "CRIT_PCT": 17007,        # Leader of the Pack
    "ARMOR_PCT": 465,         # Devotion Aura
    "MANA_REGEN_PCT": 19742,  # Blessing of Wisdom
    "MOVESPEED_PCT": 2983,    # Sprint
    "DR_PCT": 498,            # Divine Protection
    "THREAT_PCT": 1038,       # Hand of Salvation
    "HEAL_RECV_PCT": 139,     # Renew
    "RESOURCE_GEN_PCT": 29166,  # Innervate
}

DURATION_INDEX_8000MS = 31   # SpellDuration.dbc row 31 = exactly 8000 ms (verified)
CASTTIME_INDEX_INSTANT = 1   # SpellCastTimes.dbc row 1 = 0 ms (verified)
RANGE_INDEX_SELF = 1
MIN_CLONE_COOLDOWN_MS = 6000


# ── schema (verbatim parse pattern from out/build_client_spelldbc.py) ─────────
def parse_schema_typed(text):
    cols = []
    m = re.search(r"CREATE TABLE[^(]*\((.*?)\)\s*ENGINE", text, re.S | re.I)
    for line in m.group(1).splitlines():
        line = line.strip()
        cm = re.match(r"`(\w+)`\s+(\w+)", line)
        if not cm or cm.group(1).upper() in ("PRIMARY",):
            continue
        name, typ = cm.group(1), cm.group(2).lower()
        if typ in ("varchar", "text", "char", "mediumtext", "longtext"):
            kind = "s"
        elif typ in ("float", "double", "decimal"):
            kind = "f"
        else:
            kind = "i"
        cols.append((name, kind, "unsigned" in line.lower()))
    return cols


def iter_tuples(sql_text, table):
    """Quote-aware VALUES tuple scanner (verbatim from build_client_spelldbc.py)."""
    pat = re.compile(r"INSERT INTO `%s`[^;]*?VALUES" % re.escape(table), re.S)
    for m in pat.finditer(sql_text):
        i = m.end()
        depth = 0
        in_str = False
        fields = []
        buf = []
        while i < len(sql_text):
            c = sql_text[i]
            if in_str:
                if c == "\\" and i + 1 < len(sql_text):
                    buf.append(sql_text[i + 1]); i += 2; continue
                if c == "'":
                    if i + 1 < len(sql_text) and sql_text[i + 1] == "'":
                        buf.append("'"); i += 2; continue
                    in_str = False; i += 1; continue
                buf.append(c); i += 1; continue
            if c == "'":
                in_str = True; i += 1; continue
            if c == "(":
                depth += 1
                if depth == 1:
                    fields = []; buf = []
                i += 1; continue
            if c == "," and depth == 1:
                fields.append("".join(buf).strip()); buf = []; i += 1; continue
            if c == ")":
                depth -= 1
                if depth == 0:
                    fields.append("".join(buf).strip())
                    yield fields
                i += 1; continue
            if depth == 0 and c not in " \t\r\n,":
                break
            if depth >= 1:
                buf.append(c)
            i += 1


# ── WDBC helpers ──────────────────────────────────────────────────────────────
def dbc_header(raw):
    assert raw[:4] == b"WDBC", "not a WDBC file"
    return struct.unpack_from("<4I", raw, 4)  # rc, fc, rs, ss


def dbc_string(sblock, off):
    if off == 0 or off >= len(sblock):
        return ""
    end = sblock.find(b"\0", off)
    if end < 0:
        end = len(sblock)
    return sblock[off:end].decode("utf-8", errors="replace")


class StringTail:
    """String-intern tail appended to an existing WDBC string block.

    Handles the offset-0 gotcha from out/rebuild_master_idi.py: empty strings
    map to offset 0 only if the base block actually starts with NUL; otherwise
    they point at an explicit NUL at the start of the tail.
    """
    def __init__(self, base_block: bytes):
        self.base = len(base_block)
        self.tail = bytearray()
        self.index = {}
        if base_block[:1] == b"\0":
            self.empty_off = 0
        else:
            self.tail.extend(b"\0")
            self.empty_off = self.base

    def intern(self, s: str) -> int:
        if not s:
            return self.empty_off
        b = s.encode("utf-8")
        if b in self.index:
            return self.index[b]
        off = self.base + len(self.tail)
        self.tail.extend(b + b"\0")
        self.index[b] = off
        return off


def pack_row(vals, schema, tail: StringTail) -> bytes:
    out = bytearray()
    for (name, kind, uns), v in zip(schema, vals):
        if kind == "s":
            out += struct.pack("<I", tail.intern(v))
        elif kind == "f":
            out += struct.pack("<f", float(v))
        else:
            out += struct.pack("<I", int(v) & 0xFFFFFFFF)
    return bytes(out)


def sql_literal(v, kind):
    if kind == "s":
        return "'" + str(v).replace("\\", "\\\\").replace("'", "''") + "'"
    if kind == "f":
        f = float(v)
        return str(int(f)) if f == int(f) else repr(f)
    return str(int(v))


# ── module data-file parsing ──────────────────────────────────────────────────
def strip_sql_comments(text):
    """Remove '-- ...' line comments outside string literals (the dualclass data
    files annotate every VALUES tuple, which breaks the tuple scanner)."""
    out = []
    i, n = 0, len(text)
    in_str = False
    while i < n:
        c = text[i]
        if in_str:
            if c == "\\" and i + 1 < n:
                out.append(text[i:i + 2]); i += 2; continue
            if c == "'":
                in_str = False
            out.append(c); i += 1; continue
        if c == "'":
            in_str = True
            out.append(c); i += 1; continue
        if c == "-" and i + 1 < n and text[i + 1] == "-":
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        out.append(c); i += 1
    return "".join(out)


def parse_grants():
    text = strip_sql_comments(io.open(GRANTS_SQL, encoding="utf-8", errors="replace").read())
    rows = []
    for t in iter_tuples(text, "dualclass_spell_grants"):
        assert len(t) == 5, t
        rows.append({"secondary_class": int(t[0]), "source_spell_id": int(t[1]),
                     "source_spell_name": t[2], "cloned_spell_id": int(t[3]),
                     "min_level": int(t[4])})
    assert len(rows) == 120, f"expected 120 grants, got {len(rows)}"
    return rows


def parse_buffs():
    text = strip_sql_comments(io.open(BUFFS_SQL, encoding="utf-8", errors="replace").read())
    rows = []
    for t in iter_tuples(text, "dualclass_combo_buffs"):
        assert len(t) == 8, t
        rows.append({"class_a": int(t[0]), "class_b": int(t[1]), "slot": t[2],
                     "buff_name": t[3], "archetype": t[4],
                     "spell_group_id": int(t[7])})
    assert len(rows) == 90, f"expected 90 buffs, got {len(rows)}"
    ordered = sorted(rows, key=lambda r: (r["class_a"], r["class_b"], r["slot"]))
    assert ordered == rows, "buff data file is not in (class_a, class_b, slot) order"
    return rows


def parse_names():
    text = strip_sql_comments(io.open(NAMES_SQL, encoding="utf-8", errors="replace").read())
    rows = []
    for t in iter_tuples(text, "dualclass_combo_names"):
        assert len(t) == 4, t
        rows.append({"class_a": int(t[0]), "class_b": int(t[1]), "display_name": t[2]})
    assert len(rows) == 45, f"expected 45 combo names, got {len(rows)}"
    return rows


# ── client Spell.dbc load / index ─────────────────────────────────────────────
class ClientSpellDbc:
    def __init__(self, raw, schema):
        self.raw = raw
        self.schema = schema
        rc, fc, rs, ss = dbc_header(raw)
        assert fc == len(schema) and rs == 4 * fc, (fc, rs)
        self.rc, self.fc, self.rs, self.ss = rc, fc, rs, ss
        self.sblock = raw[20 + rc * rs: 20 + rc * rs + ss]
        self.col = {n: i for i, (n, k, u) in enumerate(schema)}
        c_id = self.col["ID"]
        c_name = self.col["Name_Lang_enUS"]
        c_sub = self.col["NameSubtext_Lang_enUS"]
        c_fam = self.col["SpellClassSet"]
        self.offset_by_id = {}
        self.by_name = {}
        self.by_name_ci = {}
        self.meta = {}      # id -> (name, subtext, family)
        for i in range(rc):
            off = 20 + i * rs
            sid = struct.unpack_from("<I", raw, off + c_id * 4)[0]
            self.offset_by_id[sid] = off
            nm = dbc_string(self.sblock, struct.unpack_from("<I", raw, off + c_name * 4)[0])
            sub = dbc_string(self.sblock, struct.unpack_from("<I", raw, off + c_sub * 4)[0])
            fam = struct.unpack_from("<I", raw, off + c_fam * 4)[0]
            self.meta[sid] = (nm, sub, fam)
            if nm:
                self.by_name.setdefault(nm, []).append(sid)
                self.by_name_ci.setdefault(nm.lower(), []).append(sid)

    def parse_full(self, sid):
        off = self.offset_by_id[sid]
        vals = []
        for idx, (name, kind, uns) in enumerate(self.schema):
            u32 = struct.unpack_from("<I", self.raw, off + idx * 4)[0]
            if kind == "s":
                vals.append(dbc_string(self.sblock, u32))
            elif kind == "f":
                vals.append(struct.unpack_from("<f", self.raw, off + idx * 4)[0])
            elif uns:
                vals.append(u32)
            else:
                vals.append(u32 - 0x100000000 if u32 >= 0x80000000 else u32)
        return vals

    def field(self, sid, colname):
        off = self.offset_by_id[sid]
        return struct.unpack_from("<I", self.raw, off + self.col[colname] * 4)[0]

    def strip_band(self, lo, hi):
        """Return (new_raw, n_stripped) with all record ids in [lo, hi] removed
        (string block untouched — orphan strings are harmless)."""
        keep = bytearray()
        stripped = 0
        c_id = self.col["ID"]
        for i in range(self.rc):
            off = 20 + i * self.rs
            sid = struct.unpack_from("<I", self.raw, off + c_id * 4)[0]
            if lo <= sid <= hi:
                stripped += 1
                continue
            keep += self.raw[off:off + self.rs]
        if not stripped:
            return self.raw, 0
        hdr = struct.pack("<4s4I", b"WDBC", self.rc - stripped, self.fc, self.rs, self.ss)
        return hdr + bytes(keep) + self.raw[20 + self.rc * self.rs:], stripped


RANK_RE = re.compile(r"^Rank (\d+)$")


def load_player_spell_set():
    """Player-castable discriminator: SkillLineAbility.dbc spell ids (field 2)
    UNION Talent.dbc rank spell ids (fields 4-12). NPC/proc copies that share a
    player spell's name+family+rank appear in neither, so this filters them out
    (Divine Shield 63148, Sacred Shield 58597, Kill Command 60113, Freezing
    Trap 43415 were all mis-picked without it)."""
    dbc_dir = SERVER_DBC_DIRS[0]
    spells = set()
    raw = open(os.path.join(dbc_dir, "SkillLineAbility.dbc"), "rb").read()
    rc, fc, rs, ss = dbc_header(raw)
    assert fc == 14 and rs == 56, (fc, rs)
    for i in range(rc):
        spells.add(struct.unpack_from("<I", raw, 20 + i * rs + 2 * 4)[0])
    raw = open(os.path.join(dbc_dir, "Talent.dbc"), "rb").read()
    rc, fc, rs, ss = dbc_header(raw)
    assert fc == 23 and rs == 92, (fc, rs)
    for i in range(rc):
        for f in range(4, 13):
            sid = struct.unpack_from("<I", raw, 20 + i * rs + f * 4)[0]
            if sid:
                spells.add(sid)
    spells.discard(0)
    return spells


def load_spell_rank_chains():
    """spell_ranks (server base SQL): spell_id -> its chain's max-rank spell_id.
    The AUTHORITATIVE resolver for ranked lines — same-rank triggered sub-spells
    that share the master's name never appear in spell_ranks."""
    text = io.open(SPELL_RANKS_SQL, encoding="utf-8", errors="replace").read()
    chains = {}   # first_spell_id -> [(rank, spell_id)]
    member = {}   # spell_id -> first_spell_id
    for t in iter_tuples(text, "spell_ranks"):
        first, sid, rank = int(t[0]), int(t[1]), int(t[2])
        chains.setdefault(first, []).append((rank, sid))
        member[sid] = first
        member.setdefault(first, first)
    top = {}
    for first, members in chains.items():
        mx = max(members)[1]
        for _r, sid in members:
            top[sid] = mx
        top[first] = mx
    return top


def resolve_max_rank(dbc: ClientSpellDbc, name, family, fallback_id, player_set,
                     rank_top):
    """curated-id rank chain first; then name(+family, +player-set) heuristics."""
    def ranknum(s):
        m = RANK_RE.match(dbc.meta[s][1])
        return int(m.group(1)) if m else 0

    # 0) authoritative: the curated id's spell_ranks chain
    if fallback_id in rank_top:
        best = rank_top[fallback_id]
        if best in dbc.offset_by_id:
            return best, "spell_ranks chain of curated id, rank %d" % ranknum(best)

    ids = dbc.by_name_ci.get(name.lower(), [])
    cand_fam = [s for s in ids if dbc.meta[s][2] == family]
    pool, tag = [s for s in cand_fam if s in player_set], "family+player"
    if not pool:
        pool, tag = cand_fam, "family (no player-set member)"
    if not pool:
        pool, tag = [s for s in ids if s in player_set], "relaxed: player-set, any family"
    if pool:
        # prefer the chain top of any pool member that has one
        chained = sorted({rank_top[s] for s in pool if s in rank_top and rank_top[s] in dbc.offset_by_id})
        if len(chained) == 1:
            return chained[0], "%s, via pool member's spell_ranks chain, rank %d" % (tag, ranknum(chained[0]))
        best = max(pool, key=lambda s: (ranknum(s), s == fallback_id, s in player_set, -s))
        how = "%s, pool %d, rank %d" % (tag, len(pool), ranknum(best))
        return best, how
    if fallback_id in dbc.offset_by_id and dbc.meta[fallback_id][0].lower() == name.lower():
        return fallback_id, "curated id fallback (family %d)" % dbc.meta[fallback_id][2]
    if fallback_id in dbc.offset_by_id and fallback_id in player_set:
        return fallback_id, ("curated id fallback (dbc name %r differs from data-file "
                             "name)" % dbc.meta[fallback_id][0])
    return None, "UNRESOLVED"


# ── server-side collision scan ────────────────────────────────────────────────
def scan_server_spell_ids_in_band(own_out_path):
    """Collect every spell_dbc Id in [BAND_LO, BAND_HI] across base + module SQL."""
    hits = {}
    own_norm = os.path.normcase(os.path.abspath(own_out_path))
    files = [BASE_SPELL_SQL]
    for tree in MODULE_TREES:
        for root, _dirs, fnames in os.walk(tree):
            for fn in fnames:
                if fn.lower().endswith(".sql"):
                    files.append(os.path.join(root, fn))
    quick = re.compile(r"\(\s*96\d{4}\s*,")  # band id in tuple-leading (Id) position
    for path in files:
        if os.path.normcase(os.path.abspath(path)) == own_norm:
            continue
        try:
            text = io.open(path, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        if "spell_dbc" not in text or not quick.search(text):
            continue
        for t in iter_tuples(text, "spell_dbc"):
            try:
                sid = int(t[0])
            except (ValueError, IndexError):
                continue
            if BAND_LO <= sid <= BAND_HI:
                hits.setdefault(path, []).append(sid)
    return hits


def scan_spell_group_ids(own_out_path):
    """Collect every module-SQL spell_group / spell_group_stack_rules group id."""
    used = set()
    own_norm = os.path.normcase(os.path.abspath(own_out_path))
    for tree in MODULE_TREES:
        for root, _dirs, fnames in os.walk(tree):
            for fn in fnames:
                if not fn.lower().endswith(".sql"):
                    continue
                path = os.path.join(root, fn)
                if os.path.normcase(os.path.abspath(path)) == own_norm:
                    continue
                try:
                    text = io.open(path, encoding="utf-8", errors="replace").read()
                except OSError:
                    continue
                if "spell_group" not in text:
                    continue
                for table in ("spell_group", "spell_group_stack_rules"):
                    for t in iter_tuples(text, table):
                        try:
                            used.add(int(t[0]))
                        except (ValueError, IndexError):
                            pass
    return used


# ── CharTitles ────────────────────────────────────────────────────────────────
def patch_priority(fn):
    """WoW 3.3.5 patch load-order key (from out/build_client_spelldbc.py),
    extended: root and locale lettered patches rank by letter; base archives 0."""
    base = fn.lower().replace(".mpq", "")
    if base in ("locale-enus", "base-enus", "backup-enus"):
        return (0, "")
    if base in ("patch", "patch-enus"):
        return (1, "")
    tok = base.rsplit("-", 1)[-1]
    if tok.isdigit():
        return (2, "%03d" % int(tok))
    return (3, tok)


def load_effective_chartitles(storm):
    """Scan every client MPQ for CharTitles.dbc, return (raw, carrier_name) of the
    effective (last-in-load-order) copy EXCLUDING patch-t (our own output)."""
    carriers = []
    for d in (CLIENT_DATA, CLIENT_LOC):
        for fn in sorted(os.listdir(d)):
            if not fn.lower().endswith(".mpq"):
                continue
            if os.path.normcase(os.path.join(d, fn)) == os.path.normcase(PATCH_T):
                continue
            try:
                raw = storm.read_file(os.path.join(d, fn), TITLES_INTERNAL)
            except OSError:
                raw = None
            if raw and raw[:4] == b"WDBC":
                carriers.append((fn, raw))
    assert carriers, "no client MPQ carries CharTitles.dbc"
    carriers.sort(key=lambda c: patch_priority(c[0]))
    # sanity: nothing with a letter above 't' may carry CharTitles, or our
    # patch-t copy would lose the load-order race.
    for fn, _raw in carriers:
        pri = patch_priority(fn)
        if pri >= (3, "t"):
            raise SystemExit("BLOCKER: %s carries CharTitles.dbc and out-ranks patch-t "
                             "in load order — surface to user." % fn)
    return carriers[-1][1], carriers[-1][0]


def chartitles_rows(raw):
    rc, fc, rs, ss = dbc_header(raw)
    assert fc == 37 and rs == 148, (fc, rs)
    sblock = raw[20 + rc * rs: 20 + rc * rs + ss]
    rows = []
    for i in range(rc):
        v = list(struct.unpack_from("<37I", raw, 20 + i * rs))
        rows.append((v, dbc_string(sblock, v[2])))
    return rows, sblock


def build_chartitles(base_raw, combo_names):
    """Strip any previously-generated dual-class rows, then append 45 fresh ones.
    Returns (new_raw, [(combo, row_id, bit)], base_info)."""
    our_names = {"%%s the %s" % n["display_name"] for n in combo_names}
    rows, sblock = chartitles_rows(base_raw)
    kept = [(v, nm) for (v, nm) in rows if nm not in our_names]
    n_stripped = len(rows) - len(kept)
    max_id = max(v[0] for v, _ in kept)
    max_bit = max(v[36] for v, _ in kept)
    # reuse the stock rows' locale-mask convention
    stock_mask = kept[-1][0][18]
    first_bit = max_bit + 1
    last_bit = first_bit + len(combo_names) - 1
    if last_bit >= TITLE_BIT_LIMIT:
        raise SystemExit("PHASE 4 STOP: title bit range %d-%d exceeds the %d-bit "
                         "KNOWN_TITLES field — report to user, do not write."
                         % (first_bit, last_bit, TITLE_BIT_LIMIT))
    tail = StringTail(sblock)
    recs = bytearray()
    for v, _nm in kept:
        recs += struct.pack("<37I", *v)
    alloc = []
    for i, n in enumerate(combo_names):
        title = "%%s the %s" % n["display_name"]
        row_id, bit = max_id + 1 + i, first_bit + i
        soff = tail.intern(title)
        v = [0] * 37
        v[0] = row_id                      # ID
        v[1] = 1                           # Condition_ID (stock uses 1 on all rows)
        v[2] = soff                        # male name enUS
        for j in range(3, 18):
            v[j] = tail.empty_off
        v[18] = stock_mask
        v[19] = soff                       # female name enUS (same, both genders)
        for j in range(20, 35):
            v[j] = tail.empty_off
        v[35] = stock_mask
        v[36] = bit                        # Mask_ID (bit index)
        recs += struct.pack("<37I", *v)
        alloc.append((n, row_id, bit))
    total = len(kept) + len(combo_names)
    new_ss = len(sblock) + len(tail.tail)
    hdr = struct.pack("<4s4I", b"WDBC", total, 37, 148, new_ss)
    out = hdr + bytes(recs) + bytes(sblock) + bytes(tail.tail)
    info = ("base rows %d (stripped %d stale dual-class rows), max stock ID %d, "
            "max stock bit %d, stock condition=1 mask=%d"
            % (len(kept), n_stripped, max_id, max_bit, stock_mask))
    return out, alloc, info


# ── spell construction ────────────────────────────────────────────────────────
def build_clone(dbc, schema, colmap, donor_id, new_id):
    vals = dbc.parse_full(donor_id)
    c = colmap
    vals[c["ID"]] = new_id
    # decision 2: zero-cost, receiver-agnostic
    for col in ("ManaCost", "ManaCostPerLevel", "ManaPerSecond",
                "ManaPerSecondPerLevel", "ManaCostPct", "PowerType", "RuneCostID"):
        vals[c[col]] = 0
    # receiver-agnostic castability: clear form/stealth stance requirements
    for col in ("ShapeshiftMask", "unk_320_2", "ShapeshiftExclude", "unk_320_3"):
        vals[c[col]] = 0
    # limiter: donor's original cooldown; min 6000ms if it has none at all
    if int(vals[c["RecoveryTime"]]) == 0 and int(vals[c["CategoryRecoveryTime"]]) == 0:
        vals[c["RecoveryTime"]] = MIN_CLONE_COOLDOWN_MS
    return vals


def build_buff(schema, colmap, buff, new_id, icon_id):
    pct, effects, desc = ARCHETYPES[buff["archetype"]]
    vals = []
    for name, kind, uns in schema:
        vals.append("" if kind == "s" else (0.0 if kind == "f" else 0))
    c = colmap
    vals[c["ID"]] = new_id
    vals[c["CastingTimeIndex"]] = CASTTIME_INDEX_INSTANT
    vals[c["DurationIndex"]] = DURATION_INDEX_8000MS
    vals[c["RangeIndex"]] = RANGE_INDEX_SELF
    vals[c["ProcChance"]] = 101
    vals[c["BaseLevel"]] = 1
    vals[c["SpellLevel"]] = 1
    vals[c["SchoolMask"]] = 1
    vals[c["EquippedItemClass"]] = -1     # AddAura footgun guard (perk-effect lesson)
    vals[c["SpellIconID"]] = icon_id
    for i, (aura, misc, value) in enumerate(effects, start=1):
        vals[c["Effect_%d" % i]] = 6                  # SPELL_EFFECT_APPLY_AURA
        vals[c["EffectAura_%d" % i]] = aura
        vals[c["EffectMiscValue_%d" % i]] = misc
        vals[c["EffectBasePoints_%d" % i]] = value - 1  # stored = real - 1
        vals[c["EffectDieSides_%d" % i]] = 1
        vals[c["ImplicitTargetA_%d" % i]] = 1          # TARGET_UNIT_CASTER
    vals[c["Name_Lang_enUS"]] = buff["buff_name"]
    vals[c["Name_Lang_Mask"]] = ENUS_MASK
    vals[c["NameSubtext_Lang_Mask"]] = ENUS_MASK
    vals[c["Description_Lang_enUS"]] = desc
    vals[c["Description_Lang_Mask"]] = ENUS_MASK
    vals[c["AuraDescription_Lang_enUS"]] = desc
    vals[c["AuraDescription_Lang_Mask"]] = ENUS_MASK
    return vals


# ── SQL emission ──────────────────────────────────────────────────────────────
def emit_sql(schema, clone_rows, buff_rows, grants, buffs, names, title_alloc,
             grant_resolution, group_base):
    kinds = {n: k for n, k, u in schema}
    colnames = ", ".join("`%s`" % n for n, k, u in schema)
    lines = []
    a = lines.append
    a("-- ============================================================================")
    a("-- mod-dualclass : dualclass_zz_spelldbc_world.sql")
    a("-- GENERATED by data/dbc_clone_gen.py — DO NOT HAND-EDIT (re-run the generator).")
    a("-- Generated 2026-07-02. Idempotent (DELETE band / keyed UPDATEs / DELETE+INSERT groups).")
    a("--")
    a("-- APPROVED DECISIONS baked into this file:")
    a("--   * Spell ID band 960000-960399 (grants 960000-960119 by grants-table id order;")
    a("--     buffs 960200-960289 by class_a, class_b, slot). Verified collision-free vs")
    a("--     the merged client Spell.dbc (patch-t.mpq) and every server spell_dbc INSERT.")
    a("--   * Clones cost NOTHING (ManaCost/ManaCostPct/PowerType/RuneCostID = 0) —")
    a("--     receiver-agnostic; limiter = donor's ORIGINAL cooldown, min 6000 ms")
    a("--     RecoveryTime when the donor has no cooldown at all. Everything else copied")
    a("--     from the MAX RANK of the source spell (name+rank+class-family resolution).")
    a("--     ShapeshiftMask/Exclude cleared (form/stealth-gated donors would be")
    a("--     permanently uncastable for other classes).")
    a("--   * Combo buffs: aura-only, instant, DurationIndex 31 (8000 ms), no cost,")
    a("--     EquippedItemClass=-1, EffectBasePoints stored value-1, enUS mask 16712190.")
    a("--   * spell_group ids %d-%d, stack_rule 2 (EXCLUSIVE_FROM_SAME_CASTER, verified" % (group_base, group_base + GROUP_COUNT - 1))
    a("--     enum order in this build's SpellMgr.h). AC schema: spell_group(id,spell_id)")
    a("--     + spell_group_stack_rules(group_id,stack_rule,description).")
    a("--   * CharTitles bits %d-%d (< 192), rows ID %d-%d, both genders '%%s the <Combo>'."
      % (title_alloc[0][2], title_alloc[-1][2], title_alloc[0][1], title_alloc[-1][1]))
    a("--")
    a("-- LOAD ORDER: 'zz_' prefix so this sorts after mod_loom_custom_spells_world.sql")
    a("-- on the filename-sorted server import path.")
    a("-- PREREQUISITE: sql/world/dualclass_world_schema.sql + the three data files must")
    a("-- already be applied (this file UPDATEs those tables).")
    a("-- ============================================================================")
    a("")
    a("-- Phase 1+2: the 210 custom spell_dbc rows (server side of the dual-target rule).")
    a("DELETE FROM `spell_dbc` WHERE `Id` BETWEEN %d AND %d;" % (BAND_LO, BAND_HI))
    all_rows = clone_rows + buff_rows
    CHUNK = 20
    for start in range(0, len(all_rows), CHUNK):
        chunk = all_rows[start:start + CHUNK]
        a("INSERT INTO `spell_dbc` (%s) VALUES" % colnames)
        for j, row in enumerate(chunk):
            tup = "(" + ", ".join(sql_literal(v, k) for (n, k, u), v in zip(schema, row)) + ")"
            a(tup + ("," if j < len(chunk) - 1 else ";"))
    a("")
    a("-- Phase 1: dualclass_spell_grants.cloned_spell_id (keyed by class+name — the")
    a("-- auto-increment id renumbers if the data file is re-imported).")
    for g, (clone_id, donor_id, how) in zip(grants, grant_resolution):
        nm = g["source_spell_name"].replace("\\", "\\\\").replace("'", "''")
        a("UPDATE `dualclass_spell_grants` SET `cloned_spell_id`=%d WHERE "
          "`secondary_class`=%d AND `source_spell_name`='%s'; -- donor %d (%s)"
          % (clone_id, g["secondary_class"], nm, donor_id, how))
    a("")
    a("-- Phase 2: dualclass_combo_buffs.spell_id + pct_value.")
    for b, row in zip(buffs, buff_rows):
        pct = ARCHETYPES[b["archetype"]][0]
        a("UPDATE `dualclass_combo_buffs` SET `spell_id`=%d, `pct_value`=%s WHERE "
          "`class_a`=%d AND `class_b`=%d AND `slot`='%s';"
          % (row[0], sql_literal(pct, "f"), b["class_a"], b["class_b"], b["slot"]))
    a("")
    a("-- Phase 3: native spell_group / spell_group_stack_rules (A/B same-caster exclusive).")
    a("DELETE FROM `spell_group` WHERE `id` BETWEEN %d AND %d;" % (group_base, group_base + GROUP_COUNT - 1))
    a("DELETE FROM `spell_group_stack_rules` WHERE `group_id` BETWEEN %d AND %d;" % (group_base, group_base + GROUP_COUNT - 1))
    pair = {}
    for b, row in zip(buffs, buff_rows):
        pair.setdefault(b["spell_group_id"], []).append(row[0])
    a("INSERT INTO `spell_group` (`id`, `spell_id`) VALUES")
    ordered_groups = sorted(pair)
    vals = []
    for gid in ordered_groups:
        for sid in pair[gid]:
            vals.append("(%d, %d)" % (gid, sid))
    a(",\n".join(vals) + ";")
    name_by_group = {}
    for n in names:
        pass
    combo_name = {(b["class_a"], b["class_b"]): None for b in buffs}
    for n in names:
        combo_name[(n["class_a"], n["class_b"])] = n["display_name"]
    group_name = {}
    for b in buffs:
        group_name[b["spell_group_id"]] = combo_name[(b["class_a"], b["class_b"])]
    a("INSERT INTO `spell_group_stack_rules` (`group_id`, `stack_rule`, `description`) VALUES")
    vals = ["(%d, 2, '%s dual-class buff pair')" % (gid, group_name[gid].replace("'", "''"))
            for gid in ordered_groups]
    a(",\n".join(vals) + ";")
    a("")
    a("-- Phase 4: dualclass_combo_names.title_id (CharTitles.dbc row ID — the module")
    a("-- looks titles up via sCharTitlesStore by ID, not bit index).")
    for n, row_id, bit in title_alloc:
        a("UPDATE `dualclass_combo_names` SET `title_id`=%d WHERE `class_a`=%d AND "
          "`class_b`=%d; -- '%%s the %s', bit %d"
          % (row_id, n["class_a"], n["class_b"], n["display_name"], bit))
    a("")
    return "\n".join(lines) + "\n"


# ── MPQ phase ─────────────────────────────────────────────────────────────────
def assert_nothing_running():
    out = subprocess.run(
        ["powershell", "-NoProfile", "-Command",
         "Get-Process -Name CoffingQuest,Wow,WoW,worldserver,authserver "
         "-ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name"],
        capture_output=True, text=True, timeout=120).stdout
    if out.strip():
        raise SystemExit("ABORT: client/server running: " + out.strip())


def ps_copy(src, dst):
    subprocess.run(
        ["powershell", "-NoProfile", "-Command",
         "Copy-Item -LiteralPath '%s' -Destination '%s' -Force"
         % (src.replace("'", "''"), dst.replace("'", "''"))],
        check=True, timeout=600)


def repack_patcht(storm, spell_path, titles_path):
    if not os.path.exists(BACKUP_MPQ):
        print("backing up patch-t -> %s" % BACKUP_MPQ)
        os.makedirs(os.path.dirname(BACKUP_MPQ), exist_ok=True)
        ps_copy(PATCH_T, BACKUP_MPQ)
    else:
        print("backup already exists (kept): %s" % BACKUP_MPQ)

    storm._st.SFileHasFile.argtypes = [_H, ctypes.c_char_p]
    storm._st.SFileHasFile.restype = ctypes.c_bool

    before = set(ln.strip().lower() for ln in
                 storm.read_file(PATCH_T, "(listfile)").decode("utf-8", "replace").splitlines()
                 if ln.strip())

    if os.path.exists(LOCAL_MPQ):
        os.remove(LOCAL_MPQ)
    print("copying live -> local work copy")
    ps_copy(PATCH_T, LOCAL_MPQ)

    h = storm.open(LOCAL_MPQ, read_only=False)
    try:
        need = len(before) + 2 + 128
        maxf = 1
        while maxf < need:
            maxf *= 2
        storm.set_max_file_count(h, maxf)
        storm.add_file(h, spell_path, SPELL_INTERNAL, replace=True, compress=True)
        storm.add_file(h, titles_path, TITLES_INTERNAL, replace=True, compress=True)
        storm.compact(h)
    finally:
        storm.close(h)

    # verify local: byte-identical payloads + every prior entry still present
    for path, internal in ((spell_path, SPELL_INTERNAL), (titles_path, TITLES_INTERNAL)):
        got = storm.read_file(LOCAL_MPQ, internal)
        want = open(path, "rb").read()
        assert got and hashlib.sha256(got).hexdigest() == hashlib.sha256(want).hexdigest(), \
            "local verify FAILED for %s" % internal
    h = storm.open(LOCAL_MPQ, read_only=True)
    try:
        missing_old = [p for p in sorted(before)
                       if not p.startswith("(")
                       and not storm._st.SFileHasFile(h, p.encode("ascii", "replace"))]
    finally:
        storm.close(h)
    assert not missing_old, "%d pre-existing entries LOST, sample %s" % (
        len(missing_old), missing_old[:5])
    print("local verify OK: payloads byte-identical, all %d prior entries kept" % len(before))

    print("copying local -> live")
    ps_copy(LOCAL_MPQ, PATCH_T)
    for path, internal in ((spell_path, SPELL_INTERNAL), (titles_path, TITLES_INTERNAL)):
        got = storm.read_file(PATCH_T, internal)
        want = open(path, "rb").read()
        assert got and hashlib.sha256(got).hexdigest() == hashlib.sha256(want).hexdigest(), \
            "LIVE reopen-verify FAILED for %s" % internal
    os.remove(LOCAL_MPQ)
    print("LIVE patch-t updated + reopen-verified: %.1f MB" % (os.path.getsize(PATCH_T) / 1048576))


# ── main ──────────────────────────────────────────────────────────────────────
def main():
    print("=== mod-dualclass dbc_clone_gen ===")
    os.makedirs(STAGE_DIR, exist_ok=True)
    storm = StormLib()
    print("StormLib:", storm.dll_path)

    # schema
    schema = parse_schema_typed(io.open(BASE_SPELL_SQL, encoding="utf-8", errors="replace").read())
    assert len(schema) == 234, len(schema)
    colmap = {n: i for i, (n, k, u) in enumerate(schema)}

    grants, buffs, names = parse_grants(), parse_buffs(), parse_names()
    print("data files: %d grants, %d buffs, %d combo names" % (len(grants), len(buffs), len(names)))

    # ── client Spell.dbc (merged effective view) ─────────────────────────────
    raw = storm.read_file(PATCH_T, SPELL_INTERNAL)
    assert raw, "patch-t.mpq carries no Spell.dbc"
    dbc = ClientSpellDbc(raw, schema)
    print("patch-t Spell.dbc: %d records" % dbc.rc)

    # idempotency: strip any previously-appended band rows, then re-check band
    base_raw, stripped = dbc.strip_band(BAND_LO, BAND_HI)
    if stripped:
        print("idempotent re-run: stripped %d prior band rows from the append base" % stripped)
        dbc = ClientSpellDbc(base_raw, schema)
    client_band = [sid for sid in dbc.offset_by_id if BAND_LO <= sid <= BAND_HI]
    assert not client_band, "band not empty client-side after strip: %s" % sorted(client_band)[:8]

    # server-side band check
    hits = scan_server_spell_ids_in_band(OUT_SQL)
    if hits:
        for p, ids in hits.items():
            print("SERVER BAND COLLISION: %s -> %s" % (p, sorted(set(ids))[:10]))
        raise SystemExit("ABORT: spell id band %d-%d not free server-side" % (BAND_LO, BAND_HI))
    print("spell id band %d-%d verified free (client + server SQL)" % (BAND_LO, BAND_HI))

    # spell_group collision check (shift block if somehow taken)
    used_groups = scan_spell_group_ids(OUT_SQL)
    group_base = GROUP_BASE
    block = set(range(group_base, group_base + GROUP_COUNT))
    if used_groups & block:
        print("spell_group collision on %s — shifting block" % sorted(used_groups & block)[:8])
        group_base = max(used_groups) + 1
        raise SystemExit("ABORT: pre-allocated 9000-9044 group block is taken; shifting "
                         "requires rewriting dualclass_combo_buffs_data.sql — surface to user "
                         "(proposed new base %d)." % group_base)
    print("spell_group ids %d-%d verified free" % (group_base, group_base + GROUP_COUNT - 1))

    # ── phase 1: grant clones ────────────────────────────────────────────────
    player_set = load_player_spell_set()
    rank_top = load_spell_rank_chains()
    print("player-castable set: %d spell ids (SkillLineAbility + Talent); "
          "%d spell_ranks chain members" % (len(player_set), len(rank_top)))
    clone_rows, grant_resolution = [], []
    print("\n-- grant resolution (source -> max-rank donor -> clone id) --")
    for i, g in enumerate(grants):
        family = FAMILY[g["secondary_class"]]
        donor, how = resolve_max_rank(dbc, g["source_spell_name"], family,
                                      g["source_spell_id"], player_set, rank_top)
        if donor is None:
            raise SystemExit("UNRESOLVED grant: %r (class %d, curated %d)"
                             % (g["source_spell_name"], g["secondary_class"], g["source_spell_id"]))
        clone_id = GRANT_BASE + i
        row = build_clone(dbc, schema, colmap, donor, clone_id)
        cd = row[colmap["RecoveryTime"]]
        catcd = row[colmap["CategoryRecoveryTime"]]
        clone_rows.append(row)
        grant_resolution.append((clone_id, donor, how))
        flag = " [min-6000ms applied]" if (cd == MIN_CLONE_COOLDOWN_MS and
                                           dbc.parse_full(donor)[colmap["RecoveryTime"]] == 0 and
                                           catcd == 0) else ""
        print("  %-24s c%-2d curated %-6d -> donor %-6d (%s) clone %d cd=%d/%d%s"
              % (g["source_spell_name"], g["secondary_class"], g["source_spell_id"],
                 donor, how, clone_id, cd, catcd, flag))

    # ── phase 2: combo buff spells ───────────────────────────────────────────
    icon_ids = {}
    for arch, src in ICON_SOURCES.items():
        icon_ids[arch] = dbc.field(src, "SpellIconID") if src in dbc.offset_by_id else 1
    print("\n-- buff icons: %s" % {a: icon_ids[a] for a in sorted(icon_ids)})
    buff_rows = []
    for i, b in enumerate(buffs):
        buff_rows.append(build_buff(schema, colmap, b, BUFF_BASE + i, icon_ids[b["archetype"]]))
    print("built %d buff aura rows (%d-%d)" % (len(buff_rows), BUFF_BASE, BUFF_BASE + len(buff_rows) - 1))

    # ── phase 4 data: CharTitles ─────────────────────────────────────────────
    ct_base, ct_carrier = load_effective_chartitles(storm)
    server_ct_path = os.path.join(SERVER_DBC_DIRS[0], "CharTitles.dbc")
    server_ct = open(server_ct_path, "rb").read()
    same = hashlib.sha256(ct_base).hexdigest() == hashlib.sha256(server_ct).hexdigest()
    print("\nCharTitles base: client carrier %s (%d bytes); server copy %s"
          % (ct_carrier, len(ct_base), "IDENTICAL" if same else "DIFFERS (using client copy)"))
    new_ct, title_alloc, ct_info = build_chartitles(ct_base, names)
    print("CharTitles: %s" % ct_info)
    print("allocated title rows ID %d-%d, bits %d-%d (< %d OK)"
          % (title_alloc[0][1], title_alloc[-1][1], title_alloc[0][2], title_alloc[-1][2],
             TITLE_BIT_LIMIT))

    # ── stage the new DBC binaries ───────────────────────────────────────────
    # Spell.dbc: append 210 rows to the (band-stripped) live copy
    tail = StringTail(dbc.sblock)
    recs = bytearray()
    for row in clone_rows + buff_rows:
        recs += pack_row(row, schema, tail)
    new_rc = dbc.rc + len(clone_rows) + len(buff_rows)
    new_ss = dbc.ss + len(tail.tail)
    new_spell = (struct.pack("<4s4I", b"WDBC", new_rc, 234, 936, new_ss)
                 + dbc.raw[20:20 + dbc.rc * dbc.rs] + bytes(recs)
                 + bytes(dbc.sblock) + bytes(tail.tail))
    spell_stage = os.path.join(STAGE_DIR, "Spell.dbc")
    with open(spell_stage, "wb") as f:
        f.write(new_spell)
    titles_stage = os.path.join(STAGE_DIR, "CharTitles.dbc")
    with open(titles_stage, "wb") as f:
        f.write(new_ct)
    print("\nstaged: %s (%d recs, %.1f MB), %s (%d bytes)"
          % (spell_stage, new_rc, len(new_spell) / 1048576, titles_stage, len(new_ct)))

    # verify staged Spell.dbc by re-parsing
    vdbc = ClientSpellDbc(open(spell_stage, "rb").read(), schema)
    assert vdbc.rc == new_rc
    spot = [GRANT_BASE, GRANT_BASE + 119, BUFF_BASE, BUFF_BASE + 45, BUFF_BASE + 89]
    print("staged Spell.dbc spot-decode:")
    for sid in spot:
        nm, sub, fam = vdbc.meta[sid]
        print("  %d -> %r %r (family %d)" % (sid, nm, sub, fam))
        assert nm, "spot-decode failed for %d" % sid
    # verify a clone kept its donor name and dropped its cost
    probe = vdbc.parse_full(GRANT_BASE)
    assert probe[colmap["ManaCost"]] == 0 and probe[colmap["PowerType"]] == 0
    # verify staged CharTitles by re-parsing
    vrows, _sb = chartitles_rows(open(titles_stage, "rb").read())
    got_titles = {nm: v[36] for v, nm in vrows}
    for n, row_id, bit in title_alloc:
        t = "%%s the %s" % n["display_name"]
        assert got_titles.get(t) == bit, "staged title mismatch: %r" % t
    print("staged CharTitles verified: %d rows, all 45 titles decode with correct bits"
          % len(vrows))

    # ── emit the SQL ─────────────────────────────────────────────────────────
    os.makedirs(os.path.dirname(OUT_SQL), exist_ok=True)
    sql_text = emit_sql(schema, clone_rows, buff_rows, grants, buffs, names,
                        title_alloc, grant_resolution, group_base)
    with open(OUT_SQL, "w", encoding="utf-8", newline="\n") as f:
        f.write(sql_text)
    n_tuples = sum(len(list(iter_tuples(sql_text, "spell_dbc"))) for _ in (1,))
    print("\nwrote %s (%d spell_dbc tuples, %d bytes)" % (OUT_SQL, n_tuples, len(sql_text)))
    assert n_tuples == 210, n_tuples

    # ── MPQ + server dbc deploy ──────────────────────────────────────────────
    assert_nothing_running()
    repack_patcht(storm, spell_stage, titles_stage)

    for d in SERVER_DBC_DIRS:
        ct_dst = os.path.join(d, "CharTitles.dbc")
        if os.path.exists(ct_dst) and not os.path.exists(ct_dst + ".pre_dualclass"):
            shutil.copy2(ct_dst, ct_dst + ".pre_dualclass")
        shutil.copy2(titles_stage, ct_dst)
        sp_dst = os.path.join(d, "Spell.dbc")
        if os.path.exists(sp_dst) and not os.path.exists(sp_dst + ".pre_dualclass"):
            shutil.copy2(sp_dst, sp_dst + ".pre_dualclass")
        shutil.copy2(spell_stage, sp_dst)
        # verify byte-identical
        for src, dst in ((titles_stage, ct_dst), (spell_stage, sp_dst)):
            assert (hashlib.sha256(open(src, "rb").read()).hexdigest()
                    == hashlib.sha256(open(dst, "rb").read()).hexdigest()), dst
        print("server dbc updated + verified: %s" % d)

    # ── final live verification ──────────────────────────────────────────────
    print("\n=== FINAL LIVE VERIFICATION ===")
    live_spell = storm.read_file(PATCH_T, SPELL_INTERNAL)
    ldbc = ClientSpellDbc(live_spell, schema)
    print("live patch-t Spell.dbc: %d records (expected %d)" % (ldbc.rc, new_rc))
    assert ldbc.rc == new_rc
    for sid in spot:
        print("  live %d -> %r" % (sid, ldbc.meta[sid][0]))
    live_ct = storm.read_file(PATCH_T, TITLES_INTERNAL)
    lrows, _ = chartitles_rows(live_ct)
    print("live patch-t CharTitles.dbc: %d rows; sample: %s"
          % (len(lrows), [(v[0], nm, v[36]) for v, nm in lrows[-2:]]))
    print("\nALL PHASES COMPLETE")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
