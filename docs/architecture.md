# Architecture

## Product components

External applications and the optional static demonstration client share the versioned HTTP API. The CLI queries that API over HTTP. The [SQLite and PostgreSQL adapter](adr/0005-portable-directory.md) owns its own migrations, transactions, verification and read queries. The following diagrams describe the existing Db2 path. Only the service, importer and migration tools connect to Db2. The reader has access to published edition views. The writer stages complete archives. The independent verifier compares each field and requests first publication in the same Db2 transaction. The migration owner manages the schema, retained editions and rollback. The Nix package installs the components together and each runs independently. API-only NixOS installations can omit the demonstration assets entirely. [Product configuration](product.md) · [HTTP contract](openapi.json)

## Reference deployment

The operator receives a licensed sorting-directory delivery outside the application. One import makes a complete, validated edition available to readers. A person using the directory needs access to the SSH tunnel. Reading an address in the browser requires neither an IBM client on the workstation nor database credentials in JavaScript.

```mermaid
flowchart TD
    accTitle: From delivery to lookup
    accDescr: The operator imports the original Swiss Post ZIP on Rocky. Users reach the directory through a browser tunnel.
    Post[Swiss Post ZIP] --> Operator
    Operator -->|import| Directory[Directory on Rocky]
    Browser[Browser] -->|SSH forward| Directory
```

## Runtime components

```mermaid
flowchart TD
    accTitle: Write an edition
    accDescr: The coordinator stages private DEL files, acquires the bulk lease, runs native IMPORT and refreshes table statistics.
    ZIP[Original ZIP] --> Stage[Inspect and stage]
    Stage --> DEL[Private DEL files]
    DEL --> Load[Db2 IMPORT]
    Load --> Rows[(Attempt rows)]
```

```mermaid
flowchart TD
    accTitle: Expose a verified edition
    accDescr: The independent verifier compares nine ordered streams. Its publication commit selects which edition the HTTP reader sees.
    V[Independent verifier] -->|compare fields| Rows[(Attempt rows)]
    V -->|select edition| Slot[(Publication slot)]
    Rows --> Views[Published views]
    Slot --> Views
    Views -->|rows| API[HTTP reader]
```

The HTTP reader selects published views. The writer holds a bulk lease during loading. A fixed launcher passes bounded bytes to CHADDRV, which reads the independent projections and requests verified publication. The schema owner manages retained editions. An archive digest identifies bytes; the operator establishes publisher provenance and entitlement. [Database identities](../db/README.md) · [Import orchestration](../ingest/README.md)

## Rust packages and ownership

```mermaid
flowchart TD
    accTitle: HTTP client dependencies
    accDescr: The CLI can query an HTTP server through the client and protocol crates. This path needs no Db2 driver.
    CLI[CLI] --> Client[Client]
    Client --> Protocol[Protocol]
```

```mermaid
flowchart TD
    accTitle: Import dependencies
    accDescr: The CLI calls the import coordinator, which uses the source parser and Db2 adapter.
    CLI[CLI] --> Import[Import]
    Import --> Source[Source]
    Import --> DB[Db2]
```

All crate names below omit the common `swiss-address-` prefix. The CLI binary is `swiss-address`.

| Package | Direct workspace dependencies |
| --- | --- |
| CLI | Source, import, client, Db2, directory, service |
| Import | Source, Db2 |
| Service | Db2, directory, config, protocol |
| Directory | Source, config, protocol |
| Db2 | Config, protocol |
| Client | Protocol |
| Config, protocol, source | None |

The import path also invokes the IBM bulk utility. The Db2 adapter uses unixODBC.

Nine production packages share the root Cargo workspace and lockfile. The source crate retains its pure domain module beside the typed record parser. The API and Db2 reader share the typed configuration crate. HTTP clients can depend on the client and protocol without building the server or ODBC. The independent driver probe remains outside the workspace. [Runtime decision](adr/0003-native-workspace.md)

