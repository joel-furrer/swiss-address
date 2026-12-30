# Portable directory qualification

Development evidence for [work package 13](https://github.com/joel-furrer/swiss-address/issues/13) and [PR 14](https://github.com/joel-furrer/swiss-address/pull/14). No stable release decision follows from this rehearsal. Published v0.2.1 and v0.3.0-rc.1 use Db2 only.

## Scope

The starting GitHub main revision was `0ad18bfe4fb993aa5c98b314ca5931361fbfdc90`. All 73 baseline locked Rust tests passed. The implementation at `b5e60ce` passed 85 locked tests and strict Clippy. The candidate retains HTTP v1, the original Db2 path and the published checksums for migrations 001–010. The [storage decision](../adr/0005-portable-directory.md) explains how the two new engines work. [Install and operate them](../guide/portable.md).

| Check | SQLite | PostgreSQL | IBM Db2 |
| --- | --- | --- | --- |
| Original ZIP, nine source families, field comparison, replay | Passed | Passed | Passed on generation 6 |
| Query, guided selection, ambiguous results, pinning | Shared fixture | Shared fixture | Shared fixture on Rocky and NixOS |
| Concurrent publication, termination, activation and pruning | Synthetic test | Synthetic test | Synthetic faults, two 503 responses at full cutover |
| Isolated backup and restore | Online backup API | Custom dump, separate database | Independent POSTDR, 74 fields and 408 responses |
| Fresh NixOS guest, restart, configuration switch, reboot | Full ZIP | Full ZIP locally, synthetic TLS remotely | Full ZIP and cold recovery, warm reboot on upgraded synthetic guest |
| Released upgrade | No earlier released schema | No earlier released schema | Populated 006 → 010, synthetic |

## Private rehearsal on 30 December 2026

The original authorized Swiss Post delivery contained 4,090,061 records, effective 2 January 2027. It was used exclusively in disposable stores before its effective date. The nine counts in tag order were 1, 5,040, 1,993, 2,111, 168,054, 27,141, 1,921,877, 41,967 and 1,921,877. No non-sentinel routing differences were recorded. The synthetic fixture separately exercises routing exceptions.

The Nix package from development revision `784274e` ran on a Ryzen 9 9950X NixOS host with local NVMe storage and about 60 GiB of usable RAM. Engines were bundled SQLite 3.55.0 and PostgreSQL 18.6 over a private Unix socket. These single-run values include a concurrent Db2 guest import. The primary builds had finished when measurement started. A historical package was built during the PostgreSQL run. The initial import includes field verification and publication. Peak resident memory samples cover the CLI only, every 20 ms. Storage excludes sidecars, cluster-wide WAL and temporary space.

| Measurement | SQLite | PostgreSQL |
| --- | ---: | ---: |
| Initial import, seconds | 16.850 | 35.431 |
| CLI peak on import, KiB | 41,412 | 44,948 |
| Verify retained edition, seconds | 3.143 | 3.763 |
| Replay original ZIP, seconds | 4.450 | 5.980 |
| Database bytes | 387,928,064 | 797,480,639 |
| Backup bytes | 387,928,064 | 38,529,040 |
| Backup / restore, seconds | 0.411 / 0.407 | 5.177 / 9.402 |

A separate Python decoder compared dictionary-ordered field fingerprints with actual database exports. Each engine then served 200 postcode searches, 200 validation requests and eight guided responses. All 408 JSON results matched across engines and after restoration. The first two groups used four concurrent clients, one warm-up per route and a new loopback HTTP connection per request. Rows came from the first 200 numbered buildings in key order with a key divisible by 997. This sample cannot establish service-level guarantees.

| Before restore | p50 / p95 / p99 in ms | Requests per second |
| --- | --- | ---: |
| SQLite search | 1.01 / 1.72 / 3.22 | 3,562 |
| SQLite validation | 0.79 / 1.32 / 1.84 | 4,603 |
| PostgreSQL search | 3.26 / 5.31 / 11.00 | 1,105 |
| PostgreSQL validation | 3.04 / 4.04 / 5.58 | 1,259 |

Four interleaved runs per revision produced identical inspection reports, staging manifests and staged file contents on the same source ZIP. Median inspection took 0.692 s at the GitHub baseline and 0.702 s at `784274e`. Median staging took 1.225 s and 1.208 s respectively.

In a separate synthetic scale run, SQLite scanned the building table before statistics collection. Targeted analysis brought the median search time from 667 ms to under 1 ms on that fixture. The importer maintains statistics in the publication transaction.

Two additional offline KVM guests each had four virtual CPUs, 4 GiB of RAM and a 12 GiB sparse memory-backed disk. SQLite import and replay took 17.38 and 4.64 seconds. PostgreSQL took 63.58 and 34.47 seconds. Timings include systemd unit startup. Each fresh installation checked the digest, record count, search and exact validation through replay, service restart, a generation switch and reboot. Guest state was discarded. Separate synthetic TLS and server restart tests exercised refusal and recovery. A transient 503 during database restart is possible.

## Independent review and follow-up

Independent agent reviews found mismatched import targets, incomplete metadata checks and database grants missing after restore. Corrective tests reject a conflicting Db2 alias and portable configuration, detect changes to a retained digest, filename or member size, and verify restricted access to the restored PostgreSQL database. Migration 003 records the import schema and provenance separately. Populated experimental stores require [reimport](../guide/portable.md#upgrade-a-development-installation). The tests also exercise SIGKILL in an open write transaction, concurrent publication, guarded rollback, a child-only SQLite file size limit and lock contention. A file limit exercises a write failure. It does not reproduce every full-filesystem failure.

A separate run with simultaneous builds took 18.659 s for SQLite and 55.074 s for PostgreSQL using the locked Cargo release profile. Median search times were 4.13 and 3.44 ms respectively. The runs used different build paths and host loads. They are unsuitable for estimating the cost of individual changes.

A damaged restore could also omit an inactive edition from the inventory if its routing audit row was missing. A missing intermediate reselection could make the wrong edition eligible for pruning. The administration path now checks receipt completeness and generation continuity before relying on the catalogue. Both regressions were tested on SQLite and PostgreSQL. The later guard at `b5e60ce` compares each generation with its ordered position. This also rejects a fractional SQLite key that passed both the earlier count check and SQLite's own integrity check. The timing tables above predate that final administrative guard. Compare the active digest and generation with an independently protected inventory after restoration. These checks cannot detect every coherent rewrite or an older, internally consistent backup.

## Live Db2 rehearsal

The administrator confirmed both IBM licenses for disposable non-production guests. A fresh NixOS guest used the pinned Db2 Community 12.1.5 image with four virtual CPUs, 8 GiB guest RAM, a 6 GiB container memory limit and local virtual disks. The server was confined to the guest and a point-to-point test link to Rocky. The image manifest and layer digests were checked against the pinned distribution. No IBM files or licensed data are part of the public packages.

The fresh restrictive database applied migrations 001–010 and accepted a second migration run. A second provisioning request was refused. Reader and writer attempts to delete ledger rows failed with SQLSTATE 42501. A backup with active sessions failed before creating an image.

On a synthetic delivery, direct unverified publication failed with SQLSTATE 75030. Terminating a writer after the first committed family preserved the previous selection. After checking that the utility and writer sessions had ended, two recovery calls returned the same failed state with no lease. The verifier rejected an invalid archive, an equal-width field substitution, reordered rows, null changes, altered Unicode text and a leading-zero change. Only the original passed. Killing the paused coordinator after a successful verification and recovering the receipt identified the published result. This exercises a missing acknowledgement after a known commit. Actual loss of the database connection during COMMIT is still open. Guarded rollback and reactivation succeeded. Stale generation, active retirement and previous retirement were refused. Eligible rows were removed while the catalogue record remained.

Default Db2 uppercasing left sharp S unchanged. Three of 31 synthetic responses differed from the open-source engines. Using Swiss German case conversion on source text and folding both forms in bound inputs resolved those cases. All 31 responses then matched, including a Rocky Linux 9.9 reader with SELinux enforcing. A restrictive administrator umask had also prevented execution of the Rocky bundle. Repeated staging under umask 077 retained service access and rejected inaccessible existing trees and a corrupted transfer.

The separately supplied full 12.1.5 client matched its recorded SHA-256. Fresh NixOS client installation, restart and TLS tests included refusal of an untrusted issuer and a mismatched peer name. Those TLS checks ended at a controlled protocol endpoint. The local Community test used the co-located client profile. Rocky used the full IBM client against the live server.

### Full delivery on Db2

The guest used the reader correction at `28ffae3`. The Db2 migrations, import and reader implementation were unchanged by subsequent portable catalogue hardening. The service journal recorded 2,544.524 s from import start to unit completion. Source verification took 1.683 s, database comparison 17.447 s and the publication procedure 34.918 s within the 54.086 s verified publication step. All nine committed counts matched the source. Replay took 1.488 s and left the complete catalogue and generation unchanged. Db2 replay identifies a known publication. It does not repeat the full field export.

The database data directory occupied 1,042,870,175 apparent bytes with the earlier synthetic attempts, logs and system objects present. The server container reached a cgroup high-water mark of 2,375,491,584 bytes over its lifetime through publication. This includes cache and other processes, unlike the portable CLI samples. The guest, import mechanisms and hardware allocations differ. Do not compare these measurements as an engine ranking.

A loopback reader returned 2,483 old-edition results and then two HTTP 503 responses with SQLSTATE HY008. During the stall, Db2's `SYSIBMADM.MON_LOCKWAITS` showed CHADDRR waiting for a next-key share lock on the CHADDR.PUBLICATION row held exclusively by CHADDRV. This identifies a lock conflict on this run. The probe incorrectly expected 20 results from the new edition and stopped at the first empty result. A fresh SQLite import independently confirmed that the correct answer changed from 20 rows to zero. The new response matched in full. A corrected two-reader test checked both expected responses over guarded rollback and reactivation. All 204 reads matched, and both readers observed the complete sequence. This was a selection change without a second bulk load. Keep the reader isolation and timeout. Continuous availability during publication is unproven.

After cutover, all 408 sampled Db2 responses matched an independent SQLite import. With four clients on the guest, Db2 postcode searches measured 27.93 / 53.52 / 240.78 ms at p50 / p95 / p99 and 119 requests/s. Validation measured 6.14 / 8.03 / 8.38 ms and 626 requests/s. The Rocky reader at `784274e` also matched 14 response fingerprints from a fresh SQLite import before and after service restart, including positive searches, validation and guided selection.

The independent Python audit verified 74 fields, source provenance and the selected attempt at generation 6. It took 174.165 s, including 10.254 s for source decoding and 156.174 s for field exports and comparison. The largest private spool was 1,143,516,815 bytes.

### Integrity and operations

With the API quiescent, a 196,296,704-byte compressed offline backup passed image and checksum verification in 12.977 s. An independently checked copy was retained outside the guest. Subsequent adverse probes ran against the primary only.

* An owner transaction altered one ledger fact at a time. Wrong interior hash, interior gap, missing final entry, extra version and changes to each of the 008, 009 and 010 seals were rejected. Each transaction rolled back. Published rows and selection, verification and audit records remained unchanged.
* Effective database authorities showed CONNECT alone for the reader, verifier and writer. The reader could select 21 objects and execute no project routines. The verifier had ten read projections and two routines. The writer had 19 readable objects, nine insert grants and five routines. No extra project schema or column grants appeared.
* A late insert on a published attempt was refused. To exercise contention, one writer closed an admitted synthetic attempt while a second waited to insert. The instance owner observed the wait. The queued insert failed with SQLSTATE 75003 after the failure committed. Identical failure replay succeeded. Conflicting replay and reopening were refused and the lease cleared. The first observation attempt was refused because the writer lacked monitoring authority. The test resumed with the instance owner observing the same admission. It required no extra grant.

After a warm reboot stalled during shutdown of the virtual read-only Nix store, a cold start of the same disk brought back both services and the correct response at generation 8. The test guest reported a failed store-registration unit. Treat this as cold recovery evidence only.

A fresh, separate NixOS guest with a temporary writable store overlay started with an empty Db2 catalogue. Damaging a copy of the snapshot caused refusal before target reservation. The intact set restored as POSTDR in 168.479 s, including physical and catalogue checks. A second restore over existing state was refused. The restore unit compared migration history, selection generation, audit receipts and family counts to the protected backup inventory.

The restored field audit ran as the schema owner with only the independent script's expected session identity changed. The recovery directory deliberately excludes the writer. All 74 fields matched, and all 408 sampled HTTP responses matched the fresh SQLite reference using the restricted CHADDRR reader with a temporary POSTDR DSN. A subsequent service restart retained readiness and the complete edition count. The isolated service did not serve external clients.

In another empty restore guest, the test terminated the systemd coordinator and Docker client after confirming an active Db2 restore. The unit reported signal 9. The inner utility continued and retained the maintenance lock. After the lock was released, the instance owner confirmed that no utility remained and independently compared the restored ledger, seal, generation, receipts and counts with the protected snapshot. They matched. The API remained stopped and the unit did not retry. A failed coordinator alone cannot establish the outcome. Keep an interrupted target isolated pending inspection. This test did not interrupt the database engine itself.

### Upgrade from the stable release

A separate fresh guest used the public v0.2.1 binary at `2691853` with its original migrations, the current restricted instance grants and the qualified local loader and statistics helper. Direct invocation without the loader initially failed at ODBC connection. No migration ran on that attempt. The configured loader then applied and replayed 001–006 and published the 41-row fixture. The new importer refused that schema before admission. A verified offline backup preceded migration to 010 with the current binary. Repeating migration succeeded. The v0.2.1 migrator refused the newer schema.

The first six ledger rows, attempt metadata, provenance, audit, change history, selection and counts matched the saved pre-upgrade inventory. The cutover kept generation zero, retained unknown historical generations and created no retrospective verification. Replaying the legacy ZIP preserved the catalogue. A new verified synthetic publication and its predecessor both passed the independent 74-field audit. Guarded rollback, reactivation, rejection of a stale generation and protection of both selections passed.

A service configuration switch and full VM reboot with the writable store overlay retained readiness and generation 3. This was a schema upgrade within IBM 12.1.5. The separate upgrade of a restored instance across IBM image versions remains open.

### Public checks

The [hosted directory job](https://github.com/joel-furrer/swiss-address/actions/runs/52739545265) and [manual build](https://github.com/joel-furrer/swiss-address/actions/runs/52739545113) passed at `e1ec8f8`. The nine product identities and combined runtime closure hash matched the local offline forced rebuilds. Anonymous Flake installation at `784274e` passed on both headless portable variants. Both reported 0.3.0, the development workspace version. These checks do not publish a release.

The local checks at `784274e` included strict Clippy, the locked Rust suite, synthetic database tests, five KVM suites, a sandboxed Chromium walkthrough and the repository secret scan. The Rust coverage run measured 2,192 of 4,879 mapped production lines (44.93%). Separate acceptance processes do not contribute to that percentage.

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
umask 077
private_directory=$(mktemp -d)
python3 acceptance/db2_fixture.py --write "$private_directory/fixture.zip"
# After publication, check the loopback reader.
python3 acceptance/db2_fixture.py --port 8786 --compare-with "$(command -v swiss-address)"
```

After separately confirming the Db2 server identity and publishing the same authorized original, run `python3 acceptance/portable_private.py "$(command -v swiss-address)" "$archive" --compare-db2-port 8786` on the isolated reader host. This creates a fresh SQLite reference. It checks the active digest before sending any example addresses to the loopback API. Keep query logs private. This comparison measures observable behavior. It cannot establish the server engine or replace the [independent field audit](../../ingest/verify_edition.py).

## Remaining gates

Keep the [independent RC gates](rc1-results.md#release-and-site-decisions) open. These engineering rehearsals do not provide independent DBA acceptance for DB-05. Outstanding evidence includes real connection loss during COMMIT, failed verification and late-write interleavings on the final contract, historical migration and effective authority coverage, and an entitled restored-instance version transition. External operator, human keyboard and touch accessibility, distribution, restricted build and exact release reproducibility sign-offs remain separate. Requalify the final release revision and verify published artifacts before recommending a stable upgrade.
