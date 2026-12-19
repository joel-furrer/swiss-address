"""Run as chaddrw on Rocky against CHADDRT. Each run retains labeled synthetic attempts."""
import csv
from datetime import datetime, timedelta
import hashlib
import io
import os
from pathlib import Path
import re
import select
import subprocess
import sys
import uuid
import zipfile


def clp(sql, *, state=None, autocommit=True):
    argv = ["db2"] + ([] if autocommit else ["+c"]) + ["-x", sql]
    result = subprocess.run(argv, capture_output=True, text=True, timeout=60)
    if state is None:
        if result.returncode:
            raise RuntimeError(f"{sql[:60]}: {result.stdout} {result.stderr}")
    else:
        output = result.stdout + result.stderr
        # An exception from a triggered action can be wrapped by SQL0723N.
        nested = "SQL0723N" in output and f'SQLSTATE "{state}"' in output
        if not result.returncode or (f"SQLSTATE={state}" not in output and not nested):
            raise AssertionError(f"expected {state} for {sql[:60]}")
    return result.stdout.strip()


def literal(value):
    return "'" + value.replace("'", "''") + "'" if value else "NULL"


def begin(digest, *, interrupt=False, count=9, date="20440229"):
    name = "synthetic-interrupt" if interrupt else "synthetic-fixture"
    result = clp(f"CALL chaddr.begin_import('{digest}','{digest}','{name}',"
                 f"'{date}','000007',{count},?,?)")
    values = re.findall(r"Parameter Value\s*:\s*(\S+)", result)
    return int(values[0]), values[1]


def admit(attempt, digest):
    clp(f"CALL chaddr.record_import_build({attempt},'fixture',8)")
    register(attempt, digest)


def register(attempt, digest):
    clp(f"CALL chaddr.register_input({attempt},'{digest}','{digest}','synthetic.zip',256,512)")


def rejected(attempt, expected):
    # Exercise a caller which deliberately commits after a failed CALL.
    old = current()
    for autocommit in (True, False):
        clp(f"CALL chaddr.publish({attempt})", state=expected, autocommit=autocommit)
        if not autocommit:
            clp("COMMIT")
        if (current() != old or clp(f"SELECT COUNT(*) FROM chaddr.audit WHERE attempt_id={attempt}") != "0"
                or clp(f"SELECT state FROM chaddr.attempt WHERE attempt_id={attempt}") != "STAGING"):
            raise AssertionError("failed publication retained partial effects")


def current():
    return clp("SELECT COALESCE(edition_id,-1) FROM chaddr.publication WHERE slot=1")


def transaction_visibility(writer):
    # The reader uses an independent CLP connection. Kill only the child
    # executable this test created, after it confirms its INSERT succeeded.
    clp("SET CURRENT LOCK TIMEOUT 5")
    for action in ["rollback", "kill", "commit"]:
        digest = hashlib.sha256(uuid.uuid4().bytes).hexdigest()
        attempt, _ = begin(digest, interrupt=True)
        admit(attempt, digest)
        cmd = ["/lib64/ld-linux-x86-64.so.2", writer, str(attempt)]
        query = f"SELECT COUNT(*) FROM chaddr.r00 WHERE attempt_id={attempt}"
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as child:
            try:
                ready = select.select([child.stdout], [], [], 20)[0]
                if not ready or child.stdout.readline().strip() != "staged":
                    raise RuntimeError("child failed before confirming staged row")
                if clp(query) != "0":
                    raise AssertionError("reader saw an uncommitted row")
                if action == "kill":
                    # Publication takes share locks before validation. This session
                    # must time out while the other writer holds its INSERT lock.
                    clp(f"CALL chaddr.publish({attempt})", state="40001")
                    child.kill()
                else:
                    child.stdin.write(action + "\n")
                    child.stdin.flush()
                rc = child.wait(timeout=20)
                if rc != (-9 if action == "kill" else 0):
                    raise RuntimeError(f"unexpected child status {rc} for {action}")
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait(timeout=20)
        if clp(query) != ("1" if action == "commit" else "0"):
            raise AssertionError(f"unexpected row count after {action}")
        clp(f"CALL chaddr.fail_import({attempt},'synthetic {action}')")
    print("Separate reader confirmed commit, rollback and killed writer outcomes")