- `SortingReader::next_record` lends a row tied to the reader's reusable buffers. A consumer finishes with that row before advancing. ASCII can be borrowed directly. Non-ASCII bytes are decoded strictly from Windows-1252. `DirectoryRecord::fields` preserves the wire values and `projection` exposes typed IDs and relationships. `Option` preserves genuinely absent values. [Reader](../src/lib.rs) · [Projections](../src/record.rs)
- The archive verifier takes a bounded snapshot of the compressed input (64 MiB) and streams the single member (512 MiB limit). A physical record including CRLF is limited to 4 KiB. The importer streams at most 2 GiB of derived DEL data to private files. CRC, lengths and independent SHA-256 digests have different purposes. Only successful end-of-input verification yields a usable manifest. [Archive](../src/archive.rs) · [Stage](../src/stage.rs)
- Typed errors retain their cause. A bad source row carries its position and field or decoding error. Import diagnostics stay in the private run directory. HTTP failures return a client-safe error and a status distinguishable from a valid empty result. [Reader errors](../src/lib.rs) · [HTTP errors](../service/src/lib.rs)
- Blocking ODBC calls run outside the async request loop. The default semaphore bounds simultaneous operations to eight, with healthy verified connections reused. Up to 32 HTTP connections can be accepted. A five-second login timeout and a 30-second HTTP connection deadline limit stalls. The release unit also limits tasks and memory. [HTTP runtime](../service/src/lib.rs) · [systemd unit](../deploy/swiss-address.service)

## Db2 relationships

```mermaid
erDiagram
    accTitle: Edition selection
    accDescr: The publication slot may select one attempt. Each attempt has at most one verification record.
    PUBLICATION o|--o| ATTEMPT : selects
    ATTEMPT ||--o| VERIFICATION : attestation
```

```mermaid
flowchart TD
    accTitle: Postal address joins
    accDescr: Within one attempt, join municipality to locality by BFSNR, locality to street by ONRP and street to building by STRID.
    M[R03 · Municipality] -. BFSNR .-> L[R01 · Locality]
    L -. ONRP .-> S[R04 · Street]
    S -. STRID .-> B[R06 · Building]
```

Each attempt can name a predecessor and owns its source rows. The related records have these cardinalities per attempt or parent row.

| Parent | Related records |
| --- | --- |
| Attempt | At most one each of `INPUT_SOURCE`, `BULK_LEASE` and the `R00` header. Zero or more audit rows, selection history rows and rows of each type `R01`–`R08`. |
| Locality (`R01`) | Zero or more aliases in `R02` via `ONRP`. |
| Street (`R04`) | Zero or more aliases in `R05` via `STRID`. |
| Building (`R06`) | Zero or more aliases in `R07` and at most one route in `R08` via `HAUSKEY`. |

Solid links show declared foreign keys. Dotted links show within-edition source relationships checked before publication. A street name can recur. A postcode can identify several postal localities. A building can lack a designation or share one with another building. Joins use the attempt and source IDs. Generated numeric projections support indexed joins while the lexical columns preserve the original representation. The single publication row selects the current attempt. `H00`–`H08` expose published history and `V00`–`V08` select the current edition. The migration ledger records applied SQL checksums separately. [DDL](../db/migrations/001_directory.sql) · [Edition validation](../db/migrations/003_source_validation.sql) · [Complete source dictionary](../research/discovery/dictionary.tsv)

## Import sequence

```mermaid
flowchart TD
    accTitle: Stage and load
    accDescr: The operator supplies the original ZIP and target. A published digest replays the existing attempt. A fresh attempt records provenance and loads each record type.
    Zip[Inspect ZIP and stage DEL] --> Begin[BEGIN_IMPORT]
    Begin -->|known| Replay[Replay]
    Begin -->|new| Load[Log source]
    Load --> Import[Load rows]
    Import --> Stats[RUNSTATS]
```

```mermaid
flowchart TD
    accTitle: Verify and publish
    accDescr: The verifier receives original bytes, manifest and receipt. It independently parses the source and compares it with locked attempt projections before publishing.
    Source[Reparse original ZIP] --> Digest[Ordered field digests]
    Digest --> Compare[Compare locked rows]
    Compare --> Commit[Attest and publish]
    Commit -->|single commit| Confirm[Confirm attempt state]
```

## Publication and recovery

```mermaid
flowchart TD
    accTitle: Attempt states
    accDescr: Verification commits the published state. Rejection or interrupted-import recovery can close a staging attempt as failed. Replaying a published digest keeps its generation.
    Stage[STAGING] -->|verified| Published[PUBLISHED]
    Stage -->|rejected| Failed[FAILED]
```

