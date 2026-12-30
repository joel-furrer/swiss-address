# Portable directory qualification

Development evidence for [work package 13](https://github.com/joel-furrer/swiss-address/issues/13) and [PR 14](https://github.com/joel-furrer/swiss-address/pull/14). No stable release decision follows from this rehearsal. Published v0.2.1 and v0.3.0-rc.1 use Db2 only.

## Scope

The starting GitHub main revision was `0ad18bfe4fb993aa5c98b314ca5931361fbfdc90`. All 73 baseline locked Rust tests passed. The implementation at `784274e` passed 85 locked tests and strict Clippy. The candidate retains HTTP v1, the original Db2 path and the published checksums for migrations 001–010. The [storage decision](../adr/0005-portable-directory.md) explains how the two new engines work. [Install and operate them](../guide/portable.md).

| Check | SQLite | PostgreSQL | IBM Db2 |
| --- | --- | --- | --- |
| Original ZIP, nine source families, field comparison, replay | Passed | Passed | Full import in progress |
| Query, guided selection, ambiguous results, pinning | Shared fixture | Shared fixture | Shared fixture on Rocky and NixOS |
| Concurrent publication, termination, activation and pruning | Synthetic test | Synthetic test | [Read timeouts under investigation](https://github.com/joel-furrer/swiss-address/issues/5) |
| Isolated backup and restore | Online backup API | Custom dump, separate database | Independent restore pending |
| Fresh NixOS guest, restart, configuration switch, reboot | Full ZIP | Full ZIP locally, synthetic TLS remotely | Fresh 001–010 and replay |
| Released upgrade | No earlier released schema | No earlier released schema | Historical upgrades only |

## Private rehearsal on 30 December 2026

The original authorized Swiss Post delivery contained 4,090,061 records, effective 2 January 2027. It was used exclusively in disposable stores before its effective date. The nine counts in tag order were 1, 5,040, 1,993, 2,111, 168,054, 27,141, 1,921,877, 41,967 and 1,921,877. No non-sentinel routing differences were recorded. The synthetic fixture separately exercises routing exceptions.

The Nix release-mode package from development revision `5da16c9` ran on a Ryzen 9 9950X NixOS host with local NVMe storage and about 60 GiB of usable RAM. Engines were bundled SQLite 3.55.0 and PostgreSQL 18.6 over a private Unix socket. These single-run values include a concurrent Db2 guest import. The second timing run started after the package builds finished. The initial import includes field verification and publication. Peak resident memory samples cover the CLI only, every 20 ms. Storage excludes sidecars, cluster-wide WAL and temporary space.

| Measurement | SQLite | PostgreSQL |
| --- | ---: | ---: |
| Initial import, seconds | 16.833 | 35.817 |
| CLI peak on import, KiB | 41,532 | 44,816 |
| Verify retained edition, seconds | 3.063 | 3.843 |
| Replay original ZIP, seconds | 4.491 | 4.707 |
| Database bytes | 387,928,064 | 797,480,639 |
| Backup bytes | 387,928,064 | 38,529,041 |
| Backup / restore, seconds | 0.433 / 0.422 | 4.373 / 8.819 |

A separate Python decoder compared dictionary-ordered field fingerprints with actual database exports. Each engine then served 200 postcode searches, 200 validation requests and eight guided responses. All 408 JSON results matched across engines and after restoration. The first two groups used four concurrent clients, one warm-up per route and a new loopback HTTP connection per request. Rows came from the first 200 numbered buildings in key order with a key divisible by 997. This sample cannot establish service-level guarantees.

| Before restore | p50 / p95 / p99 in ms | Requests per second |
| --- | --- | ---: |
| SQLite search | 1.02 / 1.75 / 3.28 | 3,477 |
| SQLite validation | 0.80 / 1.27 / 2.06 | 4,593 |
| PostgreSQL search | 3.00 / 4.33 / 9.72 | 1,227 |
| PostgreSQL validation | 2.56 / 3.71 / 5.75 | 1,438 |

In a separate synthetic scale run, SQLite scanned the building table before statistics collection. Targeted analysis brought the median search time from 667 ms to under 1 ms on that fixture. The importer maintains statistics in the publication transaction.

Two additional offline KVM guests each had four virtual CPUs, 4 GiB of RAM and a 12 GiB sparse memory-backed disk. SQLite import and replay took 17.45 and 4.64 seconds. PostgreSQL took 66.60 and 38.02 seconds. Timings include systemd unit startup. Each fresh installation checked the digest, record count, search and exact validation through replay, service restart, a generation switch and reboot. Guest state was discarded. Separate synthetic TLS and server restart tests exercised refusal and recovery. A transient 503 during database restart is possible.

## Independent review and follow-up

Independent agent reviews found mismatched import targets, incomplete metadata checks and database grants missing after restore. Corrective tests reject a conflicting Db2 alias and portable configuration, detect changes to a retained digest, filename or member size, and verify restricted access to the restored PostgreSQL database. Migration 003 records the import schema and provenance separately. Populated experimental stores require [reimport](../guide/portable.md#upgrade-a-development-installation). The tests also exercise SIGKILL in an open write transaction, concurrent publication, guarded rollback, a child-only SQLite file size limit and lock contention. A file limit exercises a write failure. It does not reproduce every full-filesystem failure.

A separate run with simultaneous builds took 18.659 s for SQLite and 55.074 s for PostgreSQL using the locked Cargo release profile. Median search times were 4.13 and 3.44 ms respectively. The runs used different build paths and host loads. They are unsuitable for estimating the cost of individual changes.

A damaged restore could also omit an inactive edition from the inventory if its routing audit row was missing. A missing intermediate reselection could make the wrong edition eligible for pruning. The administration path now checks receipt completeness and generation continuity before relying on the catalogue. Both regressions were tested on SQLite and PostgreSQL. Compare the active digest and generation with an independently protected inventory after restoration. These checks cannot detect every coherent rewrite or an older, internally consistent backup.

## Live Db2 rehearsal

The administrator confirmed both IBM licenses for disposable non-production guests. A fresh NixOS guest used the pinned Db2 Community 12.1.5 image with four virtual CPUs, 8 GiB guest RAM, a 6 GiB container memory limit and local virtual disks. The server was confined to the guest and a point-to-point test link to Rocky. The image manifest and layer digests were checked against the pinned distribution. No IBM files or licensed data are part of the public packages.

The fresh restrictive database applied migrations 001–010 and accepted a second migration run. A second provisioning request was refused. Reader and writer attempts to delete ledger rows failed with SQLSTATE 42501. A backup with active sessions failed before creating an image.

On a synthetic delivery, direct unverified publication failed with SQLSTATE 75030. Terminating a writer after the first committed family preserved the previous selection. After checking that the utility and writer sessions had ended, two recovery calls returned the same failed state with no lease. The verifier rejected an invalid archive, an equal-width field substitution, reordered rows, null changes, altered Unicode text and a leading-zero change. Only the original passed. Killing the paused coordinator after a successful verification and recovering the receipt identified the published result. This exercises a missing acknowledgement after a known commit. Actual loss of the database connection during COMMIT is still open. Guarded rollback and reactivation succeeded. Stale generation, active retirement and previous retirement were refused. Eligible rows were removed while the catalogue record remained.

Default Db2 uppercasing left sharp S unchanged. Three of 31 synthetic responses differed from the open-source engines. Using Swiss German case conversion on source text and folding both forms in bound inputs resolved those cases. All 31 responses then matched, including a Rocky Linux 9.9 reader with SELinux enforcing. A restrictive administrator umask had also prevented execution of the Rocky bundle. Repeated staging under umask 077 retained service access and rejected inaccessible existing trees and a corrupted transfer.

The separately supplied full 12.1.5 client matched its recorded SHA-256. Fresh NixOS client installation, restart and TLS tests included refusal of an untrusted issuer and a mismatched peer name. Those TLS checks ended at a controlled protocol endpoint. The local Community test used the co-located client profile. Rocky used the full IBM client against the live server.

## Reproduction

Run public tests on synthetic data only. For private testing review the code, disable shell tracing, use private scratch space outside Git, protect diagnostics and keep at least 30 GiB free. Run from the checkout on Linux. The NixOS tests need KVM, cached dependencies, sufficient tmpfs and no disk-backed swap. Supply the original ZIP outside the Nix store.

```bash
nix build --no-update-lock-file --no-link .#checks.x86_64-linux.portable
nix build --no-update-lock-file --no-link .#portable-test-kvm
nix develop --no-update-lock-file -c cargo build --release --locked -p swiss-address
read -rp 'Private authorized delivery path: ' archive
umask 077
nix shell --no-update-lock-file --inputs-from . nixpkgs#python3 nixpkgs#postgresql \
    -c python3 acceptance/portable_private.py target/release/swiss-address "$archive"
python3 acceptance/portable_vm.py sqlite < "$archive"
python3 acceptance/portable_vm.py postgres < "$archive"
```

For a three-engine synthetic check, run the following inside an isolated test environment with Python, PostgreSQL tools and the full CLI. Create the fixture once. Publish that exact ZIP through the [Db2 administration procedure](../product.md#initial-import-and-update) in a disposable empty project database before running the comparison. Use a non-root OS account for the PostgreSQL test cluster.

```bash
python3 acceptance/db2_fixture.py --write "$private_directory/fixture.zip"
# After publication, check the loopback reader.
python3 acceptance/db2_fixture.py --port 8786 --compare-with "$(command -v swiss-address)"
```

After separately confirming the Db2 server identity and publishing the same authorized original, run `python3 acceptance/portable_private.py "$(command -v swiss-address)" "$archive" --compare-db2-port 8786` on the isolated reader host. This creates a fresh SQLite reference. It checks the active digest before sending any example addresses to the loopback API. Keep query logs private. This comparison measures observable behavior. It cannot establish the server engine or replace the [independent field audit](../../ingest/verify_edition.py).

## Remaining gates

Keep the [independent RC gates](rc1-results.md#release-and-site-decisions) open, including DB-05, human acceptance, accessibility, distribution review and reproducibility. Requalify the exact release revision and verify published artifacts before recommending a stable upgrade.
