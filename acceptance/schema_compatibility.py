"""Private CHADDRT rehearsal. Changes committed ledger rows on a disposable clone."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
import re
from pathlib import Path
import subprocess
import time
from urllib.error import HTTPError
from urllib.request import build_opener, ProxyHandler

http = build_opener(ProxyHandler({}))


def api(port, path, status):
    try:
        response = http.open(f"http://127.0.0.1:{port}/api/v1/{path}", timeout=40)
    except HTTPError as error:
        response = error
    with response:
        if response.status != status:
            raise RuntimeError(f"{path}: expected HTTP {status}, received {response.status}")
        return json.load(response)


def sql(statement):
    result = subprocess.run(["db2", "-x", statement], capture_output=True, text=True, timeout=65)
    if result.returncode:
        raise RuntimeError(f"Db2 operation failed with status {result.returncode}; inspect test instance diagnostics")
    return result.stdout.strip()


def reader_holds_manifest(port):
    # The caller holds the publication lock on one CLP connection. A second
    # process owns its own CLP backend and probes the same X lock as migration.
    # Only the candidate request may hold the conflicting ledger lock.
    probe = r"""
set -eu
db2 connect to CHADDRT >/dev/null
trap 'db2 terminate >/dev/null' EXIT
target=$(db2 -x "VALUES RTRIM(CURRENT SERVER)||':'||RTRIM(SESSION_USER)")
[[ ${target//[[:space:]]/} == CHADDRT:CHADDRM ]]
db2 +c 'SET CURRENT LOCK TIMEOUT 1' >/dev/null
# Keep the connected shell as the CLP parent across the diagnostic redirection.
if output=$(exec db2 +c 'LOCK TABLE chaddr.schema_migration IN EXCLUSIVE MODE' 2>&1); then
    db2 rollback >/dev/null
    exit 0
fi
[[ $output == *SQL0911N* || $output == *SQL0913N* ]] || exit 2
exit 3
"""
    subprocess.run(["db2", "+c", "LOCK TABLE chaddr.publication IN EXCLUSIVE MODE"],
                   check=True, timeout=30, stdout=subprocess.DEVNULL)
    with ThreadPoolExecutor(max_workers=1) as requests:
        read = requests.submit(api, port, "ready", 200)
        try:
            for _ in range(4):
                rc = subprocess.run(["bash", "-c", probe], timeout=10).returncode
                if rc == 3 and not read.done():
                    break
                if rc or read.done():
                    raise AssertionError("Reader failed to hold the ledger during its edition query")
                time.sleep(0.1)
            else:
                raise AssertionError("Concurrent migration probe obtained the ledger throughout the read")
        finally:
            sql("ROLLBACK")
        if not read.result(timeout=40)["published"]:
            raise AssertionError("Concurrent test requires a published synthetic edition")


def mutation_refused(statement, state):
    try:
        refusal = subprocess.run(["db2", "+c", "-x", statement], capture_output=True, timeout=15)
        if not refusal.returncode or state not in refusal.stdout + refusal.stderr:
            raise AssertionError("unexpected mutation result on damaged directory")
    finally:
        sql("ROLLBACK")


def singleton(port):
    # Require a real 008 selection. Rewinding to zero used to match the
    # cutover exception even after the first generation had been committed.
    current = sql("SELECT generation,edition_id FROM chaddr.publication WHERE slot=1").split()
    if len(current) != 2 or not all(re.fullmatch("[1-9][0-9]*", v) for v in current):
        raise RuntimeError("singleton test needs a published 008 generation")
    generation, edition = current
    mutation_refused("DELETE FROM chaddr.publication WHERE slot=1", b"75028")
    for damaged in ("0", str(int(generation) + 1)):
        def replace(old, new):
            sql(f"UPDATE chaddr.publication SET generation={new} "
                f"WHERE slot=1 AND edition_id={edition} AND generation={old}")
            if sql("SELECT generation,edition_id FROM chaddr.publication").split() != [new, edition]:
                raise RuntimeError("unexpected concurrent selection, retain the isolated clone")
        replace(generation, damaged)
        try:
            api(port, "live", 200)
            api(port, "ready", 503)
            api(port, "edition", 503)
            mutation_refused("CALL chaddr.lock_directory()", b"75028")
        finally:
            replace(damaged, generation)
        api(port, "ready", 200)


def verify(port, schema, concurrent, check_singleton):
    folder = Path(__file__).resolve().parents[1] / "db/migrations"
    manifest = [(n, hashlib.sha256(p.read_bytes()).hexdigest())
                for n, p in enumerate(sorted(folder.glob("*.sql")), 1) if n <= schema]
    def check_manifests():
        tables = ["schema_migration"]
        if schema == 8:
            tables.append("expected_migration")
        for table in tables:
            rows = sql(f"SELECT version,sha256 FROM chaddr.{table} ORDER BY version")
            if [line.split() for line in rows.splitlines()] != [[str(n), h] for n, h in manifest]:
                raise RuntimeError(f"Unexpected {table} manifest, retain isolated clone for review")
    def ready():
        data = api(port, "ready", 200)
        if data.get("database") != "CHADDRT" or data.get("ready") is not True:
            raise RuntimeError("Candidate reader must identify CHADDRT")
    try:
        sql("CONNECT TO CHADDRT")
        if sql("VALUES RTRIM(CURRENT SERVER)||':'||RTRIM(SESSION_USER)") != "CHADDRT:CHADDRM":
            raise RuntimeError("Only the migration owner on disposable CHADDRT may run this rehearsal")
        check_manifests()
        ready()
        if check_singleton:
            singleton(port)
        version, digest = manifest[-1]
        faults = [
            (f"UPDATE chaddr.schema_migration SET sha256=REPEAT('0',64) WHERE version={version}",
             f"UPDATE chaddr.schema_migration SET sha256='{digest}' WHERE version={version} AND sha256=REPEAT('0',64)"),
            ("INSERT INTO chaddr.schema_migration(version,sha256) VALUES(9,REPEAT('1',64))",
             "DELETE FROM chaddr.schema_migration WHERE version=9 AND sha256=REPEAT('1',64)"),
        ]
        if schema == 8:
            # Change only the owner seal while the actual ledger is intact.
            faults.append((f"UPDATE chaddr.expected_migration SET sha256=REPEAT('0',64) "
                           f"WHERE version=8 AND sha256='{digest}'",
                           f"UPDATE chaddr.expected_migration SET sha256='{digest}' "
                           "WHERE version=8 AND sha256=REPEAT('0',64)"))
        for missing, checksum in (manifest[2], manifest[-1]):
            applied = sql(f"SELECT CHAR(applied_at) FROM chaddr.schema_migration WHERE version={missing}")
            if not re.fullmatch(r"[0-9.:-]+", applied):
                raise RuntimeError("Unexpected Db2 timestamp representation")
            faults.append((f"DELETE FROM chaddr.schema_migration WHERE version={missing}",
                           f"INSERT INTO chaddr.schema_migration VALUES ({missing},'{checksum}',TIMESTAMP('{applied}'))"))
        for change, undo in faults:
            sql(change)
            try:
                api(port, "live", 200)
                api(port, "ready", 503)
                api(port, "edition", 503)
                if schema == 8:
                    mutation_refused("CALL chaddr.lock_directory()", b"75021")
            finally:
                sql(undo)
            check_manifests()
            ready()
        # Hold an exclusive lock in this CLP session. A warm API pool must
        # respect its configured query deadline; admission resumes after rollback.
        subprocess.run(["db2", "+c", "LOCK TABLE chaddr.schema_migration IN EXCLUSIVE MODE"],
                       check=True, timeout=60, stdout=subprocess.DEVNULL)
        try:
            api(port, "ready", 503)
            api(port, "live", 200)
        finally:
            sql("ROLLBACK")
        ready()
        if concurrent:
            reader_holds_manifest(port)
    finally:
        subprocess.run(["db2", "TERMINATE"], check=True, timeout=30, stdout=subprocess.DEVNULL)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--disposable-database", required=True, choices=["CHADDRT"])
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--schema", type=int, required=True, choices=[6, 7, 8])
    parser.add_argument("--concurrent", action="store_true", help="exercise the ledger lock through a blocked edition read on a populated clone")
    parser.add_argument("--singleton", action="store_true", help="inject reversible generation faults on populated schema 008")
    args = parser.parse_args()
    if os.environ.get("DB2OPTIONS") or os.environ.get("DB2DBDFT") or not 0 < args.port < 65536:
        parser.error("Clear implicit CLP settings and supply the disposable API port")
    if args.singleton and args.schema != 8:
        parser.error("singleton test requires 008")
    verify(args.port, args.schema, args.concurrent, args.singleton)
