#!/usr/bin/env python3
"""Exercise crash recovery with one private incomplete import on CHADDRT only."""
import argparse
import os
from pathlib import Path
import re
import signal
import subprocess
import tempfile
import time
import zipfile


def clp(sql):
    return subprocess.check_output(["db2", "-x", sql], text=True, timeout=60).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work-parent", required=True, type=Path)
    parser.add_argument("--signal", choices=("kill", "term"), default="kill",
                        help="force a crash or request orderly cancellation after a committed header")
    args = parser.parse_args()
    os.umask(0o077)
    os.environ.update(LC_ALL="C", LANG="C", DB2CODEPAGE="1208")
    work = Path(tempfile.mkdtemp(dir=args.work_parent, prefix="recovery-test-")).resolve()
    print(f"recovery_test_directory={work}", flush=True)
    archive = work / "synthetic.zip"
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as file:
        with file.open("Post_Adressdaten20400101.csv", "w") as member:
            member.write(b"00;20400101;9\r\n")
            # Deliberately no parent street. This fixture can never pass publication.
            for key in range(1, 100001):
                member.write(f"06;{key};1;;;J;;\r\n".encode("ascii"))
    clp("connect to CHADDRT")
    try:
        if clp("values rtrim(current server) || ':' || rtrim(session_user)") != "CHADDRT:CHADDRW":
            raise RuntimeError("unexpected target")
        pointer = "select edition_id from chaddr.publication where slot=1"
        previous = clp(pointer)
        if not previous.isdigit():
            raise RuntimeError("test needs a previously published edition")
        process = subprocess.Popen(["swiss-address", "import", "CHADDRT", "--archive", str(archive), "--work-parent", str(work)],
                                   start_new_session=True, stdout=subprocess.PIPE, text=True)
        # Only signal the new process group belonging to this synthetic test.
        try:
            started = time.monotonic()
            while time.monotonic() - started < 120:
                runs = list(work.glob("import-*"))
                if len(runs) == 1 and (runs[0] / "attempt").exists():
                    run = runs[0]
                    summary = run / "R00.log"
                    if summary.exists() and re.search(r"Number of rows committed\s*=\s*1\b", summary.read_text()):
                        break
                if process.poll() is not None:
                    raise RuntimeError("synthetic importer exited before checkpoint")
                time.sleep(0.05)
            else:
                raise RuntimeError("timed out waiting for the header commit")
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL if args.signal == "kill" else signal.SIGTERM)
                process.wait(timeout=15)
        db, attempt = (run / "attempt").read_text().split()
        if db != "CHADDRT" or not re.fullmatch(r"[1-9][0-9]*", attempt):
            raise RuntimeError("invalid synthetic receipt")
        if (run / "R00.msg").stat().st_mode & 0o777 != 0o600:
            raise RuntimeError("Db2 utility diagnostics must be private")
        if args.signal == "term" and clp(f"select state from chaddr.attempt where attempt_id={attempt}") != "FAILED":
            raise RuntimeError("SIGTERM left an unreconciled attempt")
        subprocess.run(["swiss-address", "import", db, "--recover", str(run)], check=True, timeout=120)
        if clp(f"select state from chaddr.attempt where attempt_id={attempt}") != "FAILED":
            raise RuntimeError("partial attempt was not marked failed")
        if clp(f"select count(*) from chaddr.r00 where attempt_id={attempt}") != "1":
            raise RuntimeError("committed header was not retained")
        if clp(pointer) != previous:
            raise RuntimeError("published edition changed")
        print(f"confirmed partial committed attempt {attempt} failed; current edition {previous} preserved")
    finally:
        clp("terminate")


if __name__ == "__main__":
    main()
