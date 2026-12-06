"""List reviewed, locally available build inputs to copy into a private guest store."""
import json
from pathlib import Path
import subprocess
import sys


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def archived(nodes):
    yield nodes["path"]
    for child in nodes["inputs"].values():
        yield from archived(child)


def inputs(revision):
    root = Path(output("git", "rev-parse", "--show-toplevel"))
    sha = output("git", "rev-parse", "--verify", "--end-of-options", revision + "^{commit}")
    project = "git+" + root.as_uri() + "?rev=" + sha
    yield from archived(json.loads(output("nix", "flake", "archive", "--no-update-lock-file", "--json", project)))
    checks = json.loads(output("nix", "eval", "--json", project + "#checks.x86_64-linux",
                               "--apply", "checks: map (check: check.drvPath) (builtins.attrValues checks)"))
    checks.append(output("nix", "eval", "--raw", project + "#devShells.x86_64-linux.default.drvPath"))
    for check in checks:
        records = json.loads(output("nix", "derivation", "show", check))["derivations"]
        recipe = next(iter(records.values()))["inputs"]
        for name in recipe["srcs"]:
            yield "/nix/store/" + name
        for name, edge in recipe["drvs"].items():
            drv = "/nix/store/" + name
            for out in edge["outputs"]:
                yield output("nix-store", "--query", "--binding", out, drv)


if __name__ == "__main__":
    try:
        paths = sorted({p for revision in sys.argv[1:] or ["HEAD"] for p in inputs(revision)})
        missing = [p for p in paths if not Path(p).exists()]
        if missing:
            sys.exit("Run the locked checks locally to realise these inputs:\n" + "\n".join(missing))
        print(json.dumps(paths))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit("Could not enumerate the locked guest inputs: " + str(error))
