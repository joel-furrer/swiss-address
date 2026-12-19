# SwissAddress

[Documentation versions](https://joel-furrer.github.io/swiss-address/) · [0.3.0-rc.1 prerelease manual](https://joel-furrer.github.io/swiss-address/0.3.0-rc.1/) · [0.2.1 stable manual](https://joel-furrer.github.io/swiss-address/0.2.1/) · [Standalone NixOS installation](https://joel-furrer.github.io/swiss-address/examples/greenfield/)

SwissAddress imports the Swiss Post *Street directory with sorting data* into IBM Db2 and serves the published edition through a read-only HTTP API. Use it to add postcode and street suggestions to a form, find a postal entrance, or validate an address against a specific delivery. Validation distinguishes a unique match, several matching entrances and no match.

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

## Deploy on NixOS

Add a release input to your host flake and commit its lockfile:

```nix
inputs.swiss-address.url = "github:joel-furrer/swiss-address/v0.2.1";
```

| Deployment | What to configure |
| --- | --- |
| CLI only | Add `inputs.swiss-address.packages.x86_64-linux.default` to `environment.systemPackages`. The default overlay also provides `pkgs.swiss-address`. [Host configuration](examples/greenfield/README.md#quick-start) |
| API with an existing Db2 server | Import `inputs.swiss-address.nixosModules.swiss-address`. Install the IBM client with its unixODBC adapter, configure a DSN and supply a read-only identity. The module defaults to a headless loopback service. [Reader configuration](docs/product.md#configure-a-reader) · [NixOS module example](examples/nixos.nix) |
| Complete non-production system | The independent NixOS example runs the native application alongside a digest-pinned IBM Db2 container. It includes explicit license acceptance, credential creation, migration, import, backup and an isolated restore exercise. [Installation from an empty guest](examples/greenfield/README.md#prepare-the-independent-guest) |

Obtain the complete sorting ZIP from Swiss Post under your own access rights. A DBA provisions the database and migration owner, writer and reader identities. The writer needs the IBM command-line processor for bulk import. Successful import publishes immediately, so inspect the header date and schedule the import for the intended edition. [Dataset acquisition and publication](docs/product.md#initial-import-and-update)

## Platforms and documentation

The Flake targets `x86_64-linux`. The native service has been qualified on NixOS and Rocky Linux 9 with Db2 LUW 12.1.5. The Rocky bundle and installer were qualified for a specific deployment. Other Linux distributions, ARM64, macOS, Windows and direct Db2 TLS have no recorded qualification. Distribution is through this repository's Flake. The optional IBM container supplies only the database in the independent example.

- [Documentation index](docs/README.md) · [Configuration and operations](docs/product.md)
- [CLI reference](docs/cli.md) · [HTTP API and integration examples](docs/api.md) · [OpenAPI contract](docs/openapi.json)
- [Contributing](CONTRIBUTING.md) · [Security reporting](SECURITY.md) · [Release notes](CHANGELOG.md) · [v0.2.1 release](https://github.com/joel-furrer/swiss-address/releases/tag/v0.2.1)

SwissAddress code and project documentation are MIT-licensed. Swiss Post data and manuals, IBM software and third-party dependencies retain their own terms. Operators supply the publisher archive and IBM components separately. Binary packages include dependency notices in `share/doc/swiss-address/third-party-notices.tar.gz`. [MIT license](LICENSE)
