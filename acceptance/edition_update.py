"""Exercise the installed candidate on CHADDRT. Run locally on Rocky as the project deployment operator."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
import hashlib
import json
from pathlib import Path
import subprocess
import threading
from urllib.parse import urlencode, urlsplit
from urllib.request import urlopen
import uuid
import zipfile


def verify(cli, base, work_parent, fixture):
    # Both CLP and ODBC admin commands independently verify CURRENT SERVER and SESSION_USER.
    def command(identity, *args, ok=True, state=None):
        shell = 'set -ea; . /etc/swiss-address/runtime.env; export PATH=/opt/ibm/db2/V12.1/bin:$PATH; exec "$@"'
        result = subprocess.run(["sudo", "-n", "-Hu", identity, "bash", "-c", shell, "bash",
                                 cli, *args], text=True, capture_output=True, timeout=1800)
        if ok != (result.returncode == 0):
            raise RuntimeError(f"{args[0]} exited {result.returncode}: {result.stderr[-400:]}")
        if state and f"SQLSTATE {state}" not in result.stderr:
            raise RuntimeError(f"{args[0]} failed without expected SQLSTATE {state}: {result.stderr[-300:]}")
        return result.stdout

    def dataset(action, *args, **opts):
        return command("chaddrm", "dataset", action, "CHADDRT", *args, **opts)

    def api(route, **query):
        with urlopen(base.rstrip("/") + "/" + route + "?" + urlencode(query), timeout=35) as res:
            return json.load(res)

    if urlsplit(base).hostname not in {"127.0.0.1", "::1", "localhost"} or api("ready")["database"] != "CHADDRT":
        raise RuntimeError("requires a loopback API connected to CHADDRT")
    original = api("edition")["id"]
    after = "0"
    latest = "20440228"
    while True:
        page = json.loads(dataset("list", "--after", after))
        for item in page["editions"]:
            if item["state"] == "PUBLISHED":
                latest = max(latest, item["effective_date"])
        if not page["more"]:
            break
        after = page["editions"][-1]["attempt"]
    start = datetime.strptime(latest, "%Y%m%d") + timedelta(days=1)
    work = work_parent / ("update-" + uuid.uuid4().hex)
    work.mkdir(mode=0o755)
    rows = fixture.read_text().splitlines()
    def write_archive(name, offset, key):
        date = (start + timedelta(days=offset)).strftime("%Y%m%d")
        changed = [f"00;{date};000007", *rows[1:]]
        # Replace the entrance identity throughout the complete synthetic edition.
        for i, row in enumerate(changed):
            if row.startswith(("06;", "08;")):
                parts = row.split(";")
                parts[1] = key
                if row.startswith("06;") and key != "51":
                    parts[3] = "8"
                changed[i] = ";".join(parts)
            if row.startswith("07;"):
                parts = row.split(";")
                parts[2] = key
                changed[i] = ";".join(parts)
        path = work / (name + ".zip")
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr(f"Post_Adressdaten{date}.csv", ("\r\n".join(changed) + "\r\n").encode("cp1252"))
        path.chmod(0o644)
        return path, hashlib.sha256(path.read_bytes()).hexdigest()

    def publish(path, ok=True, state=None):
        return command("chaddrw", "import", "CHADDRT", "--archive", path, "--work-parent", work_parent, ok=ok, state=state)

    first, a = write_archive("first", 0, "51")
    second, b = write_archive("second", 1, "52")
    conflict, _ = write_archive("conflict", 1, "61")
    older, _ = write_archive("older", -1, "71")
    stop = threading.Event()
    saw_first = threading.Event()
    saw_second = threading.Event()
    def read_while_publishing():
        observed = set()
        while not stop.is_set():
            result = api("search", postcode="1234")
            identity = result["edition"]["id"]
            expected = {a: "51", b: "52"}[identity]
            assert [row["id"] for row in result["addresses"]] == [expected]
            observed.add(identity)
            (saw_first if identity == a else saw_second).set()
            stop.wait(0.05)
        return observed

    try:
        publish(first)
        assert api("edition")["id"] == a
        publish(first)
        with ThreadPoolExecutor(max_workers=1) as pool:
            reader = pool.submit(read_while_publishing)
            try:
                assert saw_first.wait(15), "reader did not observe the first edition"
                publish(second)
                assert api("edition")["id"] == b
                assert saw_second.wait(15), "reader did not observe the published edition"
            finally:
                stop.set()
            assert reader.result() == {a, b}
        assert [r["id"] for r in api("search", postcode="1234")["addresses"]] == ["52"]
        address = dict(postcode="1234", locality="Essaidorf", street="Weg d’Épreuve")
        assert api("validate", **address, house="7b")["outcome"] == "none"
        assert api("validate", **address, house="8b")["outcome"] == "unique"
        publish(conflict, ok=False, state="75020")
        publish(older, ok=False, state="75020")
        assert api("edition")["id"] == b
        assert json.loads(dataset("prune", a))["status"] == "PREVIOUS"
        dataset("prune", b, "--expect-active", b, "--apply", ok=False, state="75023")
        dataset("prune", a, "--expect-active", b, "--apply", ok=False, state="75023")
        dataset("activate", a, "--expect-active", original, ok=False, state="75016")
        dataset("activate", a, "--expect-active", b)
        assert [r["id"] for r in api("search", postcode="1234")["addresses"]] == ["51"]
        dataset("activate", original, "--expect-active", a)
        assert json.loads(dataset("prune", b))["status"] == "ELIGIBLE"
        dataset("prune", b, "--expect-active", original, "--apply")
        dataset("prune", b, "--expect-active", original, "--apply")
        dataset("activate", b, "--expect-active", original, ok=False, state="75022")
        publish(second, ok=False, state="75025")
    finally:
        active = api("edition")["id"]
        if active in {a, b}:
            dataset("activate", original, "--expect-active", active)
        if api("edition")["id"] != original:
            raise RuntimeError("CHADDRT active edition differs; inspect the external publication")
    print("Synthetic CHADDRT update checks passed and the original selected edition was restored.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default="/opt/swiss-address/current/bin/swiss-address")
    parser.add_argument("--base", required=True, help="loopback CHADDRT URL including /api/v1")
    parser.add_argument("--work-parent", required=True, type=Path,
                        help="private project directory accessible to the operator and chaddrw")
    args = parser.parse_args()
    verify(args.cli, args.base, args.work_parent, Path(__file__).resolve().parents[1] / "research/discovery/fixtures/sorting.utf8")
