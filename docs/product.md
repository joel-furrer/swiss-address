# Installation and operations

The [portable setup and recovery guide](guide/portable.md) covers SQLite and PostgreSQL. Use the shared [settings table](#server-configuration) below. The remaining installation procedures on this page are specific to Db2.

For 0.3.0-rc.1 use the [Rocky and NixOS walkthrough](guide/rocky-vm.md). Use helpers from the same commit as the software.

Install the locked flake package using the commands in the [README](../README.md). Ordinary builds require neither Db2 nor address data. The package installs one Rust executable. It embeds the source dictionary and ten Db2 migrations plus the schema history for each enabled open-source backend in this candidate and provides commands for archive inspection, import, HTTP service and database administration. The flake supplies a package overlay and NixOS module. Pin the input to a reviewed revision in your host flake and commit its lockfile.

## Configure a reader

For a native Rocky 9 bundle, run `bundle=$(mktemp -d)` and `bash deploy/bundle.sh "$bundle"` from the reviewed checkout on the Nix build host. Verify `SHA256SUMS` after transfer with `(cd "$bundle" && sha256sum -c SHA256SUMS)`. The bundle targets the Rocky system loader and unixODBC. Its supplied service, environment, sudoers policy and deployment script describe the qualified reference site. Review the [Rocky runbook](operations.md) for its specific accounts, storage and host checks. A general-purpose RPM or application container is not distributed.


1. Have the DBA provision a dedicated UTF-8 Db2 LUW database and schema owned by the migration identity. The existing SQL uses schema CHADDR and explicit grants to CHADDRM, CHADDRW, CHADDRV and CHADDRR. Reserve these identities or have your DBA grant an equivalent read-only identity SELECT on the edition and historical views. The API verifies both CURRENT SERVER and SESSION_USER after connecting. The [authorization script](../db/authorize.sh) lists the catalog and utility grants used with 12.1.5. Import and statistics require the Db2 CLP. Migrations use ODBC.
2. Install the full 64-bit IBM client under your own entitlement and verify the archive checksum. The Nix package supplies unixODBC. Register IBM's driver-manager adapter `libdb2o.so`. The standalone CLI packages examined during qualification lacked this adapter. [IBM driver configuration](https://www.ibm.com/docs/en/db2/12.1.x?topic=unix-sample-configurations) · [Compatibility and licensing evidence](feasibility/db2.md)
3. Register a DSN in the reader's `odbc.ini`. Set `ODBCSYSINI` to its directory and `ODBCINI` to the file. Point the driver entry at the absolute adapter path. Use IBM's catalog for local IPC, or configure the corresponding DSN alias in the IBM client for TCP/IP with host, service port, database and TLS trust settings. Configure certificate and host validation for the server. Keep tracing off. [IBM client TLS configuration](https://www.ibm.com/docs/en/db2/11.5.x?topic=ctsinjdc-configuring-tls-using-certificate-file-non-java-client)
4. Copy the [complete example settings](../examples/config.toml) to an operator-managed path. Set the real DSN and expected database and reader. For remote authentication, set `password_file` to a private runtime file owned by the service supervisor. Omitting password_file selects driver-managed or local authentication. An explicitly configured unreadable credential fails startup. Run `swiss-address config-check --config FILE` followed by `swiss-address doctor --config FILE`. The first verifies syntax, ranges and credential readability. The second connects and checks identity and edition access.

Example DSN for a catalogued project database, using an illustrative installation path:

```ini
[SwissPost]
Driver=/opt/ibm/db2/lib64/libdb2o.so
Database=POSTDATA
```

On x86_64 NixOS, keep the full client outside the Nix store. The verified Db2 LUW 12.1.5 installation provided the adapter, matching companion libraries, GSKit and the IBM client authentication plugin. [IBM client packages](https://www.ibm.com/support/pages/download-fix-packs-version-ibm-data-server-client-packages)

Have the client administrator create a client instance using IBM’s installer, then catalog or configure the remote DSN. The example uses the dedicated account `db2cli`. The IBM 12.1.5 instance creator accepts names up to eight characters. Keep its instance home accessible to the hardened service under a managed directory such as `/var/lib`. The driver needs its genuine instance configuration, message catalog, authentication plugin and cryptographic libraries. Copying the adapter alone can fail with SQLSTATE IM004 even when the ELF loader finds every linked library. Use `ldd /path/to/libdb2o.so` in the service environment to check ELF dependencies and `swiss-address doctor --config FILE` to verify the authenticated database session.

The [NixOS example](../examples/nixos.nix) scopes the IBM and Nixpkgs library directories to the API service. Adjust the client installation and instance paths for your host. Give the service user write access to its driver cache and diagnostic directories. Keep the installed libraries and authentication plugin administrator-owned. Supply `odbc.ini` and the IBM client configuration in `odbcDirectory`. The test connected through an SSH tunnel with strict host-key verification. A direct TLS deployment needs the server’s TLS listener and an operator-trusted certificate. [Live verification](acceptance.md#m09-native-rust-qualification)

## Server configuration

Flags override environment variables, which override TOML, which overrides built-in defaults. Use `--config FILE` or `SWISS_ADDRESS_CONFIG` to select a file. Unknown TOML keys, invalid types and out-of-range settings fail startup. Service fields are top-level TOML keys. Import defaults belong in `[import]`.

| Key | Default | Environment / command-line override |
| --- | --- | --- |
| backend | db2 | File only. Choose `db2`, `postgres` or `sqlite`. Omit settings from other backends. |
| sqlite_path | omitted | SQLite only. Absolute path to a private local database. |
| postgres_host | omitted | PostgreSQL only. Absolute socket directory or verified TLS hostname. |
| postgres_port | 5432 | PostgreSQL only. Integer from 1 through 65535. |
| listen | 127.0.0.1:8786 | SWISS_ADDRESS_LISTEN, --listen IP:PORT |
| demo | false | SWISS_ADDRESS_DEMO, --demo / --no-demo |
| database | CHADDR | SWISS_ADDRESS_DATABASE. Db2 server name (1–8 uppercase identifier characters) or required PostgreSQL database name. Omit for SQLite. |
| dsn | database | SWISS_ADDRESS_DSN. Db2 driver configuration name only. |
| reader | CHADDRR | SWISS_ADDRESS_READER. Db2 authorization ID or required PostgreSQL login. Omit for SQLite. |
| password_file | omitted | SWISS_ADDRESS_PASSWORD_FILE. One UTF-8 line, up to 4096 bytes. Only the terminal newline is removed. |
| workers | 8 | File, range 1–64. A full pool rejects a request with HTTP 503. |
| connections | 32 | File, range 1–512. Additional sockets wait in the OS backlog. |
| request_seconds | 30 | File, range 1–120. Includes partial reads and client writes. When exhausted the socket closes. |
| login_seconds | 5 | File, range 1–120. ODBC login or PostgreSQL socket connect timeout. Supervise the overall TCP handshake separately. |
| query_seconds | 12 | File, range 1–120. ODBC statement, SQLite lock wait or PostgreSQL reader statement and lock timeout. PostgreSQL maintenance uses this limit for locks. |
| historical_reads | false | SWISS_ADDRESS_HISTORICAL_READS. Allows reads pinned to retained historical editions. |

Search returns up to 20 candidates and guided suggestions up to 12. HTTP/1 limits buffers to 16 KiB and 64 headers. The API uses GET query parameters, bounded field lengths and no request body. SIGTERM stops admission and drains accepted connections. Logs go to stderr and journald. Set `SWISS_ADDRESS_LOG` or `--log-level` to error, warn, info, debug or trace. Configure TLS termination, access policy and any browser cross-origin allowlist in a reverse proxy. Forward only required routes. Disable query-string logging there to keep addresses out of access logs. [NixOS web access modes](../examples/greenfield/web-access.md)

## NixOS deployment

For a new candidate installation use the [managed reader](guide/examples.md) with a qualified IBM client. For an existing external DSN configure `services.swiss-address` as in the [host example](../examples/nixos.nix). The host flake must pass its inputs through the NixOS module arguments. Provision the DSN and the reader's secret separately. Supply `passwordFile` as an absolute **string** outside the store. systemd loads a private credential copy for the dedicated service account. The module writes only non-secret TOML to the store. The module selects the asset-free package by default and the full package when demo is enabled. It uses journald, private temporary files and state under /var/lib/swiss-address. The service opens no firewall ports and launches no migration or import jobs. The Db2 database and protected import receipts are the important persistent storage.

After activating the reviewed host generation, run `systemctl status swiss-address`, `journalctl -u swiss-address -b`, then check liveness, readiness and the active edition. HTTP 503 during an outage means the service could not perform the lookup. Readiness with published=false means the reader can connect but there is no edition yet. Inspect the source digest before exposing the service.

## Initial import and update

Download the **Street directory with sorting data** from the authorized Swiss Post download center. Swiss Post describes a full directory covering the buildings it serves and a 14-day refresh. Treat only that product as a replacement snapshot. A delta, a geographical directory or an unknown product requires a separate parser and publication policy. The inspector checks the single supported ZIP member, Windows-1252 records and the effective date in the header. Neither the basename nor a successful structural scan authenticates the publisher or proves that a truncated but internally consistent source is complete. [Publisher product description](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info) · [Archive checks](data/discovery.md)

The importer accepts `--config FILE` and the same `SWISS_ADDRESS_CONFIG` environment variable as the server. Under `[import]`, set `work_parent` and `batch_size`. Command-line values override `SWISS_ADDRESS_WORK_PARENT` and `SWISS_ADDRESS_BATCH_SIZE`, then the file. The default batch contains 5,000 rows. A positive 16-bit value is required.

Keep the original ZIP read-only. Compare the reported archive digest, effective date and all nine counts to your delivery and previous edition. Stage only on a private filesystem with sufficient free space for DEL files, Db2 rows, logs and backups. Run the importer as the writer and the migration command separately as the owner. A matching published digest is idempotent. Keep the run directory for reconciliation after an interruption.

Set `archive` to the absolute path of the authorized ZIP, `database` to the selected Db2 alias and `private_work_directory` to an existing writer-owned directory. Run the inspection and import as CHADDRW after the separate owner migration. Publication takes effect immediately. A future header date requires operator scheduling.

```sh
swiss-address inspect-archive "$archive"
swiss-address import "$database" --archive "$archive" --work-parent "$private_work_directory"
swiss-address edition
```

Candidate imports require a working Db2 CLP, the fixed table-owner statistics command and the [separate CHADDRV verifier](../db/README.md#verifier-installation). The native migrator uses ODBC. See the [writer runbook](../ingest/README.md) for operating prerequisites. Keep a private backup and verify it before changing the schema or cleaning historical data. Record the active digest before and after updating. If the process stops, preserve the printed private import directory. Fence competing work, confirm cross-host utility and verifier quiescence and [reconcile the attempt](guide/database-administration.md#import-and-publish) before recovery. Only retry after confirmed failure and lease release. A read-only API instance can run separately from the administration host.

## Upgrades and recovery

For a database on an existing server, schedule an idle backup window with the DBA. Stop the API and writers, use the instance owner's Db2 environment to back up only the dedicated database and verify the image with `db2ckbkp`. Restart the reader and check readiness. Keep an off-host copy of the image, credentials, configuration, source ZIP and private receipts. Restore a drill copy under a new alias and separate storage. Compare the migration ledger, active digest and all source counts, then query that copy with an isolated reader before directing traffic to it. [Worked backup and restore on the independent NixOS installation](../examples/greenfield/README.md#back-up-recover-and-uninstall)


Build the next pinned revision. Review the migration files and test the candidate on an isolated database with a copy or synthetic test edition. Back up your project database, verify the backup, and retain the current application generation. Apply migrations explicitly as CHADDRM. The migration ledger verifies existing checksums. Deploy the compatible API, verify readiness, compare the active digest and run a known validation through the public endpoint. Revert to a compatible earlier NixOS generation or package if necessary. Database rollback after an incompatible migration requires a tested restore. Retain protected copies of originals, database backups and load receipts outside the service host. [Reference backup procedure and its verification limits](operations.md)

## Independent database preparation

The administrative interface uses a catalogued Db2 alias equal to CURRENT SERVER and a matching unixODBC DSN. Use the native Db2 client as the local project writer or owner. Explicitly select your dedicated uppercase database name with `SWISS_ADDRESS_ADMIN_DATABASE`. In this mode the Rust migration command connects through the owner's ODBC DSN and checks its authorization identity and schema ownership. The default administrative targets are CHADDR and CHADDRT. The reader can use a different ODBC alias and can run on another machine.

The DBA creates an empty restrictive UTF-8 database, creates schema CHADDR AUTHORIZATION CHADDRM and grants the runtime privileges with the [authorization script](../db/authorize.sh). Use the installed IBM version's packages and authorization IDs. Run the migrations as the local chaddrm identity with a matching Db2 session user. Verify CHADDR.SCHEMA_MIGRATION after applying the scripts. Database creation is always an explicit DBA operation. The reference Rocky provisioner checks its specific hostname and storage layout.

On a new installation with Nix available, run the following in the instance owner's Bash login shell after provisioning the four identities. On a Db2 host without Nix, copy the reviewed db/authorize.sh from the release and run it there. POSTDATA is an illustrative new database. First verify that the name is unused in the instance catalog and that sufficient data and transaction log storage is provisioned. Use your DBA's storage settings where required.

```sh
. "$HOME/sqllib/db2profile"
export SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA
db2 'CREATE DATABASE POSTDATA USING CODESET UTF-8 TERRITORY CH RESTRICTIVE'
package=$(nix build --no-link --print-out-paths github:joel-furrer/swiss-address/769b0193bc36a5f51fe8a4023eadea10e8d12c89)
bash "$package/share/swiss-address/db/authorize.sh" POSTDATA
```

Next, load the client environment as chaddrm, select the same SWISS_ADDRESS_ADMIN_DATABASE and execute `swiss-address migrate POSTDATA`. The authorization script can also be run directly from the source tree. It checks the server and existing schema owner before granting the project privileges. The DBA supplies the operating-system identities and database. Db2 requires a commit after granting workload usage. If a later grant fails, correct the cause and repeat the authorization script for the same verified database.

Set `SWISS_ADDRESS_STATS_HELPER` to an absolute operator-managed executable for imports on another Db2 host. The importer passes the verified database name as its single argument, waits up to ten minutes and records failure before publication. Install a writer-callable wrapper for one fixed owner operation. For example, for a database named POSTDATA:

1. The DBA installs a root-owned launcher which selects the trusted instance profile, sets `SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA`, then executes the installed `swiss-address refresh-stats POSTDATA` as chaddrm. Use absolute paths to the installed CLP and helper in the administrator's configuration.
2. Delegate **only that launcher with no arguments** to chaddrw as chaddrm. The writer-side wrapper verifies its one argument equals POSTDATA, then invokes the delegated launcher with `sudo -n -u chaddrm`. Keep both launchers outside writer-writable paths.
3. Set the writer's PATH to the intended CLP and make the untouched archive readable by that identity. Create a writer-owned private working directory. Run the import commands above. The schema records a single active bulk-import lease which recovery releases when closing the attempt.

## Edition management

Verify a database backup and qualify your installation on a dedicated test database before upgrading. SwissAddress keeps the selected and immediately preceding selections, plus every other validated edition until an owner explicitly retires one. A rollback also updates the protected previous selection. From schema 008, a new automatic publication must advance beyond the highest date ever published, even after rollback or retirement. An exact retained manifest replays without changing the selection. Retiring an edition permanently prevents its reactivation or replay under that digest. Schema 006 records resolved routing postcode differences and preserves the addressing locality used by every API query. [Validation and diagnostic policy](data/discovery.md#routing-and-addressing-postcodes)

Import version and schema version remain unknown for older attempts that predate collection. Candidate `dataset list` adds `generation`, null on 006 or 007. The frozen 009 checkpoint cannot reliably reactivate a verified edition. Use the [forward correction](guide/database-administration.md#check-the-010-cutover) on a rehearsal copy. For guarded administration use `--expect-generation NUMBER` alongside `--expect-active` for activation and applied pruning. It detects changes even if the same digest was selected again. Omitting it preserves digest-only comparison. Inspect all pages under the same administrative fence. Discard saved plans on a generation change, interruption or restore. A matching pair can recur on a divergent restored branch.

As CHADDRM, inspect the catalogue. It returns up to 100 attempts in ascending ID order. If more is true, pass the last attempt ID with `--after`. Keep source checksums and the active digest in the change record. The catalogue includes the persisted route_aplz_different count. A null value means the edition was unvalidated or its rows had already been retired before this rule was introduced.

```sh
swiss-address dataset list "$database"
# Candidate only. Read both values from the same stable catalogue.
swiss-address dataset activate "$database" "$retained_sha" --expect-active "$active_sha" --expect-generation "$generation"
swiss-address dataset prune "$database" "$obsolete_sha"
```

Prune defaults to inspection. Use `--apply --expect-active "$active_sha" --expect-generation "$generation"` for a reviewed candidate prune, including resumption. The older digest-only syntax cannot detect a switch away and back. Recheck the current selection after a rollback. Activation and retirement compare the expected active digest in the database. A published target must be retained. Retirement makes that edition ineligible before deleting its data in committed batches of up to 5,000 rows. Reinspect the catalogue and obtain current authorization before resuming interrupted cleanup. Attempt metadata, counters and selection history survive. Deleting rows makes space reusable by Db2. Filesystem space recovery is a separate DBA operation. Failed import rows are retained for diagnosis.

For a NixOS host with an independently installed full Db2 client, the module can define an explicit import oneshot. Set `services.swiss-address.importer.enable`, `archive`, `clpDirectory`, `instance` and `statisticsHelper`. Provision chaddrw with local Db2 authentication. Supply the ZIP in a runtime path readable by chaddrw, finish writing it, then run `systemctl start swiss-address-import`. The import unit can also run on an importer-only host with the API disabled. The unit uses the configured database name, its own writer identity and private /var/lib/swiss-address-import. It runs on explicit start by default. The candidate also supports an [optional digest-pinned calendar](guide/database-administration.md). Recover an interrupted attempt from its private run directory before retrying. The [writer-only NixOS configuration](../examples/nixos-importer.nix) supplies the IBM library search path and authorizes one fixed, argument-free statistics command. Install the full IBM CLP separately. The owner needs a private writable home for its database-specific statistics lock. For a co-located instance, configure the IBM-assigned names and TCP ports in the host services database, including the instance partition ports. Use the entries generated for that instance. The NixOS writer qualification exercised publication and replay on a restored synthetic dataset. [Verified configurations](acceptance.md#declarative-nixos-writer)

## Native Rust integration

Depend on `swiss-address-client` by path in a source checkout. It uses HTTP(S) and has no ODBC dependency. The `validate`, `search` and `edition` methods decode the public response types. Check `Outcome::Multiple` before selecting an entrance and propagate transport and HTTP errors separately from a successful empty result. The example accepts an address from its caller. [Rust client example](../crates/client/examples/validate.rs)

```sh
cargo run --locked -p swiss-address-client --example validate -- \
  "$SWISS_ADDRESS_API_URL" "$POSTCODE" "$LOCALITY" "$STREET" "$HOUSE"
```

The [complete NixOS first-install example](../examples/greenfield/README.md) provisions an independent Community Edition instance and a new POSTDATA database for non-production qualification.
