"""Immutable pilot entry point. Checkout uses anonymous HTTPS on the fixed relay."""

import contextlib
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def revisions(environ):
    head = environ["SWISS_HEAD"]
    base = environ["SWISS_BASE"]
    for value in (head, base):
        if not re.fullmatch("[a-f0-9]{40}", value) or value == "0" * 40:
            raise ValueError("event must contain two existing SHA-1 commits")
    if environ["SWISS_EVENT"] == "pull_request":
        number = environ["SWISS_PR"]
        if not re.fullmatch("[1-9][0-9]{0,9}", number):
            raise ValueError("invalid PR number")
        title = environ["SWISS_TITLE"].encode("utf-8")
        if not 0 < len(title) <= 1024 or b"\n" in title or b"\r" in title:
            raise ValueError("invalid PR title length or line ending")
        return head, base, f"refs/pull/{number}/head", title
    if environ["SWISS_EVENT"] == "push" and environ["SWISS_REF"] == "refs/heads/main":
        return head, base, "refs/heads/main", None
    raise ValueError("unsupported event or ref")


def make_bundle(repository, destination, env, head, base, source_ref):
    # Empty bare repository and template. Git never checks out proposed files here.
    bare = destination.parent / "objects"
    git = ["git", "-c", "core.hooksPath=/dev/null", "-c", "http.followRedirects=false",
           "-c", "fetch.fsckObjects=true", "-c", "credential.helper="]

    def run(*args):
        # Server diagnostics may contain workflow command syntax. Report only which stage failed.
        return subprocess.run([*git, *args], env=env, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              check=True, timeout=180).stdout

    run("init", "--quiet", "--bare", "--template=", str(bare))
    git.extend(["-C", str(bare)])
    run("fetch", "--no-tags", "--no-recurse-submodules", repository,
        f"{source_ref}:refs/heads/review", "refs/heads/main:refs/heads/target")
    if run("rev-parse", "refs/heads/review").strip().decode() != head:
        raise ValueError("review ref moved since the event")
    if source_ref != "refs/heads/main" and run("rev-parse", "refs/heads/target").strip().decode() != base:
        raise ValueError("target ref moved since the event")
    run("merge-base", "--is-ancestor", base, "refs/heads/target")
    run("bundle", "create", str(destination), "refs/heads/review", "refs/heads/target")
    destination.chmod(0o444)


def diagnostic_tail(output):
    """Render a bounded excerpt as inert, single-line messages in the Actions console."""
    plain = re.sub(rb"\x1b\[[0-9;]*m", b"", output)
    lines = plain.rstrip(b"\n").split(b"\n")[-32:]
    for line in lines:
        # ascii() escapes terminal controls, non-ASCII formatting and invalid bytes.
        literal = ascii(line.decode("utf-8", errors="backslashreplace"))[1:-1]
        literal = re.sub(r"([:#])(?=\1)", r"\1 ", literal)
        yield "| " + (literal if len(literal) <= 380 else literal[:377] + "...")


def run_payload(tools, ca_bundle, payload, identity, bundle, head, base):
    args = [
        f"{tools}/bwrap", "--unshare-user", "--unshare-pid", "--unshare-uts", "--unshare-ipc",
        "--uid", "1000", "--gid", "1000", "--new-session", "--die-with-parent", "--cap-drop", "ALL", "--clearenv",
        "--ro-bind", "/nix/store", "/nix/store",
        "--ro-bind", "/nix/var/nix/daemon-socket", "/nix/var/nix/daemon-socket",
        "--ro-bind", str(bundle), "/input.bundle",
        "--ro-bind", "/etc/resolv.conf", "/etc/resolv.conf",
        "--ro-bind", "/etc/hosts", "/etc/hosts",
        "--ro-bind", f"{identity}/passwd", "/etc/passwd",
        "--ro-bind", f"{identity}/group", "/etc/group",
        "--symlink", f"{tools}/sh", "/bin/sh", "--symlink", f"{tools}/env", "/usr/bin/env",
        "--dev", "/dev", "--proc", "/proc", "--tmpfs", "/tmp", "--chdir", "/tmp",
        "--setenv", "PATH", tools, "--setenv", "NIX_REMOTE", "daemon",
        # Collect more frequently during flake evaluation within the 4 GiB worker limit.
        "--setenv", "GC_FREE_SPACE_DIVISOR", "40",
        "--setenv", "NIX_CONFIG", "experimental-features = nix-command flakes\nsubstitute = false\nsubstituters =",
        "--setenv", "NIX_SSL_CERT_FILE", ca_bundle, "--setenv", "SSL_CERT_FILE", ca_bundle,
        "--setenv", "GIT_CONFIG_NOSYSTEM", "1", "--setenv", "GIT_TERMINAL_PROMPT", "0",
        "--", payload, head, base,
    ]
    # The systemd worker already runs as the dedicated guest ci-job identity.
    with subprocess.Popen(args, env={},
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, close_fds=True) as process:
        tail = b""
        while chunk := process.stdout.read(16384):
            tail = (tail + chunk)[-8192:]
        code = process.wait()
    if tail:
        print(f"Isolated checks exited with status {code}. Final output:")
        for line in diagnostic_tail(tail):
            print(line)
    return code if code >= 0 else 128 - code


def check_event(request):
    origin, tools, ca_bundle, payload, identity, probe = sys.argv[1:]
    if request == {"probe": True}:
        with tempfile.NamedTemporaryFile() as fixture:
            return run_payload(tools, ca_bundle, probe, identity, Path(fixture.name), "", "")
    head, base, ref, title = revisions(request)
    env = {
        "PATH": tools, "GIT_ALLOW_PROTOCOL": "https", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0",
        "GIT_SSL_CAINFO": ca_bundle, "LC_ALL": "C",
    }
    if title is not None:
        subprocess.run(["repository-check", "title"], env=env, input=title,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    print(f"Checking {base}..{head}", flush=True)
    with tempfile.TemporaryDirectory(prefix="swiss-ci-", dir="/tmp") as work:
        path = Path(work)
        bundle = path / "source.bundle"
        make_bundle(origin + "/joel/swiss-address.git", bundle, env, head, base, ref)
        return run_payload(tools, ca_bundle, payload, identity, bundle, head, base)


def serve():
    log = io.StringIO()
    code = 1
    with contextlib.redirect_stdout(log):
        try:
            line = sys.stdin.buffer.readline(8193)
            if len(line) > 8192 or not line.endswith(b"\n"):
                raise ValueError("invalid worker request length")
            request = json.loads(line)
            if not isinstance(request, dict):
                raise ValueError("expected an event")
            code = check_event(request)
        except (ValueError, KeyError, OSError, TypeError, AttributeError, subprocess.SubprocessError) as error:
            print("Pilot verification failed (" + type(error).__name__ + ")")
    print(json.dumps({"code": code, "log": log.getvalue()}), flush=True)


if __name__ == "__main__":
    serve()
