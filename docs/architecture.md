# Architecture

## Product components

External applications and the optional static demonstration client share the versioned HTTP API. The CLI queries that API over HTTP. Only the service, importer and migration tools connect to Db2. The reader has access to published edition views. The writer stages complete archives. The independent verifier compares each field and requests first publication in the same Db2 transaction. The migration owner manages the schema, retained editions and rollback. The Nix package installs the components together and each runs independently. API-only NixOS installations can omit the demonstration assets entirely. [Product configuration](product.md) · [HTTP contract](openapi.json)

## Reference deployment

The operator receives a licensed sorting-directory delivery outside the application. One import makes a complete, validated edition available to readers. A person using the directory needs access to the SSH tunnel. Reading an address in the browser requires neither an IBM client on the workstation nor database credentials in JavaScript.

```mermaid
flowchart LR
    Post[Swiss Post sorting directory] -->|original ZIP| Operator
    Operator -->|inspect and import| Directory[SwissAddress on Rocky Linux]
    User[Directory user] -->|SSH tunnel and browser| Directory
    Directory -->|suggestions and exact validation| User
    Developer -->|reviewed changes| Forgejo
    Forgejo -->|verification jobs| Runner[Dedicated CI guest]
    Developer -->|checksummed release| Directory
```

## Runtime components

```mermaid
flowchart LR
    ZIP --> Inspector[Rust inspector and stage]
    Coordinator[Rust import coordinator] --> Inspector
    Inspector --> Files[Private DEL files and manifest]
    Files --> Utility[Db2 IMPORT]
    Coordinator --> Utility
    Coordinator --> Control[Rust Db2 repository]
    Coordinator --> Stats[Fixed RUNSTATS helper]
    Utility --> Tables[(Attempt-scoped tables)]
    Stats --> Tables
    Control --> Lease[Attempt and bulk lease]
    Coordinator -->|bounded archive and receipt| Verifier[Independent verifier]
    Verifier -->|compare nine ordered streams| Tables
    Verifier -->|verified publication| Pointer[(Publication slot)]
    Tables --> Views[Historical and current views]
    Pointer --> Views
    Browser -->|HTTP GET| HTTP[Rust directory service]
    HTTP -->|bound parameters| Views
```

The HTTP reader selects published views. The writer holds a bulk lease during loading. A fixed launcher passes bounded bytes to CHADDRV, which reads the independent projections and requests verified publication. The schema owner manages retained editions. An archive digest identifies bytes; the operator establishes publisher provenance and entitlement. [Database identities](../db/README.md) · [Import orchestration](../ingest/README.md)

## Rust packages and ownership

```mermaid
flowchart TD
    CLI[swiss-address] --> Source[Archive, records and domain types]
    CLI --> Import[swiss-address-import]
    CLI --> Client[swiss-address-client]
    CLI --> DB
    CLI --> API[swiss-address-service]
    Import --> Source
    Import --> DB[swiss-address-db2]
    API --> DB
    API --> Config[swiss-address-config]
    DB --> Config
    API --> Protocol[swiss-address-protocol]
    Client --> Protocol
    DB --> Protocol
    DB --> ODBC[unixODBC]
    Import --> CLP[IBM bulk utility]
```

Eight production packages share the root Cargo workspace and lockfile. The source crate retains its pure domain module beside the typed record parser. The API and Db2 reader share the typed configuration crate. HTTP clients can depend on the client and protocol without building the server or ODBC. The independent driver probe remains outside the workspace. [Runtime decision](adr/0003-native-workspace.md)

- `SortingReader::next_record` lends a row tied to the reader's reusable buffers. A consumer finishes with that row before advancing. ASCII can be borrowed directly. Non-ASCII bytes are decoded strictly from Windows-1252. `DirectoryRecord::fields` preserves the wire values and `projection` exposes typed IDs and relationships. `Option` preserves genuinely absent values. [Reader](../src/lib.rs) · [Projections](../src/record.rs)
- The archive verifier takes a bounded snapshot of the compressed input (64 MiB) and streams the single member (512 MiB limit). A physical record including CRLF is limited to 4 KiB. The importer streams at most 2 GiB of derived DEL data to private files. CRC, lengths and independent SHA-256 digests have different purposes. Only successful end-of-input verification yields a usable manifest. [Archive](../src/archive.rs) · [Stage](../src/stage.rs)
- Typed errors retain their cause. A bad source row carries its position and field or decoding error. Import diagnostics stay in the private run directory. HTTP failures return a client-safe error and a status distinguishable from a valid empty result. [Reader errors](../src/lib.rs) · [HTTP errors](../service/src/lib.rs)
- Blocking ODBC calls run outside the async request loop. The default semaphore bounds simultaneous operations to eight, with healthy verified connections reused. Up to 32 HTTP connections can be accepted. A five-second login timeout and a 30-second HTTP connection deadline limit stalls. The release unit also limits tasks and memory. [HTTP runtime](../service/src/lib.rs) · [systemd unit](../deploy/swiss-address.service)

