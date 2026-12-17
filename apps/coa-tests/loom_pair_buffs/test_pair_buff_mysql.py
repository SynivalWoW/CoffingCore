import argparse
import os
import re
import subprocess
import tempfile
import time
import uuid
from pathlib import Path

FIRST_ID = 129247
LAST_ID = 129277
MASK_TOTAL = sum(range(1, 32))
STATS = ("Strength", "Agility", "Stamina", "Intellect", "Spirit")


def description(mask):
    names = [STATS[i] for i in range(5) if mask & (1 << i)]
    if len(names) == 5:
        return "Increases all primary stats by 5%."
    if len(names) == 1:
        return f"Increases {names[0]} by 5%."
    if len(names) == 2:
        return f"Increases {names[0]} and {names[1]} by 5%."
    return "Increases " + ", ".join(names[:-1]) + " and " + names[-1] + " by 5%."


def run_checked(argv, **kwargs):
    try:
        return subprocess.run(argv, check=True, capture_output=True, text=True, **kwargs)
    except subprocess.CalledProcessError as error:
        detail = (error.stderr or error.stdout or "").strip()
        raise RuntimeError("command failed: %s\n%s" % (" ".join(map(str, argv)), detail)) from error


def mysql(client, sql, database=None, timeout=120):
    argv = client + (["loom_pair_test"] if database else [])
    result = subprocess.run(argv, input=sql, capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        detail = (result.stderr or result.stdout or "").strip()
        raise RuntimeError("mysql failed with exit %d:\n%s\nSQL:\n%s" %
                           (result.returncode, detail, sql[:4000]))
    return result.stdout.strip()


def scalar(client, sql):
    rows = mysql(client, sql, database=True).splitlines()
    if len(rows) != 1:
        raise AssertionError("expected one verification row, got %r" % rows)
    return [cell.strip() for cell in rows[0].split("\t")]


def schema_text(root):
    base = (root / "data/sql/base/db_world/spell_dbc.sql").read_text(encoding="utf-8")
    start = base.index("DROP TABLE IF EXISTS `spell_dbc`;")
    engine = base.index(") ENGINE=InnoDB", start)
    end = base.index(";", engine) + 1
    return base[start:end]


def verify(root, client):
    for relative in ("src/server/game/Spells/PairStatMask.h",
                     "modules/mod-loom-dualclass/src/LoomPairNames.h"):
        header = (root / relative).read_text(encoding="utf-8")
        assert re.search(r"FirstSpell = %d" % FIRST_ID, header), relative
        assert re.search(r"LastSpell = %d" % LAST_ID, header), relative
    generator = (root / "apps/coa-dbc/generate_loom_pair_buffs.py").read_text(encoding="utf-8")
    assert re.search(r"FIRST_SPELL = %d" % FIRST_ID, generator)
    assert re.search(r"MASK_COUNT = %d" % (LAST_ID - FIRST_ID + 1), generator)
    builder = (root / "modules/mod-loom/client/build_loom_patch.py").read_text(encoding="utf-8")
    assert "range(%d, %d)" % (FIRST_ID, LAST_ID + 1) in builder
    pair_sql = (root / "data/sql/updates/pending_db_world/rev_20261204_04_loom_pair_buffs.sql").read_text(
        encoding="utf-8")
    mysql(client, schema_text(root), database=True)
    mysql(client, pair_sql, database=True)

    count, first, last, distinct_ids = scalar(
        client, "SELECT COUNT(*),MIN(ID),MAX(ID),COUNT(DISTINCT ID) FROM spell_dbc")
    assert (count, first, last, distinct_ids) == ("31", str(FIRST_ID), str(LAST_ID), "31"), \
        "unexpected row envelope: %r" % ((count, first, last, distinct_ids),)

    masks, mask_min, mask_max, mask_sum = scalar(
        client, "SELECT COUNT(DISTINCT EffectMiscValue_1),MIN(EffectMiscValue_1),"
                "MAX(EffectMiscValue_1),SUM(EffectMiscValue_1) FROM spell_dbc")
    assert (masks, mask_min, mask_max, mask_sum) == ("31", "1", "31", str(MASK_TOTAL)), \
        "masks are not the full 1..31 enumeration: %r" % ((masks, mask_min, mask_max, mask_sum),)

    shape = scalar(
        client, f"SELECT COUNT(*) FROM spell_dbc WHERE ID BETWEEN {FIRST_ID} AND {LAST_ID} "
                "AND ID=129246+EffectMiscValue_1 AND Effect_1=6 AND EffectAura_1=137 "
                "AND EffectBasePoints_1=4 AND DurationIndex=21 AND SpellIconID=1800 "
                "AND Name_Lang_enUS='Duality of the Pair' "
                "AND AuraDescription_Lang_enUS LIKE 'Increases % by 5%.'")[0]
    assert shape == "31", "generated spell shape is incomplete: %s rows" % shape

    rows = mysql(
        client, "SELECT ID,EffectMiscValue_1,Name_Lang_enUS,Description_Lang_enUS,"
                "AuraDescription_Lang_enUS FROM spell_dbc ORDER BY ID", database=True).splitlines()
    assert len(rows) == 31, "expected 31 detail rows, got %d" % len(rows)
    for expected_mask, line in enumerate(rows, 1):
        fields = line.split("\t")
        assert len(fields) == 5, "malformed detail row: %r" % line
        spell_id, mask, name, description_text, aura_text = fields
        expected_description = description(expected_mask)
        assert int(spell_id) == FIRST_ID + expected_mask - 1, "spell id and mask order diverged: %r" % line
        assert int(mask) == expected_mask, "mask enumeration diverged: %r" % line
        assert name == "Duality of the Pair", "unexpected spell name: %r" % line
        assert description_text == expected_description, "description does not match mask %d: %r" % (
            expected_mask, line)
        assert aura_text == expected_description, "aura description does not match mask %d: %r" % (
            expected_mask, line)

    mysql(client, pair_sql, database=True)
    assert scalar(client, "SELECT COUNT(*) FROM spell_dbc")[0] == "31", \
        "reapplying the migration duplicated rows"
    print("MySQL pair-buff fixture: 31 rows, masks 1..31, shape and replay verified")


def main():
    parser = argparse.ArgumentParser(description="Verify pair-buff SQL on a disposable MySQL instance")
    parser.add_argument("--mysql-bin", type=Path, required=True)
    args = parser.parse_args()
    bin_dir = args.mysql_bin
    mysql_exe = str(bin_dir / ("mysql.exe" if os.name == "nt" else "mysql"))
    mysqld_exe = str(bin_dir / ("mysqld.exe" if os.name == "nt" else "mysqld"))
    for executable in (mysql_exe, mysqld_exe):
        if not Path(executable).is_file():
            parser.error("missing MySQL executable: " + executable)

    root = Path(__file__).resolve().parents[3]
    pipe = "loom_pair_" + uuid.uuid4().hex
    with tempfile.TemporaryDirectory(prefix="loom-pair-db-") as tmp:
        log = Path(tmp) / "mysqld.log"
        base = [mysqld_exe, "--no-defaults", "--basedir=" + str(bin_dir.parent), "--datadir=" + tmp]
        run_checked(base + ["--initialize-insecure", "--log-error=" + str(log)], timeout=180)
        server = subprocess.Popen(
            base + ["--skip-networking", "--mysqlx=OFF", "--enable-named-pipe",
                    "--socket=" + pipe, "--log-error=" + str(log)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        client = [mysql_exe, "--no-defaults", "--protocol=PIPE", "--socket=" + pipe,
                  "-uroot", "-N", "-B"]
        try:
            for _ in range(150):
                if server.poll() is not None:
                    raise RuntimeError("temporary MySQL server exited early:\n" +
                                       log.read_text(encoding="utf-8", errors="replace"))
                try:
                    mysql(client, "CREATE DATABASE loom_pair_test")
                    break
                except subprocess.TimeoutExpired:
                    raise
                except RuntimeError:
                    time.sleep(0.1)
            else:
                raise RuntimeError("temporary MySQL server did not accept named-pipe connections:\n" +
                                   log.read_text(encoding="utf-8", errors="replace"))
            verify(root, client)
        finally:
            if server.poll() is None:
                try:
                    mysql(client, "SHUTDOWN", timeout=30)
                except Exception:
                    pass
                try:
                    server.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    server.terminate()
                    server.wait(timeout=30)


if __name__ == "__main__":
    main()
