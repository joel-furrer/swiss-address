[default]
default:
    @just --list

# Install the pinned pre-commit and commit-msg stages for this checkout.
setup:
    #!/usr/bin/env bash
    set -euo pipefail
    # Keep the installed hooks' Nix closure alive between development shells.
    common_dir=$(git rev-parse --path-format=absolute --git-common-dir)
    hook_tools="$common_dir/swiss-address-hook-tools"
    nix build --no-update-lock-file --out-link "$hook_tools" .#repository-hooks
    "$hook_tools/bin/install-repository-hooks"

# Format Nix and Rust sources.
fmt:
    nix fmt --no-update-lock-file
    cargo fmt --all
    cargo fmt --manifest-path service/Cargo.toml --all

# Exercise the Rust toolchain and repository gates in disposable fixtures.
test:
    nix build --no-update-lock-file --no-link .#checks.x86_64-linux.toolchain .#checks.x86_64-linux.repository .#checks.x86_64-linux.application .#checks.x86_64-linux.service .#checks.x86_64-linux.ingestion

# Check the index for prohibited paths and scan staged changes for secrets.
lint:
    repository-check staged

# Check the locked flake, source formatting, and Rust toolchain.
check: lint
    nix flake check --no-update-lock-file

# Run the checks and audit all commits reachable from HEAD.
ci: check
    repository-check history

# Measure the application with LLVM tools matched to the pinned Rust compiler.
coverage:
    #!/usr/bin/env bash
    set -euo pipefail
    out=$(mktemp)
    trap 'rm -f "$out"' EXIT
    export SWISS_COVERAGE_SCRIPT="$PWD/scripts/coverage-lines.py"
    for crate in . service; do
        echo "Coverage for $crate"
        (cd "$crate" && nix shell --no-update-lock-file --inputs-from "$OLDPWD" nixpkgs#cargo-llvm-cov nixpkgs#llvmPackages_21.llvm nixpkgs#python3 -c bash -ec 'export LLVM_COV="$(command -v llvm-cov)" LLVM_PROFDATA="$(command -v llvm-profdata)"
            cargo llvm-cov --locked --all-targets --lcov --output-path "$1"
            cargo llvm-cov report --summary-only
            python3 "$SWISS_COVERAGE_SCRIPT" < "$1"' _ "$out")
    done
