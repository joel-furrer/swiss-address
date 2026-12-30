# SwissAddress

**Development status.** This checkout adds [SQLite and PostgreSQL](docs/guide/portable.md) alongside Db2 schema 010. Both published versions below are Db2-only. The latest stable release is [v0.2.1](https://github.com/joel-furrer/swiss-address/releases/tag/v0.2.1). [v0.3.0-rc.1](https://github.com/joel-furrer/swiss-address/releases/tag/v0.3.0-rc.1) is available for evaluation. DB-05 and the other [stable-release requirements](docs/reviews/rc1-results.md#release-and-site-decisions) remain open.

[Documentation versions](https://joel-furrer.github.io/swiss-address/) · [0.2.1 stable manual](https://joel-furrer.github.io/swiss-address/0.2.1/) · [0.3.0-rc.1 prerelease manual](https://joel-furrer.github.io/swiss-address/0.3.0-rc.1/) · [Install RC1 and validate a first address](https://joel-furrer.github.io/swiss-address/0.3.0-rc.1/docs/guide/first-address/) · [Standalone NixOS installation](https://joel-furrer.github.io/swiss-address/0.2.1/examples/greenfield/)

SwissAddress imports the Swiss Post *Street directory with sorting data* and serves the published edition through a read-only HTTP API. Use it to add postcode and street suggestions to a form, find a postal entrance, or validate an address against a specific delivery. Validation distinguishes a unique match, several matching entrances and no match.

Operators can inspect an original ZIP, verify its relationships before publication, and switch back to a retained edition. Clients can pin a lookup to the edition's SHA-256 digest. The directory's record count includes nine source record types, including localities, streets and buildings.

![The optional SwissAddress browser interface showing a validated entrance from a synthetic test edition](docs/images/directory-validation.png)

## Install the CLI

On x86_64 Linux with Nix and flakes enabled, run the released CLI directly:

```sh
nix run github:joel-furrer/swiss-address/v0.2.1 -- --help
```

For a temporary shell, use `nix shell github:joel-furrer/swiss-address/v0.2.1`. For a persistent user installation, use `nix profile install github:joel-furrer/swiss-address/v0.2.1` (`nix profile add` on newer Nix). HTTP queries and local archive inspection work without an IBM client, database server or Docker.

With an existing API, set the base URL to your deployment, including `/api/v1`. The example uses the default loopback listener and requires a published edition for search.

```sh
export SWISS_ADDRESS_API_URL=http://127.0.0.1:8786/api/v1
swiss-address search --postcode 8406
curl -fsSG "$SWISS_ADDRESS_API_URL/search" --data-urlencode postcode=8406
```

To try the process before configuring a database, run `swiss-address serve` and request `curl -fsS http://127.0.0.1:8786/api/v1/live` from another terminal. A live process returns `{"live":true}`. Use `swiss-address health` to check database readiness.

## Start a local directory

For a private, single-host installation, follow the [SQLite walkthrough](docs/guide/portable.md#start-with-sqlite) from this checkout. Use [PostgreSQL](docs/guide/portable.md#use-an-existing-postgresql-server) for separate writer and reader accounts. Neither needs IBM software or containers. Bring your own licensed sorting ZIP and check its effective date before importing. The API provides no user authentication. Keep it private.

[SQLite NixOS example](examples/nixos/sqlite.nix) · [Local PostgreSQL](examples/nixos/postgres.nix) · [Remote PostgreSQL](examples/nixos/postgres-remote.nix) · [Qualification and limits](docs/reviews/portable-results.md)

## Release and candidate

The published **0.2.1** release uses schema **006**. The unreleased [009 development checkpoint](docs/reviews/release-acceptance.md) passed public reproduction but cannot reactivate a verified 009 edition after rollback. Keep it off production databases. The **0.3.0 release candidate** includes the [010 correction](docs/guide/database-administration.md#check-the-010-cutover). Verify the exact commit and migration hashes before rehearsing on a dedicated disposable instance.

## Deploy on NixOS

For the released CLI add `inputs.swiss-address.url = "github:joel-furrer/swiss-address/v0.2.1";` and install `inputs.swiss-address.packages.x86_64-linux.default` through `environment.systemPackages`. The [released reader](https://github.com/joel-furrer/swiss-address/blob/v0.2.1/examples/nixos.nix) uses an external DSN.

For the **0.3.0-rc.1 prerelease**, [pin a reviewed checkout](docs/guide/install.md#configure-a-declarative-host). Import `inputs.swiss-address.nixosModules.default`, enable `services.swiss-address` and supply an entitled IBM adapter and runtime reader credential. The headless reader binds to loopback. [Remote reader](examples/nixos/remote.nix) · [TLS reader](examples/nixos/remote-tls.nix) · [Local Db2 and administration](docs/guide/examples.md)

The independent `nixosModules.db2` profile is for non-production Community Docker installations. It requires explicit acceptance, image preparation and initialization. [Standalone guest](examples/greenfield/README.md#prepare-the-independent-guest) · [Open IBM qualification gates](docs/guide/security-and-recovery.md#authorization-for-the-private-rehearsal)

Obtain the complete sorting ZIP from Swiss Post under your own access rights. A DBA provisions the database and migration owner, writer and reader identities. The candidate also requires an isolated CHADDRV verifier and a fixed launcher. The writer needs the IBM command-line processor for bulk import. For new candidate imports the verifier compares the source and stored fields before publication. Successful verification and selection commit together. Check the effective date before scheduling. [Dataset acquisition and publication](docs/product.md#initial-import-and-update)

## Platforms and documentation

The Flake targets `x86_64-linux`. The native service has been qualified on NixOS and Rocky Linux 9 with Db2 LUW 12.1.5. The Rocky bundle and installer were qualified for a specific deployment. Earlier native qualification included direct Db2 TLS with the full unmodified IBM client. Repeat endpoint, trust and restart checks at each site. A Rocky loader check cannot certify a new Rocky deployment. Other Linux distributions, ARM64, macOS and Windows remain unqualified. Distribution is through this repository's Flake. The optional IBM container supplies only the database in the independent example.

- [Documentation index](docs/README.md) · [Configuration and operations](docs/product.md)
- [CLI reference](docs/cli.md) · [HTTP API and integration examples](docs/api.md) · [OpenAPI contract](docs/openapi.json)
- [Contributing](CONTRIBUTING.md) · [Security reporting](SECURITY.md) · [Release notes](CHANGELOG.md) · [v0.2.1 release](https://github.com/joel-furrer/swiss-address/releases/tag/v0.2.1)

SwissAddress code and project documentation are MIT-licensed. Swiss Post data and manuals, IBM software and third-party dependencies retain their own terms. Operators supply the publisher archive and IBM components separately. Binary packages include dependency notices in `share/doc/swiss-address/third-party-notices.tar.gz`. [MIT license](LICENSE)
