# SwissAddress

SwissAddress is a self-hosted HTTP service for searching and validating Swiss postal addresses against a published Swiss Post sorting directory in IBM Db2. The importer, read-only API and optional demonstration client can run independently. Address validation identifies matching postal entrances in an edition. Multiple entrances may share the same written address.

The installed `swiss-address` executable handles HTTP requests, CLI queries, archive processing, Db2 migrations and edition management in Rust. Bulk ingestion and statistics use the separately installed IBM Db2 utilities. The service and HTTP client run without the CLP. [Native runtime architecture](docs/adr/0003-native-workspace.md)

[Release v0.2.0](https://github.com/joel-furrer/swiss-address/releases/tag/v0.2.0) · [NixOS quick start](examples/greenfield/README.md) · [German presentation and exercises](docs/presentation/README.md)

## Install and run

From a full source checkout on **x86_64 Linux** with Nix flakes enabled:

```sh
nix build .#swiss-address
nix run .#swiss-address -- --help
nix profile install .#swiss-address
swiss-address --version
swiss-address config-check --config examples/config.toml
swiss-address serve --config examples/config.toml
```

The API listens on loopback port 8786 by default. Liveness works immediately. Database readiness requires an installed 64-bit IBM client, a configured unixODBC DSN, a reader identity and a migrated project database. An operator with a separately authorized writer identity imports local ZIP files. To display the same-origin demonstration, start with `--demo` and open the server's root URL.

```sh
curl -fsS http://127.0.0.1:8786/api/v1/live
swiss-address doctor --config examples/config.toml
swiss-address health
swiss-address edition
swiss-address search --postcode 8406
swiss-address validate --postcode "$postcode" --locality "$locality" --street "$street" --house "$house"
```

For a package built without any frontend assets, install `.#swiss-address-headless`. It exposes the same API and CLI and rejects the demo option.

Query commands return JSON. Validation returns `unique`, `multiple` or `none`. Service failure has a nonzero CLI exit code. The HTTP client needs only the API URL. Set `SWISS_ADDRESS_API_URL` or pass `--url` to target another deployment.

## Operate and integrate

- [Installation, IBM driver setup, configuration, upgrades and troubleshooting](docs/product.md)
- [NixOS quick start: CLI only, existing Db2, or an independent local server](examples/greenfield/README.md) and [service settings](examples/config.toml)
- [API reference](docs/api.md), [OpenAPI contract](docs/openapi.json), [Python validation example](examples/validate.py) and [JavaScript cascading selections](examples/cascade.mjs)
- [Import, recovery and verification](ingest/README.md), [database migrations](db/README.md), [backup and recovery](docs/operations.md)
- [Source profile and archive limits](docs/data/discovery.md), [architecture](docs/architecture.md), [engineering and release checks](CONTRIBUTING.md)

The Rust archive reader validates and stages a bounded stream. The importer uses native Db2 bulk utilities and parameterized Rust control calls. The HTTP process uses a bounded unixODBC pool. The demo uses the public API and ships as static assets embedded in the service. The service needs no browser or JavaScript runtime.

## Delivery status and rights

The package targets x86_64 Linux. The reference database deployment runs Db2 LUW 12.1 on Rocky Linux. The native service has passed deployment and live API checks on the reference Rocky host. The native migrator has installed all six schema versions on an empty database. The NixOS module has served live Db2 queries with an operator-supplied IBM client. Its optional writer unit has published and replayed a synthetic snapshot against a local Db2 instance. The optional non-production NixOS example uses IBM’s official Db2 container and runs SwissAddress natively. Additional architectures and an application container distribution are unqualified. [Release checkpoint](STATUS.md)

Post CH AG supplies the sorting directory. Operators acquire their own copy through the publisher. The source tree excludes the directory, upstream manual and proprietary IBM driver. SwissAddress project code is available under the [MIT License](LICENSE). Swiss Post data, IBM software and third-party dependencies retain their own license terms.

## Use the deployed directory

The original Rocky deployment and German school presentation have separate instructions. [Reference deployment and SSH tunnel](docs/operations.md#use-the-deployed-directory) · [Presentation](docs/presentation/README.md)

Binary distributions include upstream dependency notices in `share/doc/swiss-address/third-party-notices.tar.gz`.
