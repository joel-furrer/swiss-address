# Installation and operations

Install the locked flake package using the commands in the [README](../README.md). Ordinary builds require neither Db2 nor address data. Each package contains the public CLI, native inspector, read-only server, import helper, dictionary and immutable migration scripts. The flake supplies a package overlay and NixOS module. Pin the input to a reviewed revision in your host flake and commit its lockfile.

## Configure a reader

1. Have the DBA provision a dedicated UTF-8 Db2 LUW database and schema owned by the migration identity. The existing SQL uses schema CHADDR and explicit grants to CHADDRM, CHADDRW and CHADDRR. Reserve these identities or have your DBA grant an equivalent read-only identity SELECT on the edition and historical views. The API verifies both CURRENT SERVER and SESSION_USER after connecting. The [reference provisioning SQL](../db/provision.sh) lists the catalog and utility grants used with 12.1.5. Import and migration require a full client with the native Db2 CLP.
2. Obtain a compatible IBM client under your own entitlement. Install its runtime outside the project and verify the downloaded archive against the vendor or your organization's approved checksum. For 64-bit unixODBC and Db2 LUW use the IBM driver-manager adapter `libdb2o.so`. The previously tested standalone CLI download contained `libdb2.so`, and the direct CLI library returned incorrect scalar lengths in the live probe. Verify the actual client includes the adapter. The package supplies unixODBC. The v12.1.2 download includes license/UNIX/odbc_LI_en (L-TMBC-D6D72C) and license/odbc_REDIST.txt. The terms describe conditional distribution of listed object files with a licensee's value-added application, preservation of notices and end-user terms protective of IBM. The list names libdb2o.so across platforms. The examined Linux archive does not contain that adapter. These materials do not establish a grant for publishing a standalone public Nix cache of the driver. This distribution uses an operator-supplied client. [IBM unixODBC configuration](https://www.ibm.com/docs/en/db2/12.1.x?topic=unix-sample-configurations) · [Compatibility experiments](feasibility/db2.md)
3. Register a DSN in the reader's `odbc.ini`. Set `ODBCSYSINI` to its directory and `ODBCINI` to the file. Point the driver entry at the absolute adapter path. Use IBM's catalog for local IPC, or configure the corresponding DSN alias in the IBM client for TCP/IP with host, service port, database and TLS trust settings. Configure certificate and host validation for the server. Keep tracing off. [IBM client TLS configuration](https://www.ibm.com/docs/en/db2/11.5.x?topic=ctsinjdc-configuring-tls-using-certificate-file-non-java-client)
4. Copy the [complete example settings](../examples/config.toml) to an operator-managed path. Set the real DSN and expected database and reader. For remote authentication, set `password_file` to a private runtime file owned by the service supervisor. Omitting password_file selects driver-managed or local authentication. An explicitly configured unreadable credential fails startup. Run `swiss-address config-check --config FILE` followed by `swiss-address doctor --config FILE`. The first verifies syntax, ranges and credential readability. The second connects and checks identity and edition access.

Example DSN for a catalogued project database, using an illustrative installation path:

```ini
[SwissPost]
Driver=/opt/ibm/db2/lib64/libdb2o.so
Database=POSTDATA
```

On NixOS, ELF dependencies of the IBM library must resolve in the actual service environment. Use `readelf -d /path/to/libdb2o.so`, inspect each required library, then use the packaged doctor on a test DSN. Vendor companion libraries, compatible C++ runtime and legacy libcrypt can be required. Keep any additional loader paths scoped to the service. On the development host a direct ELF dependency check on the manually acquired standalone 12.1.2 CLI found unresolved libcrypt.so.1, libpam.so.0, libxml2.so.2 and libstdc++.so.6. That download also lacked the required libdb2o.so adapter. An independently installed compatible full client is required for the supported ODBC path. A native NixOS-to-Db2 connection with the licensed driver still needs target verification. A successful headless boot alone verifies only the application and driver manager.

## Server configuration

Flags override environment variables, which override TOML, which overrides built-in defaults. Use `--config FILE` or `SWISS_ADDRESS_CONFIG` to select a file. Unknown TOML keys, invalid types and out-of-range settings fail startup. The file contains plain top-level keys.

| Key | Default | Environment / command-line override |
| --- | --- | --- |
| listen | 127.0.0.1:8786 | SWISS_ADDRESS_LISTEN, --listen IP:PORT |
| demo | false | SWISS_ADDRESS_DEMO, --demo / --no-demo |
| database | CHADDR | SWISS_ADDRESS_DATABASE. Expected server, 1–8 uppercase identifier characters. |
| dsn | database | SWISS_ADDRESS_DSN. Driver configuration name. |
| reader | CHADDRR | SWISS_ADDRESS_READER. Expected authorization ID. |
| password_file | omitted | SWISS_ADDRESS_PASSWORD_FILE. One UTF-8 line, up to 4096 bytes. Only the terminal newline is removed. |
| workers | 8 | File, range 1–64. A full pool rejects a request with HTTP 503. |
| connections | 32 | File, range 1–512. Additional sockets wait in the OS backlog. |
| request_seconds | 30 | File, range 1–120. Includes partial reads and client writes. When exhausted the socket closes. |
| historical_reads | false | SWISS_ADDRESS_HISTORICAL_READS. Enables explicit old digests for the original historical demo. |

ODBC login and query timeouts are 5 and 12 seconds. Search returns up to 20 candidates and guided suggestions up to 12. HTTP/1 limits buffers to 16 KiB and 64 headers. The API uses GET query parameters, bounded field lengths and no request body. SIGTERM stops admission and drains accepted connections. Logs go to stderr and journald. Configure TLS termination, access policy and any browser cross-origin allowlist in a reverse proxy. Forward only required routes. Disable query-string logging there to keep addresses out of access logs.

## NixOS deployment

Import the module and configure `services.swiss-address` as in the [host example](../examples/nixos.nix). The host flake must pass its inputs through the NixOS module arguments. Provision the DSN and the reader's secret separately. Supply `passwordFile` as an absolute **string** outside the store. systemd loads a private credential copy for the dedicated service account. The module writes only non-secret TOML to the store. The module selects the asset-free package by default and the full package when demo is enabled. It uses journald, private temporary files and state under /var/lib/swiss-address. The service opens no firewall ports and launches no migration or import jobs. The Db2 database and protected import receipts are the important persistent storage.

After activating the reviewed host generation, run `systemctl status swiss-address`, `journalctl -u swiss-address -b`, then check liveness, readiness and the active edition. HTTP 503 during an outage means the service could not perform the lookup. Readiness with published=false means the reader can connect but there is no edition yet. Inspect the source digest before exposing the service.

## Initial import and update

Download the **Street directory with sorting data** from the authorized Swiss Post download center. Swiss Post describes a full directory covering the buildings it serves and a 14-day refresh. Treat only that product as a replacement snapshot. A delta, a geographical directory or an unknown product requires a separate parser and publication policy. The inspector checks the single supported ZIP member, Windows-1252 records and the effective date in the header. Neither the basename nor a successful structural scan authenticates the publisher or proves that a truncated but internally consistent source is complete. [Publisher product description](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info) · [Archive checks](data/discovery.md)

Keep the original ZIP read-only. Compare the reported archive digest, effective date and all nine counts to your delivery and previous edition. Stage only on a private filesystem with sufficient free space for DEL files, Db2 rows, logs and backups. Run the importer as the writer and the migration command separately as the owner. A matching published digest is idempotent. Keep the run directory for reconciliation after an interruption.

```sh
swiss-address inspect-archive "$archive"
swiss-address migrate "$database"
swiss-address import "$database" --archive "$archive" --work-parent "$private_work_directory"
swiss-address edition
swiss-address import "$database" --recover "$interrupted_run_directory"
```

The original admin utilities require a local Db2 CLP and a table-owner RUNSTATS helper. See the [writer runbook](../ingest/README.md) for operating prerequisites. Keep a private backup and verify it before changing the schema or cleaning historical data. Record the active digest before and after updating. A read-only API instance can run separately from the administration host.

## Upgrades and recovery

Build the next pinned revision. Review the migration files and test the candidate on an isolated database with a copy or synthetic test edition. Back up your project database, verify the backup, and retain the current application generation. Apply migrations explicitly as CHADDRM. The migration ledger verifies existing checksums. Deploy the compatible API, verify readiness, compare the active digest and run a known validation through the public endpoint. Revert to a compatible earlier NixOS generation or package if necessary. Database rollback after an incompatible migration requires a tested restore. Retain protected copies of originals, database backups and load receipts outside the service host. [Reference backup procedure and its verification limits](operations.md)
