#!/usr/bin/env python3
"""Verify, stage and publish one sorting archive on Rocky as the local chaddrw account."""
import argparse
import csv
import fcntl
import hashlib
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time

TAGS = tuple(f"{num:02}" for num in range(9))
MAX_LINE = 16384  # Source rows are capped at 4 KiB before UTF-8 and DEL escaping.
# IBM V12.1 Data Movement Utilities Guide, IMPORT example. The N/W suffix
# on these specific start/end, row summary and COMMIT messages is normal.
IMPORT_PROGRESS = {b"SQL3109N", b"SQL3110N", b"SQL3149N", b"SQL3221W", b"SQL3222W"}
SUMMARY = re.compile(r"^\s*Number of rows (read|skipped|inserted|updated|rejected|committed)\s*=\s*(\d+)\s*$", re.M)


class ImportFailure(Exception):
    """Safe diagnostic for an error (data-bearing utility messages remain private)."""


def control(database, operation, *arguments):
    child = subprocess.run(["import-control", database, operation, *arguments], capture_output=True,
                           text=True, timeout=1860)
    if child.returncode != 0:
        code = re.search(r"SQLSTATE [0-9A-Z]{5} \(native -?[0-9]+\)", child.stderr)
        reason = code.group() if code else f"exit {child.returncode}"
        raise ImportFailure(f"Db2 {operation} failed with {reason}")
    return child.stdout.strip()


def columns(dictionary):
    result = {tag: ["ATTEMPT_ID", "RECORD_NO"] for tag in TAGS}
    with dictionary.open(encoding="utf-8") as handle:
        for spec in csv.DictReader(handle, delimiter="\t"):
            tag, name = spec["tag"], spec["field"].replace("-", "_")
            if tag not in result or not re.fullmatch(r"[A-Z][A-Z0-9_]*", name):
                raise ImportFailure("invalid repository dictionary")
            if name != "REC_ART":
                result[tag].append(name)
    return result


def manifest_fields(stage):
    with (stage / "manifest").open(encoding="ascii") as file:
        fields = {}
        for line in file:
            key, separator, value = line.rstrip("\n").partition("=")
            if not separator or key in fields:
                raise ImportFailure("invalid staging manifest")
            fields[key] = value
    return fields


def prefix_file(source, output, attempt, count, digest):
    total = 0
    hashed = hashlib.sha256()
    prefix = f"{attempt},".encode("ascii")
    with source.open("rb") as incoming, output.open("xb") as outgoing:
        while line := incoming.readline(MAX_LINE + 1):
            if len(line) > MAX_LINE or not line.endswith(b"\n"):
                raise ImportFailure("DEL record exceeds its staging bounds")
            hashed.update(line)
            outgoing.write(prefix)
            outgoing.write(line)
            total += 1
    if total != count or hashed.hexdigest() != digest:
        raise ImportFailure("DEL counts or digest changed after staging")


def clp(work, statement, log_name, timeout=60):
    # db2bp associates its connection with the calling Python process.
    log = work / log_name
    with log.open("xb") as file:
        result = subprocess.run(["db2", statement], cwd=work, stdout=file, stderr=subprocess.STDOUT,
                                timeout=timeout)
    if result.returncode != 0:
        with log.open("rb") as file:
            code = re.search(rb"\bSQL[0-9]{4,5}[NWE]\b", file.read(8192))
        reason = code.group().decode("ascii") if code else f"exit {result.returncode}"
        raise ImportFailure(f"Db2 {reason} in {log_name}")
    return log


def check_summary(log, msg, count):
    partition_warning = False
    # MESSAGES receives the per-row diagnostics. CLP stdout contains bounded summaries.
    with log.open(encoding="utf-8", errors="strict") as file:
        summary = file.read(16385)
    if len(summary) > 16384:
        raise ImportFailure(f"unexpected utility summary size in {log.name}")
    found = SUMMARY.findall(summary)
    expected = {"read": count, "inserted": count, "committed": count,
                "updated": 0, "skipped": 0, "rejected": 0}
    if len(found) != 6 or {key: int(value) for key, value in found} != expected:
        raise ImportFailure(f"incomplete or inconsistent import summary in {log.name}")
    with msg.open("rb") as file:
        for line in file:
            code = re.match(rb"\s*(SQL\d+[EWN])\b", line)
            if code and code.group(1) == b"SQL27981W":
                partition_warning = True
            elif code and code.group(1) not in IMPORT_PROGRESS:
                raise ImportFailure(f"Db2 {code.group(1).decode('ascii')} in {msg.name}")
    return partition_warning


