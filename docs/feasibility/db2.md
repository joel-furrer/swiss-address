# Rust and Db2 feasibility

Use Rust with `odbc-api`, unixODBC and the IBM Data Server Driver for ODBC and CLI for the first target trial. Local NixOS and isolated Rocky 9.9 userspace experiments exercised the Rust and driver-manager layers. The offline trial also loaded the IBM CLI driver. Access to the school VM, executing SQL against an isolated Db2 database and measuring import performance remain open.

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

## Rocky 9.9 userspace experiment

The test used x86_64 Rocky Linux 9.9 Container Minimal build `20261112.0` on the NixOS host kernel. The downloaded OCI archive SHA-256 was `e212c72f447eddb59fde41d4bac6fe663c00c8c1057cdfdbd323e459e067b8db`. GnuPG verified the checksum signature against Rocky's published release fingerprint `21CB256AE16FC54C6E652949702D426D350D275D`. The linux/amd64 manifest, configuration and single layer matched their OCI descriptor hashes and sizes. [Image and signed checksums](https://dl.rockylinux.org/pub/rocky/9.9/images/x86_64/) · [Rocky signing keys](https://rockylinux.org/resources/gpg-key-info)

A rootless Bubblewrap namespace exposed only the tested binary, a synthetic ZIP, Rocky release metadata and selected Rocky runtime libraries. It had a read-only root, a cleared environment, a private network namespace and no host store or home mounts. The Rocky loader reported glibc 2.34. The default flake app at `e7cc4be` had SHA-256 `d6eac70d26f58d880ec65e0339d0d2f4fb1426c5763d833b0fbe4884b98339d8`.

| Probe | Observed outcome |
| --- | --- |
| Directly execute the inspector | Failed at process startup. Its ELF interpreter points into the Nix store, which was absent. |
| Invoke the same inspector through the Rocky loader | `/lib64/ld-linux-x86-64.so.2 --inhibit-cache --library-path /lib64 /inspector inspect-archive /fixture.zip` exited zero. It decoded the 35-byte synthetic member, counted one header and one building, and returned effective date `20440229`. The loader's `--list` resolved libc and libgcc_s inside the Rocky root. |
| Launch the locked ODBC test executable through the Rocky loader | Both debug and release Cargo test harnesses failed to start. ELF inspection identified `pidfd_getpid` and `pidfd_spawnp` references requiring GLIBC_2.39. |
| Launch the same missing-driver check as a standalone Rust binary | Passed with the release build. A disposable copy of the probe used its existing lockfile, moved the ODBC dependency into normal dependencies and made the test function the binary's `main`. The same assertions observed `SQLDriverConnect` and SQLSTATE `01000` using Rocky's `libodbc.so.2`. |

The driver manager came from Rocky AppStream's `unixODBC-2.3.12-2.el9_8.x86_64.rpm`, SHA-256 `21e95420098f6eda0b62337d7b8e95964775cd6df17d4be56fbc84f70212a1cd`. RPM verified the Rocky release-key signature and payload digest in a temporary database before the shared library was read. The loader resolved its libltdl dependency from the OCI image. A deployable build still needs a target-compatible ELF interpreter and libraries. IBM driver loading, network authentication and Db2 semantics require the isolated target trial below. [Rocky AppStream package](https://dl.rockylinux.org/pub/rocky/9.9/AppStream/x86_64/os/Packages/u/unixODBC-2.3.12-2.el9_8.x86_64.rpm)

### IBM client load and disconnected connection trial

In the same isolated Rocky userspace, IBM's 64-bit Linux ODBC/CLI archive for v12.1.2 had SHA-256 `2c10efc71a638cd6b07a5b977b6dbe8aa0408e1dca825bea0d2b63318c9bba2f`. The Rocky Minimal image contains libcrypt.so.2. IBM's ELF required libcrypt.so.1, supplied by the Rocky-signed `libxcrypt-compat-4.4.18-3.el9.x86_64` RPM. Only the disposable test root received the libraries. [IBM client archive](https://public.dhe.ibm.com/ibmdl/export/pub/software/data/db2/drivers/odbc_cli/v12.1.2/) · [Rocky compatibility RPM](https://dl.rockylinux.org/pub/rocky/9.9/AppStream/x86_64/os/Packages/l/libxcrypt-compat-4.4.18-3.el9.x86_64.rpm)

`db2cli validate -dsn SwissOffline` identified DB2 v12.1.2.0 build s2505201240 and validated a synthetic db2dsdriver.cfg for loopback port 9. The namespace had no external network route or database server. The project's Rust read-only probe, started through Rocky's loader, initialized both Rocky libodbc.so.2 and IBM libdb2.so as confirmed by the loader trace. SQLConnect failed with SQLSTATE 08001, with zero successful connections and no SQL executed. This establishes the Rust → unixODBC → IBM client loading path for these exact inputs. Server compatibility, query semantics, bulk loading and transaction recovery remain open.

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
