"""Compare a deliberately published synthetic Db2 edition with fresh native stores.

This tool cannot configure or mutate the Db2 target. Use only on an explicitly
selected disposable guest. The HTTP probe is restricted to its loopback API.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory

from portable import ROWS, archive, http_reader, installation, verify_api

# Leave room to import a more recent authorized delivery after the fixture.
DATE = "20251201"
CODE = "000001"


def fixture(path):
    return archive(path, [f"00;{DATE};{CODE}", *ROWS[1:]])


def compare(port, binary):
    with TemporaryDirectory(prefix="db2-contract-") as tmp:
        path = Path(tmp) / "fixture.zip"
        digest = fixture(path)
        db2 = http_reader(f"127.0.0.1:{port}")
        if db2("edition")["id"] != digest:
            raise RuntimeError("The active edition is not the required synthetic Db2 fixture")
        reference = verify_api(db2, digest, date=DATE, code=CODE)
        print(f"Db2 passed {len(reference)} fixture queries")
        if binary:
            for backend in ("sqlite", "postgres"):
                with installation(binary, backend) as site:
                    site.run("import", "--config", site.owner, "--archive", path,
                             "--expected-sha256", digest)
                    with site.serve() as get:
                        assert reference == verify_api(get, digest, date=DATE, code=CODE), backend
                print(f"{backend} matched all {len(reference)} Db2 responses")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--write", type=Path, help="create a new synthetic ZIP and print its SHA-256")
    mode.add_argument("--port", type=int, help="port of a loopback Db2 API serving that exact ZIP")
    parser.add_argument("--compare-with", type=Path, help="CLI with SQLite and PostgreSQL enabled")
    args = parser.parse_args()
    if not __debug__:
        parser.error("run without Python optimization to enable assertions")
    if args.write:
        if args.compare_with:
            parser.error("--compare-with requires --port")
        print(fixture(args.write))
    elif 1 <= args.port <= 65535:
        compare(args.port, args.compare_with)
    else:
        parser.error("invalid port")
