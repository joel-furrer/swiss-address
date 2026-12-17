"""Observe a separately authorized software rollback on an isolated schema-006 reader."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
from urllib.parse import urlencode
from urllib.request import build_opener, ProxyHandler


def observe(args):
    generation = Path("/run/current-system").resolve(strict=True)
    if generation != args.expected_system or generation.parent != Path("/nix/store"):
        raise ValueError("Activate the exact approved test generation before collecting evidence")
    api = build_opener(ProxyHandler({}))
    def query(route, **params):
        url = f"http://127.0.0.1:{args.port}/api/v1/{route}?" + urlencode(params)
        with api.open(url, timeout=40) as resp:
            return json.load(resp)
    ready = query("ready")
    if ready.get("database") != "CHADDRT" or ready.get("published") is not True:
        raise ValueError("Select the disposable populated CHADDRT reader")
    active = query("edition")["id"]
    if not re.fullmatch("[0-9a-f]{64}", active):
        raise ValueError("Missing published archive identity")
    rows = query("search", postcode=args.postcode)["addresses"]
    if not rows:
        raise ValueError("Supply a known populated case from the private fixture")
    state = {"edition": active, "rows": hashlib.sha256(json.dumps(rows, sort_keys=True).encode()).hexdigest(),
             "postcode": args.postcode, "machine": Path("/etc/machine-id").read_text().strip()}
    if args.action == "capture":
        os.umask(0o077)
        with args.evidence.open("x") as out:
            json.dump({"generation": str(generation), "state": state}, out)
    else:
        before = json.loads(args.evidence.read_text())
        if before["generation"] == str(generation) or state != before["state"]:
            raise RuntimeError("Generation did not change or the selected data differs after rollback")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["capture", "verify"])
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--expected-system", required=True, type=Path)
    parser.add_argument("--port", required=True, type=int)
    parser.add_argument("--postcode", required=True)
    observe(parser.parse_args())
