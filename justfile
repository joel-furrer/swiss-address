[default]
default:
    @just --list

# Format repository Nix files.
fmt:
    nix fmt --no-update-lock-file

# Build and exercise the pinned Rust toolchain in the Nix build sandbox.
test:
    nix build --no-update-lock-file --no-link .#checks.x86_64-linux.toolchain

# Check the locked flake, source formatting, and Rust toolchain.
check:
    nix flake check --no-update-lock-file

# Run the same complete checks on an automation runner.
ci: check
