# ADR 0001 — Process deliveries in a modular Rust application

Accepted for input inspection and the logical design. [ADR 0002](0002-db2-delivery.md) records the subsequently implemented Db2 and service decisions. The database pilot in issue #14 subsequently verified the storage design. Implements the design for REQ-0001 through REQ-0007.

## Input boundary

Keep archive acquisition, member framing/decoding, domain validation and persistence separate within one application. A local command can inspect an uncompressed sorting-directory member before the database is configured. It reads one bounded record at a time, recognizes the nine observed record types, checks the single leading header and gives errors a one-based record number. Use strict Windows-1252, literal semicolons and CRLF for this profile. Preserve textual source fields until their record-specific validation. Keep the effective date and random delivery code distinct from the filename date.

The import boundary will also verify archive provenance, size, checksum, supported member count and path, expanded byte budget and ZIP integrity. A member inspection alone cannot attest the enclosing archive. Stop the attempt on the first structural fault. Report the field name and category without printing source rows. Count anomalies at dataset validation time and preserve enough diagnostics to reproduce a failed attempt.

## Domain and validation

Represent postal localities by ONRP, streets by STRID and buildings/entrances by HAUSKEY. Distinguish these identifiers by Rust type. Keep display postcode, postal suffix, name variants and alphanumeric house suffixes separate. Resolve alternate names and delivery routes through their source references. A postcode can name multiple localities. Until the provider explains an undocumented alias type, preserve its value and exclude it from addressable aliases.

Stage rows by delivery and source key. Validate required values, type widths, unique keys and documented references across the complete delivery before exposing it. Preserve explicit zero sentinels where documented. Verify conditional and optional relations against the edition before making them mandatory. Bound memory with batches and database-side key checks or disk-backed discovery indexes.

### Publication decisions for the sorting edition

Apply the following policy during complete-dataset validation. The member inspector performs framing, field and projection checks. Issue #13 contains the independent measurements behind the policy. Every retained exception requires an edition, a rule and an occurrence count in the import audit.

| Condition | Decision and impact on readers |
| --- | --- |
| Invalid encoding, layout, required value, key or date; duplicate primary identifier or composite alias identity; missing parent municipality, locality, street or building on a required address relationship | Reject the candidate. Record the first offending location or key and a bounded diagnostic. Retain the previous published edition. |
| Multiple localities share a postcode, including a postcode/name pair | Preserve all locality identities and return ambiguity where matching cannot distinguish them. |
| Undocumented locality alias type or territorial code | Preserve the raw code. Exclude aliases of unknown addressability from positive address validation. Allow the territorial code to remain attached to its source entities. |
| Optional municipality agglomeration reference is zero or unresolved | Record the source value and distinguish sentinel from unresolved parent. The core locality–street–building relationship remains usable. |
| No house number, suffix without number, or no delivery route for a building | Preserve the building and its optional fields. Treat unavailable routing information as missing. |
| Route references a missing building or an unresolved required postcode | Reject publication. Preserve a pair of zero sorting codes under the existing unavailable-code observation. |
| Route APLZ and street locality postcode differ, and the routing codes resolve within the edition | Preserve both values and record the count. Address queries follow the building’s street locality. [Publisher definitions and diagnostic view](../data/discovery.md#routing-and-addressing-postcodes) |

Retain source identity and lexical values for every accepted row. An unforeseen inconsistency affecting address identity blocks publication until its interpretation is established. Validate these decisions against an isolated Db2 staging generation before enabling publication.

## Logical schema and publication

Model an import attempt (identity, source digest, member, dates, status, diagnostic), edition-scoped entities and a single published-edition reference. Scope source keys and foreign keys by edition. Record a completed validation result before making the edition eligible for publication. Keep staged rows unreachable from search. Retry a failed attempt under a distinct attempt ID tied to the same digest. Treat an already published digest as idempotent. Keep failed attempt evidence and the previous edition.

The intended publication operation checks the expected previous edition and changes the reference in a short transaction. Readers must resolve one edition for the whole query. Test both competing writers, two readers, connection loss before and after commit and service restart on real Db2. Exact table DDL, isolation, locking, migration transaction boundaries, bulk utility choice and commit-outcome reconciliation remain gated on those experiments. No destructive cleanup is part of this design increment.

## Query and deployment boundaries

Return canonical and documented addressable names, candidate IDs and the edition used. Separate no match, one match, ambiguous match and infrastructure failure. Use bound parameters and a bounded, deterministic candidate list. Defer externally exposed transport and authentication until callers are established. Keep database credentials on the target outside Git and outside build inputs. Build for the verified Rocky userland and IBM client libraries, then run a read-only smoke check on the isolated target before deployment.

Run byte-level and domain tests on synthetic fixtures in locked Nix checks. Reconcile a local full source scan by aggregate counts. Execute Db2 contract and recovery tests separately on the project test database, and run hosted CI against the exact candidate revision when the runner is available.
