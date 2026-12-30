#!/usr/bin/env bash
# Run the ordinary Rust suite before collecting any black-box profiles.
set -euo pipefail
umask 077
export LLVM_COV="$(command -v llvm-cov)" LLVM_PROFDATA="$(command -v llvm-profdata)"
target=$(cargo metadata --locked --no-deps --format-version 1 |
    python3 -c 'import json, sys; print(json.load(sys.stdin)["target_directory"])')
export CARGO_LLVM_COV_TARGET_DIR="$target/llvm-cov-target"
dir=$CARGO_LLVM_COV_TARGET_DIR
mkdir -p "$dir"
cargo llvm-cov --workspace --locked --all-targets --lcov --output-path "$dir/rust.lcov"
echo "Locked workspace tests"
python3 scripts/coverage-lines.py < "$dir/rust.lcov"

# Use the same instrumented executable as the Cargo integration tests.
# Each service, reader and writer must be able to flush its own profile.
binary="$dir/debug/swiss-address"
run_probe() {
    env -i PATH="$PATH" LC_ALL=C.UTF-8 TMPDIR="${TMPDIR:-/tmp}" \
        LLVM_PROFILE_FILE="$dir/acceptance-%p-%m.profraw" \
        python3 -B "$1" "$binary" "${@:2}"
}
run_probe acceptance/package.py docs/openapi.json examples/config.toml
run_probe acceptance/portable.py
run_probe acceptance/portable_lifecycle.py
run_probe acceptance/postgres_commit.py
profiles=("$dir"/acceptance-*.profraw)
if [[ ! -s "${profiles[0]}" ]]; then
    echo "Acceptance suite did not produce any LLVM profiles" >&2
    exit 1
fi
# Without -p the report only contains the workspace root package.
cargo llvm-cov report --locked -p '*' --lcov --output-path "$dir/combined.lcov"
echo "Workspace tests with CLI, HTTP and database acceptance"
python3 scripts/coverage-lines.py < "$dir/combined.lcov"
