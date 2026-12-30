# Flake outputs and supported environments

Use `nix flake show --no-update-lock-file` in the reviewed candidate checkout. The v0.2.1 release has a smaller interface. All packaged binaries target x86_64 Linux.

| Output | Use |
| --- | --- |
| `packages.x86_64-linux.default`, `swiss-address` | CLI, API and optional embedded demo |
| `swiss-address-headless` | API and CLI with browser assets omitted |
| `swiss-address-sqlite`, `swiss-address-postgres` | Development CLI and API with one open-source driver and the existing Db2 commands. Append `-headless` to omit demo assets. |
| `portable-test`, `portable-test-kvm` | Synthetic SQLite, local PostgreSQL and certificate-verified PostgreSQL NixOS tests |
| `rocky-service` | Native Rocky 9 loader and unixODBC ABI, MIT license and third-party notices |
| `module-test`, `remote-transport-test`, `db2-lifecycle-test`, `greenfield-test` and each corresponding `-kvm` variant | Disconnected service, transport, synthetic instance and first-boot tests |
| `manual` | Operator site, checked examples and generated application and server option reference |
| `postdata-tools` | Explicit Greenfield secret initialization and matching private client preparation. Contains no IBM binaries. |
| `repository-check`, `repository-hooks` | Contributor checks and Git hooks |
| `apps.x86_64-linux.default`, `verify-api` | CLI launcher and OpenAPI verifier |
| `nixosModules.default`, `nixosModules.swiss-address` | Read-only server and separately selectable administration units in the candidate |
| `nixosModules.db2` (candidate) | Independent, explicitly initialized non-production Db2 Community profile |
| `nixosModules.postdata-client` | Opt-in Greenfield external-DSN compatibility profile for the co-located reader and server |
| `packages.x86_64-linux.db2-client-installer` | Public tooling for the [full unmodified installation](db2-client.md#full-unmodified-installation). Supply private media separately. |
| `lib.db2Client` | Historical modified-subset experiment. Excluded from installation and qualification. |
| `overlays.default` | Adds the package to the host's Nix package set |
| `devShells.x86_64-linux.default`, `formatter.x86_64-linux`, `checks.x86_64-linux` | Locked development, formatting and CI |

The standalone guest uses NixOS 26.05, amd64 Db2 Community 12.1.5.0 and the driver files from that exact IBM image. The existing-server configuration uses full 64-bit Db2 LUW client software with unixODBC. The x86_64 Rocky 9 package requires separately installed unixODBC and an entitled IBM client for database operations. There is no published RPM. Consult the [platform qualification record](../acceptance.md) for tested combinations and dates.

## Rocky release contents

| Path inside the bundle | Consumer |
| --- | --- |
| `bin/swiss-address` | Native Rocky CLI, HTTP service and database administration commands |
| `db/migrations/`, `db/authorize.sh`, `db/provision.sh` | Immutable SQL and database setup. The provisioner has reference-host guards. |
| `deploy/` | Unit, ODBC configuration, environment and fixed verifier launcher |
| `ingest/` | Independent verification and historical qualification tools |
| `share/dictionary.tsv`, `share/doc/swiss-address/` | Field definitions, project license and dependency notices |
| `SHA256SUMS` | Manifest of the other 23 packaged files |

For the native Rocky path, install unixODBC and use the separately entitled IBM client for Db2 access. The writer and statistics helper require the matching CLP. The NixOS HTTP client can query a remote API without IBM software. [Verify the bundle](rocky-vm.md#verify-and-install-the-rocky-bundle) · [Service and maintenance unit reference](database-administration.md)
