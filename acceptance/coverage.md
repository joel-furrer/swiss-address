# Native Rust coverage against Db2

Historical recipe for M08 at `a5c8486`. For the native workspace use `nix develop -c just coverage` from the repository root.

Use CHADDRT with a published real edition and the deployed project roles. The Rocky measurement used its packaged Rust 1.92.0 and LLVM 21.1.8. The release and local quality gates use the pinned Nix toolchain. Instrumentation is confined to the test binaries. The report counts mapped production lines separately from inline test bodies across the HTTP server and import-control binary.

**NixOS developer, from the reviewed checkout.** Prepare the locked vendor tree in a temporary directory and transfer only the tracked measurement inputs. Record the printed Rocky directory as `D` for the remaining commands. Use the project SSH configuration with strict host verification and agent forwarding disabled.

```bash
set -euo pipefail
sshopt=(-F "$HOME/.ssh/config" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no)
D=$(ssh "${sshopt[@]}" swiss-address-vm 'mktemp -d /tmp/swiss-address-measure.XXXXXXXX')
V=$(mktemp -d)
nix develop --no-update-lock-file -c cargo vendor --locked --manifest-path service/Cargo.toml "$V/vendor" >/dev/null
git archive HEAD service acceptance | ssh "${sshopt[@]}" swiss-address-vm "tar -xf - -C '$D'"
tar -C "$V" -czf - vendor | ssh "${sshopt[@]}" swiss-address-vm "tar -xzf - -C '$D'"
ssh "${sshopt[@]}" swiss-address-vm "python3 -B '$D/acceptance/native_coverage.py' build '$D'"
printf 'Rocky measurement directory: %s\n' "$D"
```

**Rocky administrator, in Bash.** Set `D` to that exact directory. The build uses installed `cargo`, `rustc` and `/usr/lib64/libodbc.so.2`, and runs unit tests. Install its two instrumented executables into a fresh test directory. Reserve localhost port 8787 and the `swiss-address-coverage` test unit for this run. Record the printed `LIVE` path.

```bash
set -euo pipefail
: "${D:?set the Rocky measurement directory}"
LIVE=$(sudo mktemp -d /var/lib/swiss-address/coverage.XXXXXXXX)
sudo chmod 0711 "$LIVE"
sudo install -d -m 0755 "$LIVE/bin"
sudo install -m 0755 "$D"/coverage/bin/{swiss-address-service,import-control} "$LIVE/bin/"
sudo install -d -o chaddrr -m 0700 "$LIVE/reader"
sudo install -d -o chaddrw -m 0700 "$LIVE/writer"
sudo systemd-run --unit=swiss-address-coverage --property=User=chaddrr \
    --property=EnvironmentFile=/etc/swiss-address/runtime.env \
    --setenv=SWISS_ADDRESS_DATABASE=CHADDRT --setenv=SWISS_ADDRESS_LISTEN=127.0.0.1:8787 \
    --setenv="LLVM_PROFILE_FILE=$LIVE/reader/reader-%m-%p.profraw" "$LIVE/bin/swiss-address-service"
printf 'Rocky live profile directory: %s\n' "$LIVE"
```

**NixOS developer.** Forward local port 18787 to the test server in a separate terminal with `ssh -F "$HOME/.ssh/config" -N -o ExitOnForwardFailure=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no -L 127.0.0.1:18787:127.0.0.1:8787 swiss-address-vm`. Run the API and Chromium commands from the [delivery acceptance](../docs/acceptance.md) with `http://127.0.0.1:18787`. For repeatable reader coverage, exercise the known historical unique/ambiguous fixtures when available.

**Rocky administrator.** Set `ZIP` to an original archive readable by `chaddrw` whose digest is already published on CHADDRT. Recovery exercises a new, deliberately ineligible synthetic attempt. Replay exercises the existing published digest. Stop the test unit gracefully to let LLVM flush its reader profile.

```bash
: "${ZIP:?set a previously published CHADDRT archive}"
sudo -u chaddrw bash -se -- "$LIVE" "$ZIP" <<'RUN'
set -a
source /etc/swiss-address/runtime.env
set +a
set -o pipefail
export PATH="$1/bin:/opt/swiss-address/current/bin:/opt/ibm/db2/V12.1/bin:/usr/bin:/bin"
export LLVM_PROFILE_FILE="$1/writer/writer-%m-%p.profraw"
share=/opt/swiss-address/current
python3 -B "$share/ingest/test_interruption.py" --work-parent "$1/writer" --dictionary "$share/share/dictionary.tsv"
# A fresh LIVE directory contains exactly one receipt for the test's closed, synthetic attempt.
python3 -B - "$1/writer" <<'PROBE'
from pathlib import Path
import subprocess, sys
receipt, = Path(sys.argv[1]).glob("recovery-test-*/import-*/attempt")
database, attempt = receipt.read_text().split()
assert database == "CHADDRT" and attempt.isdigit()
control = ["import-control", database]
assert subprocess.check_output(control + ["state", attempt], text=True).strip() == "FAILED"
manifest = dict(line.split("=", 1) for line in (receipt.parent / "stage/manifest").read_text().splitlines())
subprocess.run(control + ["provenance", attempt, *(manifest[k] for k in
    ("archive_sha256", "member_sha256", "archive_name", "archive_bytes", "member_bytes"))], check=True)
result = subprocess.run(control + ["publish", attempt], capture_output=True, text=True)
assert result.returncode == 1 and "SQLSTATE 75012" in result.stderr
PROBE
python3 -B "$share/ingest/import.py" CHADDRT "$2" --work-parent /var/lib/swiss-address/imports --dictionary "$share/share/dictionary.tsv"
RUN
sudo -u chaddrr bash -se -- "$LIVE" <<'ROLE'
set -a
source /etc/swiss-address/runtime.env
set +a
export LLVM_PROFILE_FILE="$1/reader/writer-wrong-reader-%m-%p.profraw"
if "$1/bin/import-control" CHADDRT state 1 >"$1/reader/role.log" 2>&1; then exit 1; fi
grep -Fx 'import-control: unexpected database or importer identity' "$1/reader/role.log"
ROLE
sudo systemctl stop swiss-address-coverage.service
sudo bash -se -- "$LIVE" "$D" <<'COLLECT'
for file in "$1"/{reader,writer}/*.profraw; do
    install -o bbwuser -m 0600 "$file" "$2/coverage/profiles/"
done
COLLECT
```

**NixOS developer.** Fetch the matched binaries, mapping and profiles from the original measurement directory. The reporting helper checks source hashes and LLVM version, merges only the supplied run and applies the same line-count rules as `just coverage`.

```bash
bundle=$(mktemp -d)
ssh "${sshopt[@]}" swiss-address-vm "tar -C '$D' -czf - coverage" | tar -C "$bundle" -xzf -
nix shell --no-update-lock-file --inputs-from . nixpkgs#llvmPackages_21.llvm -c \
    python3 -B acceptance/native_coverage.py report "$bundle/coverage"
```

The original M06 acceptance run covered 489 of 517 mapped production lines (94.58%) and all 34 mapped inline-test lines. It included live browser/API requests, rejected publication of a failed attempt, a repeated provenance registration and refusal of the reader identity at the writer entry point. Each report depends on the scenarios actually exercised.

For M07, run both the [guided API suite](cascade_api.py) with `--history` and the browser suite against the instrumented CHADDRT service before stopping it. The [release acceptance](../docs/acceptance.md#guided-directory-m07) records the measured production and inline-test totals.
