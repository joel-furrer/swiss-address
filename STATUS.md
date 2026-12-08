# SwissAddress release checkpoint

## Native runtime

Protected PR #49 merged as `34426eb` and deployed the 0.2.0 native application on Rocky. The deployment preserved the October 17 edition in CHADDR with 4,094,306 rows. PR #52 merged as `2dea490` after hosted run 50. The isolated runner uses its seeded store and displays bounded job output. [Reference deployment](docs/operations.md) · [Runtime architecture](docs/adr/0003-native-workspace.md)

PR #53 merged as `9d5faf4` after hosted run 53. The corrected native migrator applied all six migrations to an empty CHADDRI database. The dedicated CHADDRNX reader queried CHADDRT from a NixOS workstation and from a booted headless module guest. The locked workspace passed 57 tests and strict Clippy. A fresh Nix profile ran the CLI with an empty utility search path. Its nine runtime store paths contain the Rust application and unixODBC. Operators supply IBM components and publisher archives separately. [Db2 and NixOS qualification](docs/acceptance.md#m09-native-rust-qualification)

CHADDRQ published both unchanged publisher archives, replayed both digests, reconciled the 74 source fields and restored October. CHADDRI retains the first-install fixture, and CHADDRT retains the integration and recovery test editions. The independently installed verifier accepts an explicitly selected project database. [Import and verification](ingest/README.md)

## Foundation

M00 and [issues #9](http://localhost:3000/joel/swiss-address/issues/9) and [#11](http://localhost:3000/joel/swiss-address/issues/11) are closed. The signed-in repository owner observed the failed required check blocking immediate merge on [run 43](http://localhost:3000/joel/swiss-address/actions/runs/43). [Run 45](http://localhost:3000/joel/swiss-address/actions/runs/45) passed on the same base, Forgejo reported automatic merge eligibility, and the authenticated account had merge permission. [PR #35](http://localhost:3000/joel/swiss-address/pulls/35) was closed unmerged.

## Release records

The project code uses MIT. Published API v1, application 0.2.0, database schema 006 and publisher edition dates have independent version histories. Native Db2 TLS, additional architectures and an OCI distribution have separate qualification requirements. [Release procedure](CONTRIBUTING.md#release-procedure) · [Changelog](CHANGELOG.md)
