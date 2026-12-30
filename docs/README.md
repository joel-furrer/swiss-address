# SwissAddress documentation

Start a [SQLite or PostgreSQL directory](guide/portable.md) from the development checkout. See the [storage decision](adr/0005-portable-directory.md) and [qualification evidence](reviews/portable-results.md) before deployment.

For the schema 010 release candidate, start with the [operator manual](guide/index.md), [first installation](guide/first-address.md) or [architecture and data lifecycle](architecture.md). The historical release links below identify their own versions.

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

## Development release review

Use the [release acceptance matrix and upgrade notes](reviews/release-acceptance.md) for the frozen product and the proposed forward correction. The [development manual](https://joel-furrer.github.io/swiss-address/development/) follows main. The release selector preserves the pinned stable and prerelease manuals. Use the [independent acceptance checklist](reviews/final-acceptance.md) for the next decision.

## Repository map

| Location | Purpose |
| --- | --- |
| `src/`, `crates/`, `service/` | Nine production Rust packages share the workspace and lockfile. The root library parses source archives. The service hosts the API and optional demo. Seven crates provide the CLI, HTTP client, configuration, protocol, Db2 access, native Db2 import and the SQLite and PostgreSQL directory. |
| `db/`, `ingest/`, `deploy/` | Immutable SQL migrations and authorization, independent edition verification, and the Rocky reference deployment. The [database](../db/README.md), [writer](../ingest/README.md) and [Rocky operations](operations.md) runbooks also retain site-specific qualification procedures. |
| `flake.nix`, `nix/`, `examples/` | Product packaging, service module, checks and installable NixOS examples. Python, JavaScript and Rust client examples use the public API. |
| `tests/`, crate test directories, `acceptance/` | Parser and workspace tests, package and browser tests, OpenAPI verification and database qualification. Live write tests require an isolated database. |
| `research/`, `docs/data/`, `docs/feasibility/` | Source analysis and driver experiments. The tracked field dictionary also ships in the parser. The independent Db2 probe has its own Cargo lockfile. |
| `scripts/`, `.forgejo/`, `infra/runner/` | Development gates, protected CI and its private runner. [Maintainer setup](operator-setup.md) and the [runner decision](proposals/runner.md) document that infrastructure. |
| `docs/images/`, `docs/presentation/` | Product screenshots and German educational material. |

## Flake outputs

See the [package, application and module inventory](guide/platforms.md), [host input](guide/install.md#configure-a-declarative-host) and [deployment examples](guide/examples.md). The independent guest keeps its own hardware and network configuration. Pin the candidate before using its `postdata` and `postdata-bootstrap` configurations.
