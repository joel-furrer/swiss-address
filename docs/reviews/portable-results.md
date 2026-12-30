# Portable directory qualification

Development evidence for [work package 13](https://github.com/joel-furrer/swiss-address/issues/13) and [PR 14](https://github.com/joel-furrer/swiss-address/pull/14). No stable release decision follows from this rehearsal. Published v0.2.1 and v0.3.0-rc.1 use Db2 only.

## Scope

The starting GitHub main revision was `0ad18bfe4fb993aa5c98b314ca5931361fbfdc90`. All 73 baseline locked Rust tests passed. The implementation at `6fa41cd` passed 84 locked tests and strict Clippy. The candidate retains HTTP v1, the original Db2 path and the published checksums for migrations 001–010. The [storage decision](../adr/0005-portable-directory.md) explains how the two new engines work. [Install and operate them](../guide/portable.md).

| Check | SQLite | PostgreSQL | IBM Db2 |
| --- | --- | --- | --- |
| Original ZIP, nine source families, field comparison, replay | Passed | Passed | Historical qualification only |
| Query, guided selection, ambiguous results, pinning | Shared fixture | Shared fixture | Three-way replay pending |
| Concurrent publication, termination, activation and pruning | Synthetic test | Synthetic test | [Read timeouts under investigation](https://github.com/joel-furrer/swiss-address/issues/5) |
| Isolated backup and restore | Online backup API | Custom dump, separate database | Independent restore pending |
| Fresh NixOS guest, restart, configuration switch, reboot | Full ZIP | Full ZIP locally, synthetic TLS remotely | Live server pending |
| Released upgrade | No earlier released schema | No earlier released schema | Live schema and role qualification pending |

## Private rehearsal on 30 December 2026

The original authorized Swiss Post delivery contained 4,090,061 records, effective 2 January 2027. It was used exclusively in disposable stores before its effective date. The nine counts in tag order were 1, 5,040, 1,993, 2,111, 168,054, 27,141, 1,921,877, 41,967 and 1,921,877. No non-sentinel routing differences were recorded. The synthetic fixture separately exercises routing exceptions.

A locked Rust release build of the development sources at `d072963` ran on a Ryzen 9 9950X NixOS host with local NVMe storage and about 60 GiB of usable RAM. Engines were bundled SQLite 3.55.0 and PostgreSQL 18.6 over a private Unix socket. These single-run values include other host activity. The initial import includes field verification and publication. Peak resident memory samples cover the CLI only, every 20 ms. Storage excludes sidecars, cluster-wide WAL and temporary space.

| Measurement | SQLite | PostgreSQL |
| --- | ---: | ---: |
| Initial import, seconds | 16.030 | 32.093 |
| CLI peak on import, KiB | 41,636 | 46,012 |
| Verify retained edition, seconds | 3.043 | 3.320 |
| Replay original ZIP, seconds | 4.411 | 4.487 |
| Database bytes | 387,915,776 | 797,374,143 |
| Backup bytes | 387,915,776 | 38,523,986 |
| Backup / restore, seconds | 0.198 / 0.191 | 4.271 / 7.905 |

A separate Python decoder compared dictionary-ordered field fingerprints with actual database exports. Each engine then served 200 postcode searches, 200 validation requests and eight guided responses. All 408 JSON results matched across engines and after restoration. The first two groups used four concurrent clients, one warm-up per route and a new loopback HTTP connection per request. Rows came from the first 200 numbered buildings in key order with a key divisible by 997. This sample cannot establish service-level guarantees.

| Before restore | p50 / p95 / p99 in ms | Requests per second |
| --- | --- | ---: |
| SQLite search | 0.95 / 1.77 / 3.93 | 3,661 |
| SQLite validation | 0.66 / 1.08 / 1.69 | 5,563 |
| PostgreSQL search | 1.96 / 3.00 / 6.88 | 1,865 |
| PostgreSQL validation | 1.62 / 2.01 / 2.81 | 2,416 |

In a separate synthetic scale run, SQLite scanned the building table before statistics collection. Targeted analysis brought the median search time from 667 ms to under 1 ms on that fixture. The importer maintains statistics in the publication transaction.

Two additional offline KVM guests each had four virtual CPUs, 4 GiB of RAM and a 12 GiB sparse memory-backed disk. SQLite import and replay took 17.50 and 4.61 seconds. PostgreSQL took 63.11 and 34.21 seconds. Timings include systemd unit startup. Each fresh installation checked the digest, record count, search and exact validation through replay, service restart, a generation switch and reboot. Guest state was discarded. Separate synthetic TLS and server restart tests exercised refusal and recovery. A transient 503 during database restart is possible.

## Independent review and follow-up

Two rounds of agent review found mismatched import targets, incomplete metadata checks and database grants missing after restore. Corrective tests reject a conflicting Db2 alias and portable configuration, detect changes to a retained digest, filename or member size, and verify restricted access to the restored PostgreSQL database. Migration 003 records the import schema and provenance separately. Populated experimental stores require [reimport](../guide/portable.md#upgrade-a-development-installation). The tests also exercise SIGKILL in an open write transaction, concurrent publication, guarded rollback, a child-only SQLite file size limit and lock contention. A file limit exercises a write failure. It does not reproduce every full-filesystem failure.

The schema 003 rehearsal repeated the original delivery, independent field comparison, restored reads and 408-response comparison. Initial import took 17.59 s on SQLite and 33.72 s on PostgreSQL. The additional checks increased observed PostgreSQL search latency to 3.84 ms at the median. The current read path reuses the checked active edition to avoid redundant catalogue work. Measurements above describe the earlier implementation.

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

## Remaining gates

No isolated Db2 server or verified Rocky target was available for this run. The IBM client archive matched the recorded checksum. Client media cannot establish server compatibility, licensing or recovery. Keep the [independent RC gates](rc1-results.md#release-and-site-decisions) open, including DB-05, human acceptance, accessibility, distribution review and reproducibility. Requalify the exact release revision, compare all three engines with the same authorized edition and verify published artifacts before recommending a stable upgrade.
