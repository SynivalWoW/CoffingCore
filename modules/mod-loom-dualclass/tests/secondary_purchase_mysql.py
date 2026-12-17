"""Exercise the production migrations and exact guarded INSERT on a fresh local MySQL named pipe."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import tempfile
import time
import uuid

# The 13-column shape created by rev_20261126_01 before 2026-12-07. The
# upgrade path must converge it without destroying duplicate ranks.
OLD_PURCHASE_SCHEMA = """
CREATE TABLE `loom_secondary_purchase` (
  `guid` INT UNSIGNED NOT NULL,
  `secondary_class` TINYINT UNSIGNED NOT NULL,
  `sequence_id` INT UNSIGNED NOT NULL,
  `build_id` INT UNSIGNED NOT NULL,
  `source_class` TINYINT UNSIGNED NOT NULL,
  `entry_id` INT UNSIGNED NOT NULL,
  `rank_no` TINYINT UNSIGNED NOT NULL,
  `spell_id` INT UNSIGNED NOT NULL,
  `tab_id` INT UNSIGNED NOT NULL,
  `choice_group` INT UNSIGNED NOT NULL,
  `tp_cost` INT UNSIGNED NOT NULL,
  `ae_cost` INT UNSIGNED NOT NULL,
  `te_cost` INT UNSIGNED NOT NULL,
  PRIMARY KEY (`guid`, `secondary_class`, `sequence_id`),
  UNIQUE KEY `uq_loom_secondary_owned_rank`
    (`guid`, `secondary_class`, `build_id`, `source_class`, `entry_id`, `rank_no`),
  CONSTRAINT `fk_loom_secondary_owned_parent` FOREIGN KEY (`guid`)
    REFERENCES `loom_dual_class` (`guid`) ON DELETE CASCADE,
  CHECK (`secondary_class` BETWEEN 1 AND 32 AND `source_class` BETWEEN 1 AND 32 AND `source_class` <> 10),
  CHECK ((`secondary_class` = 10 AND `build_id` = 0) OR `secondary_class` = `source_class`),
  CHECK (`sequence_id` > 0 AND `entry_id` > 0 AND `spell_id` > 0 AND `rank_no` BETWEEN 1 AND 5)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
"""


def run(bin_dir):
    root = Path(__file__).resolve().parents[3]
    sql_dir = root / "data/sql/updates/pending_db_characters"
    template = (Path(__file__).resolve().parents[1] / "src/LoomSecondaryPurchaseSQL.h").read_text()
    match = re.search(r'AppendRank = R"SQL\((.+?)\)SQL"', template, re.S)
    assert match, "AppendRank template missing"
    insert = match[1]
    assert insert.count("{}") == 18, "insert template placeholder count changed"
    mysql = str(bin_dir / "mysql.exe")
    mysqld = str(bin_dir / "mysqld.exe")
    pipe = "loom_test_" + uuid.uuid4().hex
    with tempfile.TemporaryDirectory(prefix="loom-secondary-db-") as tmp:
        opts = [mysqld, "--no-defaults", "--basedir=" + str(bin_dir.parent), "--datadir=" + tmp]
        subprocess.run(opts + ["--initialize-insecure"], check=True, capture_output=True)
        srv = subprocess.Popen(opts + ["--skip-networking", "--mysqlx=OFF", "--enable-named-pipe",
                                       "--socket=" + pipe], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        client = [mysql, "--no-defaults", "--protocol=PIPE", "--socket=" + pipe, "-uroot", "-N", "-B"]

        def query(sql, db="loom_test"):
            result = subprocess.run(client + ([db] if db else []), input=sql, text=True,
                                    capture_output=True, timeout=20)
            if result.returncode:
                raise RuntimeError(f"MySQL {result.returncode}: {result.stderr.strip() or result.stdout.strip()}")
            return result.stdout.strip()

        try:
            last_error = None
            for _ in range(150):
                if srv.poll() is not None:
                    raise RuntimeError("temporary MySQL server failed to start")
                try:
                    query("CREATE DATABASE loom_test", "")
                    break
                except RuntimeError as error:
                    last_error = error
                    time.sleep(.1)
            else:
                raise RuntimeError(f"temporary MySQL server did not accept a connection: {last_error}")

            for name in ("rev_20261116_03_loom_dual_class.sql", "rev_20261124_01_loom_secondary_talents.sql",
                         "rev_20261126_01_loom_secondary_purchases.sql",
                         "rev_20261204_02_loom_secondary_purchase_operation.sql"):
                query((sql_dir / name).read_text())
            # A fresh schema already carries both objects; replaying the upgrade
            # file must be a no-op rather than a duplicate-column failure.
            query((sql_dir / "rev_20261204_02_loom_secondary_purchase_operation.sql").read_text())
            query("INSERT INTO loom_dual_class VALUES (1,1,10,1)")

            def buy(seq, entry, rank=1, secondary=10, dual=1, spec=0, spec_rev=0, build=0,
                    operation=None, guid=1, primary=1, db="loom_test"):
                # The server binds operation_id as a parameter; this harness
                # interpolates, so the CHAR(32) literal must be quoted. One value
                # per line mirrors the template's 18 placeholders.
                values = (
                    seq,            # sequence_id
                    build,          # build_id
                    6,              # source_class
                    entry,          # entry_id
                    rank,           # rank_no
                    12000 + entry,  # spell_id
                    87,             # tab_id
                    0,              # choice_group
                    0,              # tp_cost
                    1,              # ae_cost
                    0,              # te_cost
                    "'" + (operation or uuid.uuid4().hex) + "'",  # operation_id
                    guid,           # d.guid
                    primary,        # d.primary_class
                    secondary,      # d.secondary_class
                    dual,           # d.revision
                    spec,           # s.spec_id
                    spec_rev,       # s.revision
                )
                return query(insert.format(*values), db)

            def count(db="loom_test"):
                return int(query("SELECT COUNT(*) FROM loom_secondary_purchase", db))

            def legacy_db(name, parent=None):
                query(f"CREATE DATABASE {name}", "")
                for script in ("rev_20261116_03_loom_dual_class.sql",
                               "rev_20261124_01_loom_secondary_talents.sql"):
                    query((sql_dir / script).read_text(), name)
                query(OLD_PURCHASE_SCHEMA, name)
                if parent:
                    query(f"INSERT INTO loom_dual_class VALUES {parent}", name)

            with ThreadPoolExecutor(2) as pool:
                list(pool.map(lambda entry: buy(1, entry), [111, 222]))
            assert count() == 1, "concurrent workers spent the last point twice"
            winner = int(query("SELECT entry_id FROM loom_secondary_purchase"))
            buy(2, winner)
            assert count() == 1, "rank replay charged twice"
            query("UPDATE loom_dual_class SET secondary_class=6, revision=2 WHERE guid=1")
            buy(2, 333)
            assert count() == 1, "stale pair purchased"
            query("INSERT INTO loom_secondary_talent_spec VALUES (1,6,81,1)")
            buy(1, 333, secondary=6, dual=2, spec=80, spec_rev=1, build=80)
            buy(1, 333, secondary=6, dual=2, spec=81, spec_rev=2, build=81)
            assert count() == 1, "stale specialization purchased"
            buy(1, 333, secondary=6, dual=2, spec=81, spec_rev=1, build=81)
            assert count() == 2, "fresh selection did not append its receipt"
            operation = uuid.uuid4().hex
            buy(2, 444, secondary=6, dual=2, spec=81, spec_rev=1, build=81, operation=operation)
            assert count() == 3, "operation id could not buy its first entry"
            buy(3, 555, secondary=6, dual=2, spec=81, spec_rev=1, build=81, operation=operation)
            assert count() == 3, "operation replay bought a different entry"
            query("UPDATE loom_dual_class SET secondary_class=0, revision=3 WHERE guid=1")
            assert count() == 3, "clear deleted purchased ranks"
            query("DELETE FROM loom_dual_class WHERE guid=1")
            assert count() == 0, "character deletion left ledger data"

            # Upgrade path: the 13-column base keyed ranks with build_id, so a
            # build change could replay an owned rank. The guarded alter must
            # add created_at, swap the rank key and bind the operation id.
            legacy_db("loom_upgrade", "(2,1,6,1)")
            query("INSERT INTO loom_secondary_purchase VALUES (2,6,1,0,6,777,1,12777,87,0,0,1,0)", "loom_upgrade")
            upgrade = (sql_dir / "rev_20261204_02_loom_secondary_purchase_operation.sql").read_text()
            query(upgrade, "loom_upgrade")
            assert query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='loom_upgrade' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND COLUMN_NAME IN ('operation_id','created_at')", "") == "2"
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase WHERE created_at IS NULL", "loom_upgrade") == "0"
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_upgrade' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_purchase_rank'", "") == "5"
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_upgrade' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_owned_rank'", "") == "0"
            buy(2, 777, secondary=6, build=12345, guid=2, db="loom_upgrade")
            assert count("loom_upgrade") == 1, "upgraded schema admitted a cross-build rank replay"
            operation = uuid.uuid4().hex
            buy(3, 888, secondary=6, guid=2, db="loom_upgrade", operation=operation)
            buy(4, 999, secondary=6, guid=2, db="loom_upgrade", operation=operation)
            assert count("loom_upgrade") == 2, "operation replay bought a different entry"

            # Duplicate ranks must survive: the alter keeps the old key, stays
            # replay-safe, then swaps once an operator removes the duplicate.
            legacy_db("loom_dupes", "(3,1,6,1)")
            query("INSERT INTO loom_secondary_purchase VALUES (3,6,1,0,6,777,1,12777,87,0,0,1,0)", "loom_dupes")
            query("INSERT INTO loom_secondary_purchase VALUES (3,6,2,12345,6,777,1,12777,87,0,0,1,0)", "loom_dupes")
            query(upgrade, "loom_dupes")
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase WHERE created_at IS NULL", "loom_dupes") == "0"
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_dupes' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_owned_rank'", "") == "6"
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_dupes' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_purchase_rank'", "") == "0"
            query(upgrade, "loom_dupes")
            assert count("loom_dupes") == 2, "replaying the upgrade changed duplicate rows"
            query("DELETE FROM loom_secondary_purchase WHERE sequence_id=2", "loom_dupes")
            query(upgrade, "loom_dupes")
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_dupes' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_purchase_rank'", "") == "5"
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_dupes' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_owned_rank'", "") == "0"

            # Both keys present: the alter must drop the stale build-scoped key
            # without touching the already-correct build-independent key.
            legacy_db("loom_both")
            query("ALTER TABLE loom_secondary_purchase ADD UNIQUE KEY `uq_loom_secondary_purchase_rank` "
                  "(`guid`,`secondary_class`,`source_class`,`entry_id`,`rank_no`)", "loom_both")
            query(upgrade, "loom_both")
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_both' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_purchase_rank'", "") == "5"
            assert query("SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='loom_both' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND INDEX_NAME='uq_loom_secondary_owned_rank'", "") == "0"
            assert query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='loom_both' "
                         "AND TABLE_NAME='loom_secondary_purchase' AND COLUMN_NAME='created_at'", "") == "1"
            print("MySQL: fresh concurrent/replay/stale/retention/cascade, guarded replay, backfill, upgraded "
                  "key swap, duplicate retention, both-key convergence and operation binding passed")
        finally:
            if srv.poll() is None:
                try:
                    query("SHUTDOWN", "")
                finally:
                    try:
                        srv.wait(timeout=20)
                    except subprocess.TimeoutExpired:
                        srv.terminate()
                        srv.wait()


if __name__ == "__main__":
    import sys
    run(Path(sys.argv[1]))