## Db2 relationships

```mermaid
erDiagram
    ATTEMPT o|--o{ ATTEMPT : predecessor
    ATTEMPT o|--o| PUBLICATION : current
    ATTEMPT ||--o| VERIFICATION : attestation
    ATTEMPT ||--o| BULK_LEASE : loading
    ATTEMPT ||--o{ EDITION_CHANGE : selected_history
    ATTEMPT ||--o| INPUT_SOURCE : provenance
    ATTEMPT ||--o{ AUDIT : observations
    ATTEMPT ||--o| R00 : header
    ATTEMPT ||--o{ R01 : localities
    ATTEMPT ||--o{ R02 : locality_aliases
    ATTEMPT ||--o{ R03 : municipalities
    ATTEMPT ||--o{ R04 : streets
    ATTEMPT ||--o{ R05 : street_aliases
    ATTEMPT ||--o{ R06 : buildings
    ATTEMPT ||--o{ R07 : building_aliases
    ATTEMPT ||--o{ R08 : delivery_routes
    R03 ||..o{ R01 : BFSNR
    R01 ||..o{ R02 : ONRP
    R01 ||..o{ R04 : ONRP
    R04 ||..o{ R05 : STRID
    R04 ||..o{ R06 : STRID
    R06 ||..o{ R07 : HAUSKEY
    R06 ||..o| R08 : HAUSKEY
```

Solid links show declared foreign keys. Dotted links show within-edition source relationships checked before publication. A street name can recur. A postcode can identify several postal localities. A building can lack a designation or share one with another building. Joins use the attempt and source IDs. Generated numeric projections support indexed joins while the lexical columns preserve the original representation. The single publication row selects the current attempt. `H00`–`H08` expose published history and `V00`–`V08` select the current edition. The migration ledger records applied SQL checksums separately. [DDL](../db/migrations/001_directory.sql) · [Edition validation](../db/migrations/003_source_validation.sql) · [Complete source dictionary](../research/discovery/dictionary.tsv)

## Import sequence

```mermaid
sequenceDiagram
    actor Op as Operator
    participant I as Import coordinator
    participant S as Rust stage
    participant D as Db2
    participant V as Independent verifier
    Op->>I: Supply original ZIP and target
    I->>S: Inspect archive and stream validated rows
    S-->>I: DEL files, counts and digest manifest
    I->>D: BEGIN_IMPORT with manifest facts
    alt Digest already published
        D-->>I: Existing published attempt
    else New staging attempt
        I->>D: Register input provenance
        loop Per record type
            I->>D: Verified DEL rows, logged IMPORT commits
            D-->>I: Utility counts and diagnostics
        end
        I->>D: Refresh nine tables' statistics
        I->>V: Original archive bytes, manifest and receipt
        V->>V: Parse source and compute ordered field digests
        V->>D: Lock and compare attempt projections
        V->>D: Record evidence and publish in one transaction
        I->>D: Confirm committed attempt state
    end
```

## Publication and recovery

```mermaid
stateDiagram-v2
    [*] --> STAGING : begin a fresh attempt
    STAGING --> PUBLISHED : verification and publication commit
    STAGING --> FAILED : reject or recover interrupted import
    PUBLISHED --> PUBLISHED : replay keeps generation
    FAILED --> [*] : retain diagnostic
```

States describe an individual attempt. A retry after failure gets a fresh attempt. A later successful edition replaces the pointer in one transaction and leaves its predecessor available by digest. Staging commits can survive a crash before publication. The recovery command takes the run lock, checks the receipt and asks Db2 for the committed state before acting. A run interrupted before its receipt requires operator reconciliation. [Verified publication contract](../db/migrations/009_verified_publication.sql) · [Recovery command](../ingest/README.md)

