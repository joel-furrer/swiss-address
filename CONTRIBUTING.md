# Development and release

Use a full clone, the locked x86_64-linux Nix development shell and the repository hooks. Run `nix develop`, `just setup`, `just test`, `just ci` and `just coverage`. Test the packaged CLI with `nix build .#checks.x86_64-linux.distribution` and boot the isolated service test with `nix build .#module-test`. The latter uses software emulation and an intentionally disconnected DSN. Follow [live acceptance](docs/acceptance.md) separately with an authorized project test database. Keep real data, upstream manuals, IBM libraries, credentials and logs out of commits and bug reports.

Inside the development shell, the application checks are `cargo build --workspace --locked`, `cargo test --workspace --locked`, `cargo fmt --all -- --check` and `cargo clippy --workspace --all-targets --locked -- -D warnings`. Build the headless feature set with `cargo build -p swiss-address --no-default-features --locked`. The independent research probe has a separate lockfile.

Open a focused issue with its requirement ID and acceptance evidence. Use a task branch, scoped Conventional Commits, a reviewed PR and hosted CI. Report a suspected security issue privately to the repository owner with affected versions and a synthetic reproduction. Omit secrets and customer address data.

## Versions

The workspace package version identifies the application. Use Semantic Versioning for releases. Within 0.x, use a new minor version for incompatible public CLI or configuration changes. Keep the HTTP contract independently versioned under /api/v1. Db2 migration numbers and recorded checksums identify schema state. The archive SHA-256 identifies the dataset edition. Its header date is a separate field.

## Release procedure

1. Set the workspace package version and update the root Cargo.lock and update the changelog. Review applicable code, dependency and third-party distribution rights.
2. From a clean checkout, build and install the package in an empty profile, execute its CLI and run the locked checks and isolated service test. Record the exact tree and outputs.
3. Verify the driver and migrations on CHADDRT, import a real archive, exercise a newer edition, interruption, concurrency, rollback and cleanup, and compare API behavior across publication. Verify the documented external integration examples.
4. Review the actual diff and hosted result, integrate through the protected branch, verify the integrated tree and repeat essential checks. Roll out the versioned application, confirm the active dataset and preserve the last working release.
5. Tag a release only after its acceptance criteria, software license and public-history audit are complete. Exclude proprietary binaries and data from artifacts. Record any limits in the release notes.
