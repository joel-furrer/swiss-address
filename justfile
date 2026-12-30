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

# Exercise the Rust toolchain and repository gates in disposable fixtures.
test:
    nix build --no-update-lock-file --no-link .#checks.x86_64-linux.toolchain .#checks.x86_64-linux.repository .#checks.x86_64-linux.workspace

# Check the index for prohibited paths and scan staged changes for secrets.
lint:
    repository-check staged

# Check the locked flake, source formatting, and Rust toolchain.
check: lint
    nix flake check --no-update-lock-file

# Run the checks and audit all commits reachable from HEAD.
ci: check consumer rocky-bundle
    repository-check history

# Verify the release archive layout under a restrictive administrator umask.
rocky-bundle:
    #!/usr/bin/env bash
    set -euo pipefail
    umask 077
    bundle=$(mktemp -d)
    trap 'rm -rf -- "$bundle"' EXIT
    bash deploy/bundle.sh "$bundle"
    test "$(stat -c %a "$bundle")" = 700
    test "$(stat -c %a "$bundle/SHA256SUMS")" = 644
    test -z "$(find "$bundle" -mindepth 1 -type d ! -perm 0755 -print -quit)"
    (cd "$bundle" && sha256sum --check --strict --status SHA256SUMS)

# Measure the application with LLVM tools matched to the pinned Rust compiler.
coverage:
    #!/usr/bin/env bash
    set -euo pipefail
    out=$(mktemp)
    trap 'rm -f "$out"' EXIT
    export SWISS_COVERAGE_SCRIPT="$PWD/scripts/coverage-lines.py"
    nix shell --no-update-lock-file --inputs-from . nixpkgs#cargo-llvm-cov nixpkgs#llvmPackages_21.llvm nixpkgs#python3 -c bash -ec 'export LLVM_COV="$(command -v llvm-cov)" LLVM_PROFDATA="$(command -v llvm-profdata)"
        cargo llvm-cov --workspace --locked --all-targets --lcov --output-path "$1"
        cargo llvm-cov report --summary-only
        python3 "$SWISS_COVERAGE_SCRIPT" < "$1"' _ "$out"

# Evaluate a separate flake with the working tree as its sole application input.
consumer:
    #!/usr/bin/env bash
    set -euo pipefail
    consumer=path:./nix/tests/consumer#checks.x86_64-linux
    args=(--offline --no-write-lock-file --override-input swiss-address "$PWD" --raw)
    hosts=$(nix eval "${args[@]}" "$consumer" --apply 'checks: builtins.concatStringsSep " " (builtins.attrNames checks)')
    test -n "$hosts"
    for host in $hosts; do
        printf '%s ' "$host"
        nix eval "${args[@]}" "$consumer.$host.drvPath"
        echo
    done

# Evaluate independent host templates with the pinned release available locally.
host-templates:
    #!/usr/bin/env bash
    set -euo pipefail
    fixture=$(mktemp -d)
    trap 'rm -rf -- "$fixture"' EXIT
    mkdir -p "$fixture/host" "$fixture/guest/modules"
    cp examples/host/{cli.nix,flake.nix,flake.lock} "$fixture/host/"
    cp examples/greenfield/modules/foundation.nix "$fixture/guest/modules/"
    cat > "$fixture/host/configuration.nix" <<'NIX'
    {
      fileSystems."/" = { device = "/dev/disk/by-label/fixture"; fsType = "ext4"; };
      boot.loader.grub.devices = [ "nodev" ];
      system.stateVersion = "26.05";
    }
    NIX
    # Only evaluate this disposable configuration. No IBM inputs or host activation.
    cp "$fixture/host/configuration.nix" "$fixture/guest/base.nix"
    cat > "$fixture/guest/configuration.nix" <<'NIX'
    {
      imports = [ ./base.nix ];
      services.swiss-address-db2.acceptLicense = true;
    }
    NIX
    nix eval --offline --no-update-lock-file --raw "path:$fixture/host#nixosConfigurations.address.config.system.build.toplevel.drvPath"
    echo
    # Replace the checkout-relative URL as on a standalone host, then pin the snapshot.
    candidate=$(nix eval --offline --impure --raw --expr '(builtins.getFlake ("git+file://" + toString ./.)).outPath')
    sed "s|path:\.\./\.\.|path:$candidate|" examples/greenfield/flake.nix > "$fixture/guest/flake.nix"
    nix flake lock --offline "path:$fixture/guest"
    for host in postdata-bootstrap postdata; do
        nix eval --offline --no-update-lock-file --raw "path:$fixture/guest#nixosConfigurations.$host.config.system.build.toplevel.drvPath"
        echo
    done
