"""SwissAddress repository checks shared by Git hooks, Just and CI."""

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


BOOTSTRAP_MERGE = "439b4fb612973ead2fa6964401ee1f3f4668b2e3"


class InvalidMessage(ValueError):
    pass


def git(*args, env=None):
    return subprocess.run(
        ["git", *args], stdout=subprocess.PIPE, env=env, check=True
    ).stdout


def check_message(message):
    subject = message.split(b"\n", 1)[0]
    scope = re.match(rb"^[^(!:\s]+\(([^()\r\n]+)\)!?: ", subject)
    if not scope or not scope[1].decode("utf-8").strip():
        raise InvalidMessage("commit subject requires a nonempty Conventional Commit scope")
    result = subprocess.run(
        ["convco", "check", "--from-stdin"], input=message, stdout=subprocess.PIPE
    )
    if result.returncode == 1:
        raise InvalidMessage("Convco rejected the commit message")
    result.check_returncode()


def check_paths(env=None):
    # Git applies the versioned exclusions, including exceptions such as .env.example.
    paths = git(
        "ls-files", "-ci", "-z",
        "--exclude-from=" + os.environ["SWISS_ADDRESS_IGNORE"], env=env,
    )
    if paths:
        first = os.fsdecode(paths.split(b"\0", 1)[0])
        raise ValueError(f"prohibited tracked path: {first!r}")


def scan(*args):
    subprocess.run(["gitleaks", "git", "--redact", "--no-banner", *args, "."], check=True)


def resolve_commit(revision):
    if not revision:
        raise ValueError("missing Git revision")
    return git("rev-parse", "--verify", "--end-of-options", revision + "^{commit}").decode().strip()


def history(head, base):
    if git("rev-parse", "--is-shallow-repository").strip() != b"false":
        raise ValueError("history checks require a complete checkout")
    end = resolve_commit(head)
    revisions = f"{resolve_commit(base)}..{end}" if base is not None else end
    commits = git("rev-list", "--reverse", revisions).decode().splitlines()
    with tempfile.TemporaryDirectory() as temp:
        index = dict(os.environ, GIT_INDEX_FILE=str(Path(temp) / "index"))
        for commit in commits:
            message = git("show", "-s", "--no-show-signature", "--format=%B", commit)
            try:
                check_message(message)
            except InvalidMessage as error:
                if base or commit != BOOTSTRAP_MERGE:
                    raise InvalidMessage(f"{commit}: {error}") from error
                print(f"Known bootstrap deviation {commit}: {error}", file=sys.stderr)
            git("read-tree", commit, env=index)
            try:
                check_paths(index)
            except ValueError as error:
                raise ValueError(f"{commit}: {error}") from error
    # A merge can introduce content during conflict resolution. Include its diff.
    scan("--log-opts=--root --full-history --diff-merges=first-parent " + revisions)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("staged")
    commands.add_parser("message", help="validate the exact proposed message on stdin")
    commands.add_parser("title", help="validate a one-line PR title on stdin")
    commands.add_parser("commit-msg").add_argument("file", type=Path)
    log = commands.add_parser("history")
    log.add_argument("--head", default="HEAD")
    log.add_argument("--base", help="check commits reachable from head and absent from base")
    args = parser.parse_args()
    if args.command == "commit-msg":
        # Git may retain comment lines for -m/-F; validate the actual first line.
        check_message(args.file.read_bytes())
    elif args.command in ("message", "title"):
        message = sys.stdin.buffer.read()
        if args.command == "title" and len(message.splitlines()) != 1:
            raise InvalidMessage("a PR title must be one line")
        check_message(message)
    else:
        os.chdir(os.fsdecode(git("rev-parse", "--show-toplevel").removesuffix(b"\n")))
        if args.command == "history":
            history(args.head, args.base)
        else:
            check_paths()
            scan("--pre-commit", "--staged")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