def confirm_partition(work, tag):
    # SQL27981W means IMPORT could not inspect attached/detached partitions.
    # Verify the table's actual catalog state independently before publication.
    sql = ("SELECT CASE WHEN COUNT(*)=1 AND MAX(CASE WHEN DATAPARTITIONID=0 AND SEQNO=0 "
           "AND LENGTH(TRIM(STATUS))=0 THEN 1 ELSE 0 END)=1 THEN 'NORMAL' ELSE 'UNEXPECTED' END "
           f"FROM SYSCAT.DATAPARTITIONS WHERE TABSCHEMA='CHADDR' AND TABNAME='R{tag}'")
    evidence = clp(work, sql, f"R{tag}-partition.log")
    if "NORMAL" not in evidence.read_text(encoding="ascii").split():
        raise ImportFailure(f"SQL27981W partition-state verification failed for R{tag}")


def refresh_stats(database, work):
    # The fixed, root-owned helper runs as the table owner. Its two allowed
    # command lines contain no source data, paths, SQL or user-selected tables.
    command = ["/usr/bin/sudo", "-n", "-u", "chaddrm", "--",
               "/opt/swiss-address/libexec/refresh-stats.py", database]
    if helper := os.environ.get("SWISS_ADDRESS_STATS_HELPER"):
        if not Path(helper).is_absolute():
            raise ImportFailure("SWISS_ADDRESS_STATS_HELPER requires an absolute executable path")
        command = [helper, database]
    elif database not in ("CHADDR", "CHADDRT"):
        raise ImportFailure("configure a table-owner statistics helper for this database")
    with (work / "stats.log").open("xb") as log:
        result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, timeout=600)
    if result.returncode:
        raise ImportFailure(f"optimizer statistics failed with exit {result.returncode} in stats.log")


