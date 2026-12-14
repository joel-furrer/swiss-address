# SwissAddress release checkpoint

## Final release

0.2.0 is feature-frozen. The [closure work package #65](http://localhost:3000/joel/swiss-address/issues/65) records the reviewed release SHA, tag, protected checks and GitHub publication. PR #64 integrated the installation refinement at `06bbdd974fdad525adb90181b84b99be2104cff0`. On 2026-12-14 the two installed CLIs, both HTTP APIs and both browser demos passed against the October edition. Rocky’s executable SHA-256 matched the reviewed Rocky build. POSTDATA’s verified backup and full qualification bundle were copied to private workstation storage with SHA-256 verification. The December 19 input remains staged privately. [Installation](examples/greenfield/README.md) · [Edition handover](docs/operations.md#december-2026-edition-on-postdata) · [Presentation](docs/presentation/README.md)

## Independent NixOS qualification

The independent guest runs SwissAddress 0.2.0 from public revision
`5f841b7980108b91d34bdc17badc371fc3851468`. [PR #59](http://localhost:3000/joel/swiss-address/pulls/59)
passed protected checks on its reviewed head and integrated tree. A fresh SSH
connection verified the published October directory after a full guest reboot.
The example lockfile reproduces the qualified release. [M10 issue #58](http://localhost:3000/joel/swiss-address/issues/58) · [Qualification evidence](docs/acceptance.md#independent-nixos-installation)

[M10 #61](http://localhost:3000/joel/swiss-address/issues/61) qualified direct
workstation access on branch `docs/61-private-web`. The native API on the
host-only address passed live HTTP and browser checks after reboot. The guest
retains its locked product release and Db2 loopback binding. The optional
Nginx configuration passed a separate private-network redirect and TLS proxy
test. [Web deployment modes](examples/greenfield/web-access.md)

[M10 #63](http://localhost:3000/joel/swiss-address/issues/63) refines the first
installation on branch `feat/63-nixos-install`, based on reviewed main
`0a8e1b3`. Packaged tools passed a private client installation and replay,
credential preservation and a populated-catalog refusal. The native migrator
verified the six existing checksums twice. Use the issue for the integration,
public revision and post-reboot verification. [Installation guide](examples/greenfield/README.md)

## Native runtime

Protected PR #54 merged as `568893e` and deployed the qualified 0.2.0 native application on Rocky, replacing the earlier PR #49 release. The deployment preserved the October 17 edition in CHADDR with 4,094,306 rows. PR #52 merged as `2dea490` after hosted run 50. The isolated runner uses its seeded store and displays bounded job output. [Reference deployment](docs/operations.md) · [Runtime architecture](docs/adr/0003-native-workspace.md)

PR #53 merged as `9d5faf4` after hosted run 53. The corrected native migrator applied all six migrations to an empty CHADDRI database. The dedicated CHADDRNX reader queried CHADDRT from a NixOS workstation and from a booted headless module guest. The temporary test password was locked afterward. A separate NixOS writer published and replayed a nine-record edition against an isolated restored database. The locked workspace passed 57 tests and strict Clippy. A fresh Nix profile ran the CLI with an empty utility search path. Its nine runtime store paths contain the Rust application and unixODBC. Operators supply IBM components and publisher archives separately. [Db2 and NixOS qualification](docs/acceptance.md#m09-native-rust-qualification)

CHADDRQ published both unchanged publisher archives, replayed both digests, reconciled the 74 source fields and restored October. A full-volume synthetic publication served 324 consistent searches. Guarded cleanup resumed after a transaction log exhaustion error and reclaimed every synthetic row. An isolated Db2 instance restored the CHADDRI fixture from physical backup and verified all six migration checksums. CHADDRI retains the first-install fixture, and CHADDRT retains the integration and recovery test editions. The independently installed verifier accepts an explicitly selected project database. [Import and verification](ingest/README.md)

## Foundation

M00 and [issues #9](http://localhost:3000/joel/swiss-address/issues/9) and [#11](http://localhost:3000/joel/swiss-address/issues/11) are closed. The signed-in repository owner observed the failed required check blocking immediate merge on [run 43](http://localhost:3000/joel/swiss-address/actions/runs/43). [Run 45](http://localhost:3000/joel/swiss-address/actions/runs/45) passed on the same base, Forgejo reported automatic merge eligibility, and the authenticated account had merge permission. [PR #35](http://localhost:3000/joel/swiss-address/pulls/35) was closed unmerged.

## Release records

The project code uses MIT. Published API v1, application 0.2.0, database schema 006 and publisher edition dates have independent version histories. Native Db2 TLS, additional architectures and an OCI distribution have separate qualification requirements. [Release procedure](CONTRIBUTING.md#release-procedure) · [Changelog](CHANGELOG.md)
