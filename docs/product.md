# Application configuration

<span id="installation-and-operations"></span>

Use one UTF-8 TOML file per connection role. Choose a [package](guide/platforms.md) that includes the desired backend. Keep credentials in private runtime files. On NixOS, use the [deployment examples](guide/examples.md) to generate the settings.

## Server configuration

For `serve`, `doctor` and `config check`, precedence is **command line → environment → TOML → defaults**. Pass `--config FILE` or set `SWISS_ADDRESS_CONFIG`. A file must be a regular file of at most 64 KiB. Unknown keys, invalid types and out-of-range values fail validation.

From Bash in the directory containing your `reader.toml`, run

```bash
swiss-address config check --config reader.toml
swiss-address doctor --config reader.toml
```

Expect `Configuration valid` first. The second command connects to the database. It can succeed before publication if the schema is ready. A failed connection needs [diagnosis](guide/troubleshooting.md) before you serve traffic.

### Select a backend

Set `backend` to `"sqlite"`, `"postgres"` or `"db2"`. Omitting the key selects Db2 for compatibility. Use only settings for the selected backend, including any environment overrides inherited from your shell or service manager. Put all server keys **before** any `[import]` table.

#### SQLite

```toml
backend = "sqlite"
sqlite_path = "/var/lib/swiss-address/directory.db"
```

`sqlite_path` is a required absolute file path. Use private local storage, a directory owned by the service account (0700) and a single-link database file (0600). Avoid symlinks. Allow adjacent WAL and shared-memory files. [Install SQLite](guide/sqlite.md)

#### PostgreSQL

```toml
backend = "postgres"
postgres_host = "/run/postgresql"
database = "swiss-address-owner"
reader = "swiss-address"
```

| Key | Type and default | Value |
| --- | --- | --- |
| `postgres_host` | String, required | Absolute socket directory or TLS hostname, up to 255 bytes |
| `postgres_port` | Integer, 5432 | 1–65535 |
| `database` | String, required | Dedicated database name |
| `reader` | String, required | Login for this connection. Use a separate owner file for maintenance. |
| `password_file` | Path, required for TCP | Private password file. Optional for local sockets. |

Database and login names accept 1–63 ASCII letters, digits, underscores or hyphens. Use UTF8 with libc `C.UTF-8` for collation and character classification. The current and session roles must both match `reader`.

For TCP, use the name on the trusted server certificate. There is no plaintext fallback. [Local PostgreSQL](guide/postgres.md) · [Remote TLS reader](guide/postgres-remote.md)

#### Db2

```toml
backend = "db2"
database = "POSTDATA"
dsn = "SwissPost"
reader = "CHADDRR"
password_file = "/run/secrets/swiss-address-reader"
```

| Key | Type and default | Value |
| --- | --- | --- |
| `database` | String, `CHADDR` | Expected server name, 1–8 characters |
| `reader` | String, `CHADDRR` | Expected authorization ID, 1–128 characters |
| `dsn` | String, value of `database` | ODBC data source name, 1–32 ASCII letters, digits, periods, underscores or hyphens |
| `password_file` | Path, omitted | Omit for local or driver-managed authentication. |

