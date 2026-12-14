# Directory acceptance evidence

## Guided directory (M07)

The final Rust API and embedded interface were tested with the full CHADDRT edition. The seven Db2 query plans and warm latency measurements are in the [plan and timing measurements](#db2-plans-and-timings). No migration or new index was required. The October edition has 4,072 eligible postal localities.

| Criterion | Verification |
| --- | --- |
| REQ-0011 | On the published edition, `80` hit the twelve-result cap, `840` narrowed it to eight, and `8406` selected exactly one eligible locality. `8135` returned three and required a choice. Both `Winterthur` and the misspelling `Wintertur` yielded six eligible combinations, without automatic selection. A retained CHADDRT edition verified an accented addressable alias. |
| REQ-0012 | The real [cascade test](../acceptance/cascade_api.py) checked parent mismatch, natural order, alphanumeric designations, nonexistent and unnumbered buildings, duplicate visible labels with distinct IDs, malformed IDs, historical editions, search and final validation. A query against the actual Db2 views independently identified the unnumbered case. |
| REQ-0013 | Chromium exercised partial input, keyboard selection, editing a selected parent, server validation, an empty result and mobile layout. A touch swipe scrolled a long list and selected the visible option. A deterministic [browser fixture](../acceptance/browser-fixture.cjs) exercised cancellation, out-of-order responses, backend errors, ambiguous labels, reset and retry. |
| REQ-0014 | Eight Mermaid definitions rendered with the pinned Mermaid CLI and Chromium. The [German demo](presentation/demo.md) resolved a real building at runtime and verified it by direct SQL. The learning guide contains an 18-minute talk and 45 answered questions. |

On the pinned Nix toolchain the inspector covered **822/881** mapped production lines and **512/518** inline-test lines. The service package's isolated unit tests covered **124/703** production lines and **71/71** inline-test lines. Native Rocky LLVM instrumentation with the real reader, browser, HTTP tests and importer control covered **667/703 (94.88%)** production lines and **70/70** inline-test lines. The compilers have slightly different line mappings. All reported denominators come from their own build. [Measurement procedure](../acceptance/coverage.md)

Production rollout verified the checksummed manifest `e9b0d4624f567a1ffc33ba46d08f454c8bd1758beac21cbcde29c976979850dc` under systemd. The initial candidate timed out during legacy search because its production plan scanned the building table. The final bounded query passed the deployed search, all four source-derived addressing cases, postcode/house suggestions, exact validation and the browser suite. A browser selected a real unnumbered entrance by ID. Tables V00–V08 matched all original counts before and after rollout on both project databases. The instance catalog retained all nine school aliases. The raw ZIP and PDF hashes matched the original measurements and the complete independent discovery report reproduced byte-for-byte.

The documentation audit resolved all relative Markdown targets and heading references. Twenty-nine distinct HTTP links returned success and the local application URL was exercised through its tunnel. Seven IBM documentation URLs returned HTTP 403 to automated requests. Their live availability to a browser was not verified.

The workstation browser suite accepts a screenshot directory after the postcode. For the successful-validation illustration, run the same browser tool with `--historical-screenshot http://127.0.0.1:19787 docs/images/directory-validation.png` against the test tunnel. It resolves only the initial edition request to the published synthetic fixture. All suggestions and the final validation come from CHADDRT.

A fresh CHADDRT interruption exercise marked partially committed attempt 442 failed. The published pointer stayed at attempt 362. A repeat of the original archive returned that same publication. The writer entry point refused the reader identity. CHADDRT was backed up and the image verified before the final tests. [Operational evidence](operations.md#backup-and-disaster-recovery)

## Initial complete release (M01–M06)

Verification used the supplied local ZIP, Rocky Linux 9.8, IBM Db2 Community Edition 12.1.5.0, unixODBC 2.3.12 and the deployed Rust service. The requirement identifiers refer to the [approved requirements](requirements.md). No school assignment or grading rubric accompanied the project.

| Requirement | Evidence |
| --- | --- |
| REQ-0001–0002, source and parser | The read-only original measured 27,985,896 bytes, SHA-256 `4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39`. Its sole member measured 150,822,234 bytes, SHA-256 `a07cd5cde3a2f82b697c5934730d4657b8640d129b9093b07949517611adae29`. Independent decoding and row-by-row comparisons verified the UTF-8 staging output. The guide specifies eight base types plus sorting type 08. Windows-1252 and semicolons come from the guide. All observed lines end in CRLF. |
| REQ-0003, data integrity | Counts in wire order were 1, 5,044, 1,993, 2,123, 168,187, 27,133, 1,923,926, 41,974 and 1,923,925. Both databases matched every type count, all 74 source positions (including the discriminator represented by table membership), per-column UTF-8 byte totals and NULL counts. Independent queries found zero orphan rows in seven parent joins. All eight exception counts matched a separate scan of the original. |
| REQ-0004–0005, publication and recovery | Four immutable migrations passed checksum re-verification. CHADDRT published attempt 362 in 216.4 s. CHADDR published attempt 1 in 181.4 s. Reimporting identical bytes returned the same attempts in 5.0 s and 2.0 s respectively. A test importer was killed after its first committed batch. Recovery marked attempt 363 failed, retained its diagnostic data and left attempt 362 readable. A concurrent reader saw the prior edition during import. Separate database sessions verified commit, rollback, killed-writer rollback, competing publishers, stale predecessor rejection and published-data immutability. |
| REQ-0006–0009, queries and frontend | An actual browser searched the full edition, exercised both autocomplete fields, validated a returned address, checked a missing address and verified layout at 375 px. The same machine served the Rust API against real Db2. Synthetic historical editions on CHADDRT distinguished unique and ambiguous buildings, including an accented alternate locality. An unavailable test DSN returned HTTP 503. Four source-derived examples confirmed the French alternate-street rule in Biel/Bienne, rejection of an alternate name outside Biel, suffix-only houses and empty house designations. |
| REQ-0010, deployment | Four migrations, the original archive and a checksummed application release were verified on the target. The production systemd service is enabled, runs as `chaddrr` and returned the same published edition after restart. The deployed release manifest SHA-256 is `7dbcbb8b7b1be8b061463dd2e4cb37d633170ca1d5e4c2ed69b64b696e88877c`. The catalog of nine protected school databases remained unchanged. All integration tests used CHADDRT or CHADDR. |

The Rust inspector and staging crate's pinned LLVM unit/integration suite covered 822 of 881 mapped production lines (93.30%) and 512 of 518 inline test lines (98.84%). The service and import-control package's isolated unit suite covered 66 of 517 production lines (12.77%) and 34 of 34 inline test lines. A separate Rocky build instrumented with LLVM included the actual HTTP reader, importer control, recovery and native tests. It covered 489 of 517 production lines (94.58%) and 34 of 34 inline test lines. [Native measurement procedure](../acceptance/coverage.md)

On the instrumented CHADDRT service with the complete edition, 32 exact validations through SSH at concurrency four measured 4.9 ms median and 69.3 ms p95. On CHADDR, the same benchmark initially took 10,417.2 ms median and 12,134.7 ms p95. Db2 reported unknown cardinalities for the two largest tables. Refreshing only the nine project tables and their index statistics reduced timings to 6.6 ms median and 85.8 ms p95 without a service restart. Repeating the 32-request production run on four additional postcodes produced the measurements below. Timings include the workstation SSH tunnel and describe this VM and edition. The project has no agreed throughput target.

| Postcode | Median exact validation (ms) | p95 (ms) |
| --- | ---: | ---: |
| 1003 | 5.9 | 45.6 |
| 1201 | 4.0 | 43.4 |
| 3007 | 53.0 | 88.0 |
| 6900 | 6.3 | 10.9 |

The final importer refreshed all nine tables and 15 indexes under the migration identity before validating a new CHADDRT candidate. An orphan building caused SQLSTATE 75015. Attempt 421 was marked failed and attempt 362 remained published. The reader has no statistics-maintenance grant. A wrong target, extra argument and different run-as identity were denied.

## Reproduce

Start in the full project checkout. Open the SSH tunnel described in the [Rocky reference runbook](operations.md#use-the-deployed-directory), then run the following from the workstation.

```bash
nix develop --no-update-lock-file -c just ci
nix develop --no-update-lock-file -c just coverage
digest=4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39
python3 -B acceptance/live_api.py http://127.0.0.1:8786 8001 "$digest"
export PLAYWRIGHT_DRIVER=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#playwright-driver)
export CHROMIUM=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#chromium)/bin/chromium
nix shell --inputs-from . nixpkgs#nodejs -c node acceptance/browser.cjs http://127.0.0.1:8786 8001
```

For the source-derived addressing cases, the VM administrator starts the verifier under the read-only identity. It prints case names and keeps the selected addresses in memory.

```bash
ssh -F "$HOME/.ssh/config" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no swiss-address-vm-admin \
  "sudo -n -Hu chaddrr env DB2INSTANCE=db2inst1 DB2CODEPAGE=1208 LANG=C.UTF-8 PATH=/opt/ibm/db2/V12.1/bin:/usr/bin:/bin LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64:/usr/lib64 python3 -Bu -" \
  < acceptance/address_cases.py
```

The source profile, database integration tests and full-import/recovery procedures have separate reproduction commands. The original inputs, private import logs and real example addresses stay outside version control. [Source evidence](data/discovery.md) · [Db2 tests](../db/README.md) · [Import and recovery](../ingest/README.md) · [Runner acceptance](operator-setup.md)


## M08 product and dataset lifecycle

The Rocky test database CHADDRT ran Db2 LUW 12.1.5 with separate migration, writer and reader identities. Both original ZIPs were inspected without modification. The source header supplies the effective date. Every record type and all 74 field byte-length and NULL aggregates reconciled with freshly staged originals. Compare the report with the private source checksums before repeating the test.

| Archive filename date | Header effective date | Archive SHA-256 | Rows | Resolved route/locality differences |
| --- | --- | --- | ---: | ---: |
| 2026-10-06 | 2026-10-17 | `4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39` | 4,094,306 | 0 |
| 2026-11-25 | 2026-12-19 | `475bf72f42ec9ec166204a6992b03b55ada5748900caa6a4200fc85556773762` | 4,092,193 | 10 |

The initial November attempt loaded all rows. Schema 005 rejected ten resolved route APLZ differences and kept October active. An overlapping importer received SQLSTATE 23505. After the documented policy review, schema 006 published a fresh attempt in 236.5 seconds. An HTTP reader completed 702 postcode searches across the failed update, migration and successful switch, observing both expected editions. The OpenAPI verifier passed on each edition. Replaying the November bytes returned the same publication and audit count. Every affected building validated under its street locality and was absent from validation under the routing postcode. The read-only source comparison and guarded rollback exercise found an actual building present only in October. [Rollback exercise](../acceptance/retained_address.py) · [Routing validation policy](data/discovery.md#routing-and-addressing-postcodes)

Run the [synthetic edition suite](../acceptance/edition_update.py) on a private loopback CHADDRT service to verify active-only reads across publication, removed buildings, resolved and unresolved routing codes, stale and conflicting candidates, retention protection and retryable cleanup. Run the [interruption test](../ingest/test_interruption.py) as chaddrw and [lease, provenance and independent transaction tests](../db/test-live.py) separately. Interrupting the writer after a committed header left a recoverable failed attempt while the original edition continued to serve. On the full October edition, 32 exact validations at concurrency four through an SSH tunnel measured 9.8 ms median and 23.9 ms p95. The candidate reader’s observed systemd memory peak was 16,719,872 bytes. All seven parameterized cascade explain statements compiled on CHADDRT.

Installation checks exercised a clean x86_64-linux clone, an empty Nix profile, the asset-free build and a software-emulated NixOS guest. The guest started the headless unit on port 19091, loaded its systemd credential, returned liveness and disconnected readiness, and stopped gracefully. The JavaScript cascade and Python validation examples also passed against real Db2 data. The guest used a disconnected DSN. The native driver and full database lifecycle were tested on Rocky. [NixOS runtime test](../nix/module-test.nix) · [Release and deployment checkpoint](../STATUS.md)

The independent authorization script ran twice against the existing restrictive CHADDRT database. Native instrumented reader, writer, administrative and unit executions covered 940 of 1,026 mapped production lines (91.62%) and 121 of 123 mapped inline test lines. The hermetic archive measurement covered 822 of 881 production lines (93.30%).

## M09 native Rust qualification

The x86_64 Linux qualification used workspace version 0.2.0 at `e179a7c`. A clean checkout built the Nix package, ran its help and installed it into an empty profile. The installed CLI ran with an empty utility search path. The default package had nine runtime store paths including unixODBC. Its executable, the asset-free build and the Rocky release all ran without Python. The distribution contains third-party notices. The locked dependency audit checked 191 packages against 1,627 advisories.

All 56 workspace tests passed, along with strict Clippy, formatting, package checks and the full-history secret scan. Hermetic coverage measured 1,338 of 2,716 mapped production lines (49.26%). Live Db2 qualification ran separately from that measurement. The NixOS guest booted the headless service on port 19091 with a systemd credential, returned liveness and HTTP 503 for its disconnected DSN, and closed the port on shutdown. The Rocky build targets glibc 2.34 and ran against the installed IBM client on the reference VM.

On CHADDRT, the native migration owner verified all six installed checksums twice. Replaying both original Swiss Post ZIPs returned the existing published attempts and recorded zero routing observations for October and ten for November. A separate full-volume test changed the header date and edition code of the November source inside the test environment. Importing this derivative published 4,092,193 records in 451.67 seconds. The launcher measured 47,964 KiB maximum child resident set size using RUSAGE_CHILDREN. Db2 server memory falls outside that measurement. The independent source verifier matched all 74 source fields across nine tables. A competing writer was refused while the first load held the bulk lease. Guarded activation then restored October.

The final Rocky executable passed the small synthetic edition suite for lookup consistency during publication, removed buildings, routing discrepancies, failed validation, conflicting and older sources, rollback, and pruning. A forced interruption after the first committed header left recoverable evidence. Recovery marked attempt 521 failed and preserved the October pointer. Sending SIGTERM after the same checkpoint marked attempt 528 failed before explicit recovery. The repeatable signal test on 2026-12-08 exercised attempts 541 and 561. Both checks verified that October remained active. The diagnostic file created by the IBM utility had mode 0600. Repeat the interruption test under the writer identity with each of `--signal kill` and `--signal term`. Older and conflicting input used generated fixtures. The two authentic archives were already retained on CHADDRT when the native implementation was tested.

### Fresh schema and live NixOS reader

On December 8, an empty restrictive CHADDRI database exposed a bootstrap error. Db2 LUW 12.1.5 returned native error -204 and ODBC state 42S02 for the missing ledger. The original binary failed before creating a schema object. With the corrected migrator, CHADDRM applied migrations 001–006 and verified all six SHA-256 values on a second pass. CHADDRW imported the nine-record synthetic fixture and replayed it as the same published attempt. Each of the nine active views contained one row. The installed reader verified its identity and publication. The first run left CHADDR and CHADDRT unchanged.

The x86_64 NixOS reader authenticated to CHADDRT as CHADDRNX through a strict-host-key SSH tunnel to the Rocky listener. The 12.1.5 IBM client was provided privately at runtime. The full adapter’s 19 loader entries resolved with the scoped libraries in the [NixOS example](../examples/nixos.nix). An independent ODBC connection succeeded. The native service verified its database and reader identity, served the October metadata, searched for an entrance and validated the returned address. With the incompatible standalone 12.1.4 CLI library the corrected doctor instead exited with a driver selection diagnostic.

A separate NixOS guest booted the module's headless package with its dedicated systemd user, a runtime credential and the same privately supplied client. Its network forwarded only the test database connection. The running service returned CHADDRT readiness, the expected edition and a live search result. The disabled demo returned 404. Stopping the service closed the listener. The server’s existing plain Db2 listener ran inside the authenticated SSH transport. Native Db2 TLS was outside this test. No IBM component or credential entered a Nix derivation.

### Full native import of two publisher snapshots

The final Rocky binary (SHA-256 `cf41ca4a4653ea5e1ab7a2192dd8400ed1de829890f485d0e3cba04212d72209`) bootstrapped an empty restrictive CHADDRQ database. The writer then loaded both unchanged, manually acquired ZIPs in header-date order. Elapsed times include the remote command and publication on this host.

| Publisher header date | Published rows | Routing observations | Elapsed |
| --- | ---: | ---: | ---: |
| 2026-10-17 | 4,094,306 | 0 | 420.94 s |
| 2026-12-19 | 4,092,193 | 10 | 438.60 s |

Replaying each digest returned its original attempt. The independent verifier reconciled row counts, aggregate UTF-8 field lengths and NULL counts for all 74 source fields against each staged archive. A real entrance removed from the later snapshot disappeared from active validation and returned after guarded rollback. Twenty concurrent search samples during switches between the two retained editions matched the independently collected response for the edition named in each response. CHADDRQ ended on October with November protected as the previous selection.

The initial full-import sampler sent an unsupported `limit` parameter and received HTTP 400. The corrected measurements above cover guarded activation and rollback of the genuine editions. The synthetic update suite separately exercised readers while a new edition was importing and publishing.

A separate full-volume run retained the November body and changed only its test edition header. During its 440.07-second import and publication, 324 successful search responses matched the reference response for the edition named in each one. The sample included both editions. After restoring the genuine editions, a guarded prune retired only the synthetic derivative. Db2 returned SQL0964N during cleanup with 13 configured 4,000 KiB log files. The retry resumed from committed batches and removed all remaining derivative rows across the nine tables in 199 seconds. October remained active and November remained protected. On this error, check available transaction log space and active transactions, then repeat the same guarded prune after rechecking the active digest.

### Installed release verification

A fresh checkout of protected merge `568893e` passed the repository checks, Nix build, Nix run and installation into an empty Nix profile. With an empty PATH, the installed program reported version 0.2.0 and validated the default configuration. Its closure contained nine store paths. At this revision the history scan checked 540 reachable blobs for restricted source formats and the two known archive hashes. The secret scan found no leaks. The locked workspace had 57 passing tests. Instrumented tests covered 1,341 of 2,726 mapped production lines (49.19%). RustSec checked 191 locked dependencies against 1,628 advisories.

On Rocky, the running systemd process and the fixed statistics helper matched executable SHA-256 `cf41ca4a4653ea5e1ab7a2192dd8400ed1de829890f485d0e3cba04212d72209`. All release-file checksums passed. The installed reader, writer and owner helper passed the synthetic CHADDRT update, failure and rollback checks and restored its original active edition. The independent public client checks ran against the production reader. [Deployed manifest and timings](operations.md#native-application-upgrade-on-2026-12-08)

### Declarative NixOS writer

A booted NixOS systemd container on the Rocky test host ran the importer-only module with the operator-installed IBM 12.1.5 CLP and 64-bit ODBC adapter. It used local authentication to a private Db2 instance restored from the nine-record CHADDRI backup. The instance had isolated storage, catalog, network and IPC. Enabling the unit left it idle until explicitly started.

The first start loaded all nine fixture rows as CHADDRW. The restricted owner helper refreshed the nine tables as CHADDRM, and the new edition became active. The second start returned the same published attempt. The owner’s edition list contained two nine-row editions, with only the newer one active. A repeat using the checked-in writer example verified the same two editions and the fixed owner command. The private instance then stopped cleanly. The NixOS API-to-CHADDRT check used a separate guest and credential. Full publisher archive timings above were measured on Rocky. [Writer host example](../examples/nixos-importer.nix)

## Independent NixOS installation

On December 14, 2026, a clean x86-64 NixOS 26.05 VM installed the public 0.2.0 flake at `5f841b7980108b91d34bdc17badc371fc3851468`. The VM ran its own IBM Db2 Community 12.1.5.0 instance, POSTDATA database and native API. The CLI applied all six migrations to a fresh schema, replayed their hashes and timestamps, and published the October 17 delivery. Reimport returned the same attempt. An independent verifier reconciled the nine source record types and 74 fields across 4,094,306 records. The December 19 delivery was staged privately for its future effective date. [Qualified 0.2.0 installation example](https://github.com/joel-furrer/swiss-address/tree/v0.2.0/examples/greenfield)

| Measurement | Observed result |
| --- | --- |
| Guest allocation | 4 vCPUs, 8192 MiB RAM, 80 GiB virtual disk |
| Full native import | 17 min 36 s elapsed, 874.43 CPU seconds in the server and import container |
| Import container memory | 1.47 GiB highest one-second sample, including charged cache |
| Root filesystem | 19.16 GiB highest deployment sample, 18.38 GiB used and 55.79 GiB available after reboot |
| Compressed offline backup | 200,757,248 bytes, verified with db2ckbkp and restored into POSTQA on separate paths |

The restored copy matched the original migration ledger and all 74 fields. A stopped importer retained its committed header, recovered to FAILED and preserved the selected edition. The drill published and switched synthetic editions on POSTQA, tested exact ambiguity and restored October. Production kept serving POSTDATA. The live API, OpenAPI contract, desktop and mobile browser, external JavaScript, Python and Rust clients, and the installed CLI passed. A service restart, container recreation and full VM reboot preserved the active digest and restored local connectivity. The physical backup remained on the guest disk. [Operational record](http://localhost:3000/joel/swiss-address/issues/58)

## Db2 plans and timings

IBM `db2expln` compiled seven parameterized suggestion and validation shapes on CHADDR and CHADDRT under Db2 12.1.5.0. Both used existing edition and source identity indexes. Locality matching reads edition-scoped locality/alias rows and uses a correlated first-street and first-building eligibility probe through I04_LOOKUP and I06_LOOKUP. Named streets also use I05_LOOKUP for aliases. Houses use the street key and I06_LOOKUP. Final validation probes the locality, street and building keys.

The first production rollout exposed a difference hidden by CHADDRT’s synthetic attempts. With one edition in CHADDR, the optimizer converted the original nested existence predicates to a hash join scanning R06. The package monitor recorded 21,172,698 rows read for 11 postcode-prefix executions. Legacy text lookup read 9,174,190 rows across five executions. Production had accurate table and index cardinalities. Adding `OPTIMIZE FOR 1 ROW` or substituting a postcode range retained the full scan in the explain plan.

The first-row membership probes eliminated the R06 scan. On three isolated requests per route, Db2 connection counters for the read-only candidate process increased by 21 rows for postcode-prefix `8406` (7 per call) and by 7,290 rows for legacy postcode `8001` (2,430 per call). These counters include the edition lookup. Legacy text lookup now filters houses **within** each candidate street before retaining its first 21 buildings by source key. Every street is contiguous in the final sort, so this preserves the original global 21-row result. Postcode-only search's estimated Db2 cost changed from 43,386 to 235. The release uses the existing indexes and grants. Side-by-side requests on CHADDR returned identical payloads for postcode and name prefixes, spelling, legacy text search, both original autocomplete modes and exact positive/negative validations. The original guide-derived alias, blank designation and suffix-only cases passed. A CHADDRT regression verifies that a house after the 21st position remains searchable and validatable.

These HTTP measurements used the same service binary, loopback on Rocky, 32 warm requests per scenario and four workers. Both databases published the same 4,094,306-record edition. The CHADDR session used its read-only service identity. The spelling scenario includes the initial lookup that found no match.

| Request | CHADDRT median (ms) | CHADDRT p95 (ms) | CHADDR median (ms) | CHADDR p95 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Postcode prefix | 2.2 | 16.2 | 4.2 | 17.5 |
| Locality name | 16.9 | 32.5 | 11.0 | 22.3 |
| Locality spelling suggestion | 28.7 | 30.8 | 14.7 | 23.1 |
| Street browse | 3.1 | 7.4 | 3.8 | 9.1 |
| Street prefix | 52.9 | 65.5 | 3.9 | 8.8 |
| House prefix | 2.6 | 19.5 | 2.8 | 9.9 |
| Scoped address browse | 2.7 | 9.5 | 3.7 | 14.2 |
| Selected address validation | 2.2 | 7.8 | 3.1 | 8.2 |

The production postcode-only legacy search measured 15.6 ms median and 32.3 ms p95. Exact legacy validation measured 5.3 ms median and 26.3 ms p95. First requests on a fresh CHADDR service process took 37 ms for `8406` and 97 ms for postcode-only `8001`. Immediate repeats took 18 ms and 12 ms. Earlier queries against the deployed release took 0.6–1.1 seconds each on the same database. Db2's shared caches stayed active throughout.

Run the acceptance on a CHADDRT service through its SSH tunnel. `--history` additionally exercises the retained synthetic ambiguous edition. `--blank-case ONRP STRID HAUSKEY` verifies a separately selected building without a designation. The SQL for finding a real example as the project reader is shown below.

```bash
python3 -B acceptance/cascade_api.py http://127.0.0.1:19787 --history --timings
```

```sql
SELECT s.K_ONRP, s.K_STRID, b.K_HAUSKEY
FROM CHADDR.V04 s JOIN CHADDR.V06 b ON s.K_STRID=b.K_STRID
WHERE b.HNR IS NULL AND b.HNRA IS NULL FETCH FIRST 1 ROW ONLY
```

To reproduce an access plan, the project operator can run the IBM explain utility from a writable project scratch directory on the VM with the Db2 instance profile loaded, against CHADDRT. Set `checkout` to the path of the reviewed project files. For example:

```bash
db2expln -database CHADDRT -statement "$(tr '\n' ' ' < "$checkout/crates/db2/src/reader/cascade/houses.sql")" -terminal -graph
```