def ingest(database, archive, work, dictionary):
    stage = work / "stage"
    with (work / "stage.log").open("xb") as log:
        result = subprocess.run(["swiss-address", "stage", str(archive), str(stage)],
                                stdout=subprocess.DEVNULL, stderr=log, timeout=1200)
    if result.returncode:
        raise ImportFailure(f"source staging failed with exit {result.returncode}, see private stage.log")
    fields = manifest_fields(stage)
    if os.environ.get("SWISS_ADDRESS_STATS_HELPER") is None and database not in ("CHADDR", "CHADDRT"):
        raise ImportFailure("configure SWISS_ADDRESS_STATS_HELPER before loading a custom database")
    table_columns = columns(dictionary)
    attempt, disposition = control(database, "begin", *(fields[key] for key in
        ("archive_sha256", "member_sha256", "member_name", "effective_date",
         "edition_code", "records"))).split()
    if not re.fullmatch(r"[1-9][0-9]*", attempt):
        raise ImportFailure("invalid database attempt ID")
    with (work / "attempt").open("x", encoding="ascii") as receipt:
        print(database, attempt, file=receipt)
        receipt.flush()
        os.fsync(receipt.fileno())
    print(f"database={database} attempt={attempt} disposition={disposition}", flush=True)
    if disposition == "PUBLISHED":
        return
    if disposition != "NEW":
        raise ImportFailure("unknown database disposition")
    connected = False
    try:
        control(database, "build", attempt)
        control(database, "provenance", attempt, *(fields[key] for key in
            ("archive_sha256", "member_sha256", "archive_name", "archive_bytes", "member_bytes")))
        clp(work, f"connect to {database}", "connect.log")
        connected = True
        identity = clp(work, "values rtrim(current server) || ':' || rtrim(session_user)", "identity.log")
        if f"{database}:CHADDRW" not in identity.read_text().split():
            raise ImportFailure("CLP database or import authorization ID differs")
        for tag in TAGS:
            expected = int(fields[tag])
            payload = work / "batch.del"
            prefix_file(stage / f"{tag}.del", payload, attempt, expected, fields[f"del_sha256_{tag}"])
            if expected:
                names = ",".join(f'"{name}"' for name in table_columns[tag])
                message = f"R{tag}.msg"
                sql = (f"IMPORT FROM batch.del OF DEL MODIFIED BY codepage=1208 "
                       f"ALLOW WRITE ACCESS COMMITCOUNT 5000 WARNINGCOUNT 1 MESSAGES {message} "
                       f"INSERT INTO CHADDR.R{tag} ({names})")
                started = time.monotonic()
                log = clp(work, sql, f"R{tag}.log", timeout=7200)
                if check_summary(log, work / message, expected):
                    confirm_partition(work, tag)
                print(f"R{tag} committed={expected} seconds={time.monotonic()-started:.2f}", flush=True)
            payload.unlink()  # Only the private derivative created above.
        if any(int(fields[tag]) == 0 for tag in ("01", "03", "04", "06", "08")):
            raise ImportFailure("sorting snapshot lacks localities, municipalities, streets, buildings or sorting routes")
        refresh_stats(database, work)
        control(database, "publish", attempt)
        if control(database, "state", attempt) != "PUBLISHED":
            raise ImportFailure("database did not confirm publication")
        print(f"attempt={attempt} state=PUBLISHED records={fields['records']}", flush=True)
    except (Exception, KeyboardInterrupt) as error:
        # A lost response after COMMIT must not mark a published edition as failed.
        # FAIL_IMPORT itself only transitions an eligible, still-staging attempt.
        state = control(database, "state", attempt)
        if state == "PUBLISHED":
            print(f"attempt={attempt} state=PUBLISHED (reconciled after uncertain response)", flush=True)
        else:
            if state == "STAGING":
                reason = str(error) if isinstance(error, ImportFailure) else type(error).__name__
                control(database, "fail", attempt, f"Run {work.name}: {reason}"[:512])
            raise
    finally:
        if connected:
            clp(work, "terminate", "terminate.log")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    approved = os.environ.get("SWISS_ADDRESS_ADMIN_DATABASE")
    if approved is not None and not re.fullmatch(r"[A-Z][A-Z0-9_]{0,7}", approved):
        parser.error("invalid SWISS_ADDRESS_ADMIN_DATABASE")
    parser.add_argument("database", choices=[approved] if approved else ("CHADDRT", "CHADDR"))
    parser.add_argument("archive", type=Path, nargs="?")
    parser.add_argument("--recover", metavar="RUN", type=Path, help="reconcile an interrupted attempt after its importer exits")
    parser.add_argument("--work-parent", type=Path)
    parser.add_argument("--dictionary", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    os.environ.update(LC_ALL="C", LANG="C", DB2CODEPAGE="1208")
    def interrupted(*_):
        raise ImportFailure("import interrupted by SIGTERM")
    signal.signal(signal.SIGTERM, interrupted)
    try:
        if args.recover:
            if args.archive or args.work_parent or args.dictionary:
                parser.error("--recover takes only the database and run directory")
            work = args.recover.resolve(strict=True)
            info = work.stat()
            if info.st_uid != os.geteuid() or info.st_mode & 0o077:
                raise ImportFailure("recovery requires an importer-owned private directory")
            with (work / "lock").open("r+") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                database, attempt = (work / "attempt").read_text(encoding="ascii").split()
                if database != args.database or not re.fullmatch(r"[1-9][0-9]*", attempt):
                    raise ImportFailure("attempt receipt does not identify this database")
                state = control(database, "state", attempt)
                if state == "STAGING":
                    control(database, "fail", attempt, f"Run {work.name}: recovered after importer termination")
                    state = control(database, "state", attempt)
                if state not in {"FAILED", "PUBLISHED"}:
                    raise ImportFailure("could not reconcile interrupted attempt")
                print(f"database={database} attempt={attempt} state={state}")
        else:
            if not (args.archive and args.work_parent and args.dictionary):
                parser.error("an archive, --work-parent and --dictionary are required")
            work = Path(tempfile.mkdtemp(prefix="import-", dir=args.work_parent)).resolve()
            print(f"private_import_directory={work}", flush=True)
            with (work / "lock").open("x") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                ingest(args.database, args.archive.resolve(), work, args.dictionary)
                _, attempt = (work / "attempt").read_text(encoding="ascii").split()
                count = control(args.database, "routing-count", attempt)
                if not count.isascii() or not count.isdigit():
                    raise ImportFailure("published edition returned an invalid routing observation count")
                report = f"attempt={attempt} route_aplz_different={count}"
                (work / "validation.txt").write_text(report + "\n", encoding="ascii")
                print(report, flush=True)
                for tag in TAGS:
                    (work / "stage" / f"{tag}.del").unlink()
    except (ImportFailure, OSError, subprocess.SubprocessError, ValueError, KeyError) as error:
        print(f"Import failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
