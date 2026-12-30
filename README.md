# SwissAddress

Search Swiss postal addresses, suggest streets and distinguish entrances through a self-hosted HTTP API, CLI or optional browser interface. Exact validation reports one match, several matches or none.

[Documentation](https://joel-furrer.github.io/swiss-address/) · [HTTP API](https://joel-furrer.github.io/swiss-address/development/docs/api/) · [Contributing](CONTRIBUTING.md)

| Software | Database support |
| --- | --- |
| [Stable 0.2.1](https://joel-furrer.github.io/swiss-address/0.2.1/) and [0.3.0-rc.1](https://joel-furrer.github.io/swiss-address/0.3.0-rc.1/) | IBM Db2 |
| [Development](https://joel-furrer.github.io/swiss-address/development/) · unreleased | SQLite, PostgreSQL and IBM Db2 |

## Install the CLI

On x86_64 Linux with Nix flakes, install the [stable release](https://github.com/joel-furrer/swiss-address/releases/tag/v0.2.1) from its pinned commit. Querying an existing service requires no IBM software.

```bash
nix profile add github:joel-furrer/swiss-address/26918539c3fc2cd872cf8e9e2f7ebb5beb9e9fec
swiss-address --version
```

Expect `swiss-address 0.2.1`. [Connect to an API](docs/guide/install.md#install-the-cli) or [inspect an authorized ZIP](docs/cli.md#inspect-a-delivery-locally).

## Try SQLite from the development checkout

[Run a local directory with invented addresses](docs/guide/try.md). The exercise uses a private SQLite file and a loopback listener. You can try validation without downloading postal data.

## Deploy on NixOS

Choose [SQLite](docs/guide/sqlite.md) for one host, [PostgreSQL](docs/guide/postgres.md) for separate database roles or [Db2](docs/guide/first-address.md) for IBM infrastructure. SQLite and PostgreSQL require neither Docker nor IBM software. Keep the API private or behind an authenticating proxy. Anyone who can reach it can query the directory.

## Platforms and documentation

[Packages](docs/guide/platforms.md) · [Documentation index](docs/README.md) · [Release notes](CHANGELOG.md) · [Security](SECURITY.md) · [Acceptance requirements](docs/reviews/final-acceptance.md)

The [MIT license](LICENSE) covers the project code and documentation. Obtain the original *Street directory with sorting data* ZIP from Swiss Post under your own rights. Db2 requires separate IBM entitlements. Third-party terms apply. Packaged notices are in `share/doc/swiss-address/third-party-notices.tar.gz`.
