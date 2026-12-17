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
    elif not result.returncode or f"SQLSTATE={state}" not in result.stdout:
        raise AssertionError(f"expected {state} for {sql[:60]}, got {result.stdout}")
    return result.stdout.strip()


def literal(value):
    return "'" + value.replace("'", "''") + "'" if value else "NULL"


def begin(digest, *, interrupt=False, count=9, date="20440229"):
    name = "synthetic-interrupt" if interrupt else "synthetic-fixture"
    result = clp(f"CALL chaddr.begin_import('{digest}','{digest}','{name}',"
                 f"'{date}','000007',{count},?,?)")
    values = re.findall(r"Parameter Value\s*:\s*(\S+)", result)
    return int(values[0]), values[1]


def current():
    return clp("SELECT COALESCE(edition_id,-1) FROM chaddr.publication WHERE slot=1")


def transaction_visibility(writer):
    # The reader uses an independent CLP connection. Kill only the child
    # executable this test created, after it confirms its INSERT succeeded.
    clp("SET CURRENT LOCK TIMEOUT 5")
    for action in ["rollback", "kill", "commit"]:
        digest = hashlib.sha256(uuid.uuid4().bytes).hexdigest()
        attempt, _ = begin(digest, interrupt=True)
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
    raw = b"00;20440229;000007\r\n"
    sink = io.BytesIO()
    with zipfile.ZipFile(sink, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr(member, raw)
    archive_bytes = sink.getvalue()
    digest = hashlib.sha256(archive_bytes).hexdigest()
    member_digest = hashlib.sha256(raw).hexdigest()
    result = clp(f"CALL chaddr.begin_import('{digest}','{member_digest}','{member}',"
                 "'20440229','000007',1,?,?)")
    attempt = int(re.findall(r"Parameter Value\s*:\s*(\S+)", result)[0])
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
    clp(f"CALL chaddr.fail_import({attempt},'completed synthetic provenance test')")
    print("New archive acquisition recorded once, mismatched name and digest rejected")

def bulk_lease():
    old = current()
    attempts = [begin(hashlib.sha256(uuid.uuid4().bytes).hexdigest())[0] for _ in range(2)]
    def claim(attempt, state=None, version=7):
        clp(f"CALL chaddr.record_import_build({attempt},'0.1.0',{version})", state=state)
    try:
        claim(attempts[0], "75021", version=6)
        claim(attempts[0])
        claim(attempts[0])
        claim(attempts[1], "23505")
        clp(f"CALL chaddr.fail_import({attempts[0]},'synthetic lease recovery')")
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
    if len(sys.argv) != 1:
        raise RuntimeError("usage: test-live.py [--bulk-lease | --provenance | --transactions ./transaction_writer]")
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
    a, b, bad, repeated, unknown = [begin(d, count=10 if i == 0 else 9, date=date)[0] for i, d in enumerate(digests)]

    def insert(attempt, index, *, broken=False, unknown_code=False, position=None, state=None, autocommit=True):
        tag, *values = fixture[index].split(";")
        if unknown_code:
            values[2] = "99"  # Width-valid, undocumented postal locality category.
        if broken:
            values[1] = "99999"  # Building refers to a non-existent street.
        return clp(f"INSERT INTO chaddr.r{tag} (attempt_id,record_no,{','.join(fields[tag])}) "
                   f"VALUES ({attempt},{position or (index+1)},{','.join(map(literal,values))})",
                   state=state, autocommit=autocommit)

    insert(a, 0, autocommit=False)
    if clp(f"SELECT COUNT(*) FROM chaddr.r00 WHERE attempt_id={a}", autocommit=False) != "1":
        raise AssertionError("writer could not see tentative insert")
    clp("ROLLBACK")
    if clp(f"SELECT COUNT(*) FROM chaddr.r00 WHERE attempt_id={a}") != "0":
        raise AssertionError("rolled back row survived")
    for i in range(len(fixture)):
        insert(a, i)
        insert(b, i)
        insert(bad, i, broken=(i == 6))
        insert(repeated, i, position=(8 if i == 8 else None))
        insert(unknown, i, unknown_code=(i == 1))
    # A distinct source identity can share the same visible house designation.
    clp("INSERT INTO chaddr.r06(attempt_id,record_no,hauskey,strid,hnr,hnra,hnr_coff,ganzfach) "
        f"VALUES ({a},10,'52','31','7','b','J','N')")
    insert(a, 1, state="23505")
    clp(f"CALL chaddr.publish({bad})", state="75015")
    clp(f"CALL chaddr.fail_import({bad},'synthetic invalid parent')")
    clp(f"CALL chaddr.publish({repeated})", state="75017")
    clp(f"CALL chaddr.fail_import({repeated},'synthetic duplicate source position')")
    clp(f"CALL chaddr.publish({unknown})", state="75018")
    clp(f"CALL chaddr.fail_import({unknown},'synthetic unknown classification')")
    if current() != old:
        raise AssertionError("failed publication changed current edition")
    clp(f"CALL chaddr.publish({a})")
    if current() != str(a) or begin(digests[0], count=10, date=date) != (a, "PUBLISHED"):
        raise AssertionError("publication identity or replay mismatch")
    insert(a, 0, state="75003")
    clp(f"CALL chaddr.publish({b})", state="75016")
    clp(f"CALL chaddr.fail_import({b},'synthetic stale publisher')")
    if current() != str(a):
        raise AssertionError("stale publisher changed current edition")
    clp("CONNECT RESET")
    print(f"CHADDRT synthetic publication {a}, stale attempt {b}, broken attempt {bad}: passed")


if __name__ == "__main__":
    os.environ.update(DB2INSTANCE="db2inst1", DB2CODEPAGE="1208", LC_ALL="C.UTF-8")
    os.environ["PATH"] = "/opt/ibm/db2/V12.1/bin:" + os.environ["PATH"]
    run()
