# ADR 0001 — Process deliveries in a modular Rust application

Accepted for input inspection and the logical design. Database realization depends on the isolated IBM Db2 pilot in issue #14. Implements the design for REQ-0001 through REQ-0007.

## Input boundary

Keep archive acquisition, member framing/decoding, domain validation and persistence separate within one application. A local command can inspect an uncompressed sorting-directory member before the database is configured. It reads one bounded record at a time, recognizes the nine observed record types, checks the single leading header and gives errors a one-based record number. Use strict Windows-1252, literal semicolons and CRLF for this profile. Preserve textual source fields until their record-specific validation. Keep the effective date and random delivery code distinct from the filename date.

The import boundary will also verify archive provenance, size, checksum, supported member count and path, expanded byte budget and ZIP integrity. A member inspection alone cannot attest the enclosing archive. Stop the attempt on the first structural fault. Report the field name and category without printing source rows. Count anomalies at dataset validation time and preserve enough diagnostics to reproduce a failed attempt.

## Domain and validation

Represent postal localities by ONRP, streets by STRID and buildings/entrances by HAUSKEY. Distinguish these identifiers by Rust type. Keep display postcode, postal suffix, name variants and alphanumeric house suffixes separate. Resolve alternate names and delivery routes through their source references. A postcode can name multiple localities. Until the provider explains an undocumented alias type, preserve its value and exclude it from addressable aliases.

Stage rows by delivery and source key. Validate required values, type widths, unique keys and documented references across the complete delivery before exposing it. Preserve explicit zero sentinels where documented. Verify conditional and optional relations against the edition before making them mandatory. Bound memory with batches and database-side key checks or disk-backed discovery indexes.

## Logical schema and publication

Model an import attempt (identity, source digest, member, dates, status, diagnostic), edition-scoped entities and a single published-edition reference. Scope source keys and foreign keys by edition. Record a completed validation result before making the edition eligible for publication. Keep staged rows unreachable from search. Retry a failed attempt under a distinct attempt ID tied to the same digest. Treat an already published digest as idempotent. Keep failed attempt evidence and the previous edition.

The intended publication operation checks the expected previous edition and changes the reference in a short transaction. Readers must resolve one edition for the whole query. Test both competing writers, two readers, connection loss before and after commit and service restart on real Db2. Exact table DDL, isolation, locking, migration transaction boundaries, bulk utility choice and commit-outcome reconciliation remain gated on those experiments. No destructive cleanup is part of this design increment.

## Query and deployment boundaries

Return canonical and documented addressable names, candidate IDs and the edition used. Separate no match, one match, ambiguous match and infrastructure failure. Use bound parameters and a bounded, deterministic candidate list. Defer externally exposed transport and authentication until callers are established. Keep database credentials on the target outside Git and outside build inputs. Build for the verified Rocky userland and IBM client libraries, then run a read-only smoke check on the isolated target before deployment.

Run byte-level and domain tests on synthetic fixtures in locked Nix checks. Reconcile a local full source scan by aggregate counts. Execute Db2 contract and recovery tests separately on the project test database, and run hosted CI against the exact candidate revision when the runner is available.