States describe an individual attempt. A retry after failure gets a fresh attempt. A later successful edition replaces the pointer in one transaction and leaves its predecessor available by digest. Staging commits can survive a crash before publication. The recovery command takes the run lock, checks the receipt and asks Db2 for the committed state before acting. A run interrupted before its receipt requires operator reconciliation. [Verified publication contract](../db/migrations/009_verified_publication.sql) · [Recovery command](../ingest/README.md)

## Guided address selection

```mermaid
flowchart TD
    accTitle: Pin the browser selection
    accDescr: The browser gets the current digest, then sends it with each request. The API checks the selected locality, street and building together.
    Edition[Get edition digest] --> Locality[Select locality]
    Locality --> Street[Select its street]
    Street --> Building[Select its building]
    Building -->|digest and IDs| Validate[Validate in Db2]
```

Changing a parent invalidates dependent IDs. Cancelling a request limits wasted work. Checking whether a response still belongs to the active input prevents an earlier answer from overwriting a later selection. The view can offer a correction while the final decision still comes from the pinned database edition. [Browser code](../service/web/directory.js) · [Query implementation](../crates/db2/src/reader/cascade.rs)

## Deployment topology

```mermaid
flowchart TD
    accTitle: Rocky-local reader
    accDescr: The workstation forwards HTTP to the loopback service on Rocky. The IBM driver connects locally to the project database.
    Browser[Workstation browser] -->|SSH forward| SSH[Rocky sshd]
    SSH --> API[Loopback API]
    API --> Driver[unixODBC and IBM client]
    Driver --> DB[(CHADDR)]
```

The installer uses project-admin SSH to deploy the checksummed release. Import and migration identities operate on the designated CHADDR or CHADDRT database. The dedicated CI guest reaches Forgejo through the repository TLS relay.

The CI guest runs repository checks without workstation secrets, Rocky access or the source delivery. Live database and browser acceptance run through separate authenticated operator access. The installer verifies a release manifest before switching the service symlink. The database persists independently of that link. [Release installer](../deploy/install.sh) · [Guest isolation](../infra/runner/README.md)

## NixOS reader with remote Db2

```mermaid
flowchart TD
    accTitle: Direct Db2 TLS
    accDescr: A NixOS worker uses the external IBM client to connect to the private Rocky Db2 listener. The database reader can query published views.
    Client[Browser or CLI] -->|loopback HTTP| API[NixOS API]
    API --> Worker[Reader worker]
    Worker --> Driver[unixODBC and IBM client]
    Driver -->|Db2 TLS| Views[(Rocky published views)]
```

The host flake generates the unit, TOML and managed ODBC definitions. systemd loads the reader credential from a protected file. The full IBM installation and its instance remain outside the Nix store. The DBA owns the listener and issuing CA. Check negotiated transport on the server as well as readiness on the client. [Client integration](guide/db2-client.md#configure-the-reader)

## Worker lifetime and read consistency

```mermaid
flowchart TD
    accTitle: One request, one edition
    accDescr: The HTTP process sends a bounded request over a local socket. Its worker checks schema and identity, pins the edition and reads its rows in one transaction.
    HTTP[HTTP request] --> Worker[Worker session]
    Worker --> Check[Check schema and identity]
    Check --> Pin[Resolve edition]
    Pin --> Rows[Read edition rows]
    Rows -->|commit| Reply[Return JSON]
```

One worker owns one private session. A bounded pool isolates blocking ODBC work from the HTTP loop. The read transaction holds the schema check and edition lookup together. On a deadline the parent terminates and reaps the child before reusing its slot. Driver and OS behavior still govern how quickly a child can exit. A new request can open a fresh session. A lost acknowledgement on a write requires reconciliation against committed state. [Worker deadlines](guide/db2-client.md#boot-outages-and-credential-rotation)

See the [migration flow](guide/database-administration.md#schema-upgrade), [backup and restore flow](guide/operations.md#backup-and-restore), [reproducibility diagram](guide/development.md#reproducibility-and-qualification) and [credential boundaries](guide/security-and-recovery.md#credential-and-privilege-boundaries).