Database and reader names start with an uppercase ASCII letter. Subsequent characters can also be digits or underscores. The reader verifies `CURRENT SERVER` and `SESSION_USER`. [Db2 connection setup](#configure-a-reader) · [Complete example file](../examples/config.toml)

### Listener and limits

All keys below are optional. Integer durations are in seconds.

| Key | Type and default | Effect |
| --- | --- | --- |
| `listen` | String, `"127.0.0.1:8786"` | Bind IP and port. Use brackets around IPv6 addresses. |
| `demo` | Boolean, `false` | Serve the demo at `/`. Headless packages reject `true`. |
| `historical_reads` | Boolean, `false` | Allow requests pinned to inactive, retained editions. |
| `workers` | Integer, 8 | 1–64 concurrent directory requests. A full pool returns 503. |
| `connections` | Integer, 32 | 1–512 accepted connections. Extra sockets wait in the OS backlog. |
| `request_seconds` | Integer, 30 | 1–120 for the entire HTTP connection, including partial reads and writes. The deadline closes the socket. |
| `login_seconds` | Integer, 5 | 1–120 for ODBC login or PostgreSQL socket connection. Supervise the overall TCP handshake separately. |
| `query_seconds` | Integer, 12 | 1–120 for Db2 statements, SQLite lock waits or PostgreSQL reader statements and locks. PostgreSQL maintenance uses this limit for locks. |

HTTP/1 allows a 16 KiB buffer and 64 headers. The [read API](api.md) takes GET queries without a request body. SIGTERM stops admission and drains accepted connections. Diagnostics go to stderr or the service journal.

**Keep the API private.** Anyone who can reach it can query addresses. Use an authenticating proxy or restricted network. Configure TLS, authorized routes and any browser cross-origin allowlist there. Disable query-string logging. [Private HTTP and HTTPS](../examples/greenfield/web-access.md)

### Environment variables

Keys absent from this table have no server environment override. Use lowercase `true` or `false` for booleans.

| Variable | Setting or command | Scope |
| --- | --- | --- |
| `SWISS_ADDRESS_CONFIG` | `--config FILE` | Service commands and `import`. Pass `--config` explicitly for other SQLite and PostgreSQL administration. |
| `SWISS_ADDRESS_LISTEN` | `listen`, `--listen IP:PORT` | Service |
| `SWISS_ADDRESS_DEMO` | `demo`, `--demo` or `--no-demo` | Service |
| `SWISS_ADDRESS_HISTORICAL_READS` | `historical_reads` | Service |
| `SWISS_ADDRESS_DATABASE` | `database` | PostgreSQL and Db2 |
| `SWISS_ADDRESS_READER` | `reader` | PostgreSQL and Db2 |
| `SWISS_ADDRESS_PASSWORD_FILE` | `password_file` | PostgreSQL and Db2 |
| `SWISS_ADDRESS_DSN` | `dsn` | Db2 |
| `SWISS_ADDRESS_LOG` | `--log-level`, default `info` | [CLI diagnostics](cli.md#diagnostics-and-exit-status) |
| `SWISS_ADDRESS_API_URL` | `--url`, default `http://127.0.0.1:8786/api/v1` | [HTTP client](cli.md#query-an-api) |

A password file must be a readable regular file containing one nonempty UTF-8 line of at most 4096 bytes. The reader strips a final LF or CRLF and preserves spaces. Embedded newlines and NUL bytes are invalid. Use a protected path owned by the service supervisor. Never put a password in TOML, a command line or the Nix store.

## NixOS deployment

Choose the [SQLite](guide/sqlite.md), [PostgreSQL](guide/postgres.md), [remote PostgreSQL](guide/postgres-remote.md) or [Db2 reader](guide/first-address.md) module. Supply flake inputs to the host through `specialArgs`. Use an absolute **string** for a runtime credential path. systemd makes a private credential copy for the service account.

The module selects a headless package by default and a package with browser assets for the demo. It uses journald, private temporary files and state under `/var/lib/swiss-address`. It opens no firewall ports. Migration and import are separate administrative actions. Check `systemctl status swiss-address` and `journalctl -u swiss-address -b` after activation. Verify readiness and the active digest before opening access.

## Configure a reader

**Db2 only.** The reader can use a different DSN from the database name and run on another host.

1. Obtain the database name, read-only ID, endpoint and trust policy from the DBA. The default CHADDRR login reads published data. Check [grants](../db/README.md) for any equivalent account.
2. Install the [entitled full 64-bit IBM client](guide/db2-client.md#full-unmodified-installation) separately. Verify its checksum. Use the IBM instance profile, GSKit, message catalogue and authentication plugin. Copying `libdb2o.so` alone can produce SQLSTATE IM004 even when `ldd` resolves every dependency.
3. Register the DSN in `odbc.ini`. Point `ODBCSYSINI` to its directory and `ODBCINI` to the file. Use the [managed reader](guide/db2-client.md#configure-the-reader) or [external DSN example](../examples/nixos.nix). Keep tracing off. Validate the server certificate and hostname for TLS.
4. Check the file and run `doctor` under the service identity. Verify the expected server, user and transport independently on Db2.

For a catalogued database, replace the example driver path with the installed adapter's absolute path.

```ini
[SwissPost]
Driver=/opt/ibm/db2/V12.1/lib64/libdb2o.so
Database=POSTDATA
```

For NixOS, keep the client outside the store and its instance home accessible to the hardened service, for example under `/var/lib`. The IBM 12.1.5 instance creator accepts names up to eight characters, such as `db2cli`. Restrict write access to the driver's cache and diagnostics. Keep libraries and plugins administrator-owned. [Driver compatibility](feasibility/db2.md) · [IBM driver setup](https://www.ibm.com/docs/en/db2/12.1.x?topic=unix-sample-configurations) · [IBM TLS settings](https://www.ibm.com/docs/en/db2/11.5.x?topic=ctsinjdc-configuring-tls-using-certificate-file-non-java-client)

## Initial import and update

Use the complete, authorized **Street directory with sorting data** ZIP. Keep the original read-only. Compare the approved digest, header date and all nine counts before publication. Neither the filename nor a successful scan authenticates the publisher or establishes completeness. Schedule future deliveries explicitly. [Delivery requirements](data/discovery.md) · [SQLite and PostgreSQL operations](guide/portable-operations.md) · [Db2 delivery procedure](guide/datasets.md)

### Db2 import settings

Place these options under `[import]`. Only Db2 accepts them. Flags override the corresponding environment variables, then the file.

```toml
[import]
work_parent = "/var/lib/swiss-address-import"
batch_size = 5000
```

| Key | Value | Overrides |
| --- | --- | --- |
| `work_parent` | Required path to a private writer-owned directory | `SWISS_ADDRESS_WORK_PARENT`, `--work-parent` |
| `batch_size` | Integer, 1–65535 rows, default 5000 | `SWISS_ADDRESS_BATCH_SIZE`, `--batch-size` |

The writer needs the IBM CLP, fixed owner statistics launcher, [separate CHADDRV verifier](../db/README.md#verifier-installation) and space for staging, logs, data and backups. Publication is immediate. If interrupted, keep the run directory and fence competing work. Confirm utility and verifier quiescence across hosts before [reconciling the attempt](guide/database-administration.md#import-and-publish). Retry only after confirmed failure and lease release.

## Independent database preparation

**Db2 only.** Reserve a dedicated UTF-8 database, schema CHADDR and four identities (CHADDRM, CHADDRW, CHADDRV and CHADDRR). For maintenance the catalogued alias, server name and ODBC DSN must match. Migrations use ODBC. The writer and statistics owner need the CLP.

For an existing database, follow [schema upgrade](guide/database-administration.md#schema-upgrade). For a **new database only**, verify POSTDATA is unused, confirm storage and log capacity and adapt the storage settings with the DBA. Run in the instance owner's Bash login shell with flakes available.

```bash
(
    set -e
    . "$HOME/sqllib/db2profile"
    export SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA
    ref=github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0
    package=$(nix build --no-link --print-out-paths "$ref")
    db2 'CREATE DATABASE POSTDATA USING CODESET UTF-8 TERRITORY CH RESTRICTIVE'
    bash "$package/share/swiss-address/db/authorize.sh" POSTDATA
)
```

Without Nix on the server, transfer the same revision's [authorization script](../db/authorize.sh) for the instance owner. It checks the server and schema owner before granting privileges. Workload grants require a commit. If a later grant fails, correct the cause and repeat only the script on the verified database.

As `chaddrm`, load the client environment, export `SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA` and run `swiss-address migrate POSTDATA`. Verify the [ten ledger entries and seal](guide/database-administration.md#check-the-010-cutover). Without explicit target selection, the CLI allows only CHADDR and CHADDRT.

### Statistics delegation

Set `SWISS_ADDRESS_STATS_HELPER` to an absolute executable path for a custom target. The importer passes the verified database name as its only argument, waits up to ten minutes and records failure before publication.

1. Install a root-owned launcher that selects the trusted instance profile, fixes `SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA` and executes `swiss-address refresh-stats POSTDATA` as `chaddrm`. Use absolute paths.
2. Delegate only this fixed launcher **without arguments** to `chaddrw` as `chaddrm`. The writer's wrapper must verify its sole argument equals POSTDATA before invoking the launcher with `sudo -n -u chaddrm`. Protect both launchers from writer changes.
3. Give the owner a private writable home for its statistics lock. Set the writer's PATH to the intended CLP. On co-located instances use the IBM-generated service entries, including partition ports. [Dedicated NixOS importer](guide/examples.md#dedicated-importer) · [Writer prerequisites](../ingest/README.md)

## Edition management

| Action | Invariant |
| --- | --- |
| Import or replay | New automatic publications advance past the highest date ever published, even after rollback or retirement (Db2 since 008). Replaying a retained digest preserves the selection. |
| Activate | The target must remain available. The former active edition becomes the protected previous selection. |
| Prune | Preview first. Current and previous selections are protected. Retirement permanently prevents reactivation and reimport of that digest. |

Use [CLI guards](cli.md#guard-edition-changes) for activation, retirement and resumption. Inspect all pages while writers are fenced. A matching digest and generation can recur on a divergent restored branch. Discard saved plans after an interruption, restore or generation change.

For Db2, `generation` is null on 006 and 007. Old attempts may lack importer or schema versions. Schema 006 records resolved routing postcode differences. A null `route_aplz_different` indicates an unvalidated edition or rows retired before collection. [Addressing policy](data/discovery.md#routing-and-addressing-postcodes)

Db2 009 cannot reliably reactivate verified editions. Rehearse the [010 correction](guide/database-administration.md#check-the-010-cutover) on a copy. Retirement hides the edition before deleting rows in committed batches of up to 5,000. Reinspect the catalogue and obtain current authorization before resuming. History, attempt metadata and counters survive. Db2 can reuse the space without shrinking files. Failed import rows remain for diagnosis.

## Upgrades and recovery

[Back up and verify a restore](guide/maintenance.md) before migration or cleanup. Rehearse on a separate database and retain the previous program and configuration. A NixOS generation rollback restores software. An incompatible database change requires a tested restore.

- [SQLite and PostgreSQL](guide/portable-operations.md) use independent database state for restore checks.
- [Db2 backup and restore](guide/database-administration.md#offline-backup-and-isolated-restore) requires a maintenance window, an image verified with `db2ckbkp`, separate credentials and protected off-host copies of the ZIP and receipts. Compare the ledger, selection, counts and [queries on an isolated reader](guide/operations.md#verify-a-restored-database-through-an-isolated-reader).

## Native Rust integration

Use `swiss-address-client` by path from a source checkout. The HTTP(S) client has no ODBC dependency. Its `validate`, `search` and `edition` methods return typed results. Handle `Outcome::Multiple` before choosing an entrance. Propagate HTTP and transport errors separately from an empty result.

From the repository root with the [synthetic service](guide/try.md) running, execute the [Rust example](../crates/client/examples/validate.rs) in the development shell.

```bash
cargo run --locked -p swiss-address-client --example validate -- \
    http://127.0.0.1:8786/api/v1 2500 'Biel Bienne' 'École Straße' 10
```

Expect two entrances and a prompt to choose one.
