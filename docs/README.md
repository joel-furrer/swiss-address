# SwissAddress documentation

[Public operator manual](https://joel-furrer.github.io/swiss-address/) · [Independent installation qualification](qualification.md) · [Build and preview the site](guide/development.md#build-and-preview-the-manual)

| Task | Start here |
| --- | --- |
| Install the CLI and make a first request | [Release quick start](../README.md#install-the-cli) |
| Add the CLI or read-only API to a NixOS host | [Host Flake input and package](../examples/greenfield/README.md#quick-start), [existing Db2 configuration](../examples/nixos.nix) |
| Install an independent NixOS system | [Greenfield installation](../examples/greenfield/README.md), [private network and TLS proxy options](../examples/greenfield/web-access.md) |
| Connect to an existing Db2 server | [Managed ODBC and private IBM media](guide/db2-client.md), [external DSN](product.md#configure-a-reader), [database provisioning and migration](product.md#independent-database-preparation), [settings and defaults](product.md#server-configuration) |
| Import an authorized edition | [Obtain and inspect the complete ZIP](product.md#initial-import-and-update), [writer configuration and publication](product.md#edition-management) |
| Update, roll back or recover | [Edition management](product.md#edition-management), [upgrade procedure](product.md#upgrades-and-recovery), [offline backup and isolated restore](../examples/greenfield/README.md#back-up-recover-and-uninstall) |
| Query or integrate | [CLI reference](cli.md), [HTTP API](api.md), [OpenAPI schemas](openapi.json), [Rust client](product.md#native-rust-integration) |
| Understand the implementation | [Architecture and workspace map](architecture.md), [source format and routing rules](data/discovery.md), [design decisions](adr/) |
| Contribute and verify changes | [Contributor guide](../CONTRIBUTING.md), [functional requirements](requirements.md), [release qualification](acceptance.md) |
| Use the German teaching material | [Präsentation, Live-Demo und Übungen](presentation/README.md) |

## Repository map

| Location | Purpose |
| --- | --- |
| `src/`, `crates/`, `service/` | Eight production Rust packages share the root Cargo workspace and lockfile. The root library parses the source, the service embeds the optional web assets, and the six crates provide the CLI, client, configuration, protocol, importer and Db2 access. |
| `db/`, `ingest/`, `deploy/` | Immutable SQL migrations and authorization, independent edition verification, and the Rocky reference deployment. The [database](../db/README.md), [writer](../ingest/README.md) and [Rocky operations](operations.md) runbooks also retain site-specific qualification procedures. |
| `flake.nix`, `nix/`, `examples/` | Product packaging, service module, checks and installable NixOS examples. Python, JavaScript and Rust client examples use the public API. |
| `tests/`, crate test directories, `acceptance/` | Parser and workspace tests, package and browser tests, OpenAPI verification and database qualification. Live write tests require an isolated database. |
| `research/`, `docs/data/`, `docs/feasibility/` | Source analysis and driver experiments. The tracked field dictionary also ships in the parser. The independent Db2 probe has its own Cargo lockfile. |
| `scripts/`, `.forgejo/`, `infra/runner/` | Development gates, protected CI and its private runner. [Maintainer setup](operator-setup.md) and the [runner decision](proposals/runner.md) document that infrastructure. |
| `docs/images/`, `docs/presentation/` | Product screenshots and German educational material. |

## Flake outputs

The root Flake exports these names for `x86_64-linux`. Run `nix flake show github:joel-furrer/swiss-address/v0.2.1` to inspect the release.

| Output | Names |
| --- | --- |
| `packages.x86_64-linux` | `default` and `swiss-address` (full CLI, optional demo), `swiss-address-headless`, `rocky-service`, `module-test`, `greenfield-test`, `repository-check`, `repository-hooks` |
| `apps.x86_64-linux` | `default` (CLI), `verify-api` (contract verifier) |
| `overlays.default` | Adds `pkgs.swiss-address` to the importing package set |
| `nixosModules` | `default` and `swiss-address` export the same service module |
| Development | `devShells.x86_64-linux.default`, `formatter.x86_64-linux` and `checks.x86_64-linux` |

The release checks are `discovery`, `distribution`, `documentation`, `formatting`, `headless`, `native-runtime`, `repository`, `rocky-loader`, `runner`, `toolchain` and `workspace`. The documentation check validates repository-local Markdown links and headings.

The independent example is a separate host flake. Its `postdata` and `postdata-bootstrap` configurations use the guest's own `configuration.nix` and the example's checked-in lockfile.
