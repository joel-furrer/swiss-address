# SwissAddress documentation

[Choose a manual version](https://joel-furrer.github.io/swiss-address/) or [start with the development guide](guide/index.md). Stable 0.2.1 and prerelease 0.3.0-rc.1 support Db2. SQLite and PostgreSQL are available in the unreleased development version.

- [Try the sample directory](guide/try.md) or [install the CLI](guide/install.md).
- Deploy [SQLite](guide/sqlite.md), [local PostgreSQL](guide/postgres.md), [remote PostgreSQL](guide/postgres-remote.md) or [IBM Db2](guide/first-address.md).
- [Import a delivery](guide/datasets.md), [back up and restore](guide/maintenance.md) or [diagnose a failure](guide/troubleshooting.md).
- [Use the HTTP API](api.md), [inspect OpenAPI](openapi.json) or [read the CLI reference](cli.md).
- [Preview the manual](guide/development.md#build-and-preview-the-manual), [edit a guide](guide/style.md) or [contribute](../CONTRIBUTING.md).
- [German teaching material](presentation/README.md) remains separate from the operator manual.

## Development release review

[Release acceptance matrix](reviews/release-acceptance.md) · [Independent acceptance](reviews/final-acceptance.md) · [Architecture](architecture.md) · [Requirements](requirements.md) · [Data and routing](data/discovery.md)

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
