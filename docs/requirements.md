# Address directory requirements

The owner authorized these project requirements and delegated reversible design choices on 2026-12-05. No school assignment or marking rubric accompanied the inputs. School-specific deliverables, interfaces and performance thresholds remain unknown. The Swiss Post guide describes source data. It supplies no evidence of course grading criteria.

| ID | Required behavior | Origin | Acceptance evidence |
| --- | --- | --- | --- |
| REQ-0001 | Identify an input delivery by source, archive digest and source version. Preserve original bytes. | Explicit | Recompute the digest independently, reconcile version fields with the header, and confirm the source digest after reading. |
| REQ-0002 | Read the supported delivery as a bounded stream. Decode without replacement, retain field boundaries, empty fields, meaningful leading zeroes and original names. Report the record location for invalid input. | Explicit, with source-specific details inferred from the supplied edition | Reconcile counts against independent discovery. Exercise actual byte encoding, separators, record sizes, malformed data and I/O failure with synthetic fixtures. |
| REQ-0003 | Validate required values, types, identifiers, relationships and delivery-level invariants before publication. Preserve a diagnostic for every rejected import. | Explicit | Check invalid fields, duplicate keys, unresolved references, unexpected types and edition-specific exceptions. A structural scan alone satisfies only the framing part. |
| REQ-0004 | Import repeatably into isolated project-owned IBM Db2 objects. Track attempts and apply version-controlled migrations. | Explicit | Verify migrations, bound parameters, reimport of identical bytes and interrupted staging against the actual Db2 release. |
| REQ-0005 | Make a validated delivery available to readers as one version. Keep the previous published data available after failed or interrupted imports. | Explicit | Use separate real Db2 sessions to test concurrent readers, competing publishers, rollback and restart. |
| REQ-0006 | Search the published directory by postal locality, street and house designation. Return distinguishable candidate addresses with their dataset version. | Explicit objective, inferred initial query fields | Synthetic examples cover known, unknown and ambiguous addresses, including distinct postal localities with one postcode. Verify query parameters and deterministic bounded results against Db2. |
| REQ-0007 | Validate an address against a specified or current published delivery and distinguish a unique match, multiple candidates and no match. | Explicit objective, inferred result states | Test each outcome using canonical names and documented addressable aliases. Report service or data failures independently of match outcomes. |

## Operational constraints

Rust, Nix Flakes, locked dependencies, strict Clippy, formatting, meaningful tests, coverage where available, Rocky Linux and IBM Db2 are binding. Use typed errors and domain identifiers, parameterized SQL and bounded memory/concurrency. Keep credentials, source data and upstream documents outside Git. Run database tests only on a dedicated project/test database. AGENTS.md governs review, rollout and operations.

The first supported input is the supplied sorting directory. Other product variants need distribution-specific evidence and fixtures. An authenticated download service, fuzzy matching, geocoding and a network API protocol have no approved acceptance criteria. The initial import inspection interface is a local command. No latency or throughput target has been supplied.
