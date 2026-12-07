"""Command line for the SwissAddress distribution."""
import argparse
import json
import os
from pathlib import Path
import sys
from urllib.error import HTTPError
from urllib.parse import urlencode, urlsplit
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "libexec"
SHARE = ROOT / "share" / "swiss-address"


def execute(program, *args):
    os.execv(program, [str(program), *map(str, args)])


def request(args, route):
    parts = urlsplit(args.url)
    if parts.scheme not in {"http", "https"} or not parts.hostname or parts.username is not None or parts.query or parts.fragment:
        raise ValueError("expected an HTTP(S) API base URL without credentials, query or fragment")
    query = {k: v for k, v in vars(args).items()
             if k in {"postcode", "locality", "street", "house"} and v is not None}
    url = args.url.rstrip("/") + "/" + route + "?" + urlencode(query)
    try:
        with urlopen(url, timeout=35) as response:
            raw = response.read(262145)
            if len(raw) > 262144 or response.headers.get_content_type() != "application/json":
                raise ValueError("unexpected API response")
            data = json.loads(raw)
    except HTTPError as error:
        raise ValueError(f"API returned HTTP {error.code} for {route}") from None
    print(json.dumps(data, ensure_ascii=False, indent=2))


def main():
    parser = argparse.ArgumentParser(prog="swiss-address", description="Import and query the Swiss Post sorting directory.")
    parser.add_argument("--version", action="version", version="%(prog)s @version@")
    commands = parser.add_subparsers(dest="cmd", required=True)
    for name, help_text in (("serve", "Start the read-only HTTP service"), ("doctor", "Test ODBC, reader identity, schema and publication"), ("config-check", "Validate service settings and credential file")):
        cmd = commands.add_parser(name, help=help_text)
        cmd.add_argument("--config", metavar="FILE")
        cmd.add_argument("--listen", metavar="IP:PORT")
        cmd.add_argument("--demo", action=argparse.BooleanOptionalAction, default=None)
    for name, help_text in (("inspect", "Inspect a member file or stdin (-)"), ("inspect-archive", "Inspect a local sorting-directory ZIP"), ("stage", "Write checked DEL files into a new directory")):
        cmd = commands.add_parser(name, help=help_text)
        cmd.add_argument("input")
        if name == "stage":
            cmd.add_argument("directory")
    for name, help_text in (("health", "Check database readiness"), ("edition", "Read active edition metadata"),
                            ("search", "Search the HTTP API"), ("validate", "Validate an exact postal address")):
        cmd = commands.add_parser(name, help=help_text)
        cmd.add_argument("--url", default=os.environ.get("SWISS_ADDRESS_API_URL", "http://127.0.0.1:8786/api/v1"),
                         help="API base URL including /api/v1")
        if name in {"search", "validate"}:
            for field in ("postcode", "locality", "street", "house"):
                cmd.add_argument("--" + field, required=name == "validate" and field != "house")
    cmd = commands.add_parser("migrate", help="Apply reviewed migrations to an explicitly selected project database")
    cmd.add_argument("database")
    cmd = commands.add_parser("import", help="Publish a local archive using the Db2 CLP and writer identity")
    cmd.add_argument("database")
    group = cmd.add_mutually_exclusive_group(required=True)
    group.add_argument("--archive")
    group.add_argument("--recover", metavar="RUN")
    cmd.add_argument("--work-parent", metavar="DIR")
    dataset = commands.add_parser("dataset", help="Inspect, activate or prune editions as the migration owner")
    actions = dataset.add_subparsers(dest="action", required=True)
    for name in ("list","activate","prune"):
        cmd = actions.add_parser(name)
        cmd.add_argument("database")
        if name == "list":
            cmd.add_argument("--after", type=int, default=0, help="attempt ID cursor (100 per page)")
        else:
            cmd.add_argument("sha256", help="full digest of the target edition")
            cmd.add_argument("--expect-active", required=name=="activate", help="full digest currently active")
            if name == "prune":
                cmd.add_argument("--apply", action="store_true", help="retire and reclaim this edition; requires --expect-active")
    args = parser.parse_args()
    if args.cmd in {"serve", "doctor", "config-check"}:
        options = []
        for flag in ("config", "listen"):
            if getattr(args, flag) is not None:
                options.extend(("--" + flag, getattr(args, flag)))
        if args.demo is not None:
            options.append("--demo" if args.demo else "--no-demo")
        if args.cmd == "config-check":
            options.append("--check")
        if args.cmd == "doctor":
            options.append("--doctor")
        execute(LIB / "swiss-address-service", *options)
    elif args.cmd in {"inspect", "inspect-archive", "stage"}:
        execute(LIB / "inspector", args.cmd, args.input, *([args.directory] if args.cmd == "stage" else []))
    elif args.cmd == "dataset":
        if args.action == "prune" and args.apply != bool(args.expect_active):
            parser.error("prune requires both --apply and --expect-active for deletion; omit both for a dry run")
        values = [args.after] if args.action == "list" else [args.sha256]
        if getattr(args, "expect_active", None):
            values.append(args.expect_active)
        execute(LIB / "import-control", args.database, "dataset", args.action, *values)
    elif args.cmd == "migrate":
        execute(SHARE / "db/migrate.sh", args.database)
    elif args.cmd == "import":
        os.environ["PATH"] = os.pathsep.join([str(ROOT / "bin"), str(LIB), os.environ.get("PATH", "")])
        if args.archive and args.work_parent:
            execute(sys.executable, SHARE / "import.py", args.database, args.archive,
                    "--work-parent", args.work_parent, "--dictionary", SHARE / "dictionary.tsv")
        if args.recover and not args.work_parent:
            execute(sys.executable, SHARE / "import.py", args.database, "--recover", args.recover)
        parser.error("use --archive with --work-parent, or --recover RUN alone")
    else:
        request(args, "ready" if args.cmd == "health" else args.cmd)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        sys.exit(f"swiss-address: {error}")
