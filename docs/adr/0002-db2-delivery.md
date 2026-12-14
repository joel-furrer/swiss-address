# ADR 0002 — Publish validated editions on the Rocky Db2 instance

Accepted for REQ-0001 through REQ-0010. The tested target runs Rocky Linux 9.8 and IBM Db2 LUW 12.1.5.0.

## Storage and publication

Use separate restrictive CHADDRT and CHADDR databases. Authenticate the migration owner, writer and reader with separate dedicated local OS identities. On this target, unixODBC 2.3.12 uses IBM's 64-bit ODBC driver-manager library. It supports bound UTF-8 text, empty strings and SQL NULL through Rust.

Stream the validated archive to private per-type DEL files with source positions and digests. Use Db2 IMPORT on fresh attempt-scoped rows with bounded commit groups. Keep utility output private and verify its counters and diagnostics. Typed numeric join keys retain the original lexical values alongside them. The header, manifest, source positions, unique keys, field classification and cross-record checks in the migrations govern eligibility. Store exception counts per attempt.

PUBLISH locks the input tables in a fixed order before validating, checks the previous edition, and changes the pointer and attempt state in one transaction. This serializes publication with table writes. It can delay simultaneous imports; the intended deployment imports one delivery at a time. Triggers restrict inserts to open staging attempts. Repeated successful digests resolve to their published attempt. A failed generation and its diagnostic remain available to operators. Receipt-based recovery queries the committed attempt state when the outcome is uncertain.

## Query and deployment

A separate Rust HTTP process runs as the read-only identity. It binds all user values and resolves the published digest to an immutable attempt before joining its historical views. A page or client can pin that digest across calls. The service uses eight bounded read connections and 32 HTTP connections, with query, connection and request time limits. The directory listens on Rocky loopback and is accessible through the existing authenticated SSH route. Frontend assets ship inside the binary.

The deployed artifacts are built from locked Rust dependencies in Nix, repackaged for the Rocky system loader, hashed and installed in versioned release directories. The systemd service follows a single release link. Application rollback can select an older compatible release while retaining the database and migration ledger. Exact deployment, import and verification commands live in the README and the operator runbooks.

## Productization amendment

Subsequently qualified against Db2 in the [dataset lifecycle tests](../acceptance.md#m08-product-and-dataset-lifecycle).

The public service resolves the active digest by default. An explicit reference-deployment setting preserves historical read access for its researchers. The implementation holds the edition lookup's share locks until a request finishes so cleanup cannot take a selected attempt out from under an admitted reader. CHADDRT acceptance exercised concurrent publication and indexed building lookups. The publication transaction records a selection history. Administrative activation and retirement compare the operator's expected digest under the pointer lock. Retirement is irreversible, and bulk row reclamation is a separate resumable operation. This separates the short visibility change from potentially large logged deletes. [Lifecycle procedure and limitations](../product.md#edition-management)
