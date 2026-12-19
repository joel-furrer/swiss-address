"""Private CLP timing comparison on a quiescent, synthetic schema-008 CHADDRT."""
import argparse
import hashlib
import math
import os
from pathlib import Path
import subprocess
import time

LEDGER = ("SELECT TRIM(CHAR(version)),sha256 FROM chaddr.reader_manifest "
          "ORDER BY version FETCH FIRST 9 ROWS ONLY WITH RR")
EDITION = "SELECT COUNT(*) FROM chaddr.editions WHERE is_current=1"


def clp(command):
    result = subprocess.run(["db2", "+c", "-x", command], capture_output=True,
                            text=True, timeout=30)
    if result.returncode:
        raise RuntimeError(f"CLP failed with status {result.returncode}. Inspect the private instance.")
    return result.stdout.strip()


def connect():
    clp("CONNECT TO CHADDRT")
    if clp("VALUES RTRIM(CURRENT SERVER)||':'||RTRIM(SESSION_USER)") != "CHADDRT:CHADDRR":
        raise RuntimeError("Expected the restricted reader on disposable CHADDRT")
    clp("SET CURRENT LOCK TIMEOUT 3")


def run(samples):
    files = sorted((Path(__file__).resolve().parents[1] / "db/migrations").glob("*.sql"))
    expected = [[str(i), hashlib.sha256(p.read_bytes()).hexdigest()] for i, p in enumerate(files, 1)]
    if len(expected) != 8:
        raise ValueError("Review the benchmark query and schema target for this revision")

    def verify():
        if [line.split() for line in clp(LEDGER).splitlines()] != expected:
            raise RuntimeError("Reader projection differs from the reviewed schema-008 manifest")
        generation = clp("SELECT TRIM(CHAR(generation)) FROM chaddr.publication_status WITH RS USE AND KEEP SHARE LOCKS")
        if not generation.isascii() or not generation.isdecimal():
            raise RuntimeError("Reader control row is missing or inconsistent")

    for mode in ("physical-connection", "per-transaction", "reconnect"):
        durations = []
        try:
            connect()
            verify()
            edition = clp(EDITION)
            if edition not in {"0", "1"}:
                raise RuntimeError("Unexpected active edition count")
            clp("COMMIT")
            for _ in range(samples):
                start = time.perf_counter()
                if mode == "reconnect":
                    clp("CONNECT RESET")
                    connect()
                if mode != "physical-connection":
                    verify()
                if clp(EDITION) != edition:
                    raise RuntimeError("Edition changed during the timing rehearsal")
                clp("COMMIT")
                durations.append((time.perf_counter() - start) * 1000)
        finally:
            clp("TERMINATE")
        durations.sort()
        quantiles = [durations[math.ceil(len(durations) * p) - 1] for p in (0.5, 0.95, 0.99)]
        print(f"{mode} n={samples} CLP wall ms p50={quantiles[0]:.2f} "
              f"p95={quantiles[1]:.2f} p99={quantiles[2]:.2f}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--disposable-database", required=True, choices=["CHADDRT"])
    parser.add_argument("--samples", type=int, default=100)
    args = parser.parse_args()
    if not 10 <= args.samples <= 1000:
        parser.error("Select 10 to 1000 samples")
    os.environ.pop("DB2OPTIONS", None)
    os.environ.pop("DB2DBDFT", None)
    run(args.samples)
