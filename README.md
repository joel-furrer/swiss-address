# SwissAddress

SwissAddress imports Swiss Post's sorting directory into IBM Db2 and lets a user find and verify an address in a browser. A postcode may cover several postal localities, and a street may have gaps, suffixes or multiple entrances with the same number. The directory follows the source locality, street and building identifiers through one published edition.

![SwissAddress guided address entry on the deployed desktop application](docs/images/directory-desktop.png)

## Use the deployed directory

On an authorized workstation with a verified `swiss-address-vm` SSH alias, leave this tunnel open and visit [the directory](http://127.0.0.1:8786/).

```bash
ssh -F "$HOME/.ssh/config" -o StrictHostKeyChecking=yes -o ForwardAgent=no \
    -o ExitOnForwardFailure=yes -N -L 127.0.0.1:8786:127.0.0.1:8786 swiss-address-vm
```

1. Enter a postcode prefix such as `80` or a locality such as `Winterthur`. Choose a postal locality. An exact four-digit postcode can select its sole eligible combination automatically.
2. Choose a street, then a building from the house-number list. Each selection narrows the next list to actual records. Use the arrow keys to navigate, Enter to select, Escape to dismiss and Tab to move focus.
3. Validate the selection. The server checks the three IDs together against Db2. Editing a parent clears its dependent selections. The page keeps the selected edition stable throughout.

[Mobile view on CHADDR](docs/images/directory-mobile.png) · [Completed validation of the synthetic CHADDRT edition](docs/images/directory-validation.png) · [API behavior, limits and examples](docs/api.md) · [German presentation and live demo](docs/presentation/README.md)

## Run the development checks

Use a full Git clone on x86_64 Linux with Nix, `nix-command` and `flakes`. First-time builds need the pinned inputs or a populated Nix store. The local Forgejo URL below applies on the project workstation. On another authorized machine use its configured repository URL. From a fresh parent directory:

```bash
git clone http://localhost:3000/joel/swiss-address.git
cd swiss-address
nix develop --no-update-lock-file
just setup
just test
just ci
just coverage
```

`just setup` installs the repository hooks into this checkout. `just ci` checks the index, formatting, Rust builds, strict Clippy, tests, flake outputs and Git history. `just coverage` measures each Rust package, counting production and inline test lines separately. Local fixture tests work without the licensed delivery or an IBM installation. Database compatibility, real import/recovery and browser acceptance have separate commands. [Quality recipes](justfile) · [Acceptance results and reproduction](docs/acceptance.md) · [Native Db2 coverage](acceptance/coverage.md)

## Set up data and start the application

The deployed target is an x86_64 Rocky Linux 9.8 VM with Db2 LUW 12.1.5.0, unixODBC, IBM's 64-bit ODBC driver and Python 3. The workstation builds both Rust packages using Nix. Initial provisioning requires the authorized Rocky administrator and the existing instance owner. Day-to-day querying needs only the SSH route.

1. **Acquire a delivery.** Obtain the sorting variant through your authorized Swiss Post customer account. Put the untouched ZIP under the ignored `data/raw/` directory. Verify your edition locally with the command below. The inspector reports the archive and member hashes, effective date and counts. The supplied edition contains 4,094,306 records across nine types. [Data source, format and redistribution constraints](docs/data/discovery.md)
2. **Prepare Db2.** Use the verified provisioning and migration commands for the allowlisted CHADDRT (test) and CHADDR (service) databases. The script verifies host and identity collisions. Migrations record SQL checksums. Service, importer and migration owner have distinct local identities. [Database setup](db/README.md#apply-a-reviewed-release)
3. **Install the service.** From the reviewed checkout in the development environment run `bash deploy/install.sh`. The installer transfers checksummed Rocky binaries, starts the systemd unit on loopback and checks reader readiness. The published flag can be false until the first successful import. [Release and health checks](docs/operations.md)
4. **Publish the edition.** Make an authorized read-only original available to the writer on Rocky. Follow the import command under `chaddrw` on CHADDRT, verify the data, then repeat on CHADDR. The importer stages private DEL files, checks Db2 utility diagnostics and relationships, and publishes in a transaction. A repeat of the published digest reuses the existing attempt. [Import, verification and interruption recovery](ingest/README.md)
5. **Open the directory.** Use the tunnel above and confirm the edition endpoint shows the expected archive ID. [Service configuration, logs and backup](docs/operations.md)

```bash
nix run --no-update-lock-file . -- inspect-archive data/raw/Post_Adressdaten-20261006.zip
```

## Query the API

With the tunnel open and curl and jq on the workstation, the following reads the edition and its locality suggestions. The `version` parameter is the returned archive SHA-256. All guided child requests carry that digest and their parent IDs. The API returns JSON and treats a valid empty result separately from input errors and service failures.

```bash
base=http://127.0.0.1:8786/api/v1
curl -fsS "$base/ready"
version=$(curl -fsS "$base/edition" | jq -er .id)
curl -fsSG "$base/localities" --data-urlencode "version=$version" --data-urlencode prefix=8406
```

The HTTP API also supports free-text search and exact text validation. The [API reference](docs/api.md) explains alias policy, query parameters, matching, status codes, selection by ID and latency on the complete edition.

## Architecture and project guide

| Component | Implementation |
| --- | --- |
| Source inspection and staging | Rust library and CLI. Strict Windows-1252, CRLF and field validation. Bounded ZIP reader, row streaming and SHA-256. [Reader](src/lib.rs) · [Measured data dictionary](docs/data/edition-20261017.md) |
| Storage and publication | Db2 stores original fields alongside typed join keys. Python coordinates native IMPORT and recovery. Rust binds procedure parameters over ODBC. [Migrations](db/migrations) · [Publication decision](docs/adr/0002-db2-delivery.md) |
| Address directory | Rust, Axum, Tokio and unixODBC. The service serves JSON and its embedded HTML, CSS and JavaScript from the same origin. [Service](service/src/main.rs) · [Frontend](service/web) |
| Build and delivery | Nix Flakes, locked Cargo dependencies, Forgejo checks in an isolated NixOS guest, and a versioned systemd release on Rocky. [Flake](flake.nix) · [Runner and initial access](docs/operator-setup.md) |

The [architecture guide](docs/architecture.md) traces the eight system, component, source, schema, import, recovery, interaction and deployment views. See the [requirements](docs/requirements.md), [verification evidence](docs/acceptance.md) and [current release checkpoint](STATUS.md) for scope and acceptance. For the school presentation, start with the [German learning guide](docs/presentation/README.md).

## Scope and data rights

The supported input is the Swiss Post sorting-directory ZIP profile documented for the supplied edition. The importer rejects unsupported archive layouts and new invalid classifications. Validation means that an entrance exists in the selected published delivery. The directory provides postal reference data, without geocoding or live delivery guarantees. Locality spelling suggestions are bounded, and users explicitly resolve ambiguous choices. Published history and failed attempts occupy storage until managed under a separate retention decision.

Post CH AG supplies the data and the German format guide. Their redistribution permission could not be established from the supplied materials. Original archives, the guide, customer credentials and extracted address lists are excluded from Git. Fixtures are synthetic. Application screenshots show the interface without republishing source rows. [Provenance, guide pages and checksums](docs/data/discovery.md)
