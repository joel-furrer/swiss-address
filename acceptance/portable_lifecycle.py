"""Rehearse guarded publication, writer loss and isolated restoration on disposable stores."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import json
import resource
import signal
from pathlib import Path
import sqlite3
import subprocess
import time

from portable import ROWS, archive, installation, verify_api


def catalogue(site):
    return json.loads(site.run("dataset", "list", "--config", site.owner))


def backup_restore(site, digest):
    # Compare a copy in *different* database state while the original is still available.
    backup = site.root / "backup"
    backup.touch(mode=0o600)
    restored = site.root / "restored.toml"
    reader = site.root / "restored-reader.toml"
    before = catalogue(site)
    begin = time.monotonic()
    if site.backend == "postgres":
        subprocess.run(["pg_dump", "-Fc", "-f", backup], env=site.env, check=True, timeout=60)
        copied = time.monotonic()
        site.create_database("restored")
        subprocess.run(["pg_restore", "--exit-on-error", "--single-transaction", "-d", "restored",
                        backup], env=site.env, check=True, timeout=60)
        site.check_restored_reader()
        restored.write_text(site.owner.read_text().replace("directory_test", "restored"))
        reader.write_text(site.reader.read_text().replace("directory_test", "restored"))
    else:
        with closing(sqlite3.connect(site.db)) as src, closing(sqlite3.connect(backup)) as dst:
            src.backup(dst)
        copied = time.monotonic()
        target = site.root / "restored.db"
        target.touch(mode=0o600)
        with closing(sqlite3.connect(backup)) as src, closing(sqlite3.connect(target)) as dst:
            src.backup(dst)
            assert dst.execute("PRAGMA integrity_check").fetchall() == [("ok",)]
            assert not dst.execute("PRAGMA foreign_key_check").fetchall()
        restored.write_text(site.owner.read_text().replace(str(site.db), str(target)))
        reader.write_text(site.reader.read_text().replace(str(site.db), str(target)))
    elapsed = time.monotonic() - copied
    site.run("migrate", "--config", restored)
    assert json.loads(site.run("dataset", "list", "--config", restored)) == before
    for entry in before["editions"]:
        site.run("dataset", "verify", entry["sha256"], "--config", restored)
    original = site.reader
    try:
        site.reader = reader
        with site.serve() as get:
            verify_api(get, digest)
    finally:
        site.reader = original
    print(f"{site.backend} backup {copied - begin:.3f}s, restore {elapsed:.3f}s, {backup.stat().st_size} bytes")


def interrupt(site, path):
    # Observe an actual write transaction before killing only our importer.
    process = subprocess.Popen([site.binary, "import", "--config", site.owner, "--archive", path],
                               env=site.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        deadline = time.monotonic() + 45
        while process.poll() is None and time.monotonic() < deadline:
            if site.backend == "postgres":
                if site.sql("SELECT 1 FROM pg_locks WHERE locktype='advisory' AND granted "
                            "AND classid=1937205619 AND objid=1"):
                    break
            else:
                with closing(sqlite3.connect(site.db, timeout=0)) as check:
                    try:
                        check.execute("BEGIN IMMEDIATE")
                        check.rollback()
                    except sqlite3.OperationalError as error:
                        if error.sqlite_errorcode == sqlite3.SQLITE_BUSY:
                            break
                        raise
            time.sleep(0.005)
        else:
            raise AssertionError("did not intercept a writer transaction")
    finally:
        process.kill()
        process.communicate(timeout=10)
    assert process.returncode < 0


def sqlite_write_failure(site, path):
    # Cap only this child. A WAL write fails without filling the host volume.
    def limit_file():
        signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
        resource.setrlimit(resource.RLIMIT_FSIZE, (65536, 65536))

    # The 64 KiB cap also truncates the LLVM profile. Keep this deliberately
    # incomplete file inside the fixture and out of the merged profile set.
    env = site.env.copy()
    if "LLVM_PROFILE_FILE" in env:
        env["LLVM_PROFILE_FILE"] = str(site.root / "limited.profraw")
    result = subprocess.run([site.binary, "import", "--config", site.owner, "--archive", path],
                            env=env, capture_output=True, timeout=30, preexec_fn=limit_file)
    assert result.returncode > 0 and result.stderr
    with closing(sqlite3.connect(site.db)) as db:
        assert db.execute("PRAGMA integrity_check").fetchall() == [("ok",)]
        assert not db.execute("PRAGMA foreign_key_check").fetchall()


def migration_history(binary, backend):
    # Construct a real prefix using the immutable SQL. No released application
    # used 001/002, and a populated development store has no external receipts.
    from hashlib import sha256
    from tempfile import TemporaryDirectory
    from portable import Site, cluster

    source = Path(__file__).resolve().parents[1] / "crates/directory/src"
    for populated in (False, True):
        with TemporaryDirectory(prefix="prefix-") as tmp:
            site = Site(binary, backend, Path(tmp).resolve())
            with cluster(site):
                sql = ""
                for version, files in enumerate([
                    ["001_editions.sql", "schema/001_source.sql", "001_available.sql"],
                    ["002_directory_index.sql"],
                ], 1):
                    if not populated and version == 2:
                        break
                    migration = "".join((source / name).read_text() for name in files)
                    digest = sha256(migration.encode()).hexdigest()
                    sql += migration + f"INSERT INTO directory_migrations VALUES ({version},'{digest}');"
                if populated:
                    sql += ("INSERT INTO editions (attempt_id, archive_sha256, archive_bytes, source_name, "
                            "member_name, member_bytes, member_sha256, effective_date, edition_code, "
                            "expected_rows, importer_version) VALUES (1,'" + "a"*64 +
                            "',12,'old.zip','old.csv',2,'" + "b"*64 + "','20440229','000007',1,'old');")
                if backend == "postgres":
                    site.psql("CREATE SCHEMA swiss_address; SET search_path=swiss_address;" + sql,
                              user="directory_owner")
                else:
                    site.db.touch(mode=0o600)
                    with closing(sqlite3.connect(site.db)) as db:
                        db.execute("PRAGMA journal_mode=WAL")
                        db.executescript(sql)
                if not populated:
                    # Fail in 003 after 002 has created a view and advanced
                    # the ledger. Both changes must roll back together.
                    def fixture_sql(statement):
                        if backend == "postgres":
                            site.psql("SET search_path=swiss_address; " + statement, user="directory_owner")
                        else:
                            with closing(sqlite3.connect(site.db)) as db:
                                db.executescript(statement)

                    fixture_sql("CREATE TABLE publication_receipts (sentinel INTEGER);"
                                "INSERT INTO publication_receipts VALUES (17);")
                    site.run("migrate", "--config", site.owner, ok=False)
                    assert site.sql("SELECT version FROM directory_migrations") == [[1]]
                    assert site.sql("SELECT sentinel FROM publication_receipts") == [[17]]
                    views = ("SELECT viewname FROM pg_catalog.pg_views WHERE schemaname='swiss_address' "
                             "AND viewname='directory_index'" if backend == "postgres"
                             else "SELECT name FROM sqlite_schema WHERE name='directory_index'")
                    assert site.sql(views) == []
                    fixture_sql("DROP TABLE publication_receipts;")
                site.run("migrate", "--config", site.owner, ok=not populated)
                versions = site.sql("SELECT version FROM directory_migrations ORDER BY version")
                if populated:
                    assert versions == [[1], [2]]
                    assert site.sql("SELECT source_name FROM editions") == [["old.zip"]]
                else:
                    assert versions == [[1], [2], [3]]
                    site.run("migrate", "--config", site.owner)


def check(binary, backend):
    migration_history(binary, backend)
    with installation(binary, backend) as site:
        def load(path, ok=True):
            return site.run("import", "--config", site.owner, "--archive", path, ok=ok)

        def change(command, target, active, generation, ok=True):
            return site.run("dataset", command, target, "--config", site.owner, "--expect-active", active,
                            "--expect-generation", str(generation), *(["--apply"] if command == "prune" else []),
                            ok=ok)

        # Simulate storage damage only on this disposable copy.
        def corrupt(sql):
            if backend == "postgres":
                site.psql("SET search_path=swiss_address; " + sql)
            else:
                with closing(sqlite3.connect(site.db)) as db:
                    db.execute(sql)
                    db.commit()

        initial, update, last, interrupted = [site.root / f"{n}.zip" for n in range(4)]
        first = archive(initial)
        second = archive(update, ["00;20440301;000008", *ROWS[1:]])
        third = archive(last, ["00;20440302;000009", *ROWS[1:]])
        extra = [f"06;{n};03;1;;J;;" for n in range(1000, 51000)]
        candidate = archive(interrupted, ["00;20440303;000010", *ROWS[1:], *extra])
        load(initial)
        assert catalogue(site)["editions"][0]["schema_version"] == "3"
        if backend == "sqlite":
            sqlite_write_failure(site, interrupted)
            assert catalogue(site)["generation"] == 1
            with closing(sqlite3.connect(site.db)) as other:
                other.execute("BEGIN IMMEDIATE")
                short = site.root / "short.toml"
                short.write_text(site.owner.read_text() + "query_seconds=1\n")
                site.run("import", "--config", short, "--archive", update, ok=False)
                other.rollback()
            assert catalogue(site)["generation"] == 1
        with site.serve() as get:
            assert get("edition")["id"] == first
            with ThreadPoolExecutor(max_workers=2) as pool:
                calls = [pool.submit(load, update) for _ in range(2)]
                results = [json.loads(f.result(timeout=60)) for f in calls]
                assert sorted(r["replayed"] for r in results) == [False, True]
            assert catalogue(site)["generation"] == 2
            get("edition", 404, version=first)
            load(initial)
            assert get("edition")["id"] == second
            change("activate", first, second, 2)
            change("activate", second, first, 3)
            change("activate", first, second, 2, ok=False)
            change("activate", first, first, 4, ok=False)
            change("prune", first, second, 4, ok=False)
            change("prune", second, second, 4, ok=False)
            assert catalogue(site)["generation"] == 4
            change("activate", first, second, 4)
            backup_restore(site, first)
            load(last)
            assert get("edition")["id"] == third
            # Generation 5 reselected the first edition, so an existence
            # check alone cannot detect that the previous pointer was lost.
            corrupt("CREATE TABLE saved_event AS SELECT * FROM selections WHERE generation=5")
            corrupt("DELETE FROM selections WHERE generation=5")
            change("prune", first, third, 6, ok=False)
            site.run("dataset", "list", "--config", site.owner, ok=False)
            corrupt("INSERT INTO selections SELECT * FROM saved_event")
            corrupt("DROP TABLE saved_event")
            assert catalogue(site)["generation"] == 6
            if backend == "sqlite":
                # BIGINT has numeric affinity. A fractional key can move an
                # event without changing either the row count or the maximum.
                corrupt("UPDATE selections SET generation=3.5 WHERE generation=5")
                assert site.sql("PRAGMA integrity_check") == [["ok"]]
                change("prune", first, third, 6, ok=False)
                site.run("dataset", "list", "--config", site.owner, ok=False)
                corrupt("UPDATE selections SET generation=5 WHERE generation=3.5")
                assert catalogue(site)["generation"] == 6
            change("prune", first, third, 6, ok=False)
            change("prune", second, third, 6)
            change("prune", second, third, 6)
            change("activate", second, third, 6, ok=False)
            load(update, ok=False)
            assert not site.sql("SELECT attempt_id FROM r06 WHERE attempt_id=2")
            assert catalogue(site)["editions"][1]["state"] == "RETIRED"
            for date in ["20440228", "20440302"]:
                stale = site.root / (date + ".zip")
                archive(stale, [f"00;{date};000099", *ROWS[1:]])
                load(stale, ok=False)
            interrupt(site, interrupted)
            assert get("edition")["id"] == third and catalogue(site)["generation"] == 6
            assert len(catalogue(site)["editions"]) == 3
            observations = 0
            with ThreadPoolExecutor(max_workers=1) as pool:
                writer = pool.submit(load, interrupted)
                deadline = time.monotonic() + 60
                while not writer.done() and time.monotonic() < deadline:
                    result = get("search", postcode="2500")
                    edition = result["edition"]
                    assert (edition["id"], edition["records"]) in [
                        (third, len(ROWS)), (candidate, len(ROWS) + len(extra))]
                    assert len(result["addresses"]) == 20
                    observations += 1
                    time.sleep(0.005)
                writer.result(timeout=5)
            assert observations and get("edition")["id"] == candidate
            print(f"{backend} passed lifecycle and interruption, {observations} reads during update")
        with site.reader.open("a") as config:
            config.write("historical_reads=true\n")
        with site.serve() as get:
            assert get("edition", version=first)["id"] == first
            get("edition", 404, version=second)
        for field, value in [
            ("effective_date", "'19000101'"), ("member_bytes", "1"),
            ("source_name", "'other.zip'"), ("archive_sha256", "'" + "a"*64 + "'"),
        ]:
            corrupt(f"UPDATE editions SET {field}={value} WHERE attempt_id=1")
            target = value.strip("'") if field == "archive_sha256" else first
            site.run("dataset", "verify", target, "--config", site.owner, ok=False)
            change("activate", target, candidate, 7, ok=False)
            load(initial, ok=False)
            corrupt(f"UPDATE editions SET {field}=(SELECT {field} FROM publication_receipts "
                    "WHERE attempt_id=1) WHERE attempt_id=1")
            assert catalogue(site)["generation"] == 7
        # A damaged inactive edition must never silently disappear from the
        # inventory used to select verification and restore targets.
        for table, condition, columns in [
            ("source_audit", "rule='ROUTE_APLZ_DIFFERENT'", "rule,occurrences"),
            ("fingerprints", "family=0", "family,records,sha256"),
        ]:
            clause = f"FROM {table} WHERE attempt_id=1 AND {condition}"
            [saved] = site.sql(f"SELECT {columns} {clause}")
            corrupt(f"DELETE {clause}")
            site.run("dataset", "list", "--config", site.owner, ok=False)
            site.run("migrate", "--config", site.owner, ok=False)
            change("activate", third, candidate, 7, ok=False)
            # Only synthetic constants, numeric counts and hex digests.
            values = ",".join(repr(v) for v in saved)
            corrupt(f"INSERT INTO {table}(attempt_id,{columns}) VALUES(1,{values})")
            assert catalogue(site)["generation"] == 7
        corrupt("UPDATE editions SET member_bytes=1 WHERE attempt_id=4")
        with site.serve() as get:
            get("edition", 503)
        corrupt("UPDATE editions SET member_bytes=(SELECT member_bytes FROM publication_receipts "
                "WHERE attempt_id=4) WHERE attempt_id=4")
        corrupt("UPDATE r06 SET hnr='8' WHERE attempt_id=1 AND hauskey='001'")
        site.run("dataset", "verify", first, "--config", site.owner, ok=False)
        change("activate", first, candidate, 7, ok=False)
        assert catalogue(site)["generation"] == 7
        corrupt("UPDATE directory_migrations SET sha256='" + "f" * 64 + "'")
        site.run("doctor", "--config", site.reader, ok=False)
        site.run("migrate", "--config", site.owner, ok=False)
        load(initial, ok=False)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--backend", choices=("sqlite", "postgres"))
    args = parser.parse_args()
    if not __debug__:
        parser.error("run without Python optimization to enable assertions")
    for name in [args.backend] if args.backend else ["sqlite", "postgres"]:
        check(args.binary, name)
