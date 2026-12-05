# Rust and Db2 feasibility

Use Rust with `odbc-api`, unixODBC and the IBM Data Server Driver for ODBC and CLI for the first target trial. The local experiment exercised the first two layers. Authenticating to Rocky, loading the IBM driver, executing SQL against an isolated Db2 database and measuring import performance remain open.

## Local evidence

The [research test](../../research/db2/manager.rs) allocates an ODBC 3.80 environment and attempts to open a deliberately impossible driver path. On x86_64 NixOS, Rust and Cargo 1.95.0 built the locked dependency graph, including `odbc-api` 30.1.0, against unixODBC 2.3.14. The driver manager reported SQLSTATE `01000` from `SQLDriverConnect`, exactly as asserted. Formatting, strict Clippy and the one test passed. The probe takes no credentials, server address or data source name.

From the repository root, enter the probe shell. The expression uses the existing flake's pinned Nixpkgs. Cargo's first fetch requires access to the crate registry.

```sh
nix-shell --expr 'import ./research/db2/shell.nix { pkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.x86_64-linux; }'
export CARGO_TARGET_DIR="$PWD/target/odbc-probe"
cd research/db2
cargo fetch --locked
cargo fmt --all -- --check
cargo clippy --locked --offline --all-targets -- -D warnings
cargo test --locked --offline
```

ELF inspection of the resulting test executable showed a Nix-store glibc 2.42 interpreter, a dependency on `libodbc.so.2`, and store paths in RUNPATH. Copying that single binary to an ordinary Rocky installation requires a different build or provision of its runtime closure. For the target trial, build with the locked sources and pinned Rust version in userspace matching the verified Rocky release, then inspect the resulting interpreter and required libraries on the target.

## Driver and import choices

| Candidate | Evidence and implications for the pilot |
| --- | --- |
| `odbc-api` | The MIT-licensed crate offers safe parameter binding, prepared queries, transactions, rowsets and columnar inserts. The experiment dynamically links unixODBC. Its Cargo lock covers the Rust dependencies. The IBM client has a separate version, source, integrity check and license. [30.1.0 API](https://docs.rs/odbc-api/30.1.0/odbc_api/) · [IBM driver distribution](https://www.ibm.com/support/pages/db2-odbc-cli-driver-download-and-installation-information) |
| `ibm_db` | The IBM Db2 project publishes a Rust crate with parameter and transaction examples. Its setup also needs the IBM CLI driver. Evaluate this path if the generic API fails an identified target test. Register a pinned, reviewed IBM driver separately from unattended builds. [1.0.8 crate](https://docs.rs/crate/ibm_db/1.0.8) · [Upstream setup](https://github.com/ibmdb/rust-ibm_db) |
| Prepared inserts | Start with bound single-row inserts and explicit transaction boundaries. Compare bounded parameter arrays against the same synthetic rows. Establish the driver's row diagnostics and rollback behavior for a mid-batch constraint error before increasing batch size. [Parameter and bulk APIs](https://docs.rs/odbc-api/30.1.0/odbc_api/) · [IBM connection attributes](https://www.ibm.com/docs/en/db2/11.5.x?topic=attributes-connection-list) |
| Db2 IMPORT | This utility performs inserts and can commit groups of rows. Compare utility messages, rejected counts and the contents of a private staging generation before considering publication. It also introduces a conversion step from the upstream format. [Import locking and commits](https://www.ibm.com/docs/en/db2/12.1.x?topic=import-table-locking-during) |
| Db2 LOAD | Direct page loading changes logging and recovery behavior. IBM documents implicit commits and row-level rejections for CLI LOAD. Test privileges, integrity checking, interruption and recovery on an isolated database before considering it. [Load overview](https://www.ibm.com/docs/en/db2/12.1.x?topic=utility-load-overview) · [CLI LOAD](https://www.ibm.com/docs/en/db2/11.1.0?topic=data-importing-cli-load) |

## Target verification

The VM answered SSH at the instructed address with strict known-host verification. Unattended authentication for `bbwuser` was denied. No remote commands ran. The development host had neither `db2` nor `db2cli` on PATH. The VM release, IBM driver/server edition and fix packs, isolated database endpoint and database role remain unverified.

1. Provide working existing project SSH access or have the VM operator run the following read-only inventory. Report missing commands separately. A local client version from `db2level` identifies that installation. Obtain the server version from the project database administrator or connection metadata.

   ```sh
   cat /etc/os-release
   uname -m
   getconf GNU_LIBC_VERSION
   rpm -q unixODBC
   command -v db2level && db2level
   command -v db2cli
   ```

2. Match the precise edition, fix pack, architecture and client component to IBM's platform report. Record the listed OS and any restrictions. A successful runtime test and IBM support status are separate findings. Provide a project-only DSN, server certificate trust configuration and a least-privilege role for an isolated test database. Keep credentials out of arguments, logs and Git. [IBM platform reports](https://www.ibm.com/support/pages/node/612045) · [IBM CLI connectivity](https://www.ibm.com/docs/en/db2/12.1.x?topic=systems-testing-cli-connectivity-database)
3. In that database, record negotiated driver and DBMS versions, database identity and a read-only round trip with a bound parameter. Test Unicode, a literal apostrophe, NULL, an empty string, a truncated output buffer and a failed login. Use only synthetic inputs and record redacted diagnostics.
4. In project-owned staging tables, compare single-row inserts and arrays at a fixed row count. Record committed counts, elapsed time, memory, truncation warnings and SQLSTATE. Use a duplicate inside a batch, an explicit rollback, an interrupt between batches and concurrent readers. Check committed contents from a second connection, including survival of the previous published generation. Keep all schema, publication and bulk-loader decisions provisional until these observations exist.

### Run the read-only target trial

From `research/db2`, run `cargo run --locked --example read_only` on the isolated target after the operator provisions an IBM CLI DSN with verified server certificate settings. Supply `SWISSADDRESS_TEST_DSN`, the expected actual database name in `SWISSADDRESS_TEST_SERVER`, and the dedicated least-privilege role via `SWISSADDRESS_TEST_USER` and `SWISSADDRESS_TEST_PASSWORD` in the probe's process environment. Use the site's existing secret provisioner or private session with history and shell tracing disabled. Keep credentials out of command arguments and checked-in files.

The probe verifies the DBMS name and the `CURRENT SERVER` value, then binds synthetic accented text containing an apostrophe, an empty string and NULL. It requires exactly one complete expected result for each query. Login and statements request five-second timeouts. The program performs read-only scalar queries and emits a success message only after all checks pass. IBM documents the server identity register and typed parameter-marker syntax. [CURRENT SERVER](https://www.ibm.com/docs/en/db2/11.5.x?topic=statements-connect-type-1) · [Typed parameter markers](https://www.ibm.com/docs/en/db2/11.5.x?topic=ess-providing-variable-input-dynamically-executed-sql-statements-by-using-parameter-markers)

The example compiled and passed strict Clippy locally. A missing configuration failed before allocating an ODBC environment. An empty, isolated driver-manager configuration failed with SQLSTATE IM002 and empty stdout. Successful IBM connectivity and those SQL results still require the dedicated target.
