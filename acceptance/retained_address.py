"""On Rocky CHADDRT, verify a removed building across an explicitly requested real rollback."""
import argparse
import json
import re
import subprocess
from urllib.parse import urlencode
from urllib.request import urlopen


def run(identity, *command, capture=True):
    shell = 'set -ea; . /etc/swiss-address/runtime.env; export PATH=/opt/ibm/db2/V12.1/bin:$PATH; exec "$@"'
    return subprocess.run(["sudo", "-n", "-Hu", identity, "bash", "-c", shell, "bash", *command],
                          check=True, capture_output=capture, text=True, timeout=300).stdout


def verify(args):
    if not all(re.fullmatch("[0-9a-f]{64}", value) for value in (args.restore, args.expect_active)):
        raise ValueError("Supply both full lowercase archive digests")
    if args.restore == args.expect_active:
        raise ValueError("Select two distinct editions")

    def api(path, **query):
        with urlopen(f"http://127.0.0.1:{args.port}/api/v1/{path}?{urlencode(query)}", timeout=35) as res:
            return json.load(res)

    assert api("ready")["database"] == "CHADDRT" and api("edition")["id"] == args.expect_active
    # Restrict to a retained old building whose complete key disappeared in the newer source.
    sql = f"""SELECT TRIM(CHAR(s.k_onrp)),TRIM(CHAR(s.k_strid)),TRIM(CHAR(b.k_hauskey))
        FROM chaddr.editions e JOIN chaddr.h06 b ON b.attempt_id=e.attempt_id
        JOIN chaddr.h04 s ON s.attempt_id=b.attempt_id AND s.k_strid=b.k_strid
        WHERE e.archive_sha256='{args.restore}' AND NOT EXISTS (
        SELECT 1 FROM chaddr.editions n JOIN chaddr.h06 x ON x.attempt_id=n.attempt_id
        WHERE n.archive_sha256='{args.expect_active}' AND x.k_hauskey=b.k_hauskey)
        FETCH FIRST 1 ROW ONLY"""
    session = """set -e
db2 connect to CHADDRT >/dev/null
trap 'db2 terminate >/dev/null' EXIT
[[ $(db2 -x "values rtrim(current server)||':'||rtrim(session_user)") =~ ^[[:space:]]*CHADDRT:CHADDRR[[:space:]]*$ ]]
db2 -x "$1"
"""
    identifiers = run("chaddrr", "bash", "-c", session, "bash", sql).split()
    if len(identifiers) != 3 or not all(value.isascii() and value.isdigit() for value in identifiers):
        raise ValueError("No removed building identity could be verified")
    keys = dict(zip(("locality_id", "street_id", "house_id"), identifiers))
    absent = api("selection", version=args.expect_active, **keys)
    assert absent["outcome"] == "none" and absent["edition"]["id"] == args.expect_active
    run("chaddrm", args.cli, "dataset", "activate", "CHADDRT", args.restore, "--expect-active", args.expect_active)
    restored = api("selection", version=args.restore, **keys)
    assert api("edition")["id"] == args.restore and restored["outcome"] == "unique"
    assert restored["addresses"][0]["id"] == keys["house_id"]
    print("Removed publisher building absent in newer edition and present after guarded rollback.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True)
    parser.add_argument("--port", required=True, type=int)
    parser.add_argument("--restore", required=True)
    parser.add_argument("--expect-active", required=True)
    verify(parser.parse_args())
