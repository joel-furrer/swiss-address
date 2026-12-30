# Flake outputs and supported environments

These outputs describe the **unreleased** x86_64 Linux build. SQLite and PostgreSQL require this development revision. Use the [stable](https://joel-furrer.github.io/swiss-address/0.2.1/) or [prerelease](https://joel-furrer.github.io/swiss-address/0.3.0-rc.1/) manual for the smaller interfaces of those Db2 releases.

## Choose a package

Use the names below after `#` in `nix build`. Each package includes the CLI and HTTP server. Append `-headless` to any `swiss-address` package name to omit the browser demo.

| Package | Included backends |
| --- | --- |
| `swiss-address` (also `default`) | SQLite, PostgreSQL and Db2 |
| `swiss-address-sqlite` | SQLite and Db2 |
| `swiss-address-postgres` | PostgreSQL and Db2 |

The HTTP client, SQLite and PostgreSQL need no IBM software. Db2 operations require a separately entitled runtime. The [existing-server reader](first-address.md) uses a full 64-bit Db2 LUW client with unixODBC. The [standalone guest](../../examples/greenfield/README.md) uses NixOS 26.05 and driver files from its own amd64 Db2 Community 12.1.5.0 image. Check the [qualification record](../acceptance.md) for tested combinations and dates.

Inspect the frozen package names and run the SQLite variant from Bash with Nix flakes.

```bash
ref=github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0
nix flake show --no-update-lock-file "$ref"
nix run "$ref#swiss-address-sqlite" -- --version
```

Expect `swiss-address 0.3.0`. Retain the revision too. The prerelease reports the same version. [Try sample data](try.md)

## Configure NixOS

| Output | Use |
| --- | --- |
| `nixosModules.swiss-address` or `nixosModules.default` | [Reader and optional administration units](examples.md) |
| `nixosModules.db2` | Explicitly initialized non-production [Db2 Community instance](db2-server.md) |
| `nixosModules.postdata-client` | Greenfield external DSN profile for a co-located reader and server |
| `overlays.default` | Add `swiss-address` to the host package set |

Under `packages.x86_64-linux`, `db2-client-installer` provides the [full unmodified installation](db2-client.md#full-unmodified-installation) tooling. Supply private media separately. `postdata-tools` initializes Greenfield secrets and prepares the matching private client. Neither package includes IBM binaries. The historical `lib.db2Client` subset experiment is excluded from installation and qualification.

## Develop and verify

| Output | Purpose |
| --- | --- |
| `apps.x86_64-linux.default` and `verify-api` | CLI launcher and [OpenAPI verifier](../api.md#integration-examples) |
| `devShells.x86_64-linux.default`, `formatter.x86_64-linux` and `checks.x86_64-linux` | Locked development tools, formatting and CI |
| `manual` | [Build the manual](development.md#build-and-preview-the-manual) with checked examples and generated references |
| `repository-check` and `repository-hooks` | Contributor checks and Git hooks |
| `portable-test` | Synthetic SQLite, local PostgreSQL and certificate-verified remote PostgreSQL tests |
| `module-test`, `remote-transport-test`, `db2-lifecycle-test` and `greenfield-test` | Disconnected service, transport, synthetic instance and first-boot tests |

Short names refer to `packages.x86_64-linux`. Each VM test also has a [hardware-accelerated variant](development.md#reproduce-the-greenfield-startup-check) ending in `-kvm`.

## Rocky release contents

`rocky-service` targets the native Rocky 9 system loader and unixODBC ABI. Install unixODBC separately. The Db2 writer and statistics helper also require the matching IBM CLP. There is no published RPM or application container.

For a local bundle, use Bash in a clean, reviewed checkout on the Nix build host.

```bash
bundle=$(mktemp -d)
bash deploy/bundle.sh "$bundle"
(cd "$bundle" && sha256sum -c SHA256SUMS)
```

Transfer the directory privately. Verify the manifest again on Rocky after setting `bundle` to the destination. Expect `OK` for every file. Authenticate the source separately.

| Bundle path | Contents |
| --- | --- |
| `bin/swiss-address` | Native CLI and HTTP service |
| `db/migrations/`, `db/authorize.sh`, `db/provision.sh` | Immutable SQL and database setup. The provisioner has reference-host guards. |
| `deploy/` | Unit, ODBC configuration, environment and fixed verifier launcher |
| `ingest/` | Independent verification and qualification tools |
| `share/dictionary.tsv`, `share/doc/swiss-address/` | Field definitions, MIT license and dependency notices |
| `SHA256SUMS` | Manifest of the other 23 files |

Review the [reference site's accounts and storage](../operations.md) before adapting supplied units or sudo rules. For the published RC1 archive, use the [Rocky prerelease procedure](rocky-vm.md#verify-and-install-the-rocky-bundle) and its own checksum.
