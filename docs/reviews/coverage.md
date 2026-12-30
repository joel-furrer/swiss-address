# Measuring Rust coverage

Run from a clean checkout on x86_64 Linux as a non-root user with the Nix development shell. Allow loopback HTTP and a private local PostgreSQL socket. No IBM software or licensed delivery is needed.

```bash
git rev-parse HEAD
git status --short
nix develop --no-update-lock-file -c just coverage
```

The first report runs the locked workspace tests with all targets. The second includes the same instrumented binary running the distribution, SQLite, PostgreSQL and interrupted PostgreSQL commit probes. They use synthetic records, private temporary databases and the service's normal worker processes. The probes check observable results independently of the coverage counts.

The [line reporter](../../scripts/coverage-lines.py) requires every Rust source file under every workspace member's `src` directory. It counts LLVM-mapped lines with at least one hit, separating inline test functions and modules using the existing source classification. Both reports print module, crate and workspace totals. The LCOV files are `rust.lcov` and `combined.lcov` in Cargo's `target/llvm-cov-target` directory. Never merge results from different builds. A fresh run resets profiles.

## Engineering measurement on 30 December 2026

The baseline at `974029b` reproduced **2,193/4,880 (44.94%)** with workspace tests alone. The follow-up includes stricter recovery input validation and 94 Rust tests at `8c23e33`. The two columns separate the effect of adding tests from measuring previously uncounted processes. Retain the exact candidate's output alongside its Git revision for release review.

| Crate | Workspace tests | With synthetic acceptance |
| --- | ---: | ---: |
| Source | 929/988 | 934/988 (94.53%) |
| CLI | 90/197 | 181/197 (91.88%) |
| Client | 65/77 | 68/77 (88.31%) |
| Configuration | 204/213 | 205/213 (96.24%) |
| Db2 | 147/1,142 | 180/1,142 (15.76%) |
| SQLite and PostgreSQL directory | 300/1,053 | 1,006/1,053 (95.54%) |
| Db2 import | 346/718 | 346/718 (48.19%) |
| Protocol | 97/116 | 110/116 (94.83%) |
| HTTP service | 141/398 | 365/398 (91.71%) |
| **All production code** | **2,319/4,902 (47.31%)** | **3,395/4,902 (69.26%)** |

The new controls cover every strict prefix of stored and deflated fixtures, scoped identifier combinations, credential byte limits, mismatched administrator targets, incomplete receipts, links and FIFOs, import row size and late migration failures. The latter collide with migration 003, prove rollback of the 002 view and ledger entry on both engines, then retry. The PostgreSQL test separately checks rollback and a committed selection without client acknowledgement.

The portable storage modules measured 191/203 import lines, 150/157 edition-management lines and 260/265 query lines. Remaining gaps include malformed driver values, native TLS errors and system-level worker failures. The offline suite cannot execute the Db2 edition commands (0/165), comparison transaction (0/69), most native SQL, CLP orchestration or their success and recovery branches. These paths need the real driver, identities and server. See the [Db2 rehearsal and remaining gates](portable-results.md#live-db2-rehearsal).

Killed clients may never flush a profile. The SQLite child limited to 64 KiB also truncates its own LLVM file, so the harness isolates that incomplete profile. Its failure and integrity assertions still run. All application lines stay in the denominator. SQL, browser behavior, VM operations and separate production-binary runs need their own evidence.

## Optional private Db2 measurement

Use only a disposable licensed guest. Preserve the original instrumented build directory and checkout until reporting completes. Transfer the exact `target/llvm-cov-target/debug/swiss-address` binary and verify its SHA-256 inside the guest. Record that verified digest alone in a file named `cli.sha256`. Never replace a live service binary. For each test identity choose a separate private output directory and set `LLVM_PROFILE_FILE` to its absolute path followed by `/db2-%p-%m.profraw` in the actual child environment. Verify profiles are produced by the expected processes. Preserve normal role isolation. Stop services gracefully and retain the authorized commands, exit codes and outcomes separately.

Collect the profiles under unique names matching `db2-*.profraw` with the digest file in a new private directory. On the original build host, use the default Cargo target directory and run from the same checkout. Supply the collection path when prompted.

```bash
set -euo pipefail
umask 077
read -rp 'Private profile directory: ' profiles
dir=target/llvm-cov-target
test "$(sha256sum "$dir/debug/swiss-address" | cut -d' ' -f1)" = "$(cat "$profiles/cli.sha256")"
for file in "$profiles"/db2-*.profraw; do
    test -s "$file"
    cp "$file" "$(mktemp "$dir/db2-XXXXXXXX.profraw")"
done
nix develop --no-update-lock-file -c nix shell --no-update-lock-file --inputs-from . \
    nixpkgs#cargo-llvm-cov nixpkgs#llvmPackages_21.llvm nixpkgs#python3 -c bash -ec '
        export LLVM_COV="$(command -v llvm-cov)" LLVM_PROFDATA="$(command -v llvm-profdata)"
        cargo llvm-cov report --locked -p "*" --lcov --output-path target/llvm-cov-target/native.lcov
        python3 scripts/coverage-lines.py <target/llvm-cov-target/native.lcov'
```

Reject conflicting build identities, profile warnings or unaccounted failures. Record native coverage as a separate result. The instrumented binary is unsuitable for release timings or installed-package acceptance.
