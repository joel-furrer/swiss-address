"""Build native measurement binaries on Rocky or report their exported profiles on NixOS."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def run(command, **options):
    return subprocess.run(command, check=True, **options)


def hashes(service):
    return {str(path.relative_to(service)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted((service / "src").rglob("*.rs"))}


def build_input_hashes(service):
    # SQL and web assets are embedded by include_str! and affect live behavior.
    paths = [service / "Cargo.toml", service / "Cargo.lock",
             *(service / "src").rglob("*.sql"), *(service / "web").rglob("*")]
    return {str(path.relative_to(service)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted(paths) if path.is_file()}


def build(work):
    service = work / "service"
    result = work / "coverage"
    result.mkdir(mode=0o700)
    binaries = result / "bin"
    profiles = result / "profiles"
    binaries.mkdir()
    profiles.mkdir()
    lib = work / "lib"
    lib.mkdir(exist_ok=True)
    if not (lib / "libodbc.so").exists():
        (lib / "libodbc.so").symlink_to("/usr/lib64/libodbc.so.2")
    llvm = re.search(r"^LLVM version: (.+)$", subprocess.check_output(["rustc", "-vV"], text=True), re.M)
    if not llvm:
        raise ValueError("native compiler did not report its LLVM version")
    (result / "mapping.json").write_text(json.dumps({
        "source": str(service), "llvm": llvm.group(1), "files": hashes(service),
        "build_inputs": build_input_hashes(service)
    }, indent=2))
    environment = dict(os.environ, CARGO_HOME=str(work / "cache"), CARGO_TARGET_DIR=str(work / "target"),
                       RUSTFLAGS=f"-C instrument-coverage -L native={lib}",
                       LLVM_PROFILE_FILE=str(work / "build-%m-%p.profraw"))
    cargo = ["cargo", "--config", 'source.crates-io.replace-with="vendored-sources"',
             "--config", f'source.vendored-sources.directory="{work / "vendor"}"']
    for operation in (["build", "--bins"], ["test", "--bins", "--no-run"]):
        report = run(cargo + operation + ["--locked", "--offline", "--message-format=json"],
                     cwd=service, env=environment, stdout=subprocess.PIPE, text=True)
        for line in report.stdout.splitlines():
            artifact = json.loads(line)
            if artifact.get("reason") != "compiler-artifact" or not artifact.get("executable"):
                continue
            name = artifact["target"]["name"]
            if name not in {"swiss-address-service", "import-control"}:
                continue
            testing = artifact["profile"]["test"]
            binary = binaries / (f"unit-{name}" if testing else name)
            shutil.copy2(artifact["executable"], binary)
            if testing:
                run([binary], cwd=service, env=dict(environment, LLVM_PROFILE_FILE=str(profiles / f"{binary.name}.profraw")))


def report(bundle):
    repo = Path(__file__).resolve().parents[1]
    service = repo / "service"
    meta = json.loads((bundle / "mapping.json").read_text())
    if hashes(service) != meta["files"]:
        raise ValueError("native and local Rust sources differ")
    if "build_inputs" in meta:
        if build_input_hashes(service) != meta["build_inputs"]:
            raise ValueError("native and local Cargo manifests or embedded assets differ")
    else:
        print("Historical bundle contains Rust source hashes only.", file=sys.stderr)
    for tool in ["llvm-cov", "llvm-profdata"]:
        if meta["llvm"] not in subprocess.check_output([tool, "--version"], text=True):
            raise ValueError(f"{tool} must match the native compiler's LLVM version")
    profiles = sorted((bundle / "profiles").glob("*.profraw"))
    if not all(any(p.name.startswith(prefix) for p in profiles) for prefix in ("reader-", "writer-", "unit-")):
        raise ValueError("missing live reader, writer or unit profiles")
    binaries = bundle / "bin"
    with tempfile.TemporaryDirectory() as scratch:
        merged = Path(scratch) / "merged.profdata"
        run(["llvm-profdata", "merge", "-sparse", *profiles, "-o", merged])
        command = ["llvm-cov", "export", binaries / "swiss-address-service"]
        for name in ["import-control", "unit-swiss-address-service", "unit-import-control"]:
            command.extend(["-object", binaries / name])
        command.extend([f"-instr-profile={merged}", "-format=lcov", "-skip-functions", "-skip-expansions",
                        f'-path-equivalence={meta["source"]},{service}', "-sources"])
        output = subprocess.check_output(command + [service / name for name in meta["files"]], text=True)
    # LLVM filters with the remapped path but writes its original source path in SF.
    old = "SF:" + meta["source"] + "/"
    lines = [("SF:" + str(service) + "/" + line[len(old):]) if line.startswith(old) else line
             for line in output.splitlines()]
    run([sys.executable, repo / "scripts/coverage-lines.py"], cwd=service, input="\n".join(lines), text=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["build", "report"])
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    (build if args.operation == "build" else report)(args.directory.resolve())
