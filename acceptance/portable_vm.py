"""Fresh offline NixOS test with a privately supplied, authorized ZIP on stdin.

Run from the project root with the pinned Nix inputs available locally.
    python3 acceptance/portable_vm.py sqlite < /private/delivery.zip
    python3 acceptance/portable_vm.py postgres < /private/delivery.zip

Use a trusted checkout and a private Linux development host with KVM, tmpfs
and either no swap or RAM-only zram. No input path is passed to Nix or QEMU.
"""

import argparse
import os
from pathlib import Path
import resource
import shutil
import signal
import stat
import subprocess
import sys
import tempfile


def prepare(backend):
    # The Nix subprocess receives no archive descriptor, contents or filename.
    result = subprocess.run(
        ["nix", "build", "--offline", "--no-link", "--print-out-paths", "--impure",
         "--file", "acceptance/portable-vm.nix", "--argstr", "backend", backend],
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True, check=True,
    )
    return Path(result.stdout.strip()) / "bin/nixos-test-driver"


def check_host():
    mounts = (line.split() for line in Path("/proc/mounts").read_text().splitlines())
    if not any(row[1:3] == ["/dev/shm", "tmpfs"] for row in mounts):
        raise SystemExit("A private tmpfs workspace under /dev/shm is required")
    for line in Path("/proc/swaps").read_text().splitlines()[1:]:
        device = Path(line.split()[0])
        if (not device.match("/dev/zram[0-9]*")
                or (Path("/sys/block") / device.name / "backing_dev").read_text().strip() != "none"):
            raise SystemExit("Use a host without disk-backed swap")
    available = next(int(line.split()[1]) for line in Path("/proc/meminfo").read_text().splitlines()
                     if line.startswith("MemAvailable:"))
    if available < 24 * 1024**2 or shutil.disk_usage("/dev/shm").free < 16 * 1024**3:
        raise SystemExit("Need 24 GiB available RAM and 16 GiB free on /dev/shm")
    if not os.access("/dev/kvm", os.R_OK | os.W_OK):
        raise SystemExit("KVM is required")


def run(driver, scratch):
    env = {"HOME": str(scratch), "TMPDIR": str(scratch), "PATH": "/run/current-system/sw/bin"}
    with subprocess.Popen([driver], cwd=scratch, env=env, start_new_session=True,
                          stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL) as process:
        try:
            return process.wait(timeout=7300)
        finally:
            # Terminate any remaining guest processes on interruption or timeout.
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("backend", choices=("sqlite", "postgres"))
    backend = parser.parse_args().backend
    source = os.fstat(sys.stdin.fileno())
    if not stat.S_ISREG(source.st_mode) or not 0 < source.st_size <= 64 * 1024**2:
        raise SystemExit("Redirect an authorized regular ZIP of at most 64 MiB to stdin")
    check_host()
    driver = prepare(backend)
    check_host()
    os.umask(0o077)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    with tempfile.TemporaryDirectory(prefix="sa-", dir="/dev/shm") as tmp:
        scratch = Path(tmp)
        data = sys.stdin.buffer.read(source.st_size + 1)
        if len(data) != source.st_size:
            raise SystemExit("Input changed while being staged")
        (scratch / "delivery.zip").write_bytes(data)
        del data
        status = run(driver, scratch)
        phase = scratch / "phase"
        stage = phase.read_text() if phase.is_file() else "driver"
        if status or stage != "complete":
            if stage not in ("boot", "migrate", "stage", "import", "replay", "probe", "restart",
                             "switch", "reboot", "complete"):
                stage = "driver"
            raise SystemExit(f"{backend} guest failed during {stage}. Raw diagnostics suppressed.")
        for step in ("import", "replay"):
            print(backend, step, round(float((scratch / step).read_text()), 2), "seconds")
    print(backend, "passed fresh migration, import, edition and row count, search, validation, "
          "replay, restart, system switch and reboot. Temporary guest state removed.")


if __name__ == "__main__":
    main()
