# SwissAddress release checkpoint

## Independent NixOS qualification

[M10 issue #58](http://localhost:3000/joel/swiss-address/issues/58) is open on
`m10/58-independent-nixos`, based on public commit `22da0fb`. The new guest
booted with its approved four vCPUs, 8192 MiB RAM, original host-only adapter
and a second NAT adapter. Dedicated SSH and administrative recovery worked
after restart. The public 0.2.0 CLI applied and replayed all six migrations
on the new POSTDATA database. The local Db2 12.1.5 Community server ingested
the October directory. The later ZIP has a December 19 effective date and is
staged privately. [PR #59](http://localhost:3000/joel/swiss-address/pulls/59)
contains the first-install example and client name correction. Verify the live
edition, recovery drills, protected CI and reboot before closing #58. If the
PR has merged, reconcile the reviewed tree with the public mirror and guest lock.

## Native runtime

Protected PR #54 merged as `568893e` and deployed the qualified 0.2.0 native application on Rocky, replacing the earlier PR #49 release. The deployment preserved the October 17 edition in CHADDR with 4,094,306 rows. PR #52 merged as `2dea490` after hosted run 50. The isolated runner uses its seeded store and displays bounded job output. [Reference deployment](docs/operations.md) · [Runtime architecture](docs/adr/0003-native-workspace.md)

PR #53 merged as `9d5faf4` after hosted run 53. The corrected native migrator applied all six migrations to an empty CHADDRI database. The dedicated CHADDRNX reader queried CHADDRT from a NixOS workstation and from a booted headless module guest. The temporary test password was locked afterward. A separate NixOS writer published and replayed a nine-record edition against an isolated restored database. The locked workspace passed 57 tests and strict Clippy. A fresh Nix profile ran the CLI with an empty utility search path. Its nine runtime store paths contain the Rust application and unixODBC. Operators supply IBM components and publisher archives separately. [Db2 and NixOS qualification](docs/acceptance.md#m09-native-rust-qualification)

CHADDRQ published both unchanged publisher archives, replayed both digests, reconciled the 74 source fields and restored October. A full-volume synthetic publication served 324 consistent searches. Guarded cleanup resumed after a transaction log exhaustion error and reclaimed every synthetic row. An isolated Db2 instance restored the CHADDRI fixture from physical backup and verified all six migration checksums. CHADDRI retains the first-install fixture, and CHADDRT retains the integration and recovery test editions. The independently installed verifier accepts an explicitly selected project database. [Import and verification](ingest/README.md)

## Foundation

M00 and [issues #9](http://localhost:3000/joel/swiss-address/issues/9) and [#11](http://localhost:3000/joel/swiss-address/issues/11) are closed. The signed-in repository owner observed the failed required check blocking immediate merge on [run 43](http://localhost:3000/joel/swiss-address/actions/runs/43). [Run 45](http://localhost:3000/joel/swiss-address/actions/runs/45) passed on the same base, Forgejo reported automatic merge eligibility, and the authenticated account had merge permission. [PR #35](http://localhost:3000/joel/swiss-address/pulls/35) was closed unmerged.

## Release records

The project code uses MIT. Published API v1, application 0.2.0, database schema 006 and publisher edition dates have independent version histories. Native Db2 TLS, additional architectures and an OCI distribution have separate qualification requirements. [Release procedure](CONTRIBUTING.md#release-procedure) · [Changelog](CHANGELOG.md)
