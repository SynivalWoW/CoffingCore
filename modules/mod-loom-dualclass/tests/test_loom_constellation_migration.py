"""Run the production Hero migration against a fresh disposable MySQL schema."""

import argparse
import os
from pathlib import Path
import subprocess
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[3]
SQL = ROOT / "data/sql/updates/pending_db_characters"


def run(mysql_bin):
    mysql_bin = Path(mysql_bin)
    mysql = str(mysql_bin / "mysql.exe")
    mysqld = str(mysql_bin / "mysqld.exe")
    if not Path(mysql).is_file() or not Path(mysqld).is_file():
        print("Loom Hero migration: skipped; MySQL binaries not supplied")
        return
    pipe = "loom_hero_" + uuid.uuid4().hex
    with tempfile.TemporaryDirectory(prefix="loom-hero-db-") as tmp:
        opts = [mysqld, "--no-defaults", "--basedir=" + str(mysql_bin.parent), "--datadir=" + tmp]
        subprocess.run(opts + ["--initialize-insecure"], check=True, capture_output=True)
        server = subprocess.Popen(opts + ["--skip-networking", "--mysqlx=OFF", "--enable-named-pipe",
                                          "--socket=" + pipe], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        client = [mysql, "--no-defaults", "--protocol=PIPE", "--socket=" + pipe, "-uroot", "-N", "-B"]

        def query(sql, database="loom_hero"):
            result = subprocess.run(client + ([database] if database else []), input=sql, text=True,
                                    capture_output=True, timeout=20)
            if result.returncode:
                raise RuntimeError(result.stderr.strip() or result.stdout.strip())
            return result.stdout.strip()

        try:
            last = None
            for _ in range(150):
                if server.poll() is not None:
                    raise RuntimeError("temporary MySQL server failed to start")
                try:
                    query("CREATE DATABASE loom_hero", "")
                    break
                except RuntimeError as error:
                    last = error
                    time.sleep(.1)
            else:
                raise RuntimeError(f"temporary MySQL server did not accept a connection: {last}")
            for name in ("rev_20261106_01_loom_progress_wallet.sql",
                         "rev_20261107_02_loom_wallet_receipt_guard.sql",
                         "rev_20261116_03_loom_dual_class.sql", "rev_20261124_01_loom_secondary_talents.sql",
                         "rev_20261126_01_loom_secondary_purchases.sql",
                         "rev_20261204_02_loom_secondary_purchase_operation.sql"):
                query((SQL / name).read_text())
            query("""
INSERT INTO loom_dual_class VALUES
 (1,1,6,2),(2,10,3,4),(3,5,10,1);
INSERT INTO loom_secondary_talent_spec VALUES
 (1,6,81,2),(2,3,7,4);
INSERT INTO loom_secondary_purchase
 (guid,secondary_class,sequence_id,build_id,source_class,entry_id,rank_no,spell_id,tab_id,
  choice_group,tp_cost,ae_cost,te_cost,operation_id)
VALUES
 (1,10,1,0,3,403,1,1403,87,0,0,1,0,REPEAT('8',32)),
 (1,10,2,0,6,402,1,1499,87,0,0,1,0,REPEAT('c',32)),
 (1,6,1,80,6,400,1,1400,87,0,0,1,0,REPEAT('1',32)),
 (1,6,2,0,6,401,1,1401,87,0,0,1,0,REPEAT('2',32)),
 (1,6,3,0,6,402,1,1402,87,0,0,1,0,REPEAT('d',32)),
 (2,3,1,9,3,402,1,1402,87,0,0,1,0,REPEAT('3',32)),
 (2,3,2,7,3,405,1,1405,87,0,0,1,0,REPEAT('6',32)),
 (3,10,1,7,5,403,1,1403,87,0,0,1,0,REPEAT('4',32));
INSERT INTO loom_progress_wallet (scope, owner, earned_xp, spent_xp) VALUES
 (0,1,1000,0),(0,2,0,0),(1,5,7000,300);
""")
            hero_progress = (SQL / "rev_20261210_01_loom_hero_progress.sql").read_text()
            query(hero_progress)
            assert query("SELECT GROUP_CONCAT(CONCAT(guid,':',earned_xp,':',spent_xp) ORDER BY guid) "
                         "FROM loom_hero_progress") == "1:1000:0,2:0:0"
            query(hero_progress)
            assert query("SELECT GROUP_CONCAT(CONCAT(guid,':',earned_xp,':',spent_xp) ORDER BY guid) "
                         "FROM loom_hero_progress") == "1:1000:0,2:0:0"
            migration = (SQL / "rev_20261208_01_loom_hero_constellation.sql").read_text()
            query(migration)
            assert query("SELECT GROUP_CONCAT(CONCAT(guid,':',secondary_class,':',revision) ORDER BY guid) "
                         "FROM loom_dual_class") == "1:10:3,2:3:4,3:10:1"
            assert query("SELECT GROUP_CONCAT(CONCAT(guid,':',secondary_class,':',spec_id,':',revision) "
                         "ORDER BY guid) FROM loom_secondary_talent_spec") == "1:10:81:2,2:3:7:4"
            assert query("SELECT GROUP_CONCAT(CONCAT(guid,':',secondary_class,':',build_id,':',entry_id) "
                         "ORDER BY guid,sequence_id) FROM loom_secondary_purchase") == \
                "1:10:0:403,1:10:0:402,1:10:0:400,1:10:0:401,2:3:9:402,2:3:7:405,3:10:0:403"
            assert query("SELECT GROUP_CONCAT(CONCAT(secondary_class,':',spell_id) ORDER BY secondary_class) "
                         "FROM loom_secondary_purchase WHERE guid=1 AND entry_id=402") == "10:1499"
            query(migration)
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase") == "7"
            assert query("SELECT GROUP_CONCAT(CONCAT(guid,':',secondary_class,':',revision) ORDER BY guid) "
                         "FROM loom_dual_class") == "1:10:3,2:3:4,3:10:1"
            import re
            sql_header = (ROOT / "modules/mod-loom-dualclass/src/LoomSecondaryPurchaseSQL.h").read_text()
            hero_insert = re.search(r'AppendHeroRank = R"SQL\((.*?)\)SQL"', sql_header, re.S)[1]
            assert hero_insert.count("{}") == 19
            assert "actor_guid={}" in hero_insert and "scope=0" in hero_insert and "purpose={}" in hero_insert
            assert "ON DUPLICATE KEY" not in hero_insert.upper()
            assert 'HeroPurchasePurpose = "hero.purchase"' in sql_header

            def hero_insert_fails(sql):
                try:
                    query(sql)
                except RuntimeError:
                    return
                raise AssertionError("Hero insert must fail instead of silently committing")
            query("CREATE TABLE loom_progress_debit (operation_id VARCHAR(32) PRIMARY KEY, "
                  "actor_guid INT, scope TINYINT, owner BIGINT, amount BIGINT, purpose VARCHAR(64))")
            db_source = (ROOT / "src/server/database/Database/Implementation/CharacterDatabase.cpp").read_text()
            def prepared(name):
                pattern = r'PrepareStatement\(' + name + r',\s*((?:"(?:[^"\\]|\\.)*"\s*)+),\s*CONNECTION_'
                found = re.search(pattern, db_source, re.S)
                assert found, name
                return "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', found[1]))
            def bind(sql, values):
                for value in values:
                    literal = ("'" + value + "'") if isinstance(value, str) else str(value)
                    sql = sql.replace("?", literal, 1)
                return sql
            debit_update = prepared("CHAR_UPD_LOOM_HERO_DEBIT")
            debit_receipt = prepared("CHAR_INS_LOOM_HERO_DEBIT")
            assert prepared("CHAR_DEL_LOOM_HERO_PROGRESS") == "DELETE FROM loom_hero_progress WHERE guid = ?"
            dual_source = (ROOT / "modules/mod-loom-dualclass/src/LoomDualClass.cpp").read_text()
            assert "CHAR_DEL_LOOM_HERO_PROGRESS" in dual_source
            query(bind(debit_update, [100, "a" * 32, 1, 100]))
            query(bind(debit_receipt, ["a" * 32, 1, 1, 100, "hero.purchase", 1, "a" * 32]))
            assert query("SELECT CONCAT(earned_xp,':',spent_xp) FROM loom_hero_progress WHERE guid=1") == "1000:100"
            assert query("SELECT purpose FROM loom_progress_debit WHERE operation_id=REPEAT('a',32)") == "hero.purchase"
            query(bind(debit_update, [1, "b" * 32, 1, 1]))
            query(bind(debit_receipt, ["b" * 32, 1, 1, 1, "hero.purchase", 1, "b" * 32]))
            assert query("SELECT spent_xp FROM loom_hero_progress WHERE guid=1") == "100"
            assert query("SELECT COUNT(*) FROM loom_progress_debit WHERE operation_id=REPEAT('b',32)") == "0"
            query("INSERT INTO loom_progress_debit VALUES (REPEAT('5',32),1,0,1,1,'hero.purchase')")
            query(hero_insert.format(5, 0, 6, 404, 1, 1404, 0, 0, 0, 0, 0,
                                     "'" + "5" * 32 + "'", 1, 1, 10, 3, "5" * 32, 1, "'hero.purchase'"))
            assert query("SELECT CONCAT(secondary_class,':',build_id,':',entry_id,':',spell_id) "
                         "FROM loom_secondary_purchase WHERE guid=1 AND sequence_id=5") == "10:0:404:1404"
            # No receipt for this operation: the fallback row fails the table
            # checks and aborts the transaction instead of granting a node.
            hero_insert_fails(hero_insert.format(6, 0, 6, 405, 1, 1405, 0, 0, 0, 0, 0,
                                                 "'" + "7" * 32 + "'", 1, 1, 10, 3, "7" * 32, 1, "'hero.purchase'"))
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase WHERE guid=1 AND sequence_id=6") == "0"
            # A wallet purchase receipt must not fund a Hero rank.
            query("INSERT INTO loom_progress_debit VALUES (REPEAT('0',32),1,0,1,1,'secondary.purchase')")
            hero_insert_fails(hero_insert.format(7, 0, 6, 406, 1, 1406, 0, 0, 0, 0, 0,
                                                 "'" + "0" * 32 + "'", 1, 1, 10, 3, "0" * 32, 1, "'hero.purchase'"))
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase WHERE guid=1 AND sequence_id=7") == "0"
            # An account-scope receipt with the Hero purpose must also be refused.
            query("INSERT INTO loom_progress_debit VALUES (REPEAT('f',32),1,1,1,1,'hero.purchase')")
            hero_insert_fails(hero_insert.format(8, 0, 6, 408, 1, 1408, 0, 0, 0, 0, 0,
                                                 "'" + "f" * 32 + "'", 1, 1, 10, 3, "f" * 32, 1, "'hero.purchase'"))
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase WHERE guid=1 AND sequence_id=8") == "0"
            # A stale pair revision must fail rather than skip the insert and
            # leave the enclosing transaction with a paid receipt.
            query("INSERT INTO loom_progress_debit VALUES (REPEAT('ab',16),1,0,1,1,'hero.purchase')")
            hero_insert_fails(hero_insert.format(11, 0, 6, 409, 1, 1409, 0, 0, 0, 0, 0,
                                                 "'" + "ab" * 16 + "'", 1, 1, 10, 99, "ab" * 16, 1, "'hero.purchase'"))
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase WHERE guid=1 AND sequence_id=11") == "0"
            # A legacy rank with another spell must reject the insert so the
            # enclosing transaction rolls the debit back.
            query("INSERT INTO loom_secondary_purchase "
                  "(guid,secondary_class,sequence_id,build_id,source_class,entry_id,rank_no,spell_id,"
                  "tab_id,choice_group,tp_cost,ae_cost,te_cost,operation_id) VALUES "
                  "(1,10,9,0,6,407,1,1407,87,0,0,1,0,REPEAT('9',32))")
            query("INSERT INTO loom_progress_debit VALUES (REPEAT('e',32),1,0,1,1,'hero.purchase')")
            try:
                query(hero_insert.format(10, 0, 6, 407, 1, 1408, 0, 0, 0, 0, 0,
                                         "'" + "e" * 32 + "'", 1, 1, 10, 3, "e" * 32, 1, "'hero.purchase'"))
                raise AssertionError("legacy rank collision must fail the Hero insert")
            except RuntimeError as error:
                assert "Duplicate entry" in str(error), error
            assert query("SELECT CONCAT(sequence_id,':',spell_id) FROM loom_secondary_purchase "
                         "WHERE guid=1 AND source_class=6 AND entry_id=407") == "9:1407"
            assert query("SELECT COUNT(*) FROM loom_secondary_purchase WHERE guid=1 AND sequence_id=10") == "0"
            query("DELETE FROM loom_hero_progress WHERE guid=1")
            assert query("SELECT COUNT(*) FROM loom_hero_progress WHERE guid=1") == "0"
            print("Loom Hero migration: pair move, Hero row wins rank-key collision, atomic receipt accepted, missing/wallet/account receipt and stale revision refused")
        finally:
            if server.poll() is None:
                query("SHUTDOWN", "")
                server.wait(timeout=20)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--mysql-bin", type=Path, default=os.environ.get("COA_MYSQL_BIN"))
    args = parser.parse_args()
    if args.mysql_bin:
        run(args.mysql_bin)
    else:
        print("Loom Hero migration: skipped; set COA_MYSQL_BIN or pass --mysql-bin")