## Guided address selection

```mermaid
sequenceDiagram
    actor U as User
    participant B as Browser
    participant A as Rust API
    participant D as Published Db2 views
    B->>A: GET edition
    A-->>B: Published digest
    U->>B: Type postcode or locality
    B->>A: Debounced localities request with digest
    A->>D: Resolve eligible locality IDs and aliases
    A-->>B: Bounded options and selection eligibility
    U->>B: Choose locality, then street
    B->>A: streets by locality ID, houses by both IDs
    A->>D: Resolve children for those parents
    A-->>B: Actual street and building options
    U->>B: Choose building and validate
    B->>A: selection with digest and three IDs
    A->>D: Join the complete chain
    A-->>B: Server-verified result
```

Changing a parent invalidates dependent IDs. Cancelling a request limits wasted work. Checking whether a response still belongs to the active input prevents an earlier answer from overwriting a later selection. The view can offer a correction while the final decision still comes from the pinned database edition. [Browser code](../service/web/directory.js) · [Query implementation](../crates/db2/src/reader/cascade.rs)

## Deployment topology

```mermaid
flowchart LR
    subgraph Workstation
        Browser[Web browser]
        Nix[Nix build and release installer]
        Forgejo[Forgejo]
        Relay[Repository TLS relay]
        Guest[Dedicated NixOS Actions VM]
        Guest --> Relay --> Forgejo
    end
    subgraph Rocky
        SSH[SSH server]
        Unit[swiss-address.service on loopback]
        Driver[unixODBC and IBM libdb2o]
        Prod[(CHADDR)]
        Test[(CHADDRT)]
        Writer[Import and migration identities]
        SSH --> Unit --> Driver --> Prod
        Writer --> Test
        Writer --> Prod
    end
    Browser -->|local port forward| SSH
    Nix -->|project admin SSH| SSH
```

The CI guest runs repository checks without workstation secrets, Rocky access or the source delivery. Live database and browser acceptance run through separate authenticated operator access. The installer verifies a release manifest before switching the service symlink. The database persists independently of that link. [Release installer](../deploy/install.sh) · [Guest isolation](../infra/runner/README.md)

## NixOS reader with remote Db2

```mermaid
flowchart TD
    Client[CLI or browser] -->|loopback HTTP| Unit[NixOS API service]
    Secret[systemd reader credential] --> Unit
    Unit --> Child[Reader worker]
    Child --> ODBC[unixODBC and external IBM client]
    ODBC -->|private TLS connection| Server[Rocky Db2 listener]
    Server --> Views[Published views]
    Flake[Host flake and module options] --> Unit
```

The host flake generates the unit, TOML and managed ODBC definitions. systemd loads the reader credential from a protected file. The full IBM installation and its instance remain outside the Nix store. The DBA owns the listener and issuing CA. Check negotiated transport on the server as well as readiness on the client. [Client integration](guide/db2-client.md#configure-the-reader)

## Worker lifetime and read consistency

```mermaid
sequenceDiagram
    participant C as Client
    participant H as HTTP process
    participant W as Worker process
    participant D as Db2
    C->>H: Request with optional edition digest
    H->>W: Bounded request over local socket
    W->>D: Begin transaction and check schema and identity
    W->>D: Resolve edition and query its rows
    D-->>W: Rows for that edition
    W->>D: Commit
    W-->>H: Complete response
    H-->>C: JSON
```

One worker owns one private session. A bounded pool isolates blocking ODBC work from the HTTP loop. The read transaction holds the schema check and edition lookup together. On a deadline the parent terminates and reaps the child before reusing its slot. Driver and OS behavior still govern how quickly a child can exit. A new request can open a fresh session. A lost acknowledgement on a write requires reconciliation against committed state. [Worker deadlines](guide/db2-client.md#boot-outages-and-credential-rotation)

See the [migration flow](guide/database-administration.md#schema-upgrade), [backup and restore flow](guide/operations.md#backup-and-restore), [reproducibility diagram](guide/development.md#reproducibility-and-qualification) and [credential boundaries](guide/security-and-recovery.md#credential-and-privilege-boundaries).