def input_provenance():
    # The unique member name yields distinct genuine archive bytes each run.
    member = f"fixture-{uuid.uuid4().hex}.csv"
    latest = clp("SELECT COALESCE(MAX(effective_date),'20440228') FROM chaddr.attempt WHERE state='PUBLISHED'")
    date = (datetime.strptime(latest, "%Y%m%d") + timedelta(days=1)).strftime("%Y%m%d")
    raw = f"00;{date};000007\r\n".encode("ascii")
    sink = io.BytesIO()
    with zipfile.ZipFile(sink, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr(member, raw)
    archive_bytes = sink.getvalue()
    digest = hashlib.sha256(archive_bytes).hexdigest()
    member_digest = hashlib.sha256(raw).hexdigest()
    result = clp(f"CALL chaddr.begin_import('{digest}','{member_digest}','{member}',"
                 f"'{date}','000007',1,?,?)")
    attempt = int(re.findall(r"Parameter Value\s*:\s*(\S+)", result)[0])
    clp(f"CALL chaddr.record_import_build({attempt},'fixture',8)")
    statement = f"CALL chaddr.register_input({attempt},'{digest}','{member_digest}'," \
                f"'synthetic.zip',{len(archive_bytes)},{len(raw)})"
    clp(statement)
    clp(statement)
    clp(statement.replace("synthetic.zip", "unexpected.zip"), state="75019")
    clp(statement.replace(digest, "0" * 64, 1), state="75019")
    if clp(f"SELECT COUNT(*) FROM chaddr.input_source WHERE attempt_id={attempt} "
           f"AND source_kind='LOCAL_FILE' AND source_name='synthetic.zip' "
           f"AND archive_bytes={len(archive_bytes)} AND member_bytes={len(raw)}") != "1":
        raise AssertionError("input evidence changed or is incomplete")
    clp(f"INSERT INTO chaddr.r00 VALUES ({attempt},1,'{date}','000007')")
    # A complete header and valid acquisition alone cannot form a directory.
    rejected(attempt, "75030")
    clp(f"CALL chaddr.fail_import({attempt},'completed synthetic provenance test')")
    print("New archive acquisition recorded once, mismatched name and digest rejected")

def bulk_lease():
    old = current()
    attempts = [begin(hashlib.sha256(uuid.uuid4().bytes).hexdigest())[0] for _ in range(2)]
    def claim(attempt, state=None, version=8):
        clp(f"CALL chaddr.record_import_build({attempt},'0.1.0',{version})", state=state)
    try:
        clp(f"CALL chaddr.record_import_build({attempts[0]},' ',8)", state="75021")
        clp(f"CALL chaddr.record_import_build({attempts[0]},NULL,8)", state="75021")
        clp(f"CALL chaddr.record_import_build({attempts[0]},'fixture',NULL)", state="75021")
        claim(attempts[0], "75021", version=6)
        claim(attempts[0], "75021", version=7)
        claim(attempts[0])
        # An identical build leaves the guarded UPDATE with zero rows on Db2.
        clp(f"CALL chaddr.record_import_build({attempts[0]},'0.1.0',8)", state="02000")
        if clp(f"SELECT COUNT(*) FROM chaddr.attempt a "
               f"WHERE a.attempt_id={attempts[0]} "
               "AND a.importer_version='0.1.0' AND a.import_schema=8") != "1":
            raise AssertionError("identical build replay changed the build")
        clp(f"CALL chaddr.record_import_build({attempts[0]},'different',8)", state="75021")
        claim(attempts[1], "23505")
        clp(f"CALL chaddr.fail_import({attempts[0]},'synthetic lease recovery')")
        clp(f"CALL chaddr.fail_import({attempts[0]},'synthetic lease recovery')")
        clp(f"CALL chaddr.fail_import({attempts[0]},'changed')", state="75012")
        clp("CALL chaddr.fail_import(NULL,'missing')", state="75012")
        clp(f"CALL chaddr.record_import_build({attempts[0]},'fixture',8)", state="75021", autocommit=False)
        clp("COMMIT")
        claim(attempts[1])
    finally:
        for attempt in attempts:
            if clp(f"SELECT state FROM chaddr.attempt WHERE attempt_id={attempt}") == "STAGING":
                clp(f"CALL chaddr.fail_import({attempt},'completed synthetic lease test')")
    assert current() == old
    print("Exclusive bulk lease, replay and release verified")


def run():
    if os.getuid() == 0:
        raise RuntimeError("run as dedicated chaddrw")
    if os.environ.get("DB2OPTIONS") or os.environ.get("DB2DBDFT"):
        raise RuntimeError("clear implicit CLP settings before the disposable rehearsal")
    clp("CONNECT TO CHADDRT")
    if clp("VALUES CURRENT SERVER") != "CHADDRT" or clp("VALUES CURRENT USER") != "CHADDRW":
        raise RuntimeError("unexpected database or user")
    if sys.argv[1:] == ["--bulk-lease"]:
        bulk_lease()
        clp("CONNECT RESET")
        return
    if sys.argv[1:] == ["--provenance"]:
        input_provenance()
        clp("CONNECT RESET")
        return
    if len(sys.argv) == 3 and sys.argv[1] == "--transactions":
        transaction_visibility(sys.argv[2])
        clp("CONNECT RESET")
        return
    fault_fixture = sys.argv[1:] == ["--fault-fixture"]
    aba = sys.argv[1:] == ["--aba"]
    if len(sys.argv) != 1 and not (fault_fixture or aba):
        raise RuntimeError("usage: test-live.py [--bulk-lease | --provenance | --fault-fixture | --aba | --transactions ./transaction_writer]")
    root = Path(__file__).resolve().parent.parent / "research/discovery"
    fields = {}
    for field in csv.DictReader((root / "dictionary.tsv").open(), delimiter="\t"):
        if field["field"] != "REC_ART":
            fields.setdefault(field["tag"], []).append(field["field"].replace("-", "_"))
    fixture = (root / "fixtures/sorting.utf8").read_text().splitlines()
    digests = [hashlib.sha256(uuid.uuid4().bytes).hexdigest() for _ in range(5)]
    latest = clp("SELECT COALESCE(MAX(effective_date),'20440228') FROM chaddr.attempt WHERE state='PUBLISHED'")
    date = (datetime.strptime(latest, "%Y%m%d") + timedelta(days=1)).strftime("%Y%m%d")
    fixture[0] = f"00;{date};000007"
    old = current()
    if aba and not re.fullmatch("[1-9][0-9]*", old):
        raise RuntimeError("ABA probe requires a populated clone with two retained editions")
    a, b, bad, repeated, unknown = [begin(d, count=10 if i == 0 else 9, date=date)[0] for i, d in enumerate(digests)]

    def insert(attempt, index, *, broken=False, unknown_code=False, position=None, state=None, autocommit=True):
        tag, *values = fixture[index].split(";")
        if unknown_code:
            values[2] = "99"  # Width-valid, undocumented postal locality category.
            values[-1] = ""  # PLZ_COFF would independently reject type 99 before classification.
        if broken:
            values[1] = "99999"  # Building refers to a non-existent street.
        return clp(f"INSERT INTO chaddr.r{tag} (attempt_id,record_no,{','.join(fields[tag])}) "
                   f"VALUES ({attempt},{position or (index+1)},{','.join(map(literal,values))})",
                   state=state, autocommit=autocommit)

    if fault_fixture or aba:
        for attempt in [b, bad, repeated, unknown]:
            clp(f"CALL chaddr.fail_import({attempt},'unused fault fixture')")
        if aba:
            # Deliberately split direct calls. Normal admission commits the
            # lease with the attempt and therefore has no such open interval.
            generation = int(clp(f"SELECT admitted_generation FROM chaddr.attempt WHERE attempt_id={a}"))
            print(f"Attempt {a} admitted at generation {generation}. Switch away and back, then enter continue.", flush=True)
            if not select.select([sys.stdin], [], [], 120)[0] or sys.stdin.readline().strip() != "continue":
                raise RuntimeError("ABA barrier timed out or aborted, reconcile the printed attempt")
            if current() != old or int(clp("SELECT generation FROM chaddr.publication")) != generation + 2:
                raise AssertionError("required selection round trip was not observed")
        admit(a, digests[0])
        for i in range(len(fixture)):
            insert(a, i)
        clp("INSERT INTO chaddr.r06(attempt_id,record_no,hauskey,strid,hnr,hnra,hnr_coff,ganzfach) "
            f"VALUES ({a},10,'52','31','7','b','J','N')")
        if aba:
            rejected(a, "75016")
            if int(clp("SELECT generation FROM chaddr.publication")) != generation + 2:
                raise AssertionError("stale automatic publication changed generation")
            clp(f"CALL chaddr.fail_import({a},'completed stale generation probe')")
            clp("CONNECT RESET")
            print("Stale publication refused after a verified selection round trip.")
            return
        clp("CONNECT RESET")
        print(f"Prepared synthetic attempt {a}. Retain the ID and reconcile after the owner fault drill.")
        return
    for missing in (1, 3, 4, 6, 8):
        digest = hashlib.sha256(uuid.uuid4().bytes).hexdigest()
        probe, _ = begin(digest, count=8, date=date)
        admit(probe, digest)
        for i in range(len(fixture)):
            if i != missing:
                insert(probe, i, position=i if i > missing else i+1)
        rejected(probe, "75030")
        clp(f"CALL chaddr.fail_import({probe},'missing R0{missing} control')")
    for column, value in [(1, "+11"), (1, " 11"), (7, "é" * 19), (4, "123"), (5, "0")]:
        digest = hashlib.sha256(uuid.uuid4().bytes).hexdigest()
        probe, _ = begin(digest, date=date)
        admit(probe, digest)
        original = fixture[1]
        values = original.split(";")
        values[column] = value
        fixture[1] = ";".join(values)
        for i in range(len(fixture)):
            insert(probe, i)
        fixture[1] = original
        rejected(probe, "75031")
        clp(f"CALL chaddr.fail_import({probe},'lexical control')")
    # Direct writer calls must not admit raw rows without the lease and receipt.
    insert(bad, 0, state="75003")
    rejected(bad, "75030")
    for index, attempt, expected in [(2, bad, "75015"), (3, repeated, "75017"), (4, unknown, "75018")]:
        clp(f"CALL chaddr.record_import_build({attempt},'fixture',8)")
        insert(attempt, 0, state="75003")
        rejected(attempt, "75030")
        register(attempt, digests[index])
        rejected(b, "75030")
        for i in range(len(fixture)):
            insert(attempt, i, broken=(attempt == bad and i == 6),
                   position=(8 if attempt == repeated and i == 8 else None),
                   unknown_code=(attempt == unknown and i == 1))
        rejected(attempt, expected)
        clp(f"CALL chaddr.fail_import({attempt},'synthetic rejection {expected}')")
    admit(a, digests[0])
    insert(a, 0, autocommit=False)
    if clp(f"SELECT COUNT(*) FROM chaddr.r00 WHERE attempt_id={a}", autocommit=False) != "1":
        raise AssertionError("writer could not see tentative insert")
    clp("ROLLBACK")
    if clp(f"SELECT COUNT(*) FROM chaddr.r00 WHERE attempt_id={a}") != "0":
        raise AssertionError("rolled back row survived")
    for i in range(len(fixture)):
        insert(a, i)
    # A distinct source identity can share the same visible house designation.
    clp("INSERT INTO chaddr.r06(attempt_id,record_no,hauskey,strid,hnr,hnra,hnr_coff,ganzfach) "
        f"VALUES ({a},10,'52','31','7','b','J','N')")
    insert(a, 1, state="23505")
    if current() != old:
        raise AssertionError("failed publication changed current edition")
    clp(f"CALL chaddr.publish({a})")
    if current() != str(a) or begin(digests[0], count=10, date=date) != (a, "PUBLISHED"):
        raise AssertionError("publication identity or replay mismatch")
    insert(a, 0, state="75003")
    clp(f"CALL chaddr.fail_import({a},'already closed')", state="75012")
    for member, name, version_date, code, count in [
            ("0"*64, "synthetic-fixture", date, "000007", 10),
            (digests[0], "renamed", date, "000007", 10),
            (digests[0], "synthetic-fixture", "20400101", "000007", 10),
            (digests[0], "synthetic-fixture", date, "000008", 10),
            (digests[0], "synthetic-fixture", date, "000007", 9)]:
        clp(f"CALL chaddr.begin_import('{digests[0]}','{member}','{name}',"
            f"'{version_date}','{code}',{count},?,?)", state="75029")
    admit(b, digests[1])
    for i in range(len(fixture)):
        insert(b, i)
    rejected(b, "75016")
    clp(f"CALL chaddr.fail_import({b},'synthetic stale publisher')")
    if current() != str(a):
        raise AssertionError("stale publisher changed current edition")
    clp("CONNECT RESET")
    print(f"CHADDRT synthetic publication {a}, stale attempt {b}, broken attempt {bad}: passed")


if __name__ == "__main__":
    os.environ.update(DB2INSTANCE="db2inst1", DB2CODEPAGE="1208", LC_ALL="C.UTF-8")
    os.environ["PATH"] = "/opt/ibm/db2/V12.1/bin:" + os.environ["PATH"]
    run()
