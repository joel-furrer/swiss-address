# Deployed directory acceptance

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

Start in the full project checkout. Open the SSH tunnel described in the [README](../README.md), then run the following from the workstation.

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
