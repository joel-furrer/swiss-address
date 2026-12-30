# Contributing to SwissAddress

Open issues and proposed changes on the public GitHub repository. Include the affected release, the behavior you expected and a minimal synthetic example. Use a GitHub pull request and wait for review and hosted checks. Preserve any required Forgejo checks on installations that use that mirror. Contributors can run the same local checks without a Forgejo account or access to the reference installations. [Public issues](https://github.com/joel-furrer/swiss-address/issues) · [Security reports](SECURITY.md)

## Development environment

Use a full clone, the locked x86_64-linux Nix development shell and the repository hooks. Run `nix develop`, `just setup`, `just test`, `just ci` and `just coverage`. Test the packaged CLI with `nix build .#checks.x86_64-linux.distribution` and boot the isolated service test with `nix build .#module-test`. The latter uses software emulation and an intentionally disconnected DSN. Follow [live acceptance](docs/acceptance.md) separately with an authorized project test database. Keep real data, upstream manuals, IBM libraries, credentials and logs out of commits and bug reports.

Inside the development shell, the application checks are `cargo build --workspace --locked`, `cargo test --workspace --locked`, `cargo fmt --all -- --check` and `cargo clippy --workspace --all-targets --locked -- -D warnings`. Build the headless feature set with `cargo build -p swiss-address --no-default-features --locked`. The independent research probe has a separate lockfile. Run `nix build --no-link .#checks.x86_64-linux.documentation` to check repository-local Markdown links and heading fragments.

For an existing requirement, cite its [requirement ID](docs/requirements.md) and describe how to verify the change. Use a task branch, scoped Conventional Commits, a reviewed PR and hosted CI.

## Versions

The workspace package version identifies the application. Use Semantic Versioning for releases. Within 0.x, use a new minor version for incompatible public CLI or configuration changes. Keep the HTTP contract independently versioned under /api/v1. Db2 migration numbers and recorded checksums identify schema state. The archive SHA-256 identifies the dataset edition. Its header date is a separate field.

## Release procedure

1. Update the workspace package version, root Cargo.lock and changelog together. Review applicable code, dependency and third-party distribution rights.
2. From a clean checkout, build and install the package in an empty profile, execute its CLI and run the locked checks and isolated service test. Record the exact tree and outputs.
3. Verify the driver and migrations on CHADDRT, import a real archive, exercise a newer edition, interruption, concurrency, rollback and cleanup, and compare API behavior across publication. Verify the documented external integration examples.
4. Review the actual diff and hosted result, integrate through the protected branch, verify the integrated tree and repeat essential checks. Roll out the versioned application, confirm the active dataset and preserve the last working release.
5. Obtain maintainer approval before publishing a release. Keep existing tags and assets immutable. Tag a release only after its acceptance criteria, software license and public-history audit are complete. Exclude proprietary binaries and data from artifacts. Record any limits in the release notes.

## Review a release candidate

Use the [acceptance matrix](docs/reviews/release-acceptance.md) and keep the product and workflow control commits separate. Historical results apply to their exact inputs. Compare migration bytes, lockfiles and all five evaluated paths before transferring any evidence. Rebuild changed outputs on the desktop and an independent standard hosted runner without substituting the compared candidates. Require the complete restricted event separately. Never put IBM files, private archives, credentials, guest disks or raw protected logs into public artifacts.

Review the actual prospective integration tree. Keep the registered workflow, its immutable actions and its independent pin intact. Coordinate the Pages refresh on main separately from release approval. A version or lockfile edit changes the release inputs and requires renewed checks before publishing.

For the current development packages, run `bash .github/qualification/portable-identities.sh` from the same clean Git tree with Nix and jq installed. Compare both SHA-256 lines with the Portable directory job. The first covers nine output paths and NAR hashes, including all six CLI variants. The second includes every runtime dependency. The script checks the files against their registered hashes. It permits cached builds, so a match alone cannot establish independent reproduction. Preserve the separate forced rebuild and restricted qualification requirements above.

## Publish a documentation version

1. Prepare a release-specific documentation commit. Replace the development site label in `scripts/build-manual.py`, check the backend claims and update executable pins and examples. Its Nix `manual` output must identify the reviewed revision in the footer.
2. Add the label and full reviewed **documentation commit** to `versions` in [the Pages version list](docs/pages/versions.json). Add a matching `descriptions` entry summarizing the version's backend scope. Preserve all earlier pins.
3. Change `stable` only after the software release is stable. Review the stable entry links in [the landing page](docs/pages/index.html). The selector always puts current stable and development first, followed by the remaining versions in file order.
4. [Preview the assembled site](docs/guide/development.md#check-diagrams-and-versions). Check the new label, version-specific commands, search and links from previous versions.

Open a documentation PR against main. CI builds the pinned manuals and assembles their version-specific routes, search indexes and selector. After merge, Pages deploys the result. The [documentation landing page](https://joel-furrer.github.io/swiss-address/) lists every version. Existing unversioned deep links serve the current stable manual.
