"""Private, bounded CLP drills. Run only on separately authorized CHADDRT copies."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import select
import subprocess
import sys
import uuid


def sql(statement, *, timeout=30):
    result = subprocess.run(["db2", "+c", "-x", statement], capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError("Db2 statement failed, retain the disposable guest for inspection")
    return result.stdout.strip()


def barrier(message):
    print(message, flush=True)
    if not select.select([sys.stdin], [], [], 120)[0] or sys.stdin.readline().strip() != "continue":
        raise RuntimeError("barrier not acknowledged within 120 seconds")


def verify_owner(schema):
    paths = sorted((Path(__file__).resolve().parents[1] / "db/migrations").glob("*.sql"))
    expected = [[str(i), hashlib.sha256(path.read_bytes()).hexdigest()]
                for i, path in enumerate(paths[:schema], 1)]
    ledger = sql("SELECT version,sha256 FROM chaddr.schema_migration ORDER BY version")
    if len(expected) != schema or [row.split() for row in ledger.splitlines()] != expected:
        raise RuntimeError("unexpected migration ledger")
    if schema == 8:
        seal = sql("SELECT version,sha256 FROM chaddr.expected_migration ORDER BY version")
        if [row.split() for row in seal.splitlines()] != expected:
            raise RuntimeError("unexpected migration seal")
    sql("COMMIT")


def hold_gate(retire):
    # A third, passive fixture connection holds only this test table. Neither
    # actor needs an extra grant. The trigger runs after the manager's lease test.
    sql("CREATE TABLE chaddr.p8_barrier (k INTEGER NOT NULL PRIMARY KEY, marker INTEGER NOT NULL)")
    sql("INSERT INTO chaddr.p8_barrier VALUES (1,0)")
    event = "retired_at ON chaddr.attempt" if retire else "edition_id ON chaddr.publication"
    sql(f"""CREATE TRIGGER chaddr.p8_pause NO CASCADE BEFORE UPDATE OF {event}
        FOR EACH ROW BEGIN ATOMIC
            DECLARE observed INTEGER;
            SET observed=(SELECT marker FROM chaddr.p8_barrier WHERE k=1);
            IF observed<>0 THEN SIGNAL SQLSTATE '75998' SET MESSAGE_TEXT='unexpected barrier'; END IF;
        END""")
    sql("COMMIT")
    # Trigger SELECT ignores an explicit isolation clause (SQL20159W).
    # An X table lock blocks even a currently committed read of the marker.
    sql("LOCK TABLE chaddr.p8_barrier IN EXCLUSIVE MODE")
    barrier("Gate held. Release only after the claim result and recorded lock wait.")
    sql("ROLLBACK")
    barrier("After the manager finishes, remove just the test objects created by this run.")
    verify_target("CHADDRM")
    sql("DROP TRIGGER chaddr.p8_pause")
    sql("DROP TABLE chaddr.p8_barrier")
    sql("COMMIT")


def management(args):
    sql("SET CURRENT LOCK TIMEOUT 90")
    active = sql("SELECT archive_sha256 FROM chaddr.editions WHERE is_current=1")
    if active != args.active or args.target == active:
        raise RuntimeError("expected two distinct inspected selections")
    before = sql("SELECT COUNT(*) FROM chaddr.edition_change")
    retained = f"SELECT COUNT(*) FROM chaddr.editions WHERE archive_sha256='{args.target}'"
    if sql(retained) != "1":
        raise RuntimeError("target must be retained")
    action = "RETIRE" if args.retire else "ACTIVATE"
    sql(f"CALL chaddr.manage_edition('{action}','{args.target}','{active}')", timeout=110)
    selected = sql("SELECT archive_sha256 FROM chaddr.editions WHERE is_current=1")
    if selected != (active if args.retire else args.target) or sql(retained) != ("0" if args.retire else "1"):
        raise AssertionError("manager did not perform the requested operation")
    sql("ROLLBACK")
    if (sql(retained) != "1" or sql("SELECT COUNT(*) FROM chaddr.edition_change") != before
            or sql("SELECT archive_sha256 FROM chaddr.editions WHERE is_current=1") != active):
        raise AssertionError("manager rollback was incomplete")
    print("Manager reached the change and rolled back. Compare the writer and lock observations.")


def split_claim(args):
    # Reproduce c01ff4a's actual split. This intentionally differs from the
    # corrected application, which keeps admission and claim in one transaction.
    digest = hashlib.sha256(uuid.uuid4().bytes).hexdigest()
    result = sql(f"CALL chaddr.begin_import('{digest}','{digest}','synthetic-race','20440229','000007',9,?,?)")
    values = re.findall(r"Parameter Value\s*:\s*(\S+)", result)
    if len(values) != 2 or values[1] != "NEW" or not re.fullmatch("[1-9][0-9]*", values[0]):
        raise RuntimeError("unexpected admission result")
    attempt = values[0]
    sql("COMMIT")
    print(f"Committed synthetic staging attempt {attempt}. Reconcile this ID if interrupted.", flush=True)
    barrier("Start the manager and confirm its wait on P8_BARRIER before claiming.")
    sql("SET CURRENT LOCK TIMEOUT 3")
    call = f"CALL chaddr.record_import_build({attempt},'fixture',{args.schema})"
    result = subprocess.run(["db2", "-x", call], capture_output=True, text=True, timeout=15)
    if result.returncode == 0:
        print("Claim committed while manager was gated.", flush=True)
        if args.schema == 8:
            raise AssertionError("008 allowed the claim during management")
    elif any(code in result.stdout + result.stderr for code in ("SQL0911N", "SQL0913N")):
        print("Claim blocked. Inspect the actual conflicting lock and timeout reason.", flush=True)
    else:
        raise RuntimeError("claim inconclusive, inspect the isolated session")
    barrier("Release gate and wait for manager rollback before closing this attempt.")
    sql(f"CALL chaddr.fail_import({attempt},'completed contention probe')")
    sql("COMMIT")


def snapshot(attempt):
    return [
        sql("SELECT generation,edition_id FROM chaddr.publication"),
        sql("SELECT * FROM chaddr.edition_change ORDER BY change_id"),
        sql(f"SELECT state,published_at FROM chaddr.attempt WHERE attempt_id={attempt}"),
        sql("SELECT attempt_id,rule,occurrences FROM chaddr.audit ORDER BY attempt_id,rule"),
        sql("SELECT attempt_id FROM chaddr.bulk_lease"),
    ]


def publication_faults(attempt):
    if sql("SELECT attempt_id FROM chaddr.admitted_import") != str(attempt):
        raise RuntimeError("expected the explicitly selected, fully staged synthetic attempt")
    if sql(f"SELECT COUNT(*) FROM chaddr.audit WHERE attempt_id={attempt}") != "0":
        raise RuntimeError("fault test requires a pristine attempt")
    before = snapshot(attempt)
    sql("COMMIT")
    for event, condition in [
            ("INSERT ON chaddr.audit", "n.rule='ROUTE_APLZ_DIFFERENT'"),
            ("INSERT ON chaddr.audit", "n.rule='UNKNOWN_TERRITORIAL_CODE'"),
            ("UPDATE OF state ON chaddr.attempt", "n.state='PUBLISHED'"),
            ("DELETE ON chaddr.bulk_lease", f"n.attempt_id={attempt}"),
            ("UPDATE OF edition_id ON chaddr.publication", f"n.edition_id={attempt}"),
            ("INSERT ON chaddr.edition_change", f"n.selected_id={attempt}")]:
        image = "OLD" if event.startswith("DELETE") else "NEW"
        sql(f"""CREATE TRIGGER chaddr.p8_fault AFTER {event} REFERENCING {image} AS n FOR EACH ROW
            WHEN ({condition}) SIGNAL SQLSTATE '75997' SET MESSAGE_TEXT='P8_INJECTED_FAILURE'""")
        sql("COMMIT")
        try:
            for mode in ("rollback", "commit", "autocommit"):
                args = ["db2", *([] if mode == "autocommit" else ["+c"]), "-x", f"CALL chaddr.publish({attempt})"]
                result = subprocess.run(args, capture_output=True, text=True, timeout=90)
                if not result.returncode or "75997" not in result.stdout + result.stderr:
                    raise AssertionError("did not observe the injected failure")
                if mode != "autocommit":
                    sql(mode.upper())
                sql("CONNECT RESET")
                connect("CHADDRM")
                if snapshot(attempt) != before:
                    raise AssertionError("cross-session reconciliation detected partial publication")
                print(f"{event} {condition} {mode}: 75997, unchanged on reconnect", flush=True)
                sql("ROLLBACK")
        finally:
            sql("ROLLBACK")
            verify_target("CHADDRM")
            sql("DROP TRIGGER chaddr.p8_fault")
            sql("COMMIT")
    print("All injected publication faults preserved the directory, lease and audits.")


def verify_target(identity):
    if sql("VALUES RTRIM(CURRENT SERVER)||':'||RTRIM(SESSION_USER)") != f"CHADDRT:{identity}":
        raise RuntimeError("unexpected test target or identity")


def connect(identity):
    sql("CONNECT TO CHADDRT")
    verify_target(identity)
    sql("SET CURRENT LOCK TIMEOUT 10")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--disposable-database", required=True, choices=["CHADDRT"])
    parser.add_argument("--schema", type=int, required=True, choices=[7, 8])
    parser.add_argument("operation", choices=["gate", "manager", "writer", "faults", "retired"])
    parser.add_argument("--attempt", type=int)
    parser.add_argument("--active")
    parser.add_argument("--target")
    parser.add_argument("--retire", action="store_true", help="use the retirement barrier for gate and manager")
    args = parser.parse_args()
    if os.getuid() == 0 or os.environ.get("DB2OPTIONS") or os.environ.get("DB2DBDFT"):
        parser.error("use the dedicated non-root test identity and clear implicit CLP settings")
    if args.operation in ("faults", "retired") and (args.schema != 8 or not args.attempt or args.attempt < 1):
        parser.error("select the synthetic attempt on 008")
    if args.operation == "manager" and not all(re.fullmatch("[a-f0-9]{64}", v or "") for v in (args.active, args.target)):
        parser.error("supply both inspected digests")
    if args.retire and args.operation not in ("gate", "manager"):
        parser.error("use --retire only on the gate and manager")
    role = {"writer": "CHADDRW", "retired": "CHADDRR"}.get(args.operation, "CHADDRM")
    try:
        connect(role)
        if role == "CHADDRM":
            verify_owner(args.schema)
        if args.operation == "gate":
            hold_gate(args.retire)
        elif args.operation == "manager":
            management(args)
        elif args.operation == "writer":
            split_claim(args)
        elif args.operation == "faults":
            publication_faults(args.attempt)
        else:
            for kind in "hv":
                for tag in range(9):
                    if sql(f"SELECT COUNT(*) FROM chaddr.{kind}{tag:02} WHERE attempt_id={args.attempt}") != "0":
                        raise AssertionError("retired rows visible to reader")
            print("Retired attempt absent from all 18 reader views.")
    finally:
        # A CLP disconnect must never implicitly commit a failed manager drill.
        try:
            sql("ROLLBACK")
        finally:
            subprocess.run(["db2", "TERMINATE"], stdout=subprocess.DEVNULL, timeout=15, check=True)


if __name__ == "__main__":
    main()
