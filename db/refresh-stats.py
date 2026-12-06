#!/usr/bin/python3 -I
"""Refresh indexed project tables after a completed bulk load on the Rocky VM."""
import fcntl
import os
import pwd
import shutil
import socket
import subprocess
import sys
import time

HOME = "/var/lib/swiss-address/db-users/chaddrm"
DB2 = "/opt/ibm/db2/V12.1/bin/db2"
STORAGE = "/data/dbstorage/swiss-address"
ENV = {
    "HOME": HOME,
    "USER": "chaddrm",
    "DB2INSTANCE": "db2inst1",
    "LC_ALL": "C",
    "PATH": "/opt/ibm/db2/V12.1/bin:/usr/bin:/bin",
}


def clp(timeout, *args):
    result = subprocess.run(
        [DB2, *args], cwd=HOME, env=ENV, stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=timeout,
    )
    if result.returncode:
        raise RuntimeError(result.stdout.strip() or f"Db2 returned {result.returncode}")
    return result.stdout.strip()


def refresh(database):
    account = pwd.getpwuid(os.geteuid())
    if (account.pw_name, account.pw_dir) != ("chaddrm", HOME):
        raise RuntimeError("Run as local project migration owner chaddrm")
    if socket.gethostname().split(".")[0] != "BBW141VB01":
        raise RuntimeError("Unexpected Rocky host")
    os.chdir(HOME)
    os.umask(0o077)
    available = shutil.disk_usage(STORAGE).free
    if available == 0:
        raise RuntimeError("Project storage is full")
    # The lock lives in the migration owner's home and spans all nine utility calls.
    lock = os.open(f".stats-{database}.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    with os.fdopen(lock, "rb") as file:
        fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        deadline = time.monotonic() + 480
        try:
            clp(20, "CONNECT TO " + database)
            identity = clp(20, "-x", "VALUES RTRIM(CURRENT SERVER) || '/' || RTRIM(CURRENT USER)")
            if identity != f"{database}/CHADDRM":
                raise RuntimeError("Unexpected Db2 target or identity")
            clp(15, "SET CURRENT LOCK TIMEOUT 15")
            for kind in range(9):
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise RuntimeError("Statistics refresh exceeded its time budget")
                table = f"CHADDR.R{kind:02d}"
                clp(min(120, remaining), f"RUNSTATS ON TABLE {table} AND INDEXES ALL ALLOW WRITE ACCESS")
                print(f"{database} refreshed {table}", flush=True)
        finally:
            clp(15, "TERMINATE")


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("CHADDR", "CHADDRT"):
        sys.exit("Expected exactly one project database name, CHADDR or CHADDRT")
    try:
        refresh(sys.argv[1])
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        sys.exit(f"Project statistics refresh failed: {error}")
